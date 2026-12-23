import Darwin
import Foundation

public final class SystemSampler: @unchecked Sendable {
    private struct CachedMetadata {
        let rawName: String
        let executablePath: String
        let arguments: [String]
    }

    private let currentUID: uid_t
    private let timebaseNumer: UInt32
    private let timebaseDenom: UInt32
    private let lock = NSLock()
    private var metadataCache: [ProcessKey: CachedMetadata] = [:]
    private var argScratchBuffer: [UInt8]
    private var pathScratchBuffer: [UInt8]
    private var pidScratchBuffer: [pid_t] = []

    public init(currentUID: uid_t = getuid()) {
        self.currentUID = currentUID

        var info = mach_timebase_info_data_t()
        let status = mach_timebase_info(&info)
        if status == KERN_SUCCESS, info.denom != 0 {
            self.timebaseNumer = info.numer
            self.timebaseDenom = info.denom
        } else {
            self.timebaseNumer = 1
            self.timebaseDenom = 1
        }

        var maxArgsSize: Int32 = 0
        var argMaxMib: [Int32] = [CTL_KERN, KERN_ARGMAX]
        var argMaxLen = MemoryLayout<Int32>.size
        let resolvedArgMax: Int
        if sysctl(&argMaxMib, 2, &maxArgsSize, &argMaxLen, nil, 0) == 0 && maxArgsSize > 0 {
            resolvedArgMax = min(max(Int(maxArgsSize), 4_096), 4 * 1_024 * 1_024)
        } else {
            resolvedArgMax = 262_144
        }
        self.argScratchBuffer = [UInt8](repeating: 0, count: resolvedArgMax)
        self.pathScratchBuffer = [UInt8](repeating: 0, count: Int(4 * MAXPATHLEN))
    }

    public func sampleProcesses(now: Date = Date()) -> [ProcessSnapshot] {
        let pids = listAllPIDs()
        guard !pids.isEmpty else {
            pruneCache(keeping: [])
            return []
        }

        var snapshots: [ProcessSnapshot] = []
        snapshots.reserveCapacity(pids.count / 2)
        var activeKeys = Set<ProcessKey>()
        activeKeys.reserveCapacity(pids.count / 2)

        for pid in pids where pid > 0 {
            var taskInfo = proc_taskallinfo()
            let taskInfoSize = Int32(MemoryLayout<proc_taskallinfo>.size)
            let readSize = proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &taskInfo, taskInfoSize)
            guard readSize == taskInfoSize else {
                continue
            }

            let uid = taskInfo.pbsd.pbi_uid
            guard uid == currentUID else {
                continue
            }

            let startSec = taskInfo.pbsd.pbi_start_tvsec
            let startUsec = taskInfo.pbsd.pbi_start_tvusec
            let startTimeNs = startSec &* 1_000_000_000 &+ startUsec &* 1_000
            let key = ProcessKey(pid: pid, startTimeNs: startTimeNs)
            activeKeys.insert(key)

            let rawName = Self.extractProcessName(from: taskInfo.pbsd)
            let metadata = readCachedMetadata(for: key, rawName: rawName)
            let executablePath = metadata.executablePath
            let arguments = metadata.arguments

            var rusage = rusage_info_v4()
            let rusageResult = withUnsafeMutablePointer(to: &rusage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
                }
            }

            let userTimeNs: UInt64
            let systemTimeNs: UInt64
            let physicalFootprintBytes: UInt64
            let idleWakeups: UInt64
            let diskReadBytes: UInt64
            let diskWriteBytes: UInt64

            if rusageResult == 0 {
                userTimeNs = ticksToNanoseconds(rusage.ri_user_time)
                systemTimeNs = ticksToNanoseconds(rusage.ri_system_time)
                physicalFootprintBytes = rusage.ri_phys_footprint
                idleWakeups = rusage.ri_pkg_idle_wkups
                diskReadBytes = rusage.ri_diskio_bytesread
                diskWriteBytes = rusage.ri_diskio_byteswritten
            } else {
                userTimeNs = 0
                systemTimeNs = 0
                physicalFootprintBytes = 0
                idleWakeups = 0
                diskReadBytes = 0
                diskWriteBytes = 0
            }

