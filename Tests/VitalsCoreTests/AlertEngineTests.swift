import Foundation
import Testing
@testable import VitalsCore

@Suite("AlertEngine")
struct AlertEngineTests {
    private static let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeMetrics(
        pid: pid_t = 1001,
        startTimeNs: UInt64 = 100,
        name: String = "Worker",
        executablePath: String = "/usr/bin/worker",
        arguments: [String] = ["/usr/bin/worker"],
        bundleIdentifier: String? = nil,
        cpuPercent: Double = 10.0,
        memoryBytes: UInt64 = 512 * 1_048_576,
        estimatedEnergy: Double = 10.0,
        isBaseline: Bool = false,
        at offset: TimeInterval
    ) -> ProcessMetrics {
        let timestamp = Self.baseDate.addingTimeInterval(offset)
        let snapshot = ProcessSnapshot(
            key: ProcessKey(pid: pid, startTimeNs: startTimeNs),
            uid: 501,
            ppid: 1,
            name: name,
            executablePath: executablePath,
            arguments: arguments,
            bundleIdentifier: bundleIdentifier,
            userTimeNs: 0,
            systemTimeNs: 0,
            physicalFootprintBytes: memoryBytes,
            idleWakeups: 0,
            diskReadBytes: 0,
            diskWriteBytes: 0,
            sampledAt: timestamp
        )
        return ProcessMetrics(
            snapshot: snapshot,
            cpuPercent: cpuPercent,
            memoryBytes: memoryBytes,
            estimatedEnergy: estimatedEnergy,
            isBaseline: isBaseline
        )
    }

    @Test("Elapsed duration hysteresis at 2s cadence fires once at t=30")
    func elapsedDurationHysteresisAt2sCadence() {
        var engine = AlertEngine()
        let settings = AlertSettings()

        for second in stride(from: 0, through: 28, by: 2) {
            let t = TimeInterval(second)
            let evaluation = engine.evaluate(
                metrics: [makeMetrics(cpuPercent: 95.0, at: t)],
                now: Self.baseDate.addingTimeInterval(t),
                settings: settings
            )
            #expect(evaluation.firedEvents.isEmpty)
            #expect(evaluation.activeAlerts.isEmpty)
        }

        let eval30 = engine.evaluate(
            metrics: [makeMetrics(cpuPercent: 95.0, at: 30)],
            now: Self.baseDate.addingTimeInterval(30),
            settings: settings
        )
        #expect(eval30.firedEvents.count == 1)
        #expect(eval30.firedEvents[0].reasons == [.cpu])
        #expect(eval30.firedEvents[0].breachedDuration == 30)
        #expect(eval30.activeAlerts.count == 1)
        #expect(eval30.activeAlerts[0].reasons == [.cpu])
    }

    @Test("Requires at least two samples even when sustainedDurationSeconds is 0")
    func requiresAtLeastTwoSamples() {
        var engine = AlertEngine()
        let settings = AlertSettings(
            thresholds: AlertThresholds(sustainedDurationSeconds: 0.0)
        )

        let first = engine.evaluate(
            metrics: [makeMetrics(cpuPercent: 95.0, at: 0)],
            now: Self.baseDate,
            settings: settings
        )
        #expect(first.firedEvents.isEmpty)
        #expect(first.activeAlerts.isEmpty)

        let second = engine.evaluate(
            metrics: [makeMetrics(cpuPercent: 95.0, at: 2)],
            now: Self.baseDate.addingTimeInterval(2),
            settings: settings
        )
        #expect(second.firedEvents.count == 1)
        #expect(second.activeAlerts.count == 1)
    }

    @Test("Recovery resets breach timer")
    func recoveryResetsTimer() {
        var engine = AlertEngine()
        let settings = AlertSettings()

        #expect(engine.evaluate(metrics: [makeMetrics(cpuPercent: 95.0, at: 0)], now: Self.baseDate.addingTimeInterval(0), settings: settings).firedEvents.isEmpty)
        #expect(engine.evaluate(metrics: [makeMetrics(cpuPercent: 95.0, at: 10)], now: Self.baseDate.addingTimeInterval(10), settings: settings).firedEvents.isEmpty)
        // Drop below threshold at t=20
        #expect(engine.evaluate(metrics: [makeMetrics(cpuPercent: 20.0, at: 20)], now: Self.baseDate.addingTimeInterval(20), settings: settings).firedEvents.isEmpty)
        // Re-breach starts fresh at t=30
        #expect(engine.evaluate(metrics: [makeMetrics(cpuPercent: 95.0, at: 30)], now: Self.baseDate.addingTimeInterval(30), settings: settings).firedEvents.isEmpty)
        #expect(engine.evaluate(metrics: [makeMetrics(cpuPercent: 95.0, at: 40)], now: Self.baseDate.addingTimeInterval(40), settings: settings).firedEvents.isEmpty)
        #expect(engine.evaluate(metrics: [makeMetrics(cpuPercent: 95.0, at: 50)], now: Self.baseDate.addingTimeInterval(50), settings: settings).firedEvents.isEmpty)

        let eval60 = engine.evaluate(
            metrics: [makeMetrics(cpuPercent: 95.0, at: 60)],
            now: Self.baseDate.addingTimeInterval(60),
            settings: settings
        )
        #expect(eval60.firedEvents.count == 1)
        #expect(eval60.firedEvents[0].breachedDuration == 30)
    }

