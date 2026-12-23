import SwiftUI

@main
struct VitalsApp: App {
    @StateObject private var controller = MonitorController()
    @Environment(\.colorScheme) private var colorScheme

    var body: some Scene {
        MenuBarExtra {
            PopoverRootView(controller: controller)
        } label: {
            MenuBarIconLabel(hasAlert: controller.hasActiveAlert, isDarkMenuBar: colorScheme == .dark)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarIconLabel: View, Equatable {
    let hasAlert: Bool
    let isDarkMenuBar: Bool

    var body: some View {
        Image(nsImage: FishMenuBarIcon.render(hasAlert: hasAlert, isDarkMenuBar: isDarkMenuBar))
    }
}
