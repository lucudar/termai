import Foundation
import TermCore

@MainActor
extension AppModel {
    var changedFiles: [FileChange] { FileChange.consolidated(fileChanges) }

    func refreshChanges() {
        changesOutput = nil
        fileChanges = storage.loadChanges(sessionID: session.id)
        showStorageWarnings()
    }

    func recordChange(_ change: FileChange) {
        var saved = storage.loadChanges(sessionID: change.sessionID)
        saved.append(change)
        storage.saveChanges(saved, sessionID: change.sessionID)
        if session.id == change.sessionID { fileChanges = saved }
    }

    func noteRevert(_ text: String) {
        info(text)
        session.messages.append(ChatMessage(role: .user, content: text))
        saveSessionNow()
    }

    /// Reconnect only to the exact saved server and key, even if the selected environment has changed.
    func filesForUndo(_ environment: ChangeEnvironment) async throws -> AgentFiles {
        guard !isDemoMode else { throw UserFacingError(message: "Demo changes cannot modify files") }
        if environment.identity == "this iPhone" {
            guard environment.directory == workspace.resolvingSymlinksInPath().path else {
                throw UserFacingError(message: "The workspace has moved; undo stopped")
            }
            return AgentFiles(workspace: workspace)
        }
        guard let host = hosts.first(where: { environment.identity.hasPrefix("\($0.id)|\($0.address)|") }) else {
            throw UserFacingError(message: "Original SSH environment no longer exists")
        }
        let shell = try await connect(to: host)
        guard environment.identity == "\(host.id)|\(host.address)|\(shell.hostKey)" else {
            throw UserFacingError(message: "Server identity changed; undo stopped")
        }
        return AgentFiles(workspace: workspace, remote: RemoteFiles(shell: shell, root: environment.directory))
    }

    func undoChanges(all: Bool) async {
        guard !isDemoMode else { changesOutput = "Demo only: no files were changed."; return }
        guard !isRunning, !changesBusy, let last = fileChanges.last else { return }
        changesBusy = true
        defer { changesBusy = false }
        changesOutput = nil
        let sessionID = session.id
        let selected = all ? fileChanges : fileChanges.filter { $0.turnID == last.turnID }
        var failure: String?
        do {
            try await ChangeUndo.undoAll(changes: selected, files: { [weak self] environment in
                guard let self else { throw UserFacingError(message: "Chat closed") }
                return try await self.filesForUndo(environment)
            }, didRestore: { [weak self] id in
                await self?.acknowledgeUndo(id, sessionID: sessionID)
            })
        } catch { failure = error.localizedDescription }
        let restored = selected.filter { original in !fileChanges.contains { $0.id == original.id } }
        if !restored.isEmpty {
            let count = Set(restored.map { $0.environment.identity + "|" + $0.environment.directory + "|" + $0.path }).count
            noteRevert("User reverted \(restored.count) file change(s) in \(max(count, 1)) file(s) using \(all ? "Undo all" : "Undo last turn"). The files on disk now reflect these reversions; re-read them before editing.")
        }
        let unavailable = selected.filter { !$0.canUndo }.count
        changesOutput = (failure ?? "Reverted \(restored.count) file change(s).") +
            (unavailable == 0 ? "" : "\nSkipped \(unavailable) change(s) without an undo snapshot.")
    }

    func acknowledgeUndo(_ id: UUID, sessionID: UUID) {
        var saved = storage.loadChanges(sessionID: sessionID)
        saved.removeAll { $0.id == id }
        storage.saveChanges(saved, sessionID: sessionID)
        if session.id == sessionID { fileChanges = saved }
    }

    func commitChanges(message: String, environment: ChangeEnvironment) async {
        guard !isDemoMode else { changesOutput = "Demo only: nothing was committed or pushed."; return }
        guard !isRunning, !changesBusy, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let files = changedFiles.filter { $0.environment == environment }
        guard !files.isEmpty else { return }
        changesBusy = true
        defer { changesBusy = false }
        do {
            let layer = try await filesForUndo(environment)
            guard let remote = layer.remote else { return }
            // Do not silently include unrelated staged changes, nor files outside this project.
            let prefix = environment.directory + "/"
            guard files.allSatisfy({ $0.path.hasPrefix(prefix) && ($0.path as NSString).standardizingPath.hasPrefix(prefix) }) else {
                throw UserFacingError(message: "Some tracked paths are outside the project; commit them manually in Terminal")
            }
            let paths = files.map { String($0.path.dropFirst(prefix.count)) }
            let staged = TextBuffer(limit: 200_000)
            let stagedCommand = "cd \(Shell.quote(environment.directory)) && git diff --cached --name-only -z"
            let stagedCode = try await remote.shell.run(command: "sh -c " + Shell.quote(stagedCommand), timeout: 30) { staged.append($0) }
            guard stagedCode == 0, staged.value.isEmpty else {
                throw UserFacingError(message: "The index already contains staged changes. Review/commit them in Terminal first.")
            }
            let output = TextBuffer(limit: 200_000)
            let command = "cd \(Shell.quote(environment.directory)) && GIT_LITERAL_PATHSPECS=1 git add -- \(paths.map(Shell.quote).joined(separator: " ")) && git commit -m \(Shell.quote(message)) && git push"
            let code = try await remote.shell.run(command: "sh -c " + Shell.quote(command), timeout: 180) { output.append($0) }
            changesOutput = output.value + "\n[exit \(code)]"
            // Retain undo history even after commit; a failed push can still have made a local commit.
        } catch { changesOutput = error.localizedDescription }
    }
}