    @Test("Combined CPU and energy emits a single alert containing both reasons")
    func combinedCPUAndEnergyEmitsSingleAlert() {
        var engine = AlertEngine()
        let settings = AlertSettings()

        let _ = engine.evaluate(
            metrics: [makeMetrics(cpuPercent: 112.0, estimatedEnergy: 118.0, at: 0)],
            now: Self.baseDate,
            settings: settings
        )
        let eval30 = engine.evaluate(
            metrics: [makeMetrics(cpuPercent: 112.0, estimatedEnergy: 118.0, at: 30)],
            now: Self.baseDate.addingTimeInterval(30),
            settings: settings
        )
        #expect(eval30.firedEvents.count == 1)
        #expect(eval30.firedEvents[0].reasons.contains(.cpu))
        #expect(eval30.firedEvents[0].reasons.contains(.energy))
        #expect(eval30.firedEvents[0].reasons.count == 2)
    }

    @Test("Shared cooldown prevents repeat alert until 600s elapse")
    func sharedCooldownPreventsRepeatAlert() {
        var engine = AlertEngine()
        let settings = AlertSettings(
            thresholds: AlertThresholds(sustainedDurationSeconds: 30.0, cooldownSeconds: 600.0)
        )

        let _ = engine.evaluate(metrics: [makeMetrics(cpuPercent: 95.0, at: 0)], now: Self.baseDate, settings: settings)
        let eval30 = engine.evaluate(metrics: [makeMetrics(cpuPercent: 95.0, at: 30)], now: Self.baseDate.addingTimeInterval(30), settings: settings)
        #expect(eval30.firedEvents.count == 1)

        #expect(engine.evaluate(metrics: [makeMetrics(cpuPercent: 95.0, at: 60)], now: Self.baseDate.addingTimeInterval(60), settings: settings).firedEvents.isEmpty)
        #expect(engine.evaluate(metrics: [makeMetrics(cpuPercent: 95.0, at: 500)], now: Self.baseDate.addingTimeInterval(500), settings: settings).firedEvents.isEmpty)

        let eval631 = engine.evaluate(
            metrics: [makeMetrics(cpuPercent: 95.0, at: 631)],
            now: Self.baseDate.addingTimeInterval(631),
            settings: settings
        )
        #expect(eval631.firedEvents.count == 1)
    }

    @Test("Global snooze suppresses firedEvents while preserving breach tracking")
    func globalSnoozeSuppressesAlerts() {
        var engine = AlertEngine()
        let snoozedSettings = AlertSettings(snoozedUntil: Self.baseDate.addingTimeInterval(3600))

        #expect(engine.evaluate(metrics: [makeMetrics(cpuPercent: 95.0, at: 0)], now: Self.baseDate, settings: snoozedSettings).firedEvents.isEmpty)
        let eval30 = engine.evaluate(
            metrics: [makeMetrics(cpuPercent: 95.0, at: 30)],
            now: Self.baseDate.addingTimeInterval(30),
            settings: snoozedSettings
        )
        #expect(eval30.firedEvents.isEmpty)

        let unsnoozedSettings = AlertSettings(snoozedUntil: nil)
        let eval32 = engine.evaluate(
            metrics: [makeMetrics(cpuPercent: 95.0, at: 32)],
            now: Self.baseDate.addingTimeInterval(32),
            settings: unsnoozedSettings
        )
        #expect(eval32.firedEvents.count == 1)
    }

