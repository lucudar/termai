import Foundation
import TermCore

@MainActor
extension AppModel {
    var promptHost: String { activeHost?.name ?? "iphone" }
    var promptFolder: String {
        guard let host = activeHost else { return "~" }
        let path = host.workingDirectory ?? "~"
        let home = "/home/" + host.username
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    /// Includes edited connection details, so a new server cannot inherit the old status.
    var homePlaceKey: String {
        guard let host = activeHost else { return "local" }
        return approvalSelectionKey(for: host)
    }
    var homeGitStatus: GitFileStatus? { homeGitStatuses[homePlaceKey] }
    var placeAvailable: Bool {
        guard let host = activeHost else { return true }
        if isDemoMode { return homePlaceAvailable[homePlaceKey] == true }
        return homePlaceAvailable[homePlaceKey] == true && connectionHostID == host.id
            && connectionAddress == host.address && connection?.isConnected == true
    }

    func refreshHomeMetadata() async {
        let key = homePlaceKey
        guard !isDemoMode, activeHost != nil, !isRunning, !terminalRunning,
              !homeProbes.contains(key),
              Date().timeIntervalSince(homeProbeDates[key] ?? .distantPast) > 60 else { return }
        homeProbes.insert(key)
        defer { homeProbes.remove(key); homeProbeDates[key] = Date() }
        do {
            let context = try await browserContext(quiet: true)
            guard let remote = context.files.remote else { return }
            homePlaceAvailable[key] = true
            homeGitStatuses[key] = try await GitFileStatus.read(shell: remote.shell, directory: context.environment.directory)
        } catch {
            // Missing Git/a project directory is not evidence that an established SSH link is offline.
            homePlaceAvailable[key] = key == homePlaceKey && connectionHostID == activeHost?.id
                && connectionAddress == activeHost?.address && connection?.isConnected == true
            homeGitStatuses[key] = nil
        }
    }

    var shortPermissionSummary: String {
        if settings.approvalMode == .auto || alwaysAllow { return "Bypass" }
        let count = activeApprovalRules.count
        return count == 0 ? "Ask first" : "Ask · \(count) rules"
    }

    func removeQueuedMessage(at index: Int) {
        guard queuedMessages.indices.contains(index), queuedTranscriptIDs.indices.contains(index) else { return }
        let id = queuedTranscriptIDs.remove(at: index)
        queuedMessages.remove(at: index)
        session.transcript.removeAll { $0.id == id }
        saveSessionNow()
    }

    func loadActivityDemo() {
        isRunning = true
        runStart = Date().addingTimeInterval(-14)
        session.transcript.removeAll { $0.kind == .assistant || ($0.title?.contains("systemctl restart") == true) }
        if let index = session.transcript.firstIndex(where: { $0.isPlan }) {
            session.transcript[index].text = Plan.render([
                PlanStep("Read the service log", .completed), PlanStep("Find the failing code", .completed),
                PlanStep("Fix it and restart", .inProgress)])
        }
        if let index = session.transcript.lastIndex(where: { $0.kind == .tool && !$0.isPlan }) {
            session.transcript[index].status = .running
        }
    }
}
