import Foundation

/// A prompt the chat can go back to: the transcript row it was shown as, how many messages the model's
/// context held before it, and when it was sent.
public struct Checkpoint: Codable, Equatable, Sendable {
    public var transcriptID: UUID
    public var messageCount: Int
    public var date: Date

    public init(transcriptID: UUID, messageCount: Int, date: Date = Date()) {
        self.transcriptID = transcriptID
        self.messageCount = messageCount
        self.date = date
    }
}

/// Going back to a sent prompt: the chat ends just before it, the prompt returns to the composer, and the
/// file changes made since can be undone with it.
public enum Rewind {
    public struct Plan: Equatable, Sendable {
        /// The prompt's row; it and everything after it leave the transcript.
        public var transcriptIndex: Int
        /// The messages that stay in the model's context.
        public var messageCount: Int
        /// The prompt as typed, for the composer.
        public var text: String
        /// File changes made since the prompt was sent, oldest first.
        public var changes: [FileChange]
    }

    /// Nil when the prompt has no checkpoint, or the context no longer holds it (a new topic or a compaction
    /// came after it).
    public static func plan(_ session: Session, to itemID: UUID, changes: [FileChange]) -> Plan? {
        guard let point = session.checkpoints?.last(where: { $0.transcriptID == itemID }),
              let index = session.transcript.firstIndex(where: { $0.id == itemID }),
              session.transcript[index].kind == .user,
              point.messageCount >= 0, point.messageCount < session.messages.count,
              session.messages[point.messageCount].role == .user else { return nil }
        let later = changes.filter { ($0.date ?? .distantPast) >= point.date }
        return Plan(transcriptIndex: index, messageCount: point.messageCount,
                    text: promptText(session.transcript[index].text), changes: later)
    }

    /// Cuts the chat back to the plan's prompt. Checkpoints of prompts that are gone are dropped.
    public static func apply(_ plan: Plan, to session: inout Session) {
        session.messages.removeSubrange(min(plan.messageCount, session.messages.count)...)
        session.transcript.removeSubrange(min(plan.transcriptIndex, session.transcript.count)...)
        let kept = Set(session.transcript.map(\.id))
        session.checkpoints = session.checkpoints?.filter {
            kept.contains($0.transcriptID) && $0.messageCount < session.messages.count
        }
        session.updatedAt = Date()
    }

    /// A prompt row without its attachment lines (`📎 name`): those files are not sent again.
    public static func promptText(_ shown: String) -> String {
        shown.components(separatedBy: "\n")
            .filter { !$0.hasPrefix("📎 ") }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
