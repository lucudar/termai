import XCTest
@testable import TermCore

final class SettingsAndSessionsTests: XCTestCase {
    private var root: URL!
    private var storage: Storage!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("settings-sessions-\(UUID().uuidString)")
        storage = Storage(directory: root)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func testLegacySettingsDefaultToNoNotificationsAndNormalText() throws {
        // JSONEncoder omits nil optionals, just like a pre-0.7 file.
        let legacy = AppSettings(themeID: Theme.graphite.id, fontSize: 18)
        let data = try JSONEncoder().encode(legacy)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertFalse(decoded.notificationsEnabled ?? false)
        XCTAssertEqual(decoded.textSizeMultiplier ?? 1, 1)
        XCTAssertEqual(decoded.fontSize, 18)
        XCTAssertEqual(decoded.themeID, Theme.graphite.id)
    }

    func testNewPreferencesAndLastSeenRoundTrip() throws {
        let settings = AppSettings(notificationsEnabled: true, textSizeMultiplier: 1.25)
        storage.saveSettings(settings)
        let seen = Date(timeIntervalSince1970: 1_700_000_000)
        let host = SSHHost(name: "box", host: "localhost", username: "me", lastConnectedAt: seen)
        storage.saveHosts([host])
        let reader = Storage(directory: root)
        XCTAssertEqual(reader.loadSettings(), settings)
        XCTAssertEqual(reader.loadHosts().first?.lastConnectedAt, seen)
        let legacyHost = SSHHost(name: "old", host: "localhost", username: "me")
        let data = try JSONEncoder().encode(legacyHost)
        XCTAssertNil(try JSONDecoder().decode(SSHHost.self, from: data).lastConnectedAt)
    }

    @discardableResult
    private func save(_ title: String, _ body: String = "hello", at time: TimeInterval) -> Session {
        let session = Session(title: title, updatedAt: Date(timeIntervalSince1970: time),
                              messages: [ChatMessage(role: .user, content: body)])
        storage.saveSession(session)
        return session
    }

    func testSearchIncludesChatsOlderThanSixtyAndRanksTitlesFirst() {
        let old = save("Needle in old title", at: 1)
        let message = save("newer chat", "A NEEDLE in a saved message", at: 999)
        for i in 0..<140 { save("ordinary \(i)", at: Double(i + 10)) }
        let found = storage.sessionSummaries(query: "needle", limit: 61)
        XCTAssertEqual(found.map(\.id), [old.id, message.id])
        XCTAssertFalse(storage.sessionSummaries(limit: 60).contains { $0.id == old.id })
    }

    func testPaginationHasStableOrderAndBoundedResults() {
        for i in 0..<145 { save("chat \(i)", at: Double(i)) }
        let first = storage.sessionSummaries(limit: 61)
        let second = storage.sessionSummaries(limit: 121)
        let all = storage.sessionSummaries()
        XCTAssertEqual(first.count, 61)
        XCTAssertEqual(second.count, 121)
        XCTAssertEqual(all.count, 145)
        XCTAssertEqual(Array(first.prefix(60)), Array(second.prefix(60)))
        XCTAssertEqual(second, Array(all.prefix(121)))
        XCTAssertEqual(Set(all.map(\.id)).count, 145)
    }

    func testPendingDeletionIsExcludedUntilUndoAndFinalDeletionRemovesSidecar() throws {
        let session = save("keep until timeout", at: 1)
        storage.saveChanges([], sessionID: session.id)
        let sidecar = root.appendingPathComponent("changes/\(session.id.uuidString).json")
        XCTAssertTrue(storage.sessionSummaries(excluding: [session.id]).isEmpty)
        XCTAssertNotNil(storage.loadSession(id: session.id)) // Pending delete is reversible.
        XCTAssertEqual(storage.sessionSummaries().map(\.id), [session.id]) // Undo clears exclusion.
        XCTAssertTrue(FileManager.default.fileExists(atPath: sidecar.path))
        storage.deleteSession(id: session.id)
        XCTAssertNil(storage.loadSession(id: session.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sidecar.path))
    }

    func testSearchCancellationAndZeroLimit() {
        save("chat", at: 1)
        XCTAssertTrue(storage.sessionSummaries(limit: 0).isEmpty)
        XCTAssertTrue(storage.sessionSummaries(query: "chat", limit: 61, isCancelled: { true }).isEmpty)
    }

    func testMessageSearchCapDoesNotDisplaceTitleMatches() {
        for i in 0..<80 { save("body only \(i)", "needle", at: Double(i + 100)) }
        let title = save("needle", at: 1)
        let found = storage.sessionSummaries(query: "  NEEDLE\n", limit: 5)
        XCTAssertEqual(found.count, 5)
        XCTAssertEqual(found.first?.id, title.id)
        XCTAssertEqual(found[1].title, "body only 79")
    }
}
