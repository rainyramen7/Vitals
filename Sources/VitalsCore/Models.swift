import Darwin
import Foundation

public struct ProcessKey: Hashable, Codable, Sendable {
    public let pid: pid_t
    public let startTimeNs: UInt64

    public init(pid: pid_t, startTimeNs: UInt64) {
        self.pid = pid
        self.startTimeNs = startTimeNs
    }
}

public struct ProcessSnapshot: Hashable, Codable, Sendable {
    public let key: ProcessKey
    public let uid: uid_t
    public let ppid: pid_t
    public let name: String
    public let executablePath: String
    public let arguments: [String]
    public let bundleIdentifier: String?
    public let userTimeNs: UInt64
    public let systemTimeNs: UInt64
    public let physicalFootprintBytes: UInt64
    public let idleWakeups: UInt64
    public let diskReadBytes: UInt64
    public let diskWriteBytes: UInt64
    public let sampledAt: Date

    public init(
        key: ProcessKey,
        uid: uid_t,
        ppid: pid_t,
        name: String,
        executablePath: String,
        arguments: [String],
        bundleIdentifier: String?,
        userTimeNs: UInt64,
        systemTimeNs: UInt64,
        physicalFootprintBytes: UInt64,
        idleWakeups: UInt64,
        diskReadBytes: UInt64,
        diskWriteBytes: UInt64,
        sampledAt: Date
    ) {
        self.key = key
        self.uid = uid
        self.ppid = ppid
        self.name = name
        self.executablePath = executablePath
        self.arguments = arguments
        self.bundleIdentifier = bundleIdentifier
        self.userTimeNs = userTimeNs
        self.systemTimeNs = systemTimeNs
        self.physicalFootprintBytes = physicalFootprintBytes
        self.idleWakeups = idleWakeups
        self.diskReadBytes = diskReadBytes
        self.diskWriteBytes = diskWriteBytes
        self.sampledAt = sampledAt
    }
}

public struct HostCPUTicks: Hashable, Codable, Sendable {
    public let user: UInt64
    public let system: UInt64
    public let idle: UInt64
    public let nice: UInt64

    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }
}

public struct HostSnapshot: Hashable, Codable, Sendable {
    public let cpuTicks: HostCPUTicks
    public let memoryUsedBytes: UInt64
    public let memoryTotalBytes: UInt64
    public let sampledAt: Date

    public init(
        cpuTicks: HostCPUTicks,
        memoryUsedBytes: UInt64,
        memoryTotalBytes: UInt64,
        sampledAt: Date
    ) {
        self.cpuTicks = cpuTicks
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
        self.sampledAt = sampledAt
    }
}

public struct HostMetrics: Hashable, Codable, Sendable {
    public let cpuPercent: Double
    public let memoryUsedBytes: UInt64
    public let memoryTotalBytes: UInt64

    public init(
        cpuPercent: Double,
        memoryUsedBytes: UInt64,
        memoryTotalBytes: UInt64
    ) {
        self.cpuPercent = cpuPercent
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
    }
}

public struct ProcessMetrics: Hashable, Codable, Sendable {
    public let snapshot: ProcessSnapshot
    public let cpuPercent: Double
    public let memoryBytes: UInt64
    public let estimatedEnergy: Double
    public let isBaseline: Bool

    public init(
        snapshot: ProcessSnapshot,
        cpuPercent: Double,
        memoryBytes: UInt64,
        estimatedEnergy: Double,
        isBaseline: Bool
    ) {
        self.snapshot = snapshot
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.estimatedEnergy = estimatedEnergy
        self.isBaseline = isBaseline
    }
}

public struct ListeningPort: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let processKey: ProcessKey
    public let pid: pid_t
    public let processName: String
    public let executablePath: String
    public let arguments: [String]
    public let address: String
    public let port: UInt16
    public let isIPv6: Bool

    public init(
        id: String,
        processKey: ProcessKey,
        pid: pid_t,
        processName: String,
        executablePath: String,
        arguments: [String],
        address: String,
        port: UInt16,
        isIPv6: Bool
    ) {
        self.id = id
        self.processKey = processKey
        self.pid = pid
        self.processName = processName
        self.executablePath = executablePath
        self.arguments = arguments
        self.address = address
        self.port = port
        self.isIPv6 = isIPv6
    }
}

public enum AlertMetricKind: String, CaseIterable, Codable, Hashable, Sendable {
    case cpu
    case memory
    case energy
}

public struct AlertThresholds: Hashable, Codable, Sendable {
    public var cpuPercent: Double
    public var memoryGB: Double
    public var energyScore: Double
    public var sustainedDurationSeconds: TimeInterval
    public var cooldownSeconds: TimeInterval

    public init(
        cpuPercent: Double = 80.0,
        memoryGB: Double = 4.0,
        energyScore: Double = 80.0,
        sustainedDurationSeconds: TimeInterval = 30.0,
        cooldownSeconds: TimeInterval = 600.0
    ) {
        self.cpuPercent = cpuPercent
        self.memoryGB = memoryGB
        self.energyScore = energyScore
        self.sustainedDurationSeconds = sustainedDurationSeconds
        self.cooldownSeconds = cooldownSeconds
    }
}

public struct IgnoreRule: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var displayName: String
    public var bundleIdentifier: String?
    public var executableName: String?
    public var executablePath: String?
    public var argContains: String?

    public init(
        id: UUID = UUID(),
        displayName: String,
        bundleIdentifier: String? = nil,
        executableName: String? = nil,
        executablePath: String? = nil,
        argContains: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
        self.executableName = executableName
        self.executablePath = executablePath
        self.argContains = argContains
    }
}

public struct AlertSettings: Hashable, Codable, Sendable {
    public var thresholds: AlertThresholds
    public var ignoreRules: [IgnoreRule]
    public var snoozedUntil: Date?

    public init(
        thresholds: AlertThresholds = AlertThresholds(),
        ignoreRules: [IgnoreRule] = [],
        snoozedUntil: Date? = nil
    ) {
        self.thresholds = thresholds
        self.ignoreRules = ignoreRules
        self.snoozedUntil = snoozedUntil
    }
}

public enum RuntimeMatcher {
    public static let sharedRuntimes: Set<String> = [
        "node",
        "python",
        "python3",
        "ruby",
        "java",
        "deno",
        "bun",
        "perl",
        "php",
        "sh",
        "bash",
        "zsh"
    ]

    public static func extractFirstMeaningfulArg(
        from arguments: [String],
        executableName: String
    ) -> String? {
        guard arguments.count > 1 else {
            return nil
        }

        for token in arguments.dropFirst() {
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("-") else {
                continue
            }
            if trimmed.contains("/") {
                let lastComponent = URL(fileURLWithPath: trimmed).lastPathComponent
                return lastComponent.isEmpty ? nil : lastComponent
            }
            return trimmed
        }

        return nil
    }
}
