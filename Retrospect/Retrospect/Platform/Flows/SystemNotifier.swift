//
//  SystemNotifier.swift
//  `Flows.Notifying` on the system's notification centre: the permission as iOS says it, the one ask, and a local
//  notification now or after a few seconds. The words are the callback's; nothing here logs them.
//
import Foundation
import UserNotifications

@MainActor
final class SystemNotifier: Flows.Notifying {
    private var center: UNUserNotificationCenter {
        .current()
    }

    func permission() async -> Flows.NotificationPermission {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notDetermined
        case .authorized, .provisional, .ephemeral: .granted
        case .denied: .denied
        @unknown default: .denied
        }
    }

    @discardableResult
    func requestPermission() async -> Bool {
        let granted = try? await center.requestAuthorization(options: [.alert, .sound])
        return granted ?? false
    }

    func schedule(id: String, title: String, body: String, after: TimeInterval?) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = after.map { UNTimeIntervalNotificationTrigger(timeInterval: max($0, 1), repeats: false) }
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}
