import Foundation

public struct AlertEvent: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public let processKey: ProcessKey
    public let processName: String
    public let bundleIdentifier: String?
    public let executablePath: String
    public let arguments: [String]
    public let reasons: [AlertMetricKind]
    public let cpuPercent: Double
    public let memoryBytes: UInt64
    public let estimatedEnergy: Double
    public let breachedDuration: TimeInterval
    public let firedAt: Date

    public init(
        id: UUID = UUID(),
        processKey: ProcessKey,
        processName: String,
        bundleIdentifier: String?,
        executablePath: String,
        arguments: [String],
        reasons: [AlertMetricKind],
        cpuPercent: Double,
        memoryBytes: UInt64,
        estimatedEnergy: Double,
        breachedDuration: TimeInterval,
        firedAt: Date
    ) {
        self.id = id
        self.processKey = processKey
        self.processName = processName
        self.bundleIdentifier = bundleIdentifier
        self.executablePath = executablePath
        self.arguments = arguments
        self.reasons = reasons
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.estimatedEnergy = estimatedEnergy
        self.breachedDuration = breachedDuration
        self.firedAt = firedAt
    }
}

public struct ActiveAlert: Identifiable, Hashable, Codable, Sendable {
    public var id: ProcessKey { processKey }
    public let processKey: ProcessKey
    public let processName: String
    public let reasons: [AlertMetricKind]
    public let cpuPercent: Double
    public let memoryBytes: UInt64
    public let estimatedEnergy: Double
    public let breachedSince: Date
    public let breachedDuration: TimeInterval

    public init(
        processKey: ProcessKey,
        processName: String,
        reasons: [AlertMetricKind],
        cpuPercent: Double,
        memoryBytes: UInt64,
        estimatedEnergy: Double,
        breachedSince: Date,
        breachedDuration: TimeInterval
    ) {
        self.processKey = processKey
        self.processName = processName
        self.reasons = reasons
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.estimatedEnergy = estimatedEnergy
        self.breachedSince = breachedSince
        self.breachedDuration = breachedDuration
    }
}

public struct AlertEvaluation: Hashable, Codable, Sendable {
    public let firedEvents: [AlertEvent]
    public let activeAlerts: [ActiveAlert]

    public init(firedEvents: [AlertEvent], activeAlerts: [ActiveAlert]) {
        self.firedEvents = firedEvents
        self.activeAlerts = activeAlerts
    }
}

public struct AlertEngine: Sendable {
    private static let bytesPerGiB: Double = 1_073_741_824.0

    private struct BreachTracker: Hashable, Sendable {
        var firstBreachedAt: Date
        var sampleCount: Int
    }

    private var breachTrackers: [ProcessKey: [AlertMetricKind: BreachTracker]] = [:]
    private var lastFiredAt: [ProcessKey: Date] = [:]
    private var dismissedKeys: Set<ProcessKey> = []

    public init() {}

