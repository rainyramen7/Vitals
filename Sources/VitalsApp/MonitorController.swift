import AppKit
import Combine
import Foundation
import os
import VitalsCore

struct TerminationConfirmation: Identifiable, Equatable, Sendable {
    let id: UUID
    let pid: pid_t
    let uid: uid_t
    let name: String
    let action: TerminationAction
    let reason: String
    let expectedStartTimeNs: UInt64?

    init(
        id: UUID = UUID(),
        pid: pid_t,
        uid: uid_t,
        name: String,
        action: TerminationAction,
        reason: String,
        expectedStartTimeNs: UInt64? = nil
    ) {
        self.id = id
        self.pid = pid
        self.uid = uid
        self.name = name
        self.action = action
        self.reason = reason
        self.expectedStartTimeNs = expectedStartTimeNs
    }
}

private struct SampleBatch: Sendable {
    let timestamp: Date
    let hostMetrics: HostMetrics
    let processes: [ProcessMetrics]
    let ports: [ListeningPort]?
}

private final class SamplingWorker: @unchecked Sendable {
    private let sampler = SystemSampler()
    private let portScanner = PortScanner()
    private var calculator = MetricsCalculator()

    func collect(scanPorts: Bool, now: Date = Date()) -> SampleBatch {
        let snapshots = sampler.sampleProcesses(now: now)
        let processMetrics = calculator.process(snapshots: snapshots)

        let hostMetrics: HostMetrics
        if let hostSnapshot = sampler.sampleHost(now: now) {
            hostMetrics = calculator.processHost(snapshot: hostSnapshot)
        } else {
            hostMetrics = HostMetrics(
                cpuPercent: 0,
                memoryUsedBytes: 0,
                memoryTotalBytes: ProcessInfo.processInfo.physicalMemory
            )
        }

        let ports = scanPorts ? portScanner.scanListeningPorts(for: snapshots) : nil
        return SampleBatch(
            timestamp: now,
            hostMetrics: hostMetrics,
            processes: processMetrics,
            ports: ports
        )
    }
}

@MainActor
final class MonitorController: ObservableObject {
    @Published private(set) var hostMetrics: HostMetrics
    @Published private(set) var processes: [ProcessMetrics] = []
    @Published private(set) var topProcesses: [ProcessMetrics] = []
    @Published private(set) var ports: [ListeningPort] = []
    @Published private(set) var activeAlerts: [ActiveAlert] = []
    @Published private(set) var hasActiveAlert: Bool = false
    @Published private(set) var menuBarStatus: FishStatus = .calm
    @Published var settings: AlertSettings
    @Published var pendingConfirmation: TerminationConfirmation?
    @Published var lastError: String?
    @Published private(set) var notificationDenied: Bool = false
    @Published private(set) var isPopoverOpen: Bool = false
    @Published private(set) var appIcons: [ProcessKey: NSImage] = [:]
    @Published private(set) var displayNames: [ProcessKey: String] = [:]

    let notificationService: NotificationService

    private let settingsStore: SettingsStore
    private let processController: ProcessController
    private var alertEngine = AlertEngine()

    private let samplerQueue = DispatchQueue(label: "local.vitals.sampler", qos: .utility)
    private let worker = SamplingWorker()
    private var isSampling = false

    private nonisolated(unsafe) var timer: Timer?
    private var isDisplayAsleep = false
    private var isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    private var acceleratedTicksRemaining = 0

    private static let logger = Logger(subsystem: "local.vitals.app", category: "monitor")
    private var bundleIDCache: [ProcessKey: String?] = [:]
    private var missingIconKeys: Set<ProcessKey> = []

    // Non-@Published backing state updated on every tick so closed popovers incur zero SwiftUI churn.
    private var latestHostMetrics: HostMetrics
    private var latestProcesses: [ProcessMetrics] = []
    private var latestDisplayNames: [ProcessKey: String] = [:]
    private var latestActiveAlerts: [ActiveAlert] = []
    private var cancellables: Set<AnyCancellable> = []
    private nonisolated(unsafe) var workspaceObservers: [NSObjectProtocol] = []
    private nonisolated(unsafe) var powerObserver: NSObjectProtocol?

