import Foundation
import Testing
@testable import VitalsCore

private func makeProcessSnapshot(
    pid: pid_t = 1000,
    startTimeNs: UInt64 = 1_000_000,
    uid: uid_t = 501,
    ppid: pid_t = 1,
    name: String = "worker",
    executablePath: String = "/usr/local/bin/worker",
    arguments: [String] = ["/usr/local/bin/worker"],
    bundleIdentifier: String? = nil,
    userTimeNs: UInt64 = 0,
    systemTimeNs: UInt64 = 0,
    physicalFootprintBytes: UInt64 = 128 * 1024 * 1024,
    idleWakeups: UInt64 = 0,
    diskReadBytes: UInt64 = 0,
    diskWriteBytes: UInt64 = 0,
    sampledAt: Date = Date(timeIntervalSince1970: 1_000)
) -> ProcessSnapshot {
    ProcessSnapshot(
        key: ProcessKey(pid: pid, startTimeNs: startTimeNs),
        uid: uid,
        ppid: ppid,
        name: name,
        executablePath: executablePath,
        arguments: arguments,
        bundleIdentifier: bundleIdentifier,
        userTimeNs: userTimeNs,
        systemTimeNs: systemTimeNs,
        physicalFootprintBytes: physicalFootprintBytes,
        idleWakeups: idleWakeups,
        diskReadBytes: diskReadBytes,
        diskWriteBytes: diskWriteBytes,
        sampledAt: sampledAt
    )
}

@Suite("MetricsCalculator")
struct MetricsCalculatorTests {
    @Test("First sample is baseline with zero CPU/energy and preserved memory")
    func firstSampleIsBaseline() {
        var calculator = MetricsCalculator()
        let snapshot = makeProcessSnapshot(
            userTimeNs: 5_000_000_000,
            systemTimeNs: 2_000_000_000,
            physicalFootprintBytes: 256 * 1024 * 1024,
            idleWakeups: 500,
            diskReadBytes: 10_000_000,
            diskWriteBytes: 5_000_000
        )

        let metrics = calculator.process(snapshots: [snapshot])

        #expect(metrics.count == 1)
        let first = metrics[0]
        #expect(first.isBaseline == true)
        #expect(first.cpuPercent == 0.0)
        #expect(first.estimatedEnergy == 0.0)
        #expect(first.memoryBytes == 256 * 1024 * 1024)
    }

    @Test("Delta CPU percent and energy formula match expected values")
    func deltaCPUPercentAndEnergy() {
        var calculator = MetricsCalculator(wakeupWeight: 0.05, ioMBWeight: 0.5)
        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 1_010)

        let s0 = makeProcessSnapshot(
            userTimeNs: 1_000_000_000,
            systemTimeNs: 500_000_000,
            idleWakeups: 100,
            diskReadBytes: 1_000_000,
            diskWriteBytes: 500_000,
            sampledAt: t0
        )
        let s1 = makeProcessSnapshot(
            userTimeNs: 10_000_000_000,
            systemTimeNs: 3_500_000_000,
            idleWakeups: 1_100,
            diskReadBytes: 11_000_000,
            diskWriteBytes: 10_500_000,
            sampledAt: t1
        )

        _ = calculator.process(snapshots: [s0])
        let metrics = calculator.process(snapshots: [s1])

        #expect(metrics.count == 1)
        let m = metrics[0]
        #expect(m.isBaseline == false)
        // 12s combined CPU over 10s elapsed => 120.0%
        #expect(abs(m.cpuPercent - 120.0) < 0.0001)
        // wakeupsPerSec = 1000 / 10 = 100
        // ioBytesDelta = 10_000_000 + 10_000_000 = 20_000_000 bytes => 20 MB (or 10^6 bytes/MB)
        let expectedIOBytesPerSec = 20_000_000.0 / 10.0
        let expectedIOMegabytesPerSec = expectedIOBytesPerSec / 1_048_576.0
        let expectedEnergy = 120.0 + (100.0 * 0.05) + (expectedIOMegabytesPerSec * 0.5)
        #expect(m.estimatedEnergy > m.cpuPercent)
        #expect(abs(m.estimatedEnergy - expectedEnergy) < 0.0001)
    }

    @Test("PID reuse with different startTimeNs resets baseline")
    func pidReuseResetsBaseline() {
        var calculator = MetricsCalculator()
        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 1_005)

        let s0 = makeProcessSnapshot(
            pid: 4242,
            startTimeNs: 100,
            userTimeNs: 2_000_000_000,
            sampledAt: t0
        )
        let s1 = makeProcessSnapshot(
            pid: 4242,
            startTimeNs: 200,
            userTimeNs: 9_000_000_000,
            sampledAt: t1
        )

        _ = calculator.process(snapshots: [s0])
        let metrics = calculator.process(snapshots: [s1])

        #expect(metrics.count == 1)
        #expect(metrics[0].isBaseline == true)
        #expect(metrics[0].cpuPercent == 0.0)
        #expect(metrics[0].estimatedEnergy == 0.0)
    }

    @Test("Negative CPU or disk delta resets baseline without negative values")
    func negativeDeltaResetsBaseline() {
        var calculator = MetricsCalculator()
        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 1_010)

        let s0 = makeProcessSnapshot(
            userTimeNs: 5_000_000_000,
            systemTimeNs: 1_000_000_000,
            idleWakeups: 500,
            diskReadBytes: 2_000_000,
            diskWriteBytes: 1_000_000,
            sampledAt: t0
        )
        let s1 = makeProcessSnapshot(
            userTimeNs: 4_000_000_000,
            systemTimeNs: 1_000_000_000,
            idleWakeups: 600,
            diskReadBytes: 1_000_000,
            diskWriteBytes: 1_500_000,
            sampledAt: t1
        )

        _ = calculator.process(snapshots: [s0])
        let metrics = calculator.process(snapshots: [s1])

        #expect(metrics.count == 1)
        #expect(metrics[0].isBaseline == true)
        #expect(metrics[0].cpuPercent == 0.0)
        #expect(metrics[0].estimatedEnergy == 0.0)
    }

    @Test("Host CPU ticks normalize to 0...100")
    func hostCPUNormalizesToHundred() {
        var calculator = MetricsCalculator()
        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 1_002)

        let h0 = HostSnapshot(
            cpuTicks: HostCPUTicks(user: 100, system: 50, idle: 300, nice: 10),
            memoryUsedBytes: 8 * 1024 * 1024 * 1024,
            memoryTotalBytes: 16 * 1024 * 1024 * 1024,
            sampledAt: t0
        )
        let h1 = HostSnapshot(
            cpuTicks: HostCPUTicks(user: 120, system: 55, idle: 375, nice: 10),
            memoryUsedBytes: 9 * 1024 * 1024 * 1024,
            memoryTotalBytes: 16 * 1024 * 1024 * 1024,
            sampledAt: t1
        )

        let baseline = calculator.processHost(snapshot: h0)
        #expect(baseline.cpuPercent == 0.0)
        #expect(baseline.memoryUsedBytes == 8 * 1024 * 1024 * 1024)
        #expect(baseline.memoryTotalBytes == 16 * 1024 * 1024 * 1024)

        let next = calculator.processHost(snapshot: h1)
        #expect(abs(next.cpuPercent - 25.0) < 0.0001)
        #expect(next.memoryUsedBytes == 9 * 1024 * 1024 * 1024)
        #expect(next.memoryTotalBytes == 16 * 1024 * 1024 * 1024)
    }
}
