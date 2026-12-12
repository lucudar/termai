import Foundation
import UserNotifications
import UIKit
import TermCore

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
        content.userInfo = ["chatID": session.id.uuidString]
        if status == "Needs your approval", let approval = pendingApproval {
            content.userInfo["approvalID"] = approval.id.uuidString
            let call = approval.call
            let quickAllow = call.map {
                ApprovalQuickActions.allowsQuickAllow(for: $0, projectDirectory: pendingApprovalEnvironment?.directory)
            } ?? false
            content.categoryIdentifier = quickAllow ? ApprovalNotificationCategory.allowDeny : ApprovalNotificationCategory.denyOnly
            if call?.name == "ssh_exec" {
                let command = call?.string("command") ?? approval.summary
                let count = command.components(separatedBy: "\n").count
                content.title = count == 1 ? "Run command?" : "Run \(count) commands?"
                content.body = command.components(separatedBy: "\n").prefix(2).joined(separator: "\n")
            } else if call?.name == "edit_file" || call?.name == "write_file" {
                let name = ((call?.string("path") ?? "file") as NSString).lastPathComponent
                content.title = (call?.name == "edit_file" ? "Edit " : "Write ") + name + "?"
                content.body = String(approval.summary.components(separatedBy: "\n").prefix(2).joined(separator: "\n").prefix(500))
            } else {
                content.title = "Allow this action?"
                content.body = approval.summary.components(separatedBy: "\n").prefix(2).joined(separator: "\n")
            }
        }
        let request = UNNotificationRequest(identifier: "task-" + session.id.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}

/// Categories are registered before the application finishes launching.
enum ApprovalNotificationCategory {
    static let allowDeny = "approval.allow-deny"
    static let denyOnly = "approval.deny-only"
    static let allow = "approval.allow"
    static let deny = "approval.deny"

    static func register() {
        let allowAction = UNNotificationAction(identifier: allow, title: "Allow", options: [.authenticationRequired])
        let denyAction = UNNotificationAction(identifier: deny, title: "Deny", options: [.destructive])
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: allowDeny, actions: [allowAction, denyAction], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: denyOnly, actions: [denyAction], intentIdentifiers: [], options: [])
        ])
    }
}

final class TermAIApplicationDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        ApprovalNotificationCategory.register()
        UNUserNotificationCenter.current().delegate = ApprovalNotificationDelegate.shared
        return true
    }
}

final class ApprovalNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ApprovalNotificationDelegate()
    @MainActor weak var model: AppModel?
    @MainActor var waiting: [(UNNotificationResponse, () -> Void)] = []

    @MainActor func attach(_ model: AppModel) {
        self.model = model
        let queued = waiting
        waiting.removeAll()
        for (response, completion) in queued { receive(response, completion: completion) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            self.receive(response, completion: completionHandler)
        }
    }

    @MainActor private func receive(_ response: UNNotificationResponse, completion: @escaping () -> Void) {
        guard let model else {
            waiting.append((response, completion))
            return
        }
        defer { completion() }
        let info = response.notification.request.content.userInfo
        guard let chatString = info["chatID"] as? String, let chatID = UUID(uuidString: chatString) else { return }
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            if model.session.id != chatID { model.openSession(chatID) }
            // Back to the chat itself: nothing over it.
            model.menuOpen = false
            model.sheet = nil
            return
        }
        guard response.actionIdentifier == ApprovalNotificationCategory.allow || response.actionIdentifier == ApprovalNotificationCategory.deny,
              let approvalString = info["approvalID"] as? String, let approvalID = UUID(uuidString: approvalString) else { return }
        model.resolveNotificationApproval(chatID: chatID, approvalID: approvalID,
                                          allow: response.actionIdentifier == ApprovalNotificationCategory.allow)
    }
}

/// Keep the resumed run alive for a bounded grace period; iOS may still end it earlier.
@MainActor
final class ApprovalBackgroundGrace {
    var identifier: UIBackgroundTaskIdentifier = .invalid

    func begin() {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "Notification approval") { [weak self] in
            self?.end()
        }
        Task { @MainActor [self] in
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            end()
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
