import Darwin

public enum TerminationAction: Equatable, Hashable, Sendable {
    case gracefulQuit
    case forceKill
}

public enum TerminationPolicy: Equatable, Hashable, Sendable {
    case allowed
    case requiresConfirmation(reason: String)
    case blocked(reason: String)
}

public enum TerminationResult: Equatable, Hashable, Sendable {
    case succeeded
    case blocked(reason: String)
    case failed(code: Int32, message: String)
}

public struct ProcessController: Sendable {
    public static let protectedNames: Set<String> = [
        "launchd",
        "WindowServer",
        "loginwindow",
        "kernel_task",
        "coreaudiod",
        "notifyd",
        "cfprefsd",
        "mds",
        "mds_stores",
        "Vitals"
    ]

    private let currentUID: uid_t
    private let selfPID: pid_t
    private let signalSender: @Sendable (pid_t, Int32) -> Int32
    private let appTerminator: @Sendable (pid_t) -> Bool
    private let processStartTimeProvider: @Sendable (pid_t) -> UInt64?

    public init(
        currentUID: uid_t = getuid(),
        selfPID: pid_t = getpid(),
        signalSender: @escaping @Sendable (pid_t, Int32) -> Int32 = { kill($0, $1) },
        appTerminator: @escaping @Sendable (pid_t) -> Bool = { _ in false },
        processStartTimeProvider: @escaping @Sendable (pid_t) -> UInt64? = { Self.readProcessStartTimeNs(for: $0) }
    ) {
        self.currentUID = currentUID
        self.selfPID = selfPID
        self.signalSender = signalSender
        self.appTerminator = appTerminator
        self.processStartTimeProvider = processStartTimeProvider
    }

    public func policy(for snapshot: ProcessSnapshot, action: TerminationAction) -> TerminationPolicy {
        policy(pid: snapshot.key.pid, uid: snapshot.uid, name: snapshot.name, action: action)
    }

    public func policy(pid: pid_t, uid: uid_t, name: String, action: TerminationAction) -> TerminationPolicy {
        if pid <= 1 {
            return .blocked(reason: "Cannot terminate system process (PID \(pid)).")
        }
        if pid == selfPID {
            return .blocked(reason: "Cannot terminate Vitals itself.")
        }
        if uid != currentUID {
            return .blocked(reason: "Cannot terminate processes owned by another user (UID \(uid)).")
        }

        let baseName = Self.processBaseName(name)
        if Self.protectedNames.contains(baseName) {
            return .blocked(reason: "\(baseName) is a protected process and cannot be terminated.")
        }
        if baseName.lowercased() == "finder" {
            return .requiresConfirmation(reason: "Quitting Finder will close open Finder windows and relaunch the desktop.")
        }
        if action == .forceKill {
            return .requiresConfirmation(reason: "Force quitting \(baseName) may cause unsaved data to be lost.")
        }
        return .allowed
    }

    public func terminate(
        pid: pid_t,
        uid: uid_t,
        name: String,
        action: TerminationAction,
        expectedStartTimeNs: UInt64? = nil
    ) -> TerminationResult {
        let currentPolicy = policy(pid: pid, uid: uid, name: name, action: action)
        if case .blocked(let reason) = currentPolicy {
            return .blocked(reason: reason)
        }

        if let expectedStartTimeNs {
            guard let actualStartTimeNs = processStartTimeProvider(pid), actualStartTimeNs == expectedStartTimeNs else {
                return .failed(
                    code: ESRCH,
                    message: "\(Self.processBaseName(name)) (PID \(pid)) exited or changed before it could be terminated."
                )
            }
        }

        switch action {
        case .gracefulQuit:
            if appTerminator(pid) {
                return .succeeded
            }
            return sendSignal(SIGTERM, to: pid)
        case .forceKill:
            return sendSignal(SIGKILL, to: pid)
        }
    }

    public static func readProcessStartTimeNs(for pid: pid_t) -> UInt64? {
        var taskInfo = proc_taskallinfo()
        let taskInfoSize = Int32(MemoryLayout<proc_taskallinfo>.size)
        let readSize = proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &taskInfo, taskInfoSize)
        guard readSize == taskInfoSize else {
            return nil
        }
        let startSec = taskInfo.pbsd.pbi_start_tvsec
        let startUsec = taskInfo.pbsd.pbi_start_tvusec
        return startSec &* 1_000_000_000 &+ startUsec &* 1_000
    }

    private func sendSignal(_ sig: Int32, to pid: pid_t) -> TerminationResult {
        errno = 0
        let status = signalSender(pid, sig)
        guard status != 0 else {
            return .succeeded
        }
        let code = errno
        let message: String
        if code != 0 {
            message = String(cString: strerror(code))
        } else {
            message = "Failed to send signal \(sig) (status \(status))."
        }
        return .failed(code: code, message: message)
    }

    private static func processBaseName(_ name: String) -> String {
        guard name.contains("/") else {
            return name
        }
        if let last = name.split(separator: "/").last {
            return String(last)
        }
        return name
    }
}
