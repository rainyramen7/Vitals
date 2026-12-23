import Darwin
import Foundation
import Testing
@testable import VitalsCore

private final class CallRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _signals: [(pid: pid_t, sig: Int32)] = []
    private var _appTerminations: [pid_t] = []

    var signals: [(pid: pid_t, sig: Int32)] {
        lock.lock()
        defer { lock.unlock() }
        return _signals
    }

    var appTerminations: [pid_t] {
        lock.lock()
        defer { lock.unlock() }
        return _appTerminations
    }

    func recordSignal(pid: pid_t, sig: Int32) {
        lock.lock()
        defer { lock.unlock() }
        _signals.append((pid, sig))
    }

    func recordAppTermination(pid: pid_t) {
        lock.lock()
        defer { lock.unlock() }
        _appTerminations.append(pid)
    }
}

private func makeSnapshot(
    pid: pid_t,
    uid: uid_t,
    name: String
) -> ProcessSnapshot {
    ProcessSnapshot(
        key: ProcessKey(pid: pid, startTimeNs: 1_000),
        uid: uid,
        ppid: 1,
        name: name,
        executablePath: "/Applications/\(name).app/Contents/MacOS/\(name)",
        arguments: [],
        bundleIdentifier: nil,
        userTimeNs: 0,
        systemTimeNs: 0,
        physicalFootprintBytes: 0,
        idleWakeups: 0,
        diskReadBytes: 0,
        diskWriteBytes: 0,
        sampledAt: Date(timeIntervalSince1970: 1_700_000_000)
    )
}

@Suite("ProcessController")
struct ProcessControllerTests {
    @Test func blocksSelfPID() {
        let recorder = CallRecorder()
        let controller = ProcessController(
            currentUID: 501,
            selfPID: 4242,
            signalSender: { pid, sig in
                recorder.recordSignal(pid: pid, sig: sig)
                return 0
            },
            appTerminator: { pid in
                recorder.recordAppTermination(pid: pid)
                return true
            }
        )

        let gracefulPolicy = controller.policy(pid: 4242, uid: 501, name: "MyHelper", action: .gracefulQuit)
        let forcePolicy = controller.policy(pid: 4242, uid: 501, name: "MyHelper", action: .forceKill)
        let result = controller.terminate(pid: 4242, uid: 501, name: "MyHelper", action: .forceKill)

        if case .blocked = gracefulPolicy {} else {
            Issue.record("Expected gracefulQuit on selfPID to be blocked, got \(gracefulPolicy)")
        }
        if case .blocked = forcePolicy {} else {
            Issue.record("Expected forceKill on selfPID to be blocked, got \(forcePolicy)")
        }
        if case .blocked = result {} else {
            Issue.record("Expected terminate on selfPID to return blocked, got \(result)")
        }
        #expect(recorder.signals.isEmpty)
        #expect(recorder.appTerminations.isEmpty)
    }

    @Test func blocksPIDZeroAndOne() {
        let recorder = CallRecorder()
        let controller = ProcessController(
            currentUID: 501,
            selfPID: 4242,
            signalSender: { pid, sig in
                recorder.recordSignal(pid: pid, sig: sig)
                return 0
            },
            appTerminator: { pid in
                recorder.recordAppTermination(pid: pid)
                return true
            }
        )

        for pid: pid_t in [0, 1] {
            let p = controller.policy(pid: pid, uid: 501, name: "someproc", action: .gracefulQuit)
            if case .blocked = p {} else {
                Issue.record("Expected PID \(pid) to be blocked, got \(p)")
            }
            let r = controller.terminate(pid: pid, uid: 501, name: "someproc", action: .gracefulQuit)
            if case .blocked = r {} else {
                Issue.record("Expected terminate for PID \(pid) to return blocked, got \(r)")
            }
        }
        #expect(recorder.signals.isEmpty)
        #expect(recorder.appTerminations.isEmpty)
    }

