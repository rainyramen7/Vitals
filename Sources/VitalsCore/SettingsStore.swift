import Foundation

public final class SettingsStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key: String
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let lock = NSLock()

    private var _settings: AlertSettings

    public var settings: AlertSettings {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _settings
        }
        set {
            save(newValue)
        }
    }

    public init(defaults: UserDefaults = .standard, key: String = "vitals.settings.v1") {
        self.defaults = defaults
        self.key = key
        if let data = defaults.data(forKey: key),
           let decoded = try? decoder.decode(AlertSettings.self, from: data) {
            self._settings = decoded
        } else {
            self._settings = AlertSettings()
        }
    }

    @discardableResult
    public func load() -> AlertSettings {
        lock.lock()
        defer { lock.unlock() }

        guard let data = defaults.data(forKey: key),
              let decoded = try? decoder.decode(AlertSettings.self, from: data) else {
            let fallback = AlertSettings()
            _settings = fallback
            return fallback
        }

        _settings = decoded
        return decoded
    }

    public func save(_ settings: AlertSettings) {
        lock.lock()
        defer { lock.unlock() }

        _settings = settings
        if let data = try? encoder.encode(settings) {
            defaults.set(data, forKey: key)
        }
    }

    public func makeIgnoreRule(for metrics: ProcessMetrics, displayName: String) -> IgnoreRule {
        let snapshot = metrics.snapshot
        if let bundleID = snapshot.bundleIdentifier, !bundleID.isEmpty {
            return IgnoreRule(
                id: UUID(),
                displayName: displayName,
                bundleIdentifier: bundleID,
                executableName: nil,
                executablePath: nil,
                argContains: nil
            )
        }

        let executableName: String
        if !snapshot.name.isEmpty {
            executableName = snapshot.name
        } else {
            executableName = URL(fileURLWithPath: snapshot.executablePath).lastPathComponent
        }

        let argContains: String?
        if RuntimeMatcher.sharedRuntimes.contains(executableName.lowercased()) {
            argContains = RuntimeMatcher.extractFirstMeaningfulArg(
                from: snapshot.arguments,
                executableName: executableName
            )
        } else {
            argContains = nil
        }

        return IgnoreRule(
            id: UUID(),
            displayName: displayName,
            bundleIdentifier: nil,
            executableName: executableName,
            executablePath: snapshot.executablePath,
            argContains: argContains
        )
    }

    public func addIgnoreRule(_ rule: IgnoreRule) {
        lock.lock()
        defer { lock.unlock() }

        var updated = _settings
        updated.ignoreRules.append(rule)
        _settings = updated
        if let data = try? encoder.encode(updated) {
            defaults.set(data, forKey: key)
        }
    }

    public func removeIgnoreRule(id: UUID) {
        lock.lock()
        defer { lock.unlock() }

        var updated = _settings
        updated.ignoreRules.removeAll { $0.id == id }
        _settings = updated
        if let data = try? encoder.encode(updated) {
            defaults.set(data, forKey: key)
        }
    }
}
