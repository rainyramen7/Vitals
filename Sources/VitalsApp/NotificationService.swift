import Foundation
import os
import UserNotifications
import VitalsCore

@MainActor
final class NotificationService: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    private nonisolated static let logger = Logger(subsystem: "local.vitals.app", category: "notifications")
    static let categoryIdentifier = "VITALS_ALERT"
    static let quitActionIdentifier = "QUIT"
    static let ignoreActionIdentifier = "IGNORE"
    private nonisolated static let alertEventUserInfoKey = "alertEvent"

    static var isRunningInAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined

    var onQuit: ((AlertEvent) -> Void)?
    var onIgnore: ((AlertEvent) -> Void)?

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    override init() {
        super.init()
        guard Self.isRunningInAppBundle else { return }

        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let quitAction = UNNotificationAction(
            identifier: Self.quitActionIdentifier,
            title: "Quit",
            options: [.destructive]
        )
        let ignoreAction = UNNotificationAction(
            identifier: Self.ignoreActionIdentifier,
            title: "Ignore",
            options: []
        )
        let category = UNNotificationCategory(
            identifier: Self.categoryIdentifier,
            actions: [quitAction, ignoreAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
        refreshAuthorizationStatus()
    }

    func refreshAuthorizationStatus() {
        guard Self.isRunningInAppBundle else { return }
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let status = settings.authorizationStatus
            Task { @MainActor [weak self] in
                self?.authorizationStatus = status
            }
        }
    }

    @discardableResult
    func requestAuthorization() async -> Bool {
        guard Self.isRunningInAppBundle else { return false }
        let center = UNUserNotificationCenter.current()
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            refreshAuthorizationStatus()
            return granted
        } catch {
            Self.logger.error("Failed to request notification authorization: \(error.localizedDescription, privacy: .public)")
            refreshAuthorizationStatus()
            return false
        }
    }

    func sendAlert(_ event: AlertEvent, displayName: String? = nil) {
        guard Self.isRunningInAppBundle else { return }

        let content = UNMutableNotificationContent()
        let resolvedName: String
        if let displayName, !displayName.isEmpty {
            resolvedName = displayName
        } else {
            resolvedName = event.processName
        }
        content.title = "\(resolvedName) · Needs attention"
        content.body = Self.formatBody(for: event)
        content.sound = .default
        content.categoryIdentifier = Self.categoryIdentifier

        do {
            let data = try encoder.encode(event)
            content.userInfo = [Self.alertEventUserInfoKey: data]
        } catch {
            Self.logger.error("Failed to encode alert event: \(error.localizedDescription, privacy: .public)")
        }

        let request = UNNotificationRequest(
            identifier: "vitals.alert.\(event.id.uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                Self.logger.error("Failed to schedule notification: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    static func formatBody(for event: AlertEvent) -> String {
        var parts: [String] = []
        let reasons = Set(event.reasons)

        if reasons.contains(.cpu) || event.cpuPercent >= 1.0 {
            parts.append("\(Int(event.cpuPercent.rounded()))% CPU")
        }
        if reasons.contains(.memory) {
            let gb = Double(event.memoryBytes) / 1_073_741_824.0
            parts.append(String(format: "%.1f GB RAM", gb))
        }
        if reasons.contains(.energy) {
            parts.append("~\(Int(event.estimatedEnergy.rounded())) energy")
        }
        let durationSeconds = max(1, Int(event.breachedDuration.rounded()))
        parts.append("\(durationSeconds)s")

        return parts.joined(separator: " · ")
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let actionIdentifier = response.actionIdentifier
        let userInfo = response.notification.request.content.userInfo
        let eventData = userInfo[Self.alertEventUserInfoKey] as? Data

        if let eventData {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let event: AlertEvent
                do {
                    event = try self.decoder.decode(AlertEvent.self, from: eventData)
                } catch {
                    Self.logger.error("Failed to decode alert event from notification: \(error.localizedDescription, privacy: .public)")
                    return
                }
                switch actionIdentifier {
                case Self.quitActionIdentifier:
                    self.onQuit?(event)
                case Self.ignoreActionIdentifier:
                    self.onIgnore?(event)
                default:
                    break
                }
            }
        }

        completionHandler()
    }
}
