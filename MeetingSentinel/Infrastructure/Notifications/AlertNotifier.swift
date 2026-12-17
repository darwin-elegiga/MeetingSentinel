import AppKit
import Observation
import OSLog
import SentinelCore
import UserNotifications

/// Every alert becomes a push notification with the alarm tone. Insistent ones (from the
/// level chosen in settings) also repeat the tone and show a large panel until dismissed.
@MainActor
@Observable
final class AlertNotifier: NSObject, UNUserNotificationCenterDelegate {
    enum Permission: Equatable {
        case unknown
        case allowed
        case denied
    }

    private(set) var permission: Permission = .unknown
    /// Called when the user clicks a notification.
    var onOpen: (() -> Void)?

    let alarm = AlarmPresenter()
    private let center = UNUserNotificationCenter.current()
    private let logger = Logger(subsystem: "dev.meetingsentinel", category: "notifications")

    override init() {
        super.init()
        center.delegate = self
    }

    func requestPermission() async {
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            permission = granted ? .allowed : .denied
        } catch {
            permission = .denied
            logger.error("Notification permission failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func refreshPermission() async {
        let status = await center.notificationSettings().authorizationStatus
        permission = switch status {
        case .authorized, .provisional: .allowed
        case .denied: .denied
        default: .unknown
        }
    }

    func notify(_ detection: Detection, alarmSound: Bool, insistent: Bool) {
        let content = UNMutableNotificationContent()
        content.title = detection.title
        content.subtitle = [detection.level.displayName, detection.speaker].compactMap(\.self).joined(separator: " · ")
        content.body = String(detection.lineText.prefix(240))
        content.threadIdentifier = detection.dedupeKey
        content.interruptionLevel = .active
        // The app plays the alarm itself (louder and longer than a notification sound).
        if !alarmSound { content.sound = .default }
        let request = UNNotificationRequest(identifier: detection.id.uuidString, content: content, trigger: nil)
        center.add(request) { [logger] error in
            if let error { logger.error("Notification failed: \(error.localizedDescription, privacy: .public)") }
        }
        if alarmSound { alarm.ring(detection, insistent: insistent) }
        if insistent, !NSApp.isActive {
            NSApp.requestUserAttention(.criticalRequest)
        }
    }

    func sendTest(level: AlertLevel, alarmSound: Bool, insistent: Bool) {
        notify(Detection(source: .semantic(.directedAtUser), title: "Prueba de Meeting Sentinel",
                         detail: "Prueba", level: level, lineID: UUID(),
                         lineText: "Así se verá un aviso durante una reunión.", speaker: "Hablante 1", date: .now),
               alarmSound: alarmSound, insistent: insistent)
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run {
            alarm.dismiss()
            NSApp.activate()
            onOpen?()
        }
    }
}
