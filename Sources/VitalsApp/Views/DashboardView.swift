import SwiftUI
import VitalsCore

struct DashboardView: View {
    @ObservedObject var controller: MonitorController
    let onNavigate: (PopoverRoute) -> Void

    private var memoryFraction: Double {
        guard controller.hostMetrics.memoryTotalBytes > 0 else { return 0 }
        return min(1.0, Double(controller.hostMetrics.memoryUsedBytes) / Double(controller.hostMetrics.memoryTotalBytes))
    }

    private var cpuFraction: Double {
        min(1.0, max(0.0, controller.hostMetrics.cpuPercent / 100.0))
    }

    private var topPorts: [ListeningPort] {
        Array(controller.ports.prefix(3))
    }

    private var topProcesses: [ProcessMetrics] {
        let sorted = controller.processes.sorted { lhs, rhs in
            if lhs.cpuPercent != rhs.cpuPercent {
                return lhs.cpuPercent > rhs.cpuPercent
            }
            return lhs.memoryBytes > rhs.memoryBytes
        }
        return Array(sorted.prefix(3))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                metricStrip

                HairlineDivider()

                attentionSection
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)

                HairlineDivider()

                portsSection
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)

                HairlineDivider()

                topProcessesSection
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
            }
        }
    }

    // MARK: - 3-Column Metric Strip

    private var metricStrip: some View {
        HStack(spacing: 0) {
            // CPU
            VStack(alignment: .leading, spacing: 5) {
                MicroLabel(text: "CPU")
                Text(VitalsFormat.cpuPercent(controller.hostMetrics.cpuPercent))
                    .font(.system(size: 19, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(VitalsTheme.ink)
                metricBar(fraction: cpuFraction, color: VitalsTheme.cpuAccent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            verticalHairline

            // Memory
            VStack(alignment: .leading, spacing: 5) {
                MicroLabel(text: "Memory")
                Text(String(format: "%.1f GB", Double(controller.hostMetrics.memoryUsedBytes) / 1_073_741_824.0))
                    .font(.system(size: 19, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(VitalsTheme.ink)
                metricBar(fraction: memoryFraction, color: VitalsTheme.memoryAccent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            verticalHairline

            // Alerts
            let alertCount = controller.activeAlerts.count
            VStack(alignment: .leading, spacing: 5) {
                MicroLabel(text: "Alerts")
                Text("\(alertCount)")
                    .font(.system(size: 19, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(alertCount > 0 ? VitalsTheme.alertAccent : VitalsTheme.secondaryInk)
                Text(alertCount == 0 ? "Quiet" : "Active")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(alertCount > 0 ? VitalsTheme.alertAccent : VitalsTheme.secondaryInk)
            }
            .frame(width: 82, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var verticalHairline: some View {
        Rectangle()
            .fill(VitalsTheme.hairline)
            .frame(width: 1)
    }

    private func metricBar(fraction: Double, color: Color) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(VitalsTheme.hairline)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color)
                    .frame(width: max(2, proxy.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 3.5)
    }

    // MARK: - Attention Section

    private var attentionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            MicroLabel(text: "Attention")

            if controller.activeAlerts.isEmpty {
                HStack(spacing: 8) {
                    FishMarkView(size: 18, tint: VitalsTheme.secondaryInk)
                    Text("Everything running quietly")
                        .font(.system(size: 12))
                        .foregroundStyle(VitalsTheme.secondaryInk)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            VitalsTheme.hairline,
                            style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                        )
                )
            } else {
                VStack(spacing: 8) {
                    ForEach(controller.activeAlerts) { alert in
                        alertCard(alert)
                    }
                }
            }
        }
    }

    private func alertCard(_ alert: ActiveAlert) -> some View {
        let displayName = controller.displayNames[alert.processKey] ?? alert.processName
        let matchedProcess = controller.processes.first(where: { $0.snapshot.key == alert.processKey })

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(VitalsTheme.ink)
                        .lineLimit(1)

                    Text(VitalsFormat.alertSummary(alert))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(VitalsTheme.alertAccent)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button {
                    controller.dismissAlert(processKey: alert.processKey)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(VitalsTheme.secondaryInk)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Dismiss alert")
            }

            HStack(spacing: 6) {
                Spacer()

                Button("Ignore") {
                    controller.ignoreProcess(key: alert.processKey)
                }
                .buttonStyle(VitalsRowButtonStyle())

                Button("Quit") {
                    guard let target = matchedProcess else { return }
                    controller.requestTermination(
                        pid: target.snapshot.key.pid,
                        uid: target.snapshot.uid,
                        name: displayName,
                        action: .gracefulQuit
                    )
                }
                .buttonStyle(VitalsAlertActionButtonStyle())
                .disabled(matchedProcess == nil)
                .opacity(matchedProcess == nil ? 0.5 : 1.0)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(VitalsTheme.alertSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(VitalsTheme.alertBorder, lineWidth: 1)
        )
    }

    // MARK: - Ports Section

    private var portsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                MicroLabel(text: "Ports · \(controller.ports.count)")
                Spacer()
                Button {
                    onNavigate(.ports)
                } label: {
                    HStack(spacing: 2) {
                        Text("All")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(VitalsTheme.secondaryInk)
                }
                .buttonStyle(.plain)
            }

            if topPorts.isEmpty {
                Text("No local listening ports")
                    .font(.system(size: 11.5))
                    .foregroundStyle(VitalsTheme.secondaryInk)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 6) {
                    ForEach(topPorts) { port in
                        portRow(port)
                    }
                }
            }
        }
    }

    private func portRow(_ port: ListeningPort) -> some View {
        let matchedProcess = controller.processes.first(where: { $0.snapshot.key.pid == port.pid })
        let label = VitalsFormat.processLabel(name: port.processName, arguments: port.arguments)

        return HStack(spacing: 8) {
            Text(":\(port.port)")
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(VitalsTheme.portAccent)
                .frame(width: 48, alignment: .leading)

            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(VitalsTheme.ink)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            Button("Quit") {
                guard let target = matchedProcess else { return }
                let displayName = controller.displayNames[target.snapshot.key] ?? port.processName
                controller.requestTermination(
                    pid: target.snapshot.key.pid,
                    uid: target.snapshot.uid,
                    name: displayName,
                    action: .gracefulQuit
                )
            }
            .buttonStyle(VitalsRowButtonStyle())
            .disabled(matchedProcess == nil)
            .opacity(matchedProcess == nil ? 0.45 : 1.0)
        }
        .padding(.vertical, 1)
    }

    // MARK: - Top Processes Section

    private var topProcessesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                MicroLabel(text: "Top Processes")
                Spacer()
                Button {
                    onNavigate(.resources)
                } label: {
                    HStack(spacing: 2) {
                        Text("All")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(VitalsTheme.secondaryInk)
                }
                .buttonStyle(.plain)
            }

            if topProcesses.isEmpty {
                Text("Sampling processes…")
                    .font(.system(size: 11.5))
                    .foregroundStyle(VitalsTheme.secondaryInk)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 7) {
                    ForEach(topProcesses, id: \.snapshot.key) { process in
                        processRow(process)
                    }
                }
            }
        }
    }

    private func processRow(_ process: ProcessMetrics) -> some View {
        let name = controller.displayNames[process.snapshot.key] ?? process.snapshot.name

        return HStack(spacing: 8) {
            Text(name)
                .font(.system(size: 12))
                .foregroundStyle(VitalsTheme.ink)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            Text(VitalsFormat.cpuPercent(process.cpuPercent))
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(VitalsTheme.cpuAccent)
                .frame(width: 48, alignment: .trailing)

            Text(VitalsFormat.memoryCompact(process.memoryBytes))
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(VitalsTheme.secondaryInk)
                .frame(width: 46, alignment: .trailing)
        }
    }
}
