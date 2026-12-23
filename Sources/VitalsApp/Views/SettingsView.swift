import SwiftUI
import VitalsCore

struct SettingsView: View {
    @ObservedObject var controller: MonitorController
    @ObservedObject var uiState: PopoverUIState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if controller.notificationDenied {
                    notificationBanner
                    HairlineDivider()
                }

                thresholdsSection
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)

                HairlineDivider()

                ignoreListSection
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
            }
        }
    }

    // MARK: - Notification Permission Banner

    private var notificationBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "bell.slash")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(VitalsTheme.alertAccent)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Notifications are disabled")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(VitalsTheme.ink)
                    Text("Enable notifications in System Settings to receive background alerts.")
                        .font(.system(size: 11))
                        .foregroundStyle(VitalsTheme.secondaryInk)
                }
            }

            HStack {
                Spacer()
                Button("Open System Settings") {
                    controller.openNotificationSettings()
                }
                .buttonStyle(VitalsAlertActionButtonStyle())
            }
        }
        .padding(12)
        .background(VitalsTheme.alertSurface)
    }

    // MARK: - Thresholds

    private var thresholdsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            MicroLabel(text: "Alert Thresholds")

            thresholdSlider(
                title: "CPU Usage",
                valueText: String(format: "%.0f%%", controller.settings.thresholds.cpuPercent),
                accent: VitalsTheme.cpuAccent,
                value: Binding(
                    get: { controller.settings.thresholds.cpuPercent },
                    set: { newValue in
                        var updated = controller.settings.thresholds
                        updated.cpuPercent = newValue
                        controller.updateThresholdsInMemory(updated)
                    }
                ),
                range: 10...100,
                step: 5
            )

            thresholdSlider(
                title: "Memory Footprint",
                valueText: String(format: "%.1f GB", controller.settings.thresholds.memoryGB),
                accent: VitalsTheme.memoryAccent,
                value: Binding(
                    get: { controller.settings.thresholds.memoryGB },
                    set: { newValue in
                        var updated = controller.settings.thresholds
                        updated.memoryGB = newValue
                        controller.updateThresholdsInMemory(updated)
                    }
                ),
                range: 0.5...32,
                step: 0.5
            )

            thresholdSlider(
                title: "Energy Score",
                valueText: String(format: "%.0f", controller.settings.thresholds.energyScore),
                accent: VitalsTheme.alertAccent,
                value: Binding(
                    get: { controller.settings.thresholds.energyScore },
                    set: { newValue in
                        var updated = controller.settings.thresholds
                        updated.energyScore = newValue
                        controller.updateThresholdsInMemory(updated)
                    }
                ),
                range: 10...200,
                step: 5
            )

            thresholdSlider(
                title: "Sustained Duration",
                valueText: String(format: "%.0fs", controller.settings.thresholds.sustainedDurationSeconds),
                accent: VitalsTheme.secondaryInk,
                value: Binding(
                    get: { controller.settings.thresholds.sustainedDurationSeconds },
                    set: { newValue in
                        var updated = controller.settings.thresholds
                        updated.sustainedDurationSeconds = newValue
                        controller.updateThresholdsInMemory(updated)
                    }
                ),
                range: 10...180,
                step: 5
            )

            thresholdSlider(
                title: "Alert Cooldown",
                valueText: String(format: "%.0f min", controller.settings.thresholds.cooldownSeconds / 60.0),
                accent: VitalsTheme.secondaryInk,
                value: Binding(
                    get: { controller.settings.thresholds.cooldownSeconds / 60.0 },
                    set: { newMinutes in
                        var updated = controller.settings.thresholds
                        updated.cooldownSeconds = newMinutes * 60.0
                        controller.updateThresholdsInMemory(updated)
                    }
                ),
                range: 1...60,
                step: 1
            )
        }
    }

    private func thresholdSlider(
        title: String,
        valueText: String,
        accent: Color,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(VitalsTheme.ink)
                Spacer()
                Text(valueText)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(accent)
            }

            Slider(
                value: value,
                in: range,
                step: step,
                onEditingChanged: { editing in
                    if !editing {
                        controller.commitSettings()
                    }
                }
            )
            .controlSize(.small)
            .tint(accent)
        }
    }

    // MARK: - Ignore List

    private var ignoreListSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            MicroLabel(text: "Ignore List · \(controller.settings.ignoreRules.count)")

            if controller.settings.ignoreRules.isEmpty {
                Text("No ignored processes. Click Ignore on an alert or process row to mute it.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(VitalsTheme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 8) {
                    ForEach(controller.settings.ignoreRules) { rule in
                        ignoreRuleRow(rule)
                    }
                }
            }
        }
    }

    private func ignoreRuleRow(_ rule: IgnoreRule) -> some View {
        let showArgField = (rule.bundleIdentifier?.isEmpty ?? true)
            || rule.argContains != nil
            || uiState.activeArgFieldRuleIDs.contains(rule.id)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(rule.displayName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(VitalsTheme.ink)
                        .lineLimit(1)

                    Text(ruleSubtitle(rule))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(VitalsTheme.secondaryInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 4)

                Button {
                    uiState.activeArgFieldRuleIDs.remove(rule.id)
                    controller.removeIgnoreRule(id: rule.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(VitalsTheme.secondaryInk)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Remove ignore rule")
            }

            if showArgField {
                HStack(spacing: 6) {
                    Text("arg:")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(VitalsTheme.secondaryInk)
                    TextField(
                        "Match argument substring…",
                        text: Binding(
                            get: { rule.argContains ?? "" },
                            set: { newValue in
                                uiState.activeArgFieldRuleIDs.insert(rule.id)
                                var updated = rule
                                updated.argContains = newValue.isEmpty ? nil : newValue
                                controller.updateIgnoreRule(updated)
                            }
                        )
                    )
                    .onSubmit {
                        var updated = rule
                        let trimmed = (rule.argContains ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        updated.argContains = trimmed.isEmpty ? nil : trimmed
                        controller.updateIgnoreRule(updated)
                    }
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(VitalsTheme.ink)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(VitalsTheme.rowButtonSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(VitalsTheme.hairline, lineWidth: 1)
                    )
                }
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(VitalsTheme.hairline.opacity(0.32))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(VitalsTheme.hairline, lineWidth: 1)
        )
    }

    private func ruleSubtitle(_ rule: IgnoreRule) -> String {
        if let bundleID = rule.bundleIdentifier, !bundleID.isEmpty {
            return bundleID
        }
        if let path = rule.executablePath, !path.isEmpty {
            return path
        }
        if let name = rule.executableName, !name.isEmpty {
            return name
        }
        return "Custom rule"
    }
}