    public mutating func evaluate(
        metrics: [ProcessMetrics],
        now: Date,
        settings: AlertSettings
    ) -> AlertEvaluation {
        let isSnoozed = settings.snoozedUntil.map { now < $0 } ?? false
        var liveKeys = Set<ProcessKey>()
        liveKeys.reserveCapacity(metrics.count)

        var firedEvents: [AlertEvent] = []
        var activeAlerts: [ActiveAlert] = []

        for metric in metrics {
            let key = metric.snapshot.key
            liveKeys.insert(key)

            var trackers = breachTrackers[key] ?? [:]

            for kind in AlertMetricKind.allCases {
                if metric.isBaseline && (kind == .cpu || kind == .energy) {
                    continue
                }

                if isBreaching(kind, metric: metric, thresholds: settings.thresholds) {
                    if var existing = trackers[kind] {
                        existing.sampleCount += 1
                        trackers[kind] = existing
                    } else {
                        trackers[kind] = BreachTracker(firstBreachedAt: now, sampleCount: 1)
                    }
                } else {
                    trackers.removeValue(forKey: kind)
                }
            }

            if trackers.isEmpty {
                breachTrackers.removeValue(forKey: key)
                dismissedKeys.remove(key)
                continue
            }

            breachTrackers[key] = trackers

            let qualifyingKinds = AlertMetricKind.allCases.filter { kind in
                guard let tracker = trackers[kind] else { return false }
                return tracker.sampleCount >= 2
                    && now.timeIntervalSince(tracker.firstBreachedAt) >= settings.thresholds.sustainedDurationSeconds
            }

            guard !qualifyingKinds.isEmpty else {
                continue
            }

            if isIgnored(snapshot: metric.snapshot, rules: settings.ignoreRules) {
                continue
            }

            guard let breachedSince = qualifyingKinds.compactMap({ trackers[$0]?.firstBreachedAt }).min() else {
                continue
            }
            let breachedDuration = now.timeIntervalSince(breachedSince)

            let inCooldown: Bool
            if let previousFire = lastFiredAt[key] {
                inCooldown = now.timeIntervalSince(previousFire) < settings.thresholds.cooldownSeconds
            } else {
                inCooldown = false
            }

            if !inCooldown && !isSnoozed {
                dismissedKeys.remove(key)
            }

            if !dismissedKeys.contains(key) {
                activeAlerts.append(
                    ActiveAlert(
                        processKey: key,
                        processName: metric.snapshot.name,
                        reasons: qualifyingKinds,
                        cpuPercent: metric.cpuPercent,
                        memoryBytes: metric.memoryBytes,
                        estimatedEnergy: metric.estimatedEnergy,
                        breachedSince: breachedSince,
                        breachedDuration: breachedDuration
                    )
                )
            }

            if !isSnoozed && !inCooldown {
                lastFiredAt[key] = now
                firedEvents.append(
                    AlertEvent(
                        processKey: key,
                        processName: metric.snapshot.name,
                        bundleIdentifier: metric.snapshot.bundleIdentifier,
                        executablePath: metric.snapshot.executablePath,
                        arguments: metric.snapshot.arguments,
                        reasons: qualifyingKinds,
                        cpuPercent: metric.cpuPercent,
                        memoryBytes: metric.memoryBytes,
                        estimatedEnergy: metric.estimatedEnergy,
                        breachedDuration: breachedDuration,
                        firedAt: now
                    )
                )
            }
        }

        // Prune exited processes
        breachTrackers = breachTrackers.filter { liveKeys.contains($0.key) }
        lastFiredAt = lastFiredAt.filter { liveKeys.contains($0.key) }
        dismissedKeys = dismissedKeys.intersection(liveKeys)

        return AlertEvaluation(firedEvents: firedEvents, activeAlerts: activeAlerts)
    }

    public mutating func dismiss(processKey: ProcessKey) {
        dismissedKeys.insert(processKey)
    }

    public mutating func reset() {
        breachTrackers.removeAll()
        lastFiredAt.removeAll()
        dismissedKeys.removeAll()
    }

    private func isBreaching(
        _ kind: AlertMetricKind,
        metric: ProcessMetrics,
        thresholds: AlertThresholds
    ) -> Bool {
        switch kind {
        case .cpu:
            return metric.cpuPercent >= thresholds.cpuPercent
        case .memory:
            return Double(metric.memoryBytes) >= thresholds.memoryGB * Self.bytesPerGiB
        case .energy:
            return metric.estimatedEnergy >= thresholds.energyScore
        }
    }

    private func isIgnored(snapshot: ProcessSnapshot, rules: [IgnoreRule]) -> Bool {
        rules.contains { matches(rule: $0, snapshot: snapshot) }
    }

    private func matches(rule: IgnoreRule, snapshot: ProcessSnapshot) -> Bool {
        let bundleId = nonEmpty(rule.bundleIdentifier)
        let execName = nonEmpty(rule.executableName)
        let execPath = nonEmpty(rule.executablePath)
        let argNeedle = nonEmpty(rule.argContains)

        // An empty rule (all optional fields nil/empty) must never match everything.
        guard bundleId != nil || execName != nil || execPath != nil || argNeedle != nil else {
            return false
        }

        if let bundleId {
            guard snapshot.bundleIdentifier == bundleId else {
                return false
            }
        } else {
            if let execName {
                let pathBase = (snapshot.executablePath as NSString).lastPathComponent
                let matchesPathBase = pathBase.caseInsensitiveCompare(execName) == .orderedSame
                let matchesName = snapshot.name.caseInsensitiveCompare(execName) == .orderedSame
                guard matchesPathBase || matchesName else {
                    return false
                }
            }
            if let execPath {
                guard snapshot.executablePath == execPath else {
                    return false
                }
            }
        }

        if let argNeedle {
            let argMatched = snapshot.arguments.contains { arg in
                if arg.localizedCaseInsensitiveContains(argNeedle) {
                    return true
                }
                let lastComponent = (arg as NSString).lastPathComponent
                return lastComponent.localizedCaseInsensitiveContains(argNeedle)
            }
            guard argMatched else {
                return false
            }
        }

        return true
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else {
            return nil
        }
        return value
    }
}