    @Test("Ignore rules scope shared runtimes and bundle identifiers")
    func ignoreRuleScopesSharedRuntime() {
        var engine = AlertEngine()
        let settings = AlertSettings(
            ignoreRules: [
                IgnoreRule(displayName: "node (vite)", executableName: "node", argContains: "vite"),
                IgnoreRule(displayName: "Spotify", bundleIdentifier: "com.spotify.client")
            ]
        )

        let vite = makeMetrics(
            pid: 2001,
            name: "node",
            executablePath: "/opt/homebrew/bin/node",
            arguments: ["/opt/homebrew/bin/node", "/app/node_modules/.bin/vite"],
            cpuPercent: 95.0,
            at: 0
        )
        let server = makeMetrics(
            pid: 2002,
            name: "node",
            executablePath: "/opt/homebrew/bin/node",
            arguments: ["/opt/homebrew/bin/node", "server.js"],
            cpuPercent: 95.0,
            at: 0
        )
        let spotify = makeMetrics(
            pid: 2003,
            name: "Spotify",
            executablePath: "/Applications/Spotify.app/Contents/MacOS/Spotify",
            arguments: ["/Applications/Spotify.app/Contents/MacOS/Spotify"],
            bundleIdentifier: "com.spotify.client",
            cpuPercent: 95.0,
            at: 0
        )

        let _ = engine.evaluate(metrics: [vite, server, spotify], now: Self.baseDate, settings: settings)

        let vite30 = makeMetrics(
            pid: 2001,
            name: "node",
            executablePath: "/opt/homebrew/bin/node",
            arguments: ["/opt/homebrew/bin/node", "/app/node_modules/.bin/vite"],
            cpuPercent: 95.0,
            at: 30
        )
        let server30 = makeMetrics(
            pid: 2002,
            name: "node",
            executablePath: "/opt/homebrew/bin/node",
            arguments: ["/opt/homebrew/bin/node", "server.js"],
            cpuPercent: 95.0,
            at: 30
        )
        let spotify30 = makeMetrics(
            pid: 2003,
            name: "Spotify",
            executablePath: "/Applications/Spotify.app/Contents/MacOS/Spotify",
            arguments: ["/Applications/Spotify.app/Contents/MacOS/Spotify"],
            bundleIdentifier: "com.spotify.client",
            cpuPercent: 95.0,
            at: 30
        )

        let eval30 = engine.evaluate(
            metrics: [vite30, server30, spotify30],
            now: Self.baseDate.addingTimeInterval(30),
            settings: settings
        )
        #expect(eval30.firedEvents.count == 1)
        #expect(eval30.firedEvents[0].processKey.pid == 2002)
        #expect(eval30.activeAlerts.count == 1)
        #expect(eval30.activeAlerts[0].processKey.pid == 2002)
    }

    @Test("Empty ignore rule does not suppress alerts")
    func emptyIgnoreRuleDoesNotMatchAll() {
        var engine = AlertEngine()
        let settings = AlertSettings(
            ignoreRules: [IgnoreRule(displayName: "Empty")]
        )

        let _ = engine.evaluate(metrics: [makeMetrics(cpuPercent: 95.0, at: 0)], now: Self.baseDate, settings: settings)
        let eval30 = engine.evaluate(
            metrics: [makeMetrics(cpuPercent: 95.0, at: 30)],
            now: Self.baseDate.addingTimeInterval(30),
            settings: settings
        )
        #expect(eval30.firedEvents.count == 1)
    }

    @Test("Active alerts auto-clear on recovery and exit")
    func activeAlertsAutoClearOnRecoveryAndExit() {
        var engine = AlertEngine()
        let settings = AlertSettings()

        let procA0 = makeMetrics(pid: 3001, cpuPercent: 95.0, at: 0)
        let procB0 = makeMetrics(pid: 3002, cpuPercent: 95.0, at: 0)
        let _ = engine.evaluate(metrics: [procA0, procB0], now: Self.baseDate, settings: settings)

        let procA30 = makeMetrics(pid: 3001, cpuPercent: 95.0, at: 30)
        let procB30 = makeMetrics(pid: 3002, cpuPercent: 95.0, at: 30)
        let eval30 = engine.evaluate(metrics: [procA30, procB30], now: Self.baseDate.addingTimeInterval(30), settings: settings)
        #expect(eval30.activeAlerts.count == 2)

        // procA recovers; procB exits
        let procA32 = makeMetrics(pid: 3001, cpuPercent: 10.0, at: 32)
        let eval32 = engine.evaluate(metrics: [procA32], now: Self.baseDate.addingTimeInterval(32), settings: settings)
        #expect(eval32.activeAlerts.isEmpty)
    }

