import Foundation
import Testing
@testable import VitalsCore

@Suite("SettingsStore")
struct SettingsStoreTests {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "vitals.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, suiteName)
    }

    @Test("Ignore rule for GUI app uses bundle identifier and leaves argContains nil")
    func ignoreRuleForGUIAppUsesBundleID() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(defaults: defaults)
        let snapshot = ProcessSnapshot(
            key: ProcessKey(pid: 500, startTimeNs: 999),
            uid: 501,
            ppid: 1,
            name: "Spotify",
            executablePath: "/Applications/Spotify.app/Contents/MacOS/Spotify",
            arguments: ["/Applications/Spotify.app/Contents/MacOS/Spotify"],
            bundleIdentifier: "com.spotify.client",
            userTimeNs: 0,
            systemTimeNs: 0,
            physicalFootprintBytes: 512 * 1024 * 1024,
            idleWakeups: 0,
            diskReadBytes: 0,
            diskWriteBytes: 0,
            sampledAt: Date(timeIntervalSince1970: 1_000)
        )
        let metrics = ProcessMetrics(
            snapshot: snapshot,
            cpuPercent: 95.0,
            memoryBytes: snapshot.physicalFootprintBytes,
            estimatedEnergy: 95.0,
            isBaseline: false
        )

        let rule = store.makeIgnoreRule(for: metrics, displayName: "Spotify")

        #expect(rule.displayName == "Spotify")
        #expect(rule.bundleIdentifier == "com.spotify.client")
        #expect(rule.argContains == nil)
    }

    @Test("Ignore rule for shared runtime captures first non-flag script arg")
    func ignoreRuleForSharedRuntimeCapturesFirstScriptArg() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(defaults: defaults)
        let snapshot = ProcessSnapshot(
            key: ProcessKey(pid: 900, startTimeNs: 12345),
            uid: 501,
            ppid: 10,
            name: "node",
            executablePath: "/usr/local/bin/node",
            arguments: ["/usr/local/bin/node", "--max-old-space-size=4096", "vite", "--port", "3000"],
            bundleIdentifier: nil,
            userTimeNs: 0,
            systemTimeNs: 0,
            physicalFootprintBytes: 256 * 1024 * 1024,
            idleWakeups: 0,
            diskReadBytes: 0,
            diskWriteBytes: 0,
            sampledAt: Date(timeIntervalSince1970: 1_000)
        )
        let metrics = ProcessMetrics(
            snapshot: snapshot,
            cpuPercent: 110.0,
            memoryBytes: snapshot.physicalFootprintBytes,
            estimatedEnergy: 115.0,
            isBaseline: false
        )

        let rule = store.makeIgnoreRule(for: metrics, displayName: "node (vite)")

        #expect(rule.executableName == "node")
        #expect(rule.argContains == "vite")
        #expect(rule.bundleIdentifier == nil)
    }

    @Test("SettingsStore persists thresholds, rules, and snoozedUntil round trip")
    func settingsStorePersistsRoundTrip() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let rule = IgnoreRule(
            id: UUID(),
            displayName: "train.py",
            bundleIdentifier: nil,
            executableName: "python3",
            executablePath: "/usr/bin/python3",
            argContains: "train.py"
        )
        let snoozedUntil = Date(timeIntervalSince1970: 2_000_000_000)
        let expected = AlertSettings(
            thresholds: AlertThresholds(
                cpuPercent: 65.0,
                memoryGB: 6.5,
                energyScore: 70.0,
                sustainedDurationSeconds: 45.0,
                cooldownSeconds: 300.0
            ),
            ignoreRules: [rule],
            snoozedUntil: snoozedUntil
        )

        let writer = SettingsStore(defaults: defaults, key: "vitals.settings.test")
        writer.save(expected)

        let reader = SettingsStore(defaults: defaults, key: "vitals.settings.test")
        let loaded = reader.load()

        #expect(loaded == expected)
    }
}
