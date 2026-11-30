import Foundation
import UserNotifications
import UIKit

@MainActor
extension AppModel {
    func setTaskNotifications(_ enabled: Bool) {
        guard !notificationPermissionPending else { return }
        guard !isDemoMode else {
            update { $0.notificationsEnabled = enabled }
            return
        }
        guard enabled else {
            update { $0.notificationsEnabled = false }
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
            return
        }
        notificationPermissionPending = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.notificationPermissionPending = false }
            do {
                let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                self.update { $0.notificationsEnabled = granted }
                if !granted { self.notificationMessage = "Notifications are off. Allow notifications for TermAI in iOS Settings to be notified when a task finishes or needs approval." }
            } catch {
                self.update { $0.notificationsEnabled = false }
                self.notificationMessage = "Could not enable notifications: " + error.localizedDescription
            }
        }
    }

    /// Local only: iOS may suspend a run after its existing background grace expires.
    /// No push capability or background-execution entitlement is implied by this setting.
    func postTaskNotification(_ status: String) {
        guard !isDemoMode, settings.notificationsEnabled == true,
              UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = String(session.title.prefix(80))
        content.body = status
        content.sound = .default
        // Without a custom notification delegate, tapping opens the app normally.
        let request = UNNotificationRequest(identifier: "task-" + session.id.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}