    init(
        settingsStore: SettingsStore = SettingsStore(),
        notificationService: NotificationService? = nil
    ) {
        self.settingsStore = settingsStore
        let loadedSettings = settingsStore.load()
        self.settings = loadedSettings
        let initialHost = HostMetrics(
            cpuPercent: 0,
            memoryUsedBytes: 0,
            memoryTotalBytes: ProcessInfo.processInfo.physicalMemory
        )
        self.hostMetrics = initialHost
        self.latestHostMetrics = initialHost
        let resolvedNotifications = notificationService ?? NotificationService()
        self.notificationService = resolvedNotifications
        self.processController = ProcessController(
            appTerminator: { pid in
                NSRunningApplication(processIdentifier: pid)?.terminate() ?? false
            }
        )

        self.notificationDenied = resolvedNotifications.authorizationStatus == .denied

        resolvedNotifications.$authorizationStatus
            .receive(on: RunLoop.main)
            .sink { [weak self] status in
                self?.notificationDenied = (status == .denied)
            }
            .store(in: &cancellables)

        resolvedNotifications.onQuit = { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self,
                      let target = self.latestProcesses.first(where: { $0.snapshot.key == event.processKey })
                else {
                    return
                }
                self.requestTermination(
                    pid: target.snapshot.key.pid,
                    uid: target.snapshot.uid,
                    name: self.latestDisplayNames[target.snapshot.key] ?? target.snapshot.name,
                    action: .gracefulQuit,
                    expectedStartTimeNs: target.snapshot.key.startTimeNs
                )
            }
        }

        resolvedNotifications.onIgnore = { [weak self] event in
            Task { @MainActor [weak self] in
                self?.ignoreAlert(event)
            }
        }

