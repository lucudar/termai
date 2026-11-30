import Foundation

/// Holds API keys, passwords and private keys. The app backs this with the Keychain.
public protocol SecretStore: AnyObject {
    func secret(for key: String) -> String?
    func setSecret(_ value: String?, for key: String)
}

public final class InMemorySecretStore: SecretStore {
    private var values: [String: String] = [:]
    public init() {}
    public func secret(for key: String) -> String? { values[key] }
    public func setSecret(_ value: String?, for key: String) { values[key] = value }
}

/// JSON files under one directory: profiles, hosts, settings, connectors and one file per session.
public final class Storage {
    public let directory: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    /// Drained by the app after loading, so recovery notices are shown once.
    public private(set) var loadWarnings: [String] = []
    private struct FailedLoad {
        var fallback: Data?
        var backedUp: Bool
    }
    private var failedLoads: [String: FailedLoad] = [:]

    /// Automatic migrations must not count as user edits after a failed load.
    public func hasFailedLoad(for name: String) -> Bool { failedLoads[name] != nil }

    public func takeLoadWarnings() -> [String] {
        defer { loadWarnings = [] }
        return loadWarnings
    }

    public init(directory: URL) {
        self.directory = directory
        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: sessionsDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: directory.appendingPathComponent("changes"), withIntermediateDirectories: true)
    }

    private var sessionsDirectory: URL { directory.appendingPathComponent("sessions", isDirectory: true) }

    private func read<T: Codable>(_ type: T.Type, from name: String, fallback: T? = nil) -> T? {
        if failedLoads[name] != nil { return fallback }
        let url = directory.appendingPathComponent(name)
        do {
            return try decoder.decode(type, from: Data(contentsOf: url))
        } catch {
            let fileError = error as NSError
            if fileError.domain == NSCocoaErrorDomain,
               fileError.code == NSFileReadNoSuchFileError || fileError.code == NSFileNoSuchFileError { return fallback }
            // Copy before allowing any replacement. UUID avoids collisions during rapid relaunches.
            let backup = url.deletingPathExtension().appendingPathExtension("corrupt-\(UUID().uuidString).json")
            let copied: Bool
            do { try FileManager.default.copyItem(at: url, to: backup); copied = true }
            catch { copied = false }
            failedLoads[name] = FailedLoad(fallback: fallback.flatMap { try? encoder.encode($0) }, backedUp: copied)
            loadWarnings.append("Could not load \(name): \(error.localizedDescription). "
                + (copied ? "Original preserved as \(backup.lastPathComponent)." : "Could not back up the original; replacement is blocked."))
            return fallback
        }
    }

    private func write<T: Encodable>(_ value: T, to name: String) {
        guard let data = try? encoder.encode(value) else { return }
        if let failed = failedLoads[name] {
            // Automatic saves of empty defaults must not erase a failed load. A real edit differs.
            guard failed.backedUp, let fallback = failed.fallback, fallback != data else { return }
        }
        do {
            try data.write(to: directory.appendingPathComponent(name), options: .atomic)
            failedLoads.removeValue(forKey: name)
        } catch { /* Keep the failed-load guard if the replacement failed. */ }
    }

    public func loadProfiles() -> [Profile] { read([Profile].self, from: "profiles.json", fallback: []) ?? [] }
    public func saveProfiles(_ profiles: [Profile]) { write(profiles, to: "profiles.json") }

    public func loadHosts() -> [SSHHost] { read([SSHHost].self, from: "hosts.json", fallback: []) ?? [] }
    public func saveHosts(_ hosts: [SSHHost]) { write(hosts, to: "hosts.json") }

    public func loadSettings() -> AppSettings { read(AppSettings.self, from: "settings.json", fallback: AppSettings()) ?? AppSettings() }
    public func saveSettings(_ settings: AppSettings) { write(settings, to: "settings.json") }

    public func loadConnectors() -> [Connector] { read([Connector].self, from: "connectors.json", fallback: []) ?? [] }
    public func saveConnectors(_ connectors: [Connector]) { write(connectors, to: "connectors.json") }

    public func saveSession(_ session: Session) {
        guard !session.isEmpty else { return }
        write(session, to: "sessions/\(session.id.uuidString).json")
    }

    public func loadSession(id: UUID) -> Session? {
        read(Session.self, from: "sessions/\(id.uuidString).json")
    }

    public func loadChanges(sessionID: UUID) -> [FileChange] {
        read([FileChange].self, from: "changes/\(sessionID.uuidString).json", fallback: []) ?? []
    }

    public func saveChanges(_ changes: [FileChange], sessionID: UUID) {
        write(changes, to: "changes/\(sessionID.uuidString).json")
    }

    public func deleteSession(id: UUID) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("changes/\(id.uuidString).json"))
        try? FileManager.default.removeItem(at: sessionsDirectory.appendingPathComponent("\(id.uuidString).json"))
    }

    /// Scan on a worker-owned Storage instance. One session is decoded at a time, with only
    /// `limit` summaries retained per match kind. Title matches precede message matches.
    /// A nil limit preserves the original all-summaries API. Cancellation stops the scan.
    public func sessionSummaries(query: String = "", limit: Int? = nil, excluding: Set<UUID> = [],
                                 isCancelled: () -> Bool = { false }) -> [SessionSummary] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let cap = max(0, limit ?? Int.max)
        guard cap > 0 else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(at: sessionsDirectory, includingPropertiesForKeys: nil)) ?? []
        var titles: [SessionSummary] = []
        var messages: [SessionSummary] = []
        func retain(_ summary: SessionSummary, in list: inout [SessionSummary]) {
            list.append(summary)
            if limit != nil {
                list.sort { $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt }
            }
            if list.count > cap { list.removeLast() }
        }
        for url in files {
            if isCancelled() { break }
            guard url.pathExtension == "json", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  !excluding.contains(id),
                  let session = read(Session.self, from: "sessions/" + url.lastPathComponent) else { continue }
            let summary = SessionSummary(id: session.id, title: session.title, updatedAt: session.updatedAt)
            if text.isEmpty || session.title.localizedCaseInsensitiveContains(text) {
                retain(summary, in: &titles)
            } else if session.messages.contains(where: { $0.content.localizedCaseInsensitiveContains(text) }) {
                retain(summary, in: &messages)
            }
        }
        if limit == nil {
            titles.sort { $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt }
            messages.sort { $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt }
        }
        return Array((titles + messages).prefix(cap))
    }
}
