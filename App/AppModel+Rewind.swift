import Foundation
import SwiftUI
import TermCore
import UIKit

/// The chat as it was before a rewind, for Undo.
struct RewoundChat {
    var messages: [ChatMessage]
    var transcript: [TranscriptItem]
    var checkpoints: [Checkpoint]?
    var input: String
}

@MainActor
extension AppModel {
    // MARK: Going back to a prompt

    /// What going back to this prompt would do, or nil when it cannot (an older chat, or a new topic or a
    /// compaction since).
    func rewindPlan(for itemID: UUID) -> Rewind.Plan? {
        guard !isRunning, !changesBusy else { return nil }
        return Rewind.plan(session, to: itemID, changes: fileChanges)
    }

    /// "Edit": the chat goes back to just before the prompt and the prompt returns to the composer.
    /// With `undoFiles` the file changes made since are undone first; if one cannot be, nothing is cut.
    func rewind(to itemID: UUID, undoFiles: Bool = false) async {
        guard let plan = rewindPlan(for: itemID) else {
            return composerNotice = ComposerNotice(text: "This message can no longer be edited", isError: true)
        }
        var undidFiles = false
        if undoFiles, !plan.changes.isEmpty {
            guard !isDemoMode else {
                return composerNotice = ComposerNotice(text: "Demo only: no files were changed", isError: false)
            }
            changesBusy = true
            let sessionID = session.id
            do {
                try await ChangeUndo.undoAll(changes: plan.changes, files: { [weak self] environment in
                    guard let self else { throw UserFacingError(message: "Chat closed") }
                    return try await self.filesForUndo(environment)
                }, didRestore: { [weak self] id in
                    await self?.acknowledgeUndo(id, sessionID: sessionID)
                })
                changesBusy = false
            } catch {
                changesBusy = false
                return fail("could not undo the file changes: \(error.localizedDescription). The chat was left as it was.")
            }
            undidFiles = true
        }
        let before = RewoundChat(messages: session.messages, transcript: session.transcript,
                                 checkpoints: session.checkpoints, input: input)
        Rewind.apply(plan, to: &session)
        // Files cannot come back with Undo, so the chat does not offer it then.
        rewoundFrom = undidFiles ? nil : before
        input = plan.text
        focusComposerTick += 1
        saveSessionNow()
        refreshRecents()
        scrollTick += 1
        if undidFiles {
            composerNotice = ComposerNotice(text: "Back to your message. \(plan.changes.count) file change(s) undone", isError: false)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// Undo in the rewind banner: the chat as it was, and the composer as it was.
    func undoRewind() {
        guard let before = rewoundFrom, !isRunning else { return }
        rewoundFrom = nil
        session.messages = before.messages
        session.transcript = before.transcript
        session.checkpoints = before.checkpoints
        input = before.input
        saveSessionNow()
        scrollTick += 1
    }

    /// ⌘E: the latest prompt that can still be edited.
    func editLastPrompt() {
        guard let item = session.transcript.last(where: { $0.kind == .user && rewindPlan(for: $0.id) != nil }) else {
            return composerNotice = ComposerNotice(text: "No message to edit", isError: false)
        }
        Task { await rewind(to: item.id) }
    }

    /// "Send again": the same words as a new prompt at the end of the chat.
    func resend(_ item: TranscriptItem) {
        let text = Rewind.promptText(item.text)
        guard !text.isEmpty else { return }
        send(text)
    }

    /// After Stop: when nothing but notes came after the prompt, the chat goes back and the prompt is in the
    /// composer again. A composer that already has text is left alone.
    func returnUnansweredPrompt(_ itemID: UUID) {
        guard input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let index = session.transcript.firstIndex(where: { $0.id == itemID }),
              !session.transcript[(index + 1)...].contains(where: { $0.kind == .assistant || $0.kind == .tool }),
              let plan = Rewind.plan(session, to: itemID, changes: fileChanges), plan.changes.isEmpty else { return }
        Rewind.apply(plan, to: &session)
        input = plan.text
        rewoundFrom = nil
        saveSessionNow()
        scrollTick += 1
    }
}
