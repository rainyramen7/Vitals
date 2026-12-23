import Darwin
import Foundation
import Testing
@testable import VitalsCore

@Suite("SystemSampler & PortScanner Integration Tests")
struct PortScannerIntegrationTests {
    @Test("discoversAndRemovesLoopbackTCPListener")
    func discoversAndRemovesLoopbackTCPListener() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #expect(fd >= 0)
        guard fd >= 0 else { return }

        var isClosed = false
        defer {
            if !isClosed {
                close(fd)
            }
        }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        let ptonResult = inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr)
        #expect(ptonResult == 1)

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        #expect(bindResult == 0)

        let listenResult = listen(fd, 1)
        #expect(listenResult == 0)

        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                getsockname(fd, sockPtr, &boundLen)
            }
        }
        #expect(nameResult == 0)

        let assignedPort = UInt16(bigEndian: boundAddr.sin_port)
        #expect(assignedPort > 0)

        let selfPID = getpid()
        let sampler = SystemSampler()
        let scanner = PortScanner()

        let snapshots = sampler.sampleProcesses()
        let ports = scanner.scanListeningPorts(for: snapshots)

        let matched = ports.first {
            $0.port == assignedPort && $0.pid == selfPID && $0.address == "127.0.0.1" && !$0.isIPv6
        }
        #expect(matched != nil, "Expected to find TCP listener on 127.0.0.1:\(assignedPort) for pid \(selfPID)")

        close(fd)
        isClosed = true

        let snapshotsAfterClose = sampler.sampleProcesses()
        let portsAfterClose = scanner.scanListeningPorts(for: snapshotsAfterClose)

        let matchedAfterClose = portsAfterClose.first {
            $0.port == assignedPort && $0.pid == selfPID && $0.address == "127.0.0.1"
        }
        #expect(matchedAfterClose == nil, "Expected closed listener on 127.0.0.1:\(assignedPort) to disappear")
    }

    @Test("samplerReturnsOnlyCurrentUserProcessesAndValidHostTotals")
    func samplerReturnsOnlyCurrentUserProcessesAndValidHostTotals() {
        let currentUID = getuid()
        let selfPID = getpid()
        let sampler = SystemSampler(currentUID: currentUID)

        let snapshots = sampler.sampleProcesses()
        #expect(!snapshots.isEmpty)
        #expect(snapshots.contains(where: { $0.key.pid == selfPID }))
        #expect(snapshots.allSatisfy { $0.uid == currentUID })

        let host = sampler.sampleHost()
        #expect(host != nil)
        if let host {
            #expect(host.memoryTotalBytes > 0)
            #expect(host.memoryUsedBytes <= host.memoryTotalBytes)
        }
    }
}
