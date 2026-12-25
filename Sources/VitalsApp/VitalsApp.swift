import AppKit
import Combine
import SwiftUI

@main
struct VitalsAppEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = MainActor.assumeIsolated { AppDelegate() }
        app.delegate = delegate
        app.run()
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var controller: MonitorController!
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var hostingController: NSHostingController<PopoverRootView>?
    private var cancellables: Set<AnyCancellable> = []
    private nonisolated(unsafe) var appearanceObserver: NSObjectProtocol?
    private nonisolated(unsafe) var animationTask: Task<Void, Never>?

    private var lastStatus: FishStatus = .calm
    private var lastIsDarkMenuBar: Bool = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let controller = MonitorController()
        self.controller = controller

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = statusItem

        let isDark = Self.currentSystemIsDark()
        self.lastStatus = controller.menuBarStatus
        self.lastIsDarkMenuBar = isDark

        if let button = statusItem.button {
            button.image = FishMenuBarIcon.render(status: controller.menuBarStatus, isDarkMenuBar: isDark)
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.toolTip = "Vitals"
        }

        let popover = NSPopover()
        popover.contentSize = NSSize(width: 364, height: 492)
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        self.popover = popover

        // Observe ONLY discrete menuBarStatus changes (never processes/ports/hostMetrics).
        controller.$menuBarStatus
            .removeDuplicates()
            .sink { [weak self] newStatus in
                self?.updateMenuBarIcon(to: newStatus, isDarkMenuBar: Self.currentSystemIsDark())
            }
            .store(in: &cancellables)

        // Observe system light/dark changes without hooking NSStatusBarButton appearance
        // (avoids the macOS NSStatusItem replicant snapshot feedback loop).
        appearanceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.updateMenuBarIcon(to: self.lastStatus, isDarkMenuBar: Self.currentSystemIsDark())
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        animationTask?.cancel()
        if let appearanceObserver {
            DistributedNotificationCenter.default().removeObserver(appearanceObserver)
        }
    }

    // MARK: - Popover Toggle & Delegate

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            if hostingController == nil {
                let host = NSHostingController(rootView: PopoverRootView(controller: controller))
                host.preferredContentSize = NSSize(width: 364, height: 492)
                hostingController = host
                popover.contentViewController = host
            }
            controller.setPopoverOpen(true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        controller.setPopoverOpen(false)
    }

    // MARK: - Rising Bubbles Menu Bar Icon Updates

    private static func currentSystemIsDark() -> Bool {
        let style = UserDefaults.standard.string(forKey: "AppleInterfaceStyle")
        return style?.caseInsensitiveCompare("Dark") == .orderedSame
    }

    private func updateMenuBarIcon(to newStatus: FishStatus, isDarkMenuBar: Bool) {
        let statusChanged = (newStatus != lastStatus)
        let appearanceChanged = (isDarkMenuBar != lastIsDarkMenuBar)
        guard statusChanged || appearanceChanged else { return }

        animationTask?.cancel()
        let previousStatus = lastStatus
        lastStatus = newStatus
        lastIsDarkMenuBar = isDarkMenuBar

        guard statusChanged else {
            statusItem.button?.image = FishMenuBarIcon.render(status: newStatus, isDarkMenuBar: isDarkMenuBar)
            return
        }

        // One-shot ~0.36s eased transition (9 discrete frames), then rests on cached static image.
        let steps = 9
        let frameNs: UInt64 = 40_000_000
        animationTask = Task { @MainActor [weak self] in
            for step in 1..<steps {
                try? await Task.sleep(nanoseconds: frameNs)
                guard !Task.isCancelled, let self else { return }
                let progress = CGFloat(step) / CGFloat(steps)
                self.statusItem.button?.image = FishMenuBarIcon.renderTransition(
                    from: previousStatus,
                    to: newStatus,
                    progress: progress,
                    isDarkMenuBar: isDarkMenuBar
                )
            }
            guard !Task.isCancelled, let self else { return }
            self.statusItem.button?.image = FishMenuBarIcon.render(status: newStatus, isDarkMenuBar: isDarkMenuBar)
            self.animationTask = nil
        }
    }
}
