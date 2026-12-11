import Foundation
import TermCore

@MainActor
extension AppModel {
    /// Coalesce bursts of message/tool completions, not individual streamed text fragments.
    func scheduleSessionSave() {
        guard sessionSaveTask == nil else { return }
        sessionSaveTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 150_000_000) } catch { return }
            self?.saveSessionNow()
        }
    }

    /// Backgrounding and new prompts flush immediately. Queued prompts are restored as normal
    /// history after a relaunch; in-flight prompts remain here until their `.message` acknowledgment.
    func saveSessionNow() {
        sessionSaveTask?.cancel()
        sessionSaveTask = nil
        session.updatedAt = Date()
        var snapshot = session
        snapshot.messages += inflightMessages + queuedMessages
        storage.saveSession(snapshot)
        // The app reopens the chat it was last in. A new topic is on disk once the chat has messages again.
        if !isDemoMode, !snapshot.isEmpty {
            let defaults = UserDefaults.standard
            defaults.set(session.id.uuidString, forKey: Self.lastChatKey)
            if defaults.string(forKey: Self.topicResetKey) == session.id.uuidString {
                defaults.removeObject(forKey: Self.topicResetKey)
            }
        }
    }

    func showStorageWarnings() {
        for warning in storage.takeLoadWarnings() { fail(warning) }
    }
}
