import SwiftUI

@main
struct VitalsApp: App {
    @StateObject private var controller = MonitorController()
    @Environment(\.colorScheme) private var colorScheme

    var body: some Scene {
        MenuBarExtra {
            PopoverRootView(controller: controller)
        } label: {
            Image(
                nsImage: FishMenuBarIcon.render(
                    hasAlert: !controller.activeAlerts.isEmpty,
                    isDarkMenuBar: colorScheme == .dark
                )
            )
        }
        .menuBarExtraStyle(.window)
    }
}
