import Foundation
import TermCore
import TermSSH
import UIKit

struct GatewayStatus {
    let checkedAt: Date
    let count: Int?
    let milliseconds: Int?
}

@MainActor
extension AppModel {
    /// Settings uses the same discovery call as the picker, bounded to eight seconds total.
    /// Keep both successes and failures for five minutes; never probe demo endpoints.
    func refreshSettingsStatus() {
        guard !isDemoMode else { return }
        for profile in profiles {
            if let cached = gatewayStatuses[profile.id], Date().timeIntervalSince(cached.checkedAt) < 300 { continue }
            refreshModels(for: profile.id, quiet: true)
        }
        connectionRevision += 1
    }

    nonisolated static func gatewayModels(_ profile: Profile, apiKey: String) async throws -> [String] {
        try await withThrowingTaskGroup(of: [String].self) { group in
            group.addTask {
                try await OpenAIClient().listModels(baseURL: profile.baseURL, apiKey: apiKey,
                    authScheme: profile.auth, headers: profile.extraHeaders, format: profile.format, timeout: 8)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: 8_000_000_000)
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            return try await group.next() ?? []
        }
    }

    func gatewayDetail(_ profile: Profile) -> String {
        if let result = gatewayStatuses[profile.id] {
            if let count = result.count, let ms = result.milliseconds { return "\(count) models · \(ms) ms" }
            return "Unavailable · check connection"
        }
        return gatewayChecks.contains(profile.id) ? "Checking…" : "Configured · status unknown"
    }

    func environmentConnected(_ host: SSHHost) -> Bool {
        _ = connectionRevision
        if isDemoMode { return host.id == hosts.first?.id }
        return connectionHostID == host.id && connectionAddress == host.address && connection?.isConnected == true
    }

    func environmentDetail(_ host: SSHHost) -> String {
        if environmentConnected(host) { return host.address + " · connected" }
        if let seen = host.lastConnectedAt { return "offline · seen " + seen.formatted(.relative(presentation: .numeric)) }
        return "offline · not connected yet"
    }

    func loadSettingsRulesDemo() {
        guard isDemoMode, let host = activeHost else { return }
        let environment = ApprovalEnvironment(identity: "demo-web1", directory: "~/app", label: host.name)
        approvalEnvironments[approvalSelectionKey(for: host)] = environment
        approvalRules[session.id] = [
            ScopedApprovalRule(rule: ApprovalRule(kind: .command, value: "git status"), environment: environment),
            ScopedApprovalRule(rule: ApprovalRule(kind: .edits, value: "~/app"), environment: environment)
        ]
        gatewayStatuses[profiles[0].id] = GatewayStatus(checkedAt: Date(), count: 48, milliseconds: 182)
        hosts.append(SSHHost(name: "nas", host: "10.0.0.20", username: "home",
                             lastConnectedAt: Date().addingTimeInterval(-2 * 86_400)))
    }
}