        registerSystemObservers()
        scheduleTimer()
        refreshNow(scanPorts: false)
    }

    deinit {
        timer?.invalidate()
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            workspaceCenter.removeObserver(observer)
        }
        if let powerObserver {
            NotificationCenter.default.removeObserver(powerObserver)
        }
    }

    // MARK: - Lifecycle & Refresh Control

    func setPopoverOpen(_ open: Bool) {
        guard isPopoverOpen != open else { return }
        isPopoverOpen = open
        scheduleTimer()
        if open {
            flushLatestStateToUI()
            populateMissingAppIcons()
            notificationService.refreshAuthorizationStatus()
            refreshNow(scanPorts: true)
        }
    }

    private func flushLatestStateToUI() {
        hostMetrics = latestHostMetrics
        processes = latestProcesses
        displayNames = latestDisplayNames
        topProcesses = Self.selectTopProcesses(from: latestProcesses, limit: 3)
        activeAlerts = latestActiveAlerts
    }

    func refreshNow(scanPorts: Bool? = nil) {
        guard !isSampling else { return }
        isSampling = true
        let shouldScanPorts = scanPorts ?? isPopoverOpen
        let worker = self.worker

        samplerQueue.async { [weak self] in
            let batch = worker.collect(scanPorts: shouldScanPorts, now: Date())
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSampling = false
                self.applyBatch(batch)
            }
        }
    }

    // MARK: - Termination

    func requestTermination(
        pid: pid_t,
        uid: uid_t,
        name: String,
        action: TerminationAction,
        expectedStartTimeNs: UInt64? = nil
    ) {
        lastError = nil
        let policy = processController.policy(pid: pid, uid: uid, name: name, action: action)
        switch policy {
        case .blocked(let reason):
            lastError = reason
        case .requiresConfirmation(let reason):
            pendingConfirmation = TerminationConfirmation(
                pid: pid,
                uid: uid,
                name: name,
                action: action,
                reason: reason,
                expectedStartTimeNs: expectedStartTimeNs
            )
        case .allowed:
            executeTermination(
                pid: pid,
                uid: uid,
                name: name,
                action: action,
                expectedStartTimeNs: expectedStartTimeNs
            )
        }
    }

    func confirmPendingTermination() {
        guard let pending = pendingConfirmation else { return }
        pendingConfirmation = nil
        executeTermination(
            pid: pending.pid,
            uid: pending.uid,
            name: pending.name,
            action: pending.action,
            expectedStartTimeNs: pending.expectedStartTimeNs
        )
    }

    func cancelPendingTermination() {
        pendingConfirmation = nil
    }

    private func executeTermination(
        pid: pid_t,
        uid: uid_t,
        name: String,
        action: TerminationAction,
        expectedStartTimeNs: UInt64?
    ) {
        let result = processController.terminate(
            pid: pid,
            uid: uid,
            name: name,
            action: action,
            expectedStartTimeNs: expectedStartTimeNs
        )
        switch result {
        case .succeeded:
            Self.logger.info("Sent \(String(describing: action), privacy: .public) to \(name, privacy: .public) (pid \(pid, privacy: .public))")
            lastError = nil
            acceleratedTicksRemaining = 6
            scheduleTimer()
            refreshNow(scanPorts: isPopoverOpen)
        case .blocked(let reason):
            Self.logger.warning("Blocked termination of \(name, privacy: .public) (pid \(pid, privacy: .public)): \(reason, privacy: .public)")
            lastError = reason
        case .failed(let code, let message):
            Self.logger.error("Failed terminating \(name, privacy: .public) (pid \(pid, privacy: .public), errno \(code, privacy: .public)): \(message, privacy: .public)")
            lastError = message
        }
    }

    // MARK: - Alerts, Snooze & Ignore Rules

    func ignoreProcess(key: ProcessKey) {
        guard let metrics = latestProcesses.first(where: { $0.snapshot.key == key }) else { return }
        let name = latestDisplayNames[key] ?? metrics.snapshot.name
        let rule = settingsStore.makeIgnoreRule(for: metrics, displayName: name)
        addIgnoreRule(rule)
        alertEngine.dismiss(processKey: key)
        var nextAlerts = latestActiveAlerts
        nextAlerts.removeAll { $0.processKey == key }
        setActiveAlerts(nextAlerts)
        updateMenuBarStatus(now: Date())
    }

    func ignoreAlert(_ event: AlertEvent) {
        let snapshot = ProcessSnapshot(
            key: event.processKey,
            uid: getuid(),
            ppid: 0,
            name: event.processName,
            executablePath: event.executablePath,
            arguments: event.arguments,
            bundleIdentifier: event.bundleIdentifier,
            userTimeNs: 0,
            systemTimeNs: 0,
            physicalFootprintBytes: event.memoryBytes,
            idleWakeups: 0,
            diskReadBytes: 0,
            diskWriteBytes: 0,
            sampledAt: event.firedAt
        )
        let metrics = ProcessMetrics(
            snapshot: snapshot,
            cpuPercent: event.cpuPercent,
            memoryBytes: event.memoryBytes,
            estimatedEnergy: event.estimatedEnergy,
            isBaseline: false
        )
        let name = latestDisplayNames[event.processKey] ?? event.processName
        let rule = settingsStore.makeIgnoreRule(for: metrics, displayName: name)
        addIgnoreRule(rule)
        alertEngine.dismiss(processKey: event.processKey)
        var nextAlerts = latestActiveAlerts
        nextAlerts.removeAll { $0.processKey == event.processKey }
        setActiveAlerts(nextAlerts)
        updateMenuBarStatus(now: Date())
    }

    func dismissAlert(processKey: ProcessKey) {
        alertEngine.dismiss(processKey: processKey)
        var nextAlerts = latestActiveAlerts
        nextAlerts.removeAll { $0.processKey == processKey }
        setActiveAlerts(nextAlerts)
        updateMenuBarStatus(now: Date())
    }

    func setSnooze(_ until: Date?) {
        var updated = settings
        updated.snoozedUntil = until
        settings = updated
        settingsStore.save(updated)
        reEvaluateAlerts(now: Date(), sendNotifications: false)
    }

    func updateThresholdsInMemory(_ thresholds: AlertThresholds) {
        settings.thresholds = thresholds
    }

    func commitSettings() {
        settingsStore.save(settings)
        reEvaluateAlerts(now: Date(), sendNotifications: false)
    }

    func updateThresholds(_ thresholds: AlertThresholds) {
        var updated = settings
        updated.thresholds = thresholds
        settings = updated
        settingsStore.save(updated)
        reEvaluateAlerts(now: Date(), sendNotifications: false)
    }

    func addIgnoreRule(_ rule: IgnoreRule) {
        var updated = settings
        updated.ignoreRules.append(rule)
        settings = updated
        settingsStore.save(updated)
        reEvaluateAlerts(now: Date(), sendNotifications: false)
    }

    func updateIgnoreRule(_ rule: IgnoreRule) {
        guard let index = settings.ignoreRules.firstIndex(where: { $0.id == rule.id }) else { return }
        var updated = settings
        updated.ignoreRules[index] = rule
        settings = updated
        settingsStore.save(updated)
        reEvaluateAlerts(now: Date(), sendNotifications: false)
    }

    func removeIgnoreRule(id: UUID) {
        var updated = settings
        updated.ignoreRules.removeAll { $0.id == id }
        settings = updated
        settingsStore.save(updated)
        reEvaluateAlerts(now: Date(), sendNotifications: false)
    }

    // MARK: - Notifications & App Controls

    func requestNotificationPermission() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.notificationService.requestAuthorization()
            self.notificationDenied = (self.notificationService.authorizationStatus == .denied)
        }
    }

    func openNotificationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func quitVitals() {
        NSApplication.shared.terminate(nil)
    }

    // MARK: - Internal Snapshot Application & Enrichment

    private func applyBatch(_ batch: SampleBatch) {
        latestHostMetrics = batch.hostMetrics

        var liveKeys = Set<ProcessKey>()
        liveKeys.reserveCapacity(batch.processes.count)

        var enrichedProcesses: [ProcessMetrics] = []
        enrichedProcesses.reserveCapacity(batch.processes.count)

        for item in batch.processes {
            let key = item.snapshot.key
            liveKeys.insert(key)

            let bundleID: String?
            if let cachedBundle = bundleIDCache[key] {
                bundleID = cachedBundle
                if isPopoverOpen && appIcons[key] == nil && !missingIconKeys.contains(key) {
                    if let icon = NSRunningApplication(processIdentifier: key.pid)?.icon {
                        appIcons[key] = icon
                    } else {
                        missingIconKeys.insert(key)
                    }
                }
            } else {
                let app = NSRunningApplication(processIdentifier: key.pid)
                let resolvedBundleID = app?.bundleIdentifier ?? item.snapshot.bundleIdentifier
                bundleIDCache[key] = resolvedBundleID

                if let localized = app?.localizedName, !localized.isEmpty {
                    latestDisplayNames[key] = localized
                } else {
                    latestDisplayNames[key] = item.snapshot.name
                }

                if isPopoverOpen {
                    if let icon = app?.icon {
                        appIcons[key] = icon
                    } else {
                        missingIconKeys.insert(key)
                    }
                }
                bundleID = resolvedBundleID
            }

            let enrichedSnapshot = ProcessSnapshot(
                key: item.snapshot.key,
                uid: item.snapshot.uid,
                ppid: item.snapshot.ppid,
                name: item.snapshot.name,
                executablePath: item.snapshot.executablePath,
                arguments: item.snapshot.arguments,
                bundleIdentifier: bundleID,
                userTimeNs: item.snapshot.userTimeNs,
                systemTimeNs: item.snapshot.systemTimeNs,
                physicalFootprintBytes: item.snapshot.physicalFootprintBytes,
                idleWakeups: item.snapshot.idleWakeups,
                diskReadBytes: item.snapshot.diskReadBytes,
                diskWriteBytes: item.snapshot.diskWriteBytes,
                sampledAt: item.snapshot.sampledAt
            )
            enrichedProcesses.append(
                ProcessMetrics(
                    snapshot: enrichedSnapshot,
                    cpuPercent: item.cpuPercent,
                    memoryBytes: item.memoryBytes,
                    estimatedEnergy: item.estimatedEnergy,
                    isBaseline: item.isBaseline
                )
            )
        }

        // Prune caches for exited processes only when stale keys exist
        pruneDictionaryInPlace(&bundleIDCache, keeping: liveKeys)
        pruneDictionaryInPlace(&appIcons, keeping: liveKeys)
        pruneDictionaryInPlace(&latestDisplayNames, keeping: liveKeys)
        if !missingIconKeys.isEmpty {
            missingIconKeys.formIntersection(liveKeys)
        }

        latestProcesses = enrichedProcesses

        if isPopoverOpen {
            hostMetrics = latestHostMetrics
            processes = latestProcesses
            displayNames = latestDisplayNames
            topProcesses = Self.selectTopProcesses(from: latestProcesses, limit: 3)
            if let scannedPorts = batch.ports {
                ports = scannedPorts
            }
        }

        reEvaluateAlerts(now: batch.timestamp, sendNotifications: true)
    }

    private func populateMissingAppIcons() {
        for process in processes {
            let key = process.snapshot.key
            guard appIcons[key] == nil, !missingIconKeys.contains(key) else { continue }
            if let icon = NSRunningApplication(processIdentifier: key.pid)?.icon {
                appIcons[key] = icon
            } else {
                missingIconKeys.insert(key)
            }
        }
    }

    private func pruneDictionaryInPlace<Value>(_ dictionary: inout [ProcessKey: Value], keeping liveKeys: Set<ProcessKey>) {
        if dictionary.isEmpty { return }
        if liveKeys.isEmpty {
            dictionary.removeAll(keepingCapacity: true)
            return
        }
        let staleKeys = dictionary.keys.filter { !liveKeys.contains($0) }
        guard !staleKeys.isEmpty else { return }
        for key in staleKeys {
            dictionary.removeValue(forKey: key)
        }
    }

    private static func selectTopProcesses(from processes: [ProcessMetrics], limit: Int) -> [ProcessMetrics] {
        guard limit > 0 else { return [] }
        var top: [ProcessMetrics] = []
        top.reserveCapacity(min(limit, processes.count))

        for candidate in processes {
            var insertIndex = top.count
            for i in 0..<top.count {
                let current = top[i]
                let isBetter = candidate.cpuPercent > current.cpuPercent
                    || (candidate.cpuPercent == current.cpuPercent && candidate.memoryBytes > current.memoryBytes)
                if isBetter {
                    insertIndex = i
                    break
                }
            }
            if insertIndex < limit {
                top.insert(candidate, at: insertIndex)
                if top.count > limit {
                    top.removeLast()
                }
            }
        }

        return top
    }

    private func setActiveAlerts(_ next: [ActiveAlert]) {
        latestActiveAlerts = next
        if isPopoverOpen || activeAlerts.isEmpty != next.isEmpty {
            activeAlerts = next
        }
        let nextHasAlert = !next.isEmpty
        if hasActiveAlert != nextHasAlert {
            hasActiveAlert = nextHasAlert
        }
    }

    private func updateMenuBarStatus(now: Date) {
        let next: FishStatus
        if let snoozedUntil = settings.snoozedUntil, snoozedUntil > now {
            next = .snoozed
        } else if !latestActiveAlerts.isEmpty {
            next = .alert
        } else if isSystemElevated() {
            next = .elevated
        } else {
            next = .calm
        }

        if menuBarStatus != next {
            menuBarStatus = next
        }
    }

    private func isSystemElevated() -> Bool {
        if latestHostMetrics.cpuPercent >= 50.0 {
            return true
        }
        if latestHostMetrics.memoryTotalBytes > 0 {
            let memRatio = Double(latestHostMetrics.memoryUsedBytes) / Double(latestHostMetrics.memoryTotalBytes)
            if memRatio >= 0.80 {
                return true
            }
        }
        let cpuElevatedFloor = settings.thresholds.cpuPercent * 0.70
        for item in latestProcesses where !item.isBaseline {
            if item.cpuPercent >= cpuElevatedFloor {
                return true
            }
        }
        return false
    }

    private func reEvaluateAlerts(now: Date, sendNotifications: Bool) {
        let evaluation = alertEngine.evaluate(
            metrics: latestProcesses,
            now: now,
            settings: settings
        )
        setActiveAlerts(evaluation.activeAlerts)
        updateMenuBarStatus(now: now)

        if sendNotifications {
            for event in evaluation.firedEvents {
                let name = latestDisplayNames[event.processKey] ?? event.processName
                notificationService.sendAlert(event, displayName: name)
            }
        }
    }

    // MARK: - Timers & System Observers

    private func registerSystemObservers() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let sleepObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isDisplayAsleep = true
                self?.scheduleTimer()
            }
        }
        let wakeObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isDisplayAsleep = false
                self?.scheduleTimer()
                self?.refreshNow(scanPorts: self?.isPopoverOpen)
            }
        }
        workspaceObservers = [sleepObserver, wakeObserver]

        powerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
                self?.scheduleTimer()
            }
        }
    }

    private func currentSamplingInterval() -> TimeInterval? {
        if isDisplayAsleep {
            return nil
        }
        if acceleratedTicksRemaining > 0 {
            return 0.5
        }
        if isPopoverOpen {
            return 2.0
        }
        return isLowPowerMode ? 30.0 : 10.0
    }

    private func scheduleTimer() {
        timer?.invalidate()
        timer = nil

        guard let interval = currentSamplingInterval() else { return }

        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.acceleratedTicksRemaining > 0 {
                    self.acceleratedTicksRemaining -= 1
                    if self.acceleratedTicksRemaining == 0 {
                        self.scheduleTimer()
                    }
                }
                self.refreshNow(scanPorts: self.isPopoverOpen)
            }
        }
        timer?.tolerance = isPopoverOpen ? interval * 0.1 : interval * 0.35
    }
}
