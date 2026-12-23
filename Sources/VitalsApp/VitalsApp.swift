import SwiftUI

@main
struct VitalsApp: App {
    @StateObject private var controller = MonitorController()
    @Environment(\.colorScheme) private var colorScheme

    var body: some Scene {
        MenuBarExtra {
            PopoverRootView(controller: controller)
        } label: {
            MenuBarIconLabel(
                status: controller.menuBarStatus,
                isDarkMenuBar: colorScheme == .dark
            )
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
private final class FishIconAnimator: ObservableObject {
    @Published var currentImage: NSImage

    private var lastStatus: FishStatus
    private var lastIsDark: Bool
    private nonisolated(unsafe) var animationTask: Task<Void, Never>?

    init(status: FishStatus, isDarkMenuBar: Bool) {
        self.lastStatus = status
        self.lastIsDark = isDarkMenuBar
        self.currentImage = FishMenuBarIcon.render(status: status, isDarkMenuBar: isDarkMenuBar)
    }

    func update(to newStatus: FishStatus, isDarkMenuBar: Bool) {
        let appearanceChanged = (isDarkMenuBar != lastIsDark)
        let statusChanged = (newStatus != lastStatus)
        guard statusChanged || appearanceChanged else { return }

        animationTask?.cancel()
        let previousStatus = lastStatus
        lastStatus = newStatus
        lastIsDark = isDarkMenuBar

        guard statusChanged else {
            currentImage = FishMenuBarIcon.render(status: newStatus, isDarkMenuBar: isDarkMenuBar)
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
                self.currentImage = FishMenuBarIcon.renderTransition(
                    from: previousStatus,
                    to: newStatus,
                    progress: progress,
                    isDarkMenuBar: isDarkMenuBar
                )
            }
            guard !Task.isCancelled, let self else { return }
            self.currentImage = FishMenuBarIcon.render(status: newStatus, isDarkMenuBar: isDarkMenuBar)
            self.animationTask = nil
        }
    }

    deinit {
        animationTask?.cancel()
    }
}

private struct MenuBarIconLabel: View {
    let status: FishStatus
    let isDarkMenuBar: Bool

    @StateObject private var animator: FishIconAnimator

    init(status: FishStatus, isDarkMenuBar: Bool) {
        self.status = status
        self.isDarkMenuBar = isDarkMenuBar
        _animator = StateObject(
            wrappedValue: FishIconAnimator(status: status, isDarkMenuBar: isDarkMenuBar)
        )
    }

    var body: some View {
        Image(nsImage: animator.currentImage)
            .onChange(of: status) { _, newStatus in
                animator.update(to: newStatus, isDarkMenuBar: isDarkMenuBar)
            }
            .onChange(of: isDarkMenuBar) { _, newIsDark in
                animator.update(to: status, isDarkMenuBar: newIsDark)
            }
    }
}
