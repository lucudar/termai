import Foundation
import TermCore

@MainActor
extension AppModel {
    /// The exact pending request must still belong to this chat. Stale alerts never resolve a new card.
    func resolveNotificationApproval(chatID: UUID, approvalID: UUID, allow: Bool) {
        guard session.id == chatID, let approval = pendingApproval, approval.id == approvalID else { return }
        if allow {
            guard let call = approval.call,
                  ApprovalQuickActions.allowsQuickAllow(for: call, projectDirectory: pendingApprovalEnvironment?.directory) else { return }
        }
        let grace = ApprovalBackgroundGrace()
        grace.begin()
        resolveApproval(allow ? .allow : .deny)
    }

    /// Includes both the saved host identity and the verified server key; editing a host cannot reuse
    /// another server's permissions. The raw folder selects a cache entry, not a permission boundary.
    func approvalSelectionKey(for host: SSHHost, hostKey: String? = nil) -> String {
        "\(host.id)|\(host.address)|\(hostKey ?? host.trustedHostKey ?? "unverified")|\(host.workingDirectory ?? "~")"
    }

    var currentApprovalEnvironment: ApprovalEnvironment? {
        if let host = activeHost { return approvalEnvironments[approvalSelectionKey(for: host)] }
        return ApprovalEnvironment(identity: "this iPhone", directory: workspace.resolvingSymlinksInPath().path,
                                   label: "this iPhone")
    }

    /// The UI's list for this chat and current environment. Other environments' rules stay inactive.
    var activeApprovalRules: [ScopedApprovalRule] {
        guard let environment = currentApprovalEnvironment else { return [] }
        return (approvalRules[session.id] ?? []).filter { $0.environment == environment }
    }

    func revokeApprovalRule(id: UUID) {
        approvalRules[session.id]?.removeAll { $0.id == id }
    }

    /// Revoke every scoped rule in this chat, including currently inactive environments.
    func revokeAllApprovalRules() {
        approvalRules[session.id] = []
        alwaysAllow = false
    }

    var permissionSummary: String {
        if settings.approvalMode == .auto || alwaysAllow { return "Bypassing permissions" }
        let count = activeApprovalRules.count
        return count == 0 ? "Asking before acting" : "Asking except for \(count) standing rule\(count == 1 ? "" : "s")"
    }
}
