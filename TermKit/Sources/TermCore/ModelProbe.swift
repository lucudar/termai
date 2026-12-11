import Foundation

/// How one model answered a test request.
public struct ModelProbeResult: Equatable, Sendable, Identifiable {
    public var model: String
    /// Seconds until the first piece of the answer arrived; nil when nothing did.
    public var firstToken: Double?
    /// Seconds until the answer was complete; nil when the request failed.
    public var total: Double?
    /// Why it failed, in one line; nil when it answered.
    public var error: String?

    public init(model: String, firstToken: Double?, total: Double?, error: String?) {
        self.model = model
        self.firstToken = firstToken
        self.total = total
        self.error = error
    }

    public var id: String { model }
    public var succeeded: Bool { error == nil && total != nil }
}

/// "Test models": one short request per model, to see which ones answer on a gateway and how fast.
public enum ModelProbe {
    public static let prompt = "Reply with the single word OK."

    struct Timeout: LocalizedError {
        var seconds: Double
        var errorDescription: String? { "no answer in \(Int(seconds)) s" }
    }

    /// Sends the test prompt to `model` through the gateway and times the answer.
    public static func probe(_ model: String, profile: Profile, apiKey: String, client: ChatStreaming = OpenAIClient(),
                             timeout: Double = 40) async -> ModelProbeResult {
        var request = profile.chatRequest(apiKey: apiKey, model: model,
                                          messages: [ChatMessage(role: .user, content: prompt)])
        request.idleTimeout = timeout
        request.maxTokens = 64
        let outgoing = request
        let start = Date()
        do {
            let first: Double? = try await withThrowingTaskGroup(of: Double?.self) { group in
                group.addTask {
                    var first: Double?
                    for try await event in client.streamChat(outgoing) {
                        if case .usage = event { continue }
                        if first == nil { first = Date().timeIntervalSince(start) }
                    }
                    return first
                }
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(max(1, timeout) * 1_000_000_000))
                    throw Timeout(seconds: timeout)
                }
                defer { group.cancelAll() }
                if let finished = try await group.next() { return finished }
                return nil
            }
            return ModelProbeResult(model: model, firstToken: first, total: Date().timeIntervalSince(start), error: nil)
        } catch {
            return ModelProbeResult(model: model, firstToken: nil, total: nil, error: brief(error))
        }
    }

    /// Tests `models` a few at a time and reports each result as it comes in. Stops when the stream is dropped.
    public static func probeAll(_ models: [String], profile: Profile, apiKey: String, concurrency: Int = 4,
                                client: ChatStreaming = OpenAIClient(), timeout: Double = 40) -> AsyncStream<ModelProbeResult> {
        AsyncStream { continuation in
            let task = Task {
                await withTaskGroup(of: ModelProbeResult.self) { group in
                    var next = 0
                    let width = max(1, concurrency)
                    while next < min(width, models.count) {
                        let id = models[next]
                        next += 1
                        group.addTask { await probe(id, profile: profile, apiKey: apiKey, client: client, timeout: timeout) }
                    }
                    for await result in group {
                        continuation.yield(result)
                        if Task.isCancelled { break }
                        if next < models.count {
                            let id = models[next]
                            next += 1
                            group.addTask { await probe(id, profile: profile, apiKey: apiKey, client: client, timeout: timeout) }
                        }
                    }
                    group.cancelAll()
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func brief(_ error: Error) -> String {
        let text = error.localizedDescription.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return text.count > 160 ? String(text.prefix(157)) + "…" : text
    }
}
