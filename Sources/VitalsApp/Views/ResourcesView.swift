import AppKit
import SwiftUI
import VitalsCore

enum ProcessSortMode: String, CaseIterable, Identifiable {
    case cpu = "CPU"
    case memory = "Memory"
    case energy = "Energy"

    var id: String { rawValue }
}

struct ResourcesView: View {
    @ObservedObject var controller: MonitorController
    @ObservedObject var uiState: PopoverUIState

    private var filteredProcesses: [ProcessMetrics] {
        let query = uiState.resourcesSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = controller.processes.filter { item in
            guard !query.isEmpty else { return true }
            let displayName = (controller.displayNames[item.snapshot.key] ?? item.snapshot.name).lowercased()
            if displayName.contains(query) { return true }
            if item.snapshot.name.lowercased().contains(query) { return true }
            if item.snapshot.executablePath.lowercased().contains(query) { return true }
            if "\(item.snapshot.key.pid)".contains(query) { return true }
            return item.snapshot.arguments.contains { $0.lowercased().contains(query) }
        }

        return filtered.sorted { lhs, rhs in
            switch uiState.resourcesSort {
            case .cpu:
                if lhs.cpuPercent != rhs.cpuPercent { return lhs.cpuPercent > rhs.cpuPercent }
                return lhs.memoryBytes > rhs.memoryBytes
            case .memory:
                if lhs.memoryBytes != rhs.memoryBytes { return lhs.memoryBytes > rhs.memoryBytes }
                return lhs.cpuPercent > rhs.cpuPercent
            case .energy:
                if lhs.estimatedEnergy != rhs.estimatedEnergy { return lhs.estimatedEnergy > rhs.estimatedEnergy }
                return lhs.cpuPercent > rhs.cpuPercent
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Controls
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(VitalsTheme.secondaryInk)
                    TextField("Search processes…", text: $uiState.resourcesSearch)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(VitalsTheme.ink)
                    if !uiState.resourcesSearch.isEmpty {
                        Button {
                            uiState.resourcesSearch = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(VitalsTheme.secondaryInk)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(VitalsTheme.rowButtonSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(VitalsTheme.hairline, lineWidth: 1)
                )

                Picker("Sort by", selection: $uiState.resourcesSort) {
                    ForEach(ProcessSortMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            HairlineDivider()

            // List
            ScrollView {
                LazyVStack(spacing: 0) {
                    if filteredProcesses.isEmpty {
                        Text("No matching processes")
                            .font(.system(size: 12))
                            .foregroundStyle(VitalsTheme.secondaryInk)
                            .padding(.vertical, 28)
                    } else {
                        ForEach(filteredProcesses, id: \.snapshot.key) { process in
                            processRow(process)
                                .onAppear {
                                    controller.loadIconIfNeeded(for: process.snapshot.key)
                                }
                            HairlineDivider()
                                .padding(.leading, 14)
                        }
                    }
                }
            }
        }
    }

    private func processRow(_ process: ProcessMetrics) -> some View {
        let key = process.snapshot.key
        let name = controller.displayNames[key] ?? process.snapshot.name
        let isExpanded = uiState.expandedProcessKey == key
        let icon = controller.appIcons[key]

        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.14)) {
                    uiState.expandedProcessKey = isExpanded ? nil : key
                }
            } label: {
                HStack(spacing: 8) {
                    if let icon {
                        Image(nsImage: icon)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 18, height: 18)
                    } else {
                        Image(systemName: "gearshape.2")
                            .font(.system(size: 12))
                            .foregroundStyle(VitalsTheme.secondaryInk)
                            .frame(width: 18, height: 18)
                    }

                    Text(name)
                        .font(.system(size: 12, weight: isExpanded ? .semibold : .regular))
                        .foregroundStyle(VitalsTheme.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 6)

                    switch uiState.resourcesSort {
                    case .cpu:
                        Text(VitalsFormat.cpuPercent(process.cpuPercent))
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(VitalsTheme.cpuAccent)
                            .frame(width: 48, alignment: .trailing)
                        Text(VitalsFormat.memoryCompact(process.memoryBytes))
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(VitalsTheme.secondaryInk)
                            .frame(width: 42, alignment: .trailing)
                    case .memory:
                        Text(VitalsFormat.memoryCompact(process.memoryBytes))
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(VitalsTheme.memoryAccent)
                            .frame(width: 48, alignment: .trailing)
                        Text(VitalsFormat.cpuPercent(process.cpuPercent))
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(VitalsTheme.secondaryInk)
                            .frame(width: 42, alignment: .trailing)
                    case .energy:
                        Text(String(format: "%.0f", process.estimatedEnergy))
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(VitalsTheme.alertAccent)
                            .frame(width: 42, alignment: .trailing)
                            .help("Estimated energy impact from proc_pid_rusage")
                        Text(VitalsFormat.cpuPercent(process.cpuPercent))
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(VitalsTheme.secondaryInk)
                            .frame(width: 44, alignment: .trailing)
                    }

                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(VitalsTheme.secondaryInk)
                        .frame(width: 10)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        detailStat(label: "PID", value: "\(key.pid)")
                        detailStat(label: "CPU", value: VitalsFormat.cpuPercent(process.cpuPercent))
                        detailStat(label: "MEM", value: VitalsFormat.memoryGB(process.memoryBytes))
                        detailStat(
                            label: "ENERGY",
                            value: String(format: "%.0f", process.estimatedEnergy)
                        )
                        .help("Estimated energy score computed from proc_pid_rusage (CPU time, wakeups, disk I/O).")
                    }

                    if !process.snapshot.executablePath.isEmpty {
                        Text(process.snapshot.executablePath)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(VitalsTheme.secondaryInk)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }

                    if process.snapshot.arguments.count > 1 {
                        Text(process.snapshot.arguments.dropFirst().joined(separator: " "))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(VitalsTheme.secondaryInk.opacity(0.85))
                            .lineLimit(2)
                            .truncationMode(.tail)
                            .textSelection(.enabled)
                    }

                    HStack(spacing: 6) {
                        Button("Ignore") {
                            controller.ignoreProcess(key: key)
                        }
                        .buttonStyle(VitalsRowButtonStyle())

                        Spacer()

                        Button("Quit") {
                            controller.requestTermination(
                                pid: key.pid,
                                uid: process.snapshot.uid,
                                name: name,
                                action: .gracefulQuit,
                                expectedStartTimeNs: key.startTimeNs
                            )
                        }
                        .buttonStyle(VitalsRowButtonStyle())

                        Button("Force Kill") {
                            controller.requestTermination(
                                pid: key.pid,
                                uid: process.snapshot.uid,
                                name: name,
                                action: .forceKill,
                                expectedStartTimeNs: key.startTimeNs
                            )
                        }
                        .buttonStyle(VitalsRowButtonStyle(isEmphasized: true))
                    }
                    .padding(.top, 2)
                }
                .padding(.leading, 26)
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(isExpanded ? VitalsTheme.hairline.opacity(0.35) : Color.clear)
    }

    private func detailStat(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 8.5, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(VitalsTheme.secondaryInk)
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(VitalsTheme.ink)
        }
    }
}
