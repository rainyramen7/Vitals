import Foundation

public struct MetricsCalculator: Sendable {
    private static let bytesPerMegabyte: Double = 1_048_576.0
    private static let nanosecondsPerSecond: Double = 1_000_000_000.0

    public let wakeupWeight: Double
    public let ioMBWeight: Double

    private var previousSnapshots: [ProcessKey: ProcessSnapshot] = [:]
    private var previousHost: HostSnapshot?

    public init(wakeupWeight: Double = 0.05, ioMBWeight: Double = 0.5) {
        self.wakeupWeight = wakeupWeight
        self.ioMBWeight = ioMBWeight
    }

    public mutating func process(snapshots: [ProcessSnapshot]) -> [ProcessMetrics] {
        var nextSnapshots: [ProcessKey: ProcessSnapshot] = [:]
        nextSnapshots.reserveCapacity(snapshots.count)

        var results: [ProcessMetrics] = []
        results.reserveCapacity(snapshots.count)

        for snapshot in snapshots {
            let previous = previousSnapshots[snapshot.key]
            nextSnapshots[snapshot.key] = snapshot

            guard let previous else {
                results.append(baselineMetrics(for: snapshot))
                continue
            }

            let elapsed = snapshot.sampledAt.timeIntervalSince(previous.sampledAt)
            guard
                elapsed > 0,
                snapshot.userTimeNs >= previous.userTimeNs,
                snapshot.systemTimeNs >= previous.systemTimeNs,
                snapshot.idleWakeups >= previous.idleWakeups,
                snapshot.diskReadBytes >= previous.diskReadBytes,
                snapshot.diskWriteBytes >= previous.diskWriteBytes
            else {
                results.append(baselineMetrics(for: snapshot))
                continue
            }

            let userDeltaNs = snapshot.userTimeNs - previous.userTimeNs
            let systemDeltaNs = snapshot.systemTimeNs - previous.systemTimeNs
            let cpuDeltaSeconds = Double(userDeltaNs + systemDeltaNs) / Self.nanosecondsPerSecond
            let cpuPercent = (cpuDeltaSeconds / elapsed) * 100.0

            let wakeupsPerSec = Double(snapshot.idleWakeups - previous.idleWakeups) / elapsed
            let ioBytesDelta = (snapshot.diskReadBytes - previous.diskReadBytes)
                + (snapshot.diskWriteBytes - previous.diskWriteBytes)
            let ioMBPerSec = (Double(ioBytesDelta) / Self.bytesPerMegabyte) / elapsed

            let estimatedEnergy = cpuPercent
                + (wakeupsPerSec * wakeupWeight)
                + (ioMBPerSec * ioMBWeight)

            results.append(
                ProcessMetrics(
                    snapshot: snapshot,
                    cpuPercent: cpuPercent,
                    memoryBytes: snapshot.physicalFootprintBytes,
                    estimatedEnergy: estimatedEnergy,
                    isBaseline: false
                )
            )
        }

        previousSnapshots = nextSnapshots
        return results
    }

    public mutating func processHost(snapshot: HostSnapshot) -> HostMetrics {
        let previous = previousHost
        previousHost = snapshot

        guard let previous else {
            return HostMetrics(
                cpuPercent: 0.0,
                memoryUsedBytes: snapshot.memoryUsedBytes,
                memoryTotalBytes: snapshot.memoryTotalBytes
            )
        }

        let currentTicks = snapshot.cpuTicks
        let previousTicks = previous.cpuTicks

        guard
            currentTicks.user >= previousTicks.user,
            currentTicks.system >= previousTicks.system,
            currentTicks.idle >= previousTicks.idle,
            currentTicks.nice >= previousTicks.nice
        else {
            return HostMetrics(
                cpuPercent: 0.0,
                memoryUsedBytes: snapshot.memoryUsedBytes,
                memoryTotalBytes: snapshot.memoryTotalBytes
            )
        }

        let userDelta = currentTicks.user - previousTicks.user
        let systemDelta = currentTicks.system - previousTicks.system
        let idleDelta = currentTicks.idle - previousTicks.idle
        let niceDelta = currentTicks.nice - previousTicks.nice

        let busyDelta = userDelta + systemDelta + niceDelta
        let totalDelta = busyDelta + idleDelta

        guard totalDelta > 0 else {
            return HostMetrics(
                cpuPercent: 0.0,
                memoryUsedBytes: snapshot.memoryUsedBytes,
                memoryTotalBytes: snapshot.memoryTotalBytes
            )
        }

        let cpuPercent = min(100.0, max(0.0, (Double(busyDelta) / Double(totalDelta)) * 100.0))
        return HostMetrics(
            cpuPercent: cpuPercent,
            memoryUsedBytes: snapshot.memoryUsedBytes,
            memoryTotalBytes: snapshot.memoryTotalBytes
        )
    }

    private func baselineMetrics(for snapshot: ProcessSnapshot) -> ProcessMetrics {
        ProcessMetrics(
            snapshot: snapshot,
            cpuPercent: 0.0,
            memoryBytes: snapshot.physicalFootprintBytes,
            estimatedEnergy: 0.0,
            isBaseline: true
        )
    }
}
