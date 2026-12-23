import SwiftUI
import VitalsCore

enum PopoverRoute: Equatable {
    case dashboard
    case resources
    case ports
    case settings

    var title: String {
        switch self {
        case .dashboard: return "Vitals"
        case .resources: return "Resources"
        case .ports: return "Ports"
        case .settings: return "Settings"
        }
    }
}

enum VitalsFormat {
    static func memoryGB(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 10.0 {
            return String(format: "%.1f GB", gb)
        }
        return String(format: "%.2f GB", gb)
    }

    static func memoryCompact(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 1.0 {
            return String(format: "%.1fG", gb)
        }
        let mb = Double(bytes) / 1_048_576.0
        return String(format: "%.0fM", max(0, mb))
    }

    static func cpuPercent(_ value: Double) -> String {
        if value >= 100.0 {
            return String(format: "%.0f%%", value)
        }
        return String(format: "%.1f%%", max(0, value))
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%dh %dm", hours, minutes)
        }
        if minutes > 0 {
            return String(format: "%dm %ds", minutes, secs)
        }
        return String(format: "%ds", secs)
    }

    static func alertSummary(_ alert: ActiveAlert) -> String {
        var parts: [String] = []
        for reason in alert.reasons {
            switch reason {
            case .cpu:
                parts.append("CPU \(cpuPercent(alert.cpuPercent))")
            case .memory:
                parts.append("Mem \(memoryCompact(alert.memoryBytes))")
            case .energy:
                parts.append(String(format: "Energy %.0f", alert.estimatedEnergy))
            }
        }
        parts.append("for \(duration(alert.breachedDuration))")
        return parts.joined(separator: " · ")
    }

    static func processLabel(name: String, arguments: [String]) -> String {
        guard let firstArg = RuntimeMatcher.extractFirstMeaningfulArg(
            from: arguments,
            executableName: name
        ) else {
            return name
        }
        return "\(name) · \(firstArg)"
    }
}

struct MicroLabel: View {
    let text: String
    var color: Color = VitalsTheme.secondaryInk

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(color)
    }
}

struct HairlineDivider: View {
    var body: some View {
        Rectangle()
            .fill(VitalsTheme.hairline)
            .frame(height: 1)
    }
}

struct VitalsRowButtonStyle: ButtonStyle {
    var isEmphasized: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(isEmphasized ? VitalsTheme.alertAccent : VitalsTheme.ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isEmphasized ? VitalsTheme.alertSurface : VitalsTheme.rowButtonSurface)
                    .opacity(configuration.isPressed ? 0.72 : 1.0)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(
                        isEmphasized ? VitalsTheme.alertBorder : VitalsTheme.rowButtonBorder,
                        lineWidth: 1
                    )
            )
    }
}

struct VitalsAlertActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(VitalsTheme.alertButtonForeground)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(VitalsTheme.alertAccent)
                    .opacity(configuration.isPressed ? 0.80 : 1.0)
            )
    }
}

@MainActor
final class PopoverUIState: ObservableObject {
    @Published var route: PopoverRoute = .dashboard
    @Published var resourcesSearch: String = ""
    @Published var resourcesSort: ProcessSortMode = .cpu
    @Published var expandedProcessKey: ProcessKey?
    @Published var portsSearch: String = ""
    @Published var activeArgFieldRuleIDs: Set<UUID> = []
}

struct PopoverRootView: View {
    @ObservedObject var controller: MonitorController
    @StateObject private var uiState = PopoverUIState()

    private var isSnoozed: Bool {
        guard let until = controller.settings.snoozedUntil else { return false }
        return until > Date()
    }

    private var snoozeLabel: String {
        guard let until = controller.settings.snoozedUntil, until > Date() else {
            return "Snooze"
        }
        if until == .distantFuture {
            return "Paused"
        }
        return "Snoozed"
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                headerView

                HairlineDivider()

                if let errorMessage = controller.lastError {
                    errorBanner(errorMessage)
                    HairlineDivider()
                }

                contentView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                HairlineDivider()

                footerView
            }
            .frame(width: 364, height: 492)
            .background(VitalsTheme.surface)