    @Test("Dismiss clears active alert without re-alerting immediately")
    func dismissClearsActiveAlertWithoutReAlertingImmediately() {
        var engine = AlertEngine()
        let settings = AlertSettings(
            thresholds: AlertThresholds(sustainedDurationSeconds: 30.0, cooldownSeconds: 600.0)
        )
        let key = ProcessKey(pid: 4001, startTimeNs: 100)

        let _ = engine.evaluate(metrics: [makeMetrics(pid: 4001, cpuPercent: 95.0, at: 0)], now: Self.baseDate, settings: settings)
        let eval30 = engine.evaluate(metrics: [makeMetrics(pid: 4001, cpuPercent: 95.0, at: 30)], now: Self.baseDate.addingTimeInterval(30), settings: settings)
        #expect(eval30.firedEvents.count == 1)
        #expect(eval30.activeAlerts.count == 1)

        engine.dismiss(processKey: key)

        let eval32 = engine.evaluate(metrics: [makeMetrics(pid: 4001, cpuPercent: 95.0, at: 32)], now: Self.baseDate.addingTimeInterval(32), settings: settings)
        #expect(eval32.firedEvents.isEmpty)
        #expect(eval32.activeAlerts.isEmpty)

        // Once cooldown expires, it can alert again
        let eval631 = engine.evaluate(metrics: [makeMetrics(pid: 4001, cpuPercent: 95.0, at: 631)], now: Self.baseDate.addingTimeInterval(631), settings: settings)
        #expect(eval631.firedEvents.count == 1)
        #expect(eval631.activeAlerts.count == 1)
    }

    @Test("Dismissed alert stays dismissed during global snooze and clears on recovery")
    func dismissStaysDismissedDuringGlobalSnoozeAndClearsOnRecovery() {
        var engine = AlertEngine()
        let snoozedSettings = AlertSettings(
            thresholds: AlertThresholds(sustainedDurationSeconds: 30.0, cooldownSeconds: 600.0),
            snoozedUntil: Self.baseDate.addingTimeInterval(3600)
        )
        let key = ProcessKey(pid: 4002, startTimeNs: 100)

        let _ = engine.evaluate(metrics: [makeMetrics(pid: 4002, cpuPercent: 95.0, at: 0)], now: Self.baseDate, settings: snoozedSettings)
        let eval30 = engine.evaluate(metrics: [makeMetrics(pid: 4002, cpuPercent: 95.0, at: 30)], now: Self.baseDate.addingTimeInterval(30), settings: snoozedSettings)
        #expect(eval30.firedEvents.isEmpty)
        #expect(eval30.activeAlerts.count == 1)

        engine.dismiss(processKey: key)

        // Subsequent ticks during snooze must keep it dismissed
        let eval40 = engine.evaluate(metrics: [makeMetrics(pid: 4002, cpuPercent: 95.0, at: 40)], now: Self.baseDate.addingTimeInterval(40), settings: snoozedSettings)
        #expect(eval40.firedEvents.isEmpty)
        #expect(eval40.activeAlerts.isEmpty)

        let eval50 = engine.evaluate(metrics: [makeMetrics(pid: 4002, cpuPercent: 95.0, at: 50)], now: Self.baseDate.addingTimeInterval(50), settings: snoozedSettings)
        #expect(eval50.firedEvents.isEmpty)
        #expect(eval50.activeAlerts.isEmpty)

        // Recovery clears dismissal so a fresh breach can show again
        let _ = engine.evaluate(metrics: [makeMetrics(pid: 4002, cpuPercent: 10.0, at: 60)], now: Self.baseDate.addingTimeInterval(60), settings: snoozedSettings)
        let _ = engine.evaluate(metrics: [makeMetrics(pid: 4002, cpuPercent: 95.0, at: 70)], now: Self.baseDate.addingTimeInterval(70), settings: snoozedSettings)
        let eval100 = engine.evaluate(metrics: [makeMetrics(pid: 4002, cpuPercent: 95.0, at: 100)], now: Self.baseDate.addingTimeInterval(100), settings: snoozedSettings)
        #expect(eval100.firedEvents.isEmpty)
        #expect(eval100.activeAlerts.count == 1)
    }

    @Test("Baseline samples skip CPU and energy but still evaluate memory")
    func baselineSkipsCPUAndEnergyButEvaluatesMemory() {
        var engine = AlertEngine()
        let settings = AlertSettings(
            thresholds: AlertThresholds(memoryGB: 4.0, sustainedDurationSeconds: 30.0)
        )
        let fiveGiB: UInt64 = 5 * 1_073_741_824

        let _ = engine.evaluate(
            metrics: [makeMetrics(cpuPercent: 99.0, memoryBytes: fiveGiB, estimatedEnergy: 99.0, isBaseline: true, at: 0)],
            now: Self.baseDate,
            settings: settings
        )
        let eval30 = engine.evaluate(
            metrics: [makeMetrics(cpuPercent: 99.0, memoryBytes: fiveGiB, estimatedEnergy: 99.0, isBaseline: true, at: 30)],
            now: Self.baseDate.addingTimeInterval(30),
            settings: settings
        )
        #expect(eval30.firedEvents.count == 1)
        #expect(eval30.firedEvents[0].reasons == [.memory])
    }
}
