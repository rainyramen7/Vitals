import AppKit
import SwiftUI
import VitalsCore

struct PortsView: View {
    @ObservedObject var controller: MonitorController
    @ObservedObject var uiState: PopoverUIState

    private var filteredPorts: [ListeningPort] {
        let query = uiState.portsSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return controller.ports }

        return controller.ports.filter { port in
            if "\(port.port)".contains(query) { return true }
            if port.processName.lowercased().contains(query) { return true }
            if port.address.lowercased().contains(query) { return true }
            if port.executablePath.lowercased().contains(query) { return true }
            return port.arguments.contains { $0.lowercased().contains(query) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Search
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(VitalsTheme.secondaryInk)
                TextField("Filter by port, process, or args…", text: $uiState.portsSearch)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(VitalsTheme.ink)
                if !uiState.portsSearch.isEmpty {
                    Button {
                        uiState.portsSearch = ""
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
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            HairlineDivider()

            ScrollView {
                LazyVStack(spacing: 0) {
                    if filteredPorts.isEmpty {
                        Text(controller.ports.isEmpty ? "No local listening ports" : "No matching ports")
                            .font(.system(size: 12))
                            .foregroundStyle(VitalsTheme.secondaryInk)
                            .padding(.vertical, 28)
                    } else {
                        ForEach(filteredPorts) { port in
                            portRow(port)
                            HairlineDivider()
                                .padding(.leading, 14)
                        }
                    }
                }
            }
        }
    }

    private func portRow(_ port: ListeningPort) -> some View {
        let matchedProcess = controller.processes.first(where: { $0.snapshot.key == port.processKey })
        let displayName = matchedProcess.flatMap { controller.displayNames[$0.snapshot.key] } ?? port.processName
        let argsString = port.arguments.count > 1 ? port.arguments.dropFirst().joined(separator: " ") : ""
        let canOpenInBrowser = isLocalBrowserBind(port.address)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(":\(port.port)")
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(VitalsTheme.portAccent)

                Text(port.address)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(VitalsTheme.secondaryInk)
                    .lineLimit(1)

                Text(port.isIPv6 ? "IPv6" : "IPv4")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(VitalsTheme.secondaryInk)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(VitalsTheme.hairline)
                    )

                Spacer(minLength: 4)

                Text("PID \(port.pid)")
                    .font(.system(size: 10, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(VitalsTheme.secondaryInk)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(displayName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(VitalsTheme.ink)
                    .lineLimit(1)

                if !argsString.isEmpty {
                    Text(argsString)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(VitalsTheme.secondaryInk)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            HStack(spacing: 5) {
                Button("Copy Port") {
                    copyToPasteboard("\(port.port)")
                }
                .buttonStyle(VitalsRowButtonStyle())

                Button("Copy PID") {
                    copyToPasteboard("\(port.pid)")
                }
                .buttonStyle(VitalsRowButtonStyle())

                if canOpenInBrowser {
                    Button {
                        if let url = URL(string: "http://localhost:\(port.port)") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(VitalsRowButtonStyle())
                    .help("Open http://localhost:\(port.port) in browser")
                }

                Spacer(minLength: 4)

                Button("Quit") {
                    guard let target = matchedProcess else { return }
                    controller.requestTermination(
                        pid: target.snapshot.key.pid,
                        uid: target.snapshot.uid,
                        name: displayName,
                        action: .gracefulQuit,
                        expectedStartTimeNs: target.snapshot.key.startTimeNs
                    )
                }
                .buttonStyle(VitalsRowButtonStyle())
                .disabled(matchedProcess == nil)
                .opacity(matchedProcess == nil ? 0.45 : 1.0)

                Button("Force") {
                    guard let target = matchedProcess else { return }
                    controller.requestTermination(
                        pid: target.snapshot.key.pid,
                        uid: target.snapshot.uid,
                        name: displayName,
                        action: .forceKill,
                        expectedStartTimeNs: target.snapshot.key.startTimeNs
                    )
                }
                .buttonStyle(VitalsRowButtonStyle(isEmphasized: true))
                .disabled(matchedProcess == nil)
                .opacity(matchedProcess == nil ? 0.45 : 1.0)
                .help("Force Kill process")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func isLocalBrowserBind(_ address: String) -> Bool {
        let normalized = address.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized == "127.0.0.1"
            || normalized == "::1"
            || normalized == "0.0.0.0"
            || normalized == "::"
    }

    private func copyToPasteboard(_ value: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
    }
}