            if let confirmation = controller.pendingConfirmation {
                confirmationOverlay(confirmation)
            }
        }
        .onAppear {
            controller.setPopoverOpen(true)
        }
        .onDisappear {
            controller.setPopoverOpen(false)
        }
    }

    // MARK: - Header

    private var headerFishTint: Color {
        switch controller.menuBarStatus {
        case .alert: return VitalsTheme.alertAccent
        case .elevated: return VitalsTheme.portAccent
        case .calm, .snoozed: return VitalsTheme.ink
        }
    }

    private var headerView: some View {
        HStack(spacing: 8) {
            if uiState.route == .dashboard {
                FishMarkView(
                    size: 22,
                    tint: headerFishTint,
                    status: controller.menuBarStatus
                )
                Text("Vitals")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(VitalsTheme.ink)

                Spacer()

                Button {
                    controller.refreshNow(scanPorts: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(VitalsTheme.secondaryInk)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Refresh metrics and ports")

                Button {
                    uiState.route = .settings
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(VitalsTheme.secondaryInk)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Settings")
            } else {
                Button {
                    uiState.route = .dashboard
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Vitals")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(VitalsTheme.secondaryInk)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                Text(uiState.route.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(VitalsTheme.ink)

                Spacer()

                // Balance leading back button width
                Button {
                    controller.refreshNow(scanPorts: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(VitalsTheme.secondaryInk)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Refresh")
                .opacity(uiState.route == .settings ? 0 : 1)
                .disabled(uiState.route == .settings)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
    }

    // MARK: - Content

    @ViewBuilder
    private var contentView: some View {
        switch uiState.route {
        case .dashboard:
            DashboardView(controller: controller) { destination in
                uiState.route = destination
            }
        case .resources:
            ResourcesView(controller: controller, uiState: uiState)
        case .ports:
            PortsView(controller: controller, uiState: uiState)
        case .settings:
            SettingsView(controller: controller, uiState: uiState)
        }
    }

    // MARK: - Error Banner

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(VitalsTheme.alertAccent)

            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(VitalsTheme.ink)
                .lineLimit(2)

            Spacer(minLength: 4)

            Button {
                controller.lastError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(VitalsTheme.secondaryInk)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Dismiss message")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(VitalsTheme.alertSurface)
    }

    // MARK: - Footer

    private var footerView: some View {
        HStack(spacing: 12) {
            Menu {
                Button("Off") {
                    controller.setSnooze(nil)
                }
                Button("1 hour") {
                    controller.setSnooze(Date().addingTimeInterval(3600))
                }
                Button("Until tomorrow") {
                    let calendar = Calendar.current
                    let tomorrow = calendar.date(byAdding: .day, value: 1, to: Date()) ?? Date().addingTimeInterval(86400)
                    let startOfTomorrow = calendar.startOfDay(for: tomorrow)
                    controller.setSnooze(calendar.date(byAdding: .hour, value: 9, to: startOfTomorrow) ?? startOfTomorrow)
                }
                Divider()
                Button("Pause alerts") {
                    controller.setSnooze(.distantFuture)
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isSnoozed ? "bell.slash" : "bell")
                        .font(.system(size: 11, weight: .medium))
                    Text(snoozeLabel)
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(isSnoozed ? VitalsTheme.alertAccent : VitalsTheme.secondaryInk)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer()

            Button("Quit Vitals") {
                controller.quitVitals()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(VitalsTheme.secondaryInk)
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
    }

    // MARK: - Inline Confirmation Overlay

    private func confirmationOverlay(_ confirmation: TerminationConfirmation) -> some View {
        let actionTitle = confirmation.action == .forceKill ? "Force Kill" : "Quit"
        let heading = confirmation.action == .forceKill
            ? "Force Kill \(confirmation.name)?"
            : "Quit \(confirmation.name)?"

        return ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture {
                    controller.cancelPendingTermination()
                }

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(VitalsTheme.alertAccent)
                    Text(heading)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(VitalsTheme.ink)
                }

                Text(confirmation.reason)
                    .font(.system(size: 12))
                    .foregroundStyle(VitalsTheme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Text("PID \(confirmation.pid)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(VitalsTheme.secondaryInk)

                    Spacer()

                    Button("Cancel") {
                        controller.cancelPendingTermination()
                    }
                    .buttonStyle(VitalsRowButtonStyle())

                    Button(actionTitle) {
                        controller.confirmPendingTermination()
                    }
                    .buttonStyle(VitalsAlertActionButtonStyle())
                }
            }
            .padding(16)
            .frame(maxWidth: 312)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(VitalsTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(VitalsTheme.alertBorder, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
        }
    }
}
