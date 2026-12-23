import SwiftUI

struct PopoverRootView: View {
    @ObservedObject var controller: MonitorController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                FishMarkView(size: 22, tint: VitalsTheme.ink)
                Text("Vitals")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(VitalsTheme.ink)
                Spacer()
                Text(String(format: "%.0f%% CPU", controller.hostMetrics.cpuPercent))
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(VitalsTheme.cpuAccent)
            }

            Divider()
                .overlay(VitalsTheme.hairline)

            Text("\(controller.processes.count) processes · \(controller.ports.count) ports")
                .font(.system(size: 12))
                .foregroundStyle(VitalsTheme.secondaryInk)

            HStack {
                Spacer()
                Button("Quit Vitals") {
                    controller.quitVitals()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(VitalsTheme.secondaryInk)
            }
        }
        .padding(14)
        .frame(width: 364)
        .background(VitalsTheme.surface)
        .onAppear {
            controller.setPopoverOpen(true)
        }
        .onDisappear {
            controller.setPopoverOpen(false)
        }
    }
}