    @Test func blocksNonOwnedUID() {
        let recorder = CallRecorder()
        let controller = ProcessController(
            currentUID: 501,
            selfPID: 4242,
            signalSender: { pid, sig in
                recorder.recordSignal(pid: pid, sig: sig)
                return 0
            },
            appTerminator: { pid in
                recorder.recordAppTermination(pid: pid)
                return true
            }
        )

        let p = controller.policy(pid: 999, uid: 0, name: "Safari", action: .gracefulQuit)
        if case .blocked = p {} else {
            Issue.record("Expected non-owned UID to be blocked, got \(p)")
        }
        let r = controller.terminate(pid: 999, uid: 502, name: "Safari", action: .forceKill)
        if case .blocked = r {} else {
            Issue.record("Expected terminate for non-owned UID to return blocked, got \(r)")
        }
        #expect(recorder.signals.isEmpty)
        #expect(recorder.appTerminations.isEmpty)
    }

    @Test func blocksProtectedSystemDaemon() {
        let recorder = CallRecorder()
        let controller = ProcessController(
            currentUID: 501,
            selfPID: 4242,
            signalSender: { pid, sig in
                recorder.recordSignal(pid: pid, sig: sig)
                return 0
            },
            appTerminator: { pid in
                recorder.recordAppTermination(pid: pid)
                return true
            }
        )

        let expectedProtected: Set<String> = [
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
        #expect(ProcessController.protectedNames == expectedProtected)

        for name in expectedProtected {
            let p = controller.policy(pid: 1234, uid: 501, name: name, action: .gracefulQuit)
            if case .blocked = p {} else {
                Issue.record("Expected \(name) to be blocked, got \(p)")
            }
            let r = controller.terminate(pid: 1234, uid: 501, name: name, action: .forceKill)
            if case .blocked = r {} else {
                Issue.record("Expected terminate for \(name) to return blocked, got \(r)")
            }
        }
        #expect(recorder.signals.isEmpty)
        #expect(recorder.appTerminations.isEmpty)
    }

    @Test func finderRequiresConfirmationEvenForGracefulQuit() {
        let controller = ProcessController(currentUID: 501, selfPID: 4242)

        for name in ["Finder", "finder", "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"] {
            let p = controller.policy(pid: 500, uid: 501, name: name, action: .gracefulQuit)
            if case .requiresConfirmation(let reason) = p {
                #expect(!reason.isEmpty)
            } else {
                Issue.record("Expected \(name) to require confirmation, got \(p)")
            }
        }
    }

    @Test func forceKillRequiresConfirmationForNormalProcess() {
        let controller = ProcessController(currentUID: 501, selfPID: 4242)
        let snapshot = makeSnapshot(pid: 777, uid: 501, name: "TextEdit")

        let p = controller.policy(for: snapshot, action: .forceKill)
        if case .requiresConfirmation(let reason) = p {
            #expect(!reason.isEmpty)
        } else {
            Issue.record("Expected forceKill for normal process to require confirmation, got \(p)")
        }
    }

    @Test func gracefulQuitAllowedForNormalUserProcess() {
        let controller = ProcessController(currentUID: 501, selfPID: 4242)
        let snapshot = makeSnapshot(pid: 777, uid: 501, name: "TextEdit")

        let p = controller.policy(for: snapshot, action: .gracefulQuit)
        #expect(p == .allowed)
    }

    @Test func gracefulQuitPrefersAppTerminatorBeforeSIGTERM() {
        let recorder = CallRecorder()
        let controller = ProcessController(
            currentUID: 501,
            selfPID: 4242,
            signalSender: { pid, sig in
                recorder.recordSignal(pid: pid, sig: sig)
                return 0
            },
            appTerminator: { pid in
                recorder.recordAppTermination(pid: pid)
                return true
            }
        )

        let result = controller.terminate(pid: 777, uid: 501, name: "TextEdit", action: .gracefulQuit)
        #expect(result == .succeeded)
        #expect(recorder.appTerminations == [777])
        #expect(recorder.signals.isEmpty)
    }

    @Test func gracefulQuitFallsBackToSIGTERMWhenAppTerminatorReturnsFalse() {
        let recorder = CallRecorder()
        let controller = ProcessController(
            currentUID: 501,
            selfPID: 4242,
            signalSender: { pid, sig in
                recorder.recordSignal(pid: pid, sig: sig)
                return 0
            },
            appTerminator: { pid in
                recorder.recordAppTermination(pid: pid)
                return false
            }
        )

        let result = controller.terminate(pid: 777, uid: 501, name: "node", action: .gracefulQuit)
        #expect(result == .succeeded)
        #expect(recorder.appTerminations == [777])
        #expect(recorder.signals.count == 1)
        #expect(recorder.signals[0].pid == 777)
        #expect(recorder.signals[0].sig == SIGTERM)
    }

    @Test func forceKillSendsSIGKILL() {
        let recorder = CallRecorder()
        let controller = ProcessController(
            currentUID: 501,
            selfPID: 4242,
            signalSender: { pid, sig in
                recorder.recordSignal(pid: pid, sig: sig)
                return 0
            },
            appTerminator: { pid in
                recorder.recordAppTermination(pid: pid)
                return true
            }
        )

        let result = controller.terminate(pid: 777, uid: 501, name: "TextEdit", action: .forceKill)
        #expect(result == .succeeded)
        #expect(recorder.appTerminations.isEmpty)
        #expect(recorder.signals.count == 1)
        #expect(recorder.signals[0].pid == 777)
        #expect(recorder.signals[0].sig == SIGKILL)
    }

    @Test func signalFailureReportsErrnoMessage() {
        let controller = ProcessController(
            currentUID: 501,
            selfPID: 4242,
            signalSender: { _, _ in
                errno = EPERM
                return -1
            },
            appTerminator: { _ in false }
        )

        let result = controller.terminate(pid: 777, uid: 501, name: "TextEdit", action: .forceKill)
        if case .failed(let code, let message) = result {
            #expect(code == EPERM)
            #expect(message == String(cString: strerror(EPERM)))
        } else {
            Issue.record("Expected failed result with EPERM, got \(result)")
        }
    }

    @Test func mismatchedStartTimeAbortsTerminationWithoutSignaling() {
        let recorder = CallRecorder()
        let controller = ProcessController(
            currentUID: 501,
            selfPID: 4242,
            signalSender: { pid, sig in
                recorder.recordSignal(pid: pid, sig: sig)
                return 0
            },
            appTerminator: { pid in
                recorder.recordAppTermination(pid: pid)
                return true
            },
            processStartTimeProvider: { _ in 9_999 }
        )

        let graceful = controller.terminate(
            pid: 777,
            uid: 501,
            name: "node",
            action: .gracefulQuit,
            expectedStartTimeNs: 1_000
        )
        if case .failed(let code, _) = graceful {
            #expect(code == ESRCH)
        } else {
            Issue.record("Expected ESRCH failure on mismatched startTimeNs, got \(graceful)")
        }

        let forced = controller.terminate(
            pid: 777,
            uid: 501,
            name: "node",
            action: .forceKill,
            expectedStartTimeNs: 1_000
        )
        if case .failed(let code, _) = forced {
            #expect(code == ESRCH)
        } else {
            Issue.record("Expected ESRCH failure on mismatched startTimeNs, got \(forced)")
        }

        #expect(recorder.signals.isEmpty)
        #expect(recorder.appTerminations.isEmpty)
    }

    @Test func matchingStartTimeAllowsTermination() {
        let recorder = CallRecorder()
        let controller = ProcessController(
            currentUID: 501,
            selfPID: 4242,
            signalSender: { pid, sig in
                recorder.recordSignal(pid: pid, sig: sig)
                return 0
            },
            appTerminator: { pid in
                recorder.recordAppTermination(pid: pid)
                return false
            },
            processStartTimeProvider: { _ in 1_000 }
        )

        let result = controller.terminate(
            pid: 777,
            uid: 501,
            name: "node",
            action: .gracefulQuit,
            expectedStartTimeNs: 1_000
        )
        #expect(result == .succeeded)
        #expect(recorder.appTerminations == [777])
        #expect(recorder.signals.count == 1)
        #expect(recorder.signals[0].pid == 777)
        #expect(recorder.signals[0].sig == SIGTERM)
    }
}
