import Foundation
import TermCore
import TermSSH

struct BrowserContext: Sendable {
    var files: AgentFiles
    var environment: ChangeEnvironment
}

@MainActor
extension AppModel {
    var browserKey: String { (activeHost?.id.uuidString ?? "local") + "|" + (activeHost?.workingDirectory ?? "") }
    var browserHasFolder: Bool { activeHost == nil || !(activeHost?.workingDirectory ?? "").isEmpty }

    func browserContext(quiet: Bool = false) async throws -> BrowserContext {
        guard !isDemoMode else { throw UserFacingError(message: "Demo mode never connects to hosts") }
        guard let host = activeHost else {
            return BrowserContext(files: AgentFiles(workspace: workspace), environment: ChangeEnvironment(
                identity: "this iPhone", directory: workspace.resolvingSymlinksInPath().path, label: "This iPhone"))
        }
        guard let folder = host.workingDirectory, !folder.isEmpty else {
            throw UserFacingError(message: "No folder open. Open a project folder first.")
        }
        let shell: TermSSH.SSHConnection
        do { shell = try await connect(to: host, quiet: quiet) }
        catch { throw UserFacingError(message: "Connection failed: " + error.localizedDescription) }
        let output = TextBuffer(limit: 16_000)
        let code = try await shell.run(command: "cd \(Self.remoteProjectPath(folder)) && pwd -P", timeout: 30) { output.append($0) }
        let canonical = output.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code == 0, canonical.hasPrefix("/"), !canonical.contains("\n"), !canonical.contains("\r") else {
            throw UserFacingError(message: "Folder missing or permission denied: \(folder)")
        }
        return BrowserContext(files: AgentFiles(workspace: workspace, remote: RemoteFiles(shell: shell, root: canonical)),
            environment: ChangeEnvironment(identity: "\(host.id)|\(host.address)|\(shell.hostKey)", directory: canonical, label: host.name))
    }

    func askAboutFile(path: String, text: String) {
        attachments.append(PendingAttachment(name: path, kind: .text(text)))
        tab = .chat
    }

    func openFileInTerminal(path: String, context: BrowserContext?) {
        guard !terminalRunning else { return }
        if isDemoMode { tab = .terminal; return }
        if let context, context.files.remote != nil {
            guard let host = activeHost, context.environment.identity.hasPrefix("\(host.id)|\(host.address)|") else { return }
            terminalDirectories[terminalKey] = (context.environment.directory + "/" + path as NSString).deletingLastPathComponent
        } else {
            guard activeHost == nil else { return }
            terminalDirectories["local"] = (path as NSString).deletingLastPathComponent
        }
        tab = .terminal
    }
}
