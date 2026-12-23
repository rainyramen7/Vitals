import Darwin
import Foundation

public struct PortScanner: Sendable {
    private let currentUID: uid_t

    public init(currentUID: uid_t = getuid()) {
        self.currentUID = currentUID
    }

    public func scanListeningPorts(for snapshots: [ProcessSnapshot]) -> [ListeningPort] {
        struct DedupKey: Hashable {
            let pid: pid_t
            let port: UInt16
            let isIPv6: Bool
            let address: String
        }

        var seen = Set<DedupKey>()
        var results: [ListeningPort] = []
        var fdBuffer = [proc_fdinfo](repeating: proc_fdinfo(), count: 512)

        for snapshot in snapshots where snapshot.uid == currentUID {
            let pid = snapshot.key.pid
            let fdCount = fillFileDescriptors(for: pid, into: &fdBuffer)
            guard fdCount > 0 else {
                continue
            }

            for index in 0..<fdCount {
                let fd = fdBuffer[index]
                guard fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) else {
                    continue
                }
                var socketInfo = socket_fdinfo()
                let socketInfoSize = Int32(MemoryLayout<socket_fdinfo>.size)
                let readSize = proc_pidfdinfo(
                    pid,
                    fd.proc_fd,
                    PROC_PIDFDSOCKETINFO,
                    &socketInfo,
                    socketInfoSize
                )
                guard readSize == socketInfoSize else {
                    continue
                }

                guard socketInfo.psi.soi_kind == SOCKINFO_TCP else {
                    continue
                }

                let tcp = socketInfo.psi.soi_proto.pri_tcp
                guard tcp.tcpsi_state == TSI_S_LISTEN else {
                    continue
                }

                let port = UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport))
                guard port > 0 else {
                    continue
                }

                let vflag = tcp.tcpsi_ini.insi_vflag
                let isIPv6: Bool
                let address: String

                if (vflag & UInt8(INI_IPV6)) != 0 {
                    isIPv6 = true
                    address = formatIPv6Address(tcp.tcpsi_ini.insi_laddr.ina_6)
                } else if (vflag & UInt8(INI_IPV4)) != 0 {
                    isIPv6 = false
                    address = formatIPv4Address(tcp.tcpsi_ini.insi_laddr.ina_46.i46a_addr4)
                } else {
                    continue
                }

                let dedupKey = DedupKey(pid: pid, port: port, isIPv6: isIPv6, address: address)
                guard seen.insert(dedupKey).inserted else {
                    continue
                }

                let id = "\(pid):\(port):\(isIPv6 ? "6" : "4"):\(address)"
                results.append(
                    ListeningPort(
                        id: id,
                        processKey: snapshot.key,
                        pid: pid,
                        processName: snapshot.name,
                        executablePath: snapshot.executablePath,
                        arguments: snapshot.arguments,
                        address: address,
                        port: port,
                        isIPv6: isIPv6
                    )
                )
            }
        }

        results.sort { lhs, rhs in
            if lhs.port != rhs.port {
                return lhs.port < rhs.port
            }
            return lhs.processName.localizedCaseInsensitiveCompare(rhs.processName) == .orderedAscending
        }

        return results
    }

    private func fillFileDescriptors(for pid: pid_t, into buffer: inout [proc_fdinfo]) -> Int {
        let fdSize = MemoryLayout<proc_fdinfo>.size

        for _ in 0..<4 {
            let bufferByteSize = Int32(buffer.count * fdSize)
            let actualBytes = buffer.withUnsafeMutableBytes { rawBuffer -> Int32 in
                guard let base = rawBuffer.baseAddress else { return -1 }
                return proc_pidinfo(pid, PROC_PIDLISTFDS, 0, base, bufferByteSize)
            }

            guard actualBytes > 0 else {
                return 0
            }

            if actualBytes < bufferByteSize {
                return Int(actualBytes) / fdSize
            }

            let newCapacity = max(buffer.count * 2, 512)
            buffer = [proc_fdinfo](repeating: proc_fdinfo(), count: newCapacity)
        }

        return 0
    }

    private func formatIPv4Address(_ addr: in_addr) -> String {
        var copy = addr
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &copy, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else {
            return "0.0.0.0"
        }
        let endIndex = buffer.firstIndex(of: 0) ?? buffer.count
        return String(decoding: buffer[..<endIndex].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private func formatIPv6Address(_ addr: in6_addr) -> String {
        var copy = addr
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(AF_INET6, &copy, &buffer, socklen_t(INET6_ADDRSTRLEN)) != nil else {
            return "::"
        }
        let endIndex = buffer.firstIndex(of: 0) ?? buffer.count
        return String(decoding: buffer[..<endIndex].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