            let snapshot = ProcessSnapshot(
                key: key,
                uid: uid,
                ppid: pid_t(taskInfo.pbsd.pbi_ppid),
                name: rawName.isEmpty ? URL(fileURLWithPath: executablePath).lastPathComponent : rawName,
                executablePath: executablePath,
                arguments: arguments,
                bundleIdentifier: nil,
                userTimeNs: userTimeNs,
                systemTimeNs: systemTimeNs,
                physicalFootprintBytes: physicalFootprintBytes,
                idleWakeups: idleWakeups,
                diskReadBytes: diskReadBytes,
                diskWriteBytes: diskWriteBytes,
                sampledAt: now
            )
            snapshots.append(snapshot)
        }

        pruneCache(keeping: activeKeys)
        return snapshots
    }

    public func sampleHost(now: Date = Date()) -> HostSnapshot? {
        let hostPort = mach_host_self()
        defer {
            mach_port_deallocate(mach_task_self_, hostPort)
        }

        var cpuLoad = host_cpu_load_info_data_t()
        var cpuCount = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let cpuStatus = withUnsafeMutablePointer(to: &cpuLoad) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(cpuCount)) { rebound in
                host_statistics64(hostPort, HOST_CPU_LOAD_INFO, rebound, &cpuCount)
            }
        }
        guard cpuStatus == KERN_SUCCESS else {
            return nil
        }

        var vmStats = vm_statistics64_data_t()
        var vmCount = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let vmStatus = withUnsafeMutablePointer(to: &vmStats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) { rebound in
                host_statistics64(hostPort, HOST_VM_INFO64, rebound, &vmCount)
            }
        }
        guard vmStatus == KERN_SUCCESS else {
            return nil
        }

        var pageSize: vm_size_t = 0
        if host_page_size(hostPort, &pageSize) != KERN_SUCCESS || pageSize == 0 {
            let fallback = getpagesize()
            guard fallback > 0 else {
                return nil
            }
            pageSize = vm_size_t(fallback)
        }

        let memoryTotalBytes = ProcessInfo.processInfo.physicalMemory
        let activePages = UInt64(vmStats.active_count)
        let wirePages = UInt64(vmStats.wire_count)
        let compressorPages = UInt64(vmStats.compressor_page_count)
        let rawUsedPages = activePages.addingReportingOverflow(wirePages).partialValue
            .addingReportingOverflow(compressorPages).partialValue
        let (rawUsedBytes, overflow) = rawUsedPages.multipliedReportingOverflow(by: UInt64(pageSize))
        let memoryUsedBytes = overflow ? memoryTotalBytes : min(rawUsedBytes, memoryTotalBytes)

        let ticks = HostCPUTicks(
            user: UInt64(cpuLoad.cpu_ticks.0),
            system: UInt64(cpuLoad.cpu_ticks.1),
            idle: UInt64(cpuLoad.cpu_ticks.2),
            nice: UInt64(cpuLoad.cpu_ticks.3)
        )

        return HostSnapshot(
            cpuTicks: ticks,
            memoryUsedBytes: memoryUsedBytes,
            memoryTotalBytes: memoryTotalBytes,
            sampledAt: now
        )
    }

    private func ticksToNanoseconds(_ ticks: UInt64) -> UInt64 {
        if timebaseNumer == timebaseDenom {
            return ticks
        }
        let value = Double(ticks) * Double(timebaseNumer) / Double(timebaseDenom)
        if !value.isFinite || value <= 0 {
            return 0
        }
        if value >= Double(UInt64.max) {
            return UInt64.max
        }
        return UInt64(value)
    }

    private func listAllPIDs() -> [pid_t] {
        var capacity = Int(proc_listallpids(nil, 0))
        guard capacity > 0 else {
            return []
        }

        lock.lock()
        defer { lock.unlock() }

        for _ in 0..<4 {
            let bufferedCount = Int(Double(capacity) * 1.25) + 16
            if pidScratchBuffer.count < bufferedCount {
                pidScratchBuffer = [pid_t](repeating: 0, count: bufferedCount)
            }
            let byteCount = pidScratchBuffer.count * MemoryLayout<pid_t>.stride
            let returnedCount = pidScratchBuffer.withUnsafeMutableBytes { buffer -> Int32 in
                guard let base = buffer.baseAddress else { return -1 }
                return proc_listallpids(base, Int32(byteCount))
            }

            guard returnedCount > 0 else {
                return []
            }

            let count = Int(returnedCount)
            if count < pidScratchBuffer.count {
                return Array(pidScratchBuffer.prefix(count))
            }
            capacity = pidScratchBuffer.count
        }

        return []
    }

    private func readCachedMetadata(for key: ProcessKey, rawName: String) -> CachedMetadata {
        lock.lock()
        defer { lock.unlock() }

        if let cached = metadataCache[key], cached.rawName == rawName {
            return cached
        }

        let executablePath = readExecutablePathLocked(for: key.pid)
        let arguments = readProcessArgumentsLocked(for: key.pid)
        let entry = CachedMetadata(
            rawName: rawName,
            executablePath: executablePath,
            arguments: arguments
        )
        metadataCache[key] = entry
        return entry
    }

    private func pruneCache(keeping activeKeys: Set<ProcessKey>) {
        lock.lock()
        defer { lock.unlock() }

        if activeKeys.isEmpty {
            metadataCache.removeAll(keepingCapacity: true)
            return
        }
        guard metadataCache.count != activeKeys.count else {
            return
        }
        let staleKeys = metadataCache.keys.filter { !activeKeys.contains($0) }
        for key in staleKeys {
            metadataCache.removeValue(forKey: key)
        }
    }

    private static func extractProcessName(from bsdInfo: proc_bsdinfo) -> String {
        let name = stringFromFixedCCharTuple(bsdInfo.pbi_name)
        if !name.isEmpty {
            return name
        }
        return stringFromFixedCCharTuple(bsdInfo.pbi_comm)
    }

    private static func stringFromFixedCCharTuple<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { rawBuffer in
            let bytes = rawBuffer.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
    }

    private func readExecutablePathLocked(for pid: pid_t) -> String {
        let bufferSize = pathScratchBuffer.count
        let length = pathScratchBuffer.withUnsafeMutableBytes { rawBuffer -> Int32 in
            guard let base = rawBuffer.baseAddress else { return -1 }
            return proc_pidpath(pid, base, UInt32(bufferSize))
        }
        guard length > 0 else {
            return ""
        }
        let limit = min(Int(length), bufferSize)
        let endIndex = pathScratchBuffer[..<limit].firstIndex(of: 0) ?? limit
        return String(decoding: pathScratchBuffer[..<endIndex], as: UTF8.self)
    }

    private func readProcessArgumentsLocked(for pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = argScratchBuffer.count
        let result = argScratchBuffer.withUnsafeMutableBytes { rawBuffer -> Int32 in
            guard let base = rawBuffer.baseAddress else { return -1 }
            return sysctl(&mib, 3, base, &size, nil, 0)
        }
        guard result == 0, size > MemoryLayout<Int32>.size else {
            return []
        }

        let argc = argScratchBuffer.withUnsafeBytes { rawBuffer -> Int32 in
            rawBuffer.loadUnaligned(as: Int32.self)
        }
        guard argc > 0 else {
            return []
        }

        var index = MemoryLayout<Int32>.size
        // Skip executable path string
        while index < size && argScratchBuffer[index] != 0 {
            index += 1
        }
        // Skip trailing NUL padding after executable path
        while index < size && argScratchBuffer[index] == 0 {
            index += 1
        }

        var args: [String] = []
        args.reserveCapacity(min(Int(argc), 32))

        while index < size && args.count < Int(argc) {
            let start = index
            while index < size && argScratchBuffer[index] != 0 {
                index += 1
            }
            if index > start {
                args.append(String(decoding: argScratchBuffer[start..<index], as: UTF8.self))
            }
            index += 1
        }

        return args
    }
}
