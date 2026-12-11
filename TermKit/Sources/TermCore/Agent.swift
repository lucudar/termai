import Foundation

public enum AgentEvent: Sendable {
    case assistantDelta(String)
    /// Reasoning ("thinking") the model streams before it answers, for display. Anthropic's signed thinking
    /// blocks travel separately, on the assistant message.
    case reasoningDelta(String)
    /// A message to append to the conversation history (assistant turn, tool result, or a queued user message).
    case message(ChatMessage)
    case toolStarted(ToolCall, summary: String)
    case toolOutput(id: String, chunk: String)
    case toolFinished(id: String, result: ToolResult, denied: Bool)
    case usage(input: Int, output: Int)
    /// A request failed in a way that usually passes. The agent waits `delay` seconds and sends it again.
    case retrying(attempt: Int, delay: Double, reason: String)
}

public enum ApprovalDecision: Equatable, Sendable {
    case allow, deny
    /// Declined, with what the user wants instead. The note goes to the model with the refusal.
    case redirect(String)
}

public enum AgentError: LocalizedError, Equatable {
    case tooManySteps(Int)

    public var errorDescription: String? {
        switch self {
        case .tooManySteps(let limit): return "stopped after \(limit) tool rounds; send another message to continue"
        }
    }
}

/// Runs the model, executes the tool calls it asks for, and repeats until it answers in plain text.
public struct Agent: Sendable {
    public var client: ChatStreaming
    public var tools: ToolRunning
    public var maxSteps: Int
    /// The model's context size in tokens. Old tool output is shortened in requests as the history nears it.
    public var contextTokens: Int
    /// Seconds to wait before each retry of a request that failed before anything arrived.
    public var retryDelays: [Double]

    public init(client: ChatStreaming, tools: ToolRunning, maxSteps: Int = 100, contextTokens: Int = 128_000,
                retryDelays: [Double] = Retry.defaultDelays) {
        self.client = client
        self.tools = tools
        self.maxSteps = maxSteps
        self.contextTokens = contextTokens
        self.retryDelays = retryDelays
    }

    static let declined = "The user declined to run this tool call."

    /// `request.messages` is the history including the new user message. Every message produced is
    /// reported through `emit(.message)` as soon as it is complete, so the caller's history stays valid
    /// even when the run is cancelled or fails part-way.
    ///
    /// `inbox` hands over messages the user sent while the run was going. They join the history after the
    /// current tool round, or keep the run going when the model would otherwise stop.
    public func run(
        request: ChatRequest,
        approve: @escaping @Sendable (ToolCall, String) async -> ApprovalDecision,
        emit: @escaping @Sendable (AgentEvent) async -> Void,
        inbox: @escaping @Sendable () async -> [ChatMessage] = { [] }
    ) async throws {
        var request = request
        // The plan works whatever the tool box: the agent answers update_plan itself, without approval.
        var plansHere = false

        var step = 0
        while step < maxSteps {
            step += 1
            // Read the tools again every step: a tool box may offer more or less as the run goes
            // (plan mode opens the writing tools once the plan is done).
            request.tools = tools.specs
            plansHere = !request.tools.contains { $0.name == Plan.toolName }
            if plansHere { request.tools.append(Plan.spec) }
            var text = ""
            var calls: [Int: ToolCall] = [:]
            var reasoning: [ReasoningBlock] = []
            var attempt = 0

            attempts: while true {
                text = ""
                calls = [:]
                reasoning = []
                var started = false
                // The full history stays in `request`; only the copy sent to the model is trimmed.
                var outgoing = request
                // Keep at least half the window for input; cap Anthropic's requested output to the
                // same reserve on small-context models instead of promising more than can fit.
                let reserve = min(max(0, request.maxTokens), max(0, contextTokens / 2))
                if outgoing.format == .anthropic { outgoing.maxTokens = reserve }
                outgoing.messages = ContextBudget.trimToolResults(request.messages, limit: contextTokens,
                                                                  tools: request.tools, outputReserve: reserve)
                guard ContextBudget.estimate(outgoing.messages, tools: request.tools) <= contextTokens - reserve else {
                    throw StreamError(message: "the latest turn, system prompt and tools exceed the context window; compact the conversation or use a larger model")
                }

                do {
                    for try await event in client.streamChat(outgoing) {
                        switch event {
                        case .text(let delta):
                            started = true
                            text += delta
                            await emit(.assistantDelta(delta))
                        case .reasoning(let delta):
                            started = true
                            await emit(.reasoningDelta(delta))
                        case .reasoningBlock(let block):
                            started = true
                            reasoning.append(block)
                        case .toolCallDelta(let index, let id, let name, let arguments):
                            started = true
                            var call = calls[index] ?? ToolCall(id: "", name: "", arguments: "")
                            if let id, !id.isEmpty { call.id = id }
                            if let name, !name.isEmpty { call.name = name }
                            if let arguments { call.arguments += arguments }
                            calls[index] = call
                        case .usage(let input, let output):
                            await emit(.usage(input: input, output: output))
                        }
                    }
                    try Task.checkCancellation()
                    break attempts
                } catch {
                    // Nothing arrived yet, so the same request can go again without losing anything.
                    if !Task.isCancelled, !started {
                        if request.promptCaching, Retry.rejectsCaching(error) {
                            request.promptCaching = false
                            continue attempts
                        }
                        if attempt < retryDelays.count, Retry.isTransient(error) {
                            let delay = retryDelays[attempt]
                            attempt += 1
                            await emit(.retrying(attempt: attempt, delay: delay, reason: Retry.reason(error)))
                            try await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
                            continue attempts
                        }
                    }
                    // Keep whatever text arrived; half-received tool calls are dropped so history stays well-formed.
                    if !text.isEmpty { await emit(.message(ChatMessage(role: .assistant, content: text))) }
                    throw Task.isCancelled ? CancellationError() : error
                }
            }

            let toolCalls = calls.keys.sorted().compactMap { index -> ToolCall? in
                guard var call = calls[index], !call.name.isEmpty else { return nil }
                if call.id.isEmpty { call.id = "call_\(index)_\(UUID().uuidString.prefix(8))" }
                return call
            }

            let assistant = ChatMessage(role: .assistant, content: text, toolCalls: toolCalls.isEmpty ? nil : toolCalls,
                                        reasoning: reasoning.isEmpty ? nil : reasoning)
            request.messages.append(assistant)
            await emit(.message(assistant))
            if toolCalls.isEmpty {
                // The model is done, unless the user sent something in the meantime.
                let queued = await inbox()
                if queued.isEmpty { return }
                for message in queued {
                    request.messages.append(message)
                    await emit(.message(message))
                }
                continue
            }

            var redirected = false
            for call in toolCalls {
                let isPlan = plansHere && call.name == Plan.toolName
                // A plan update is titled update_plan, so the app can show it as the plan rather than a tool.
                let summary = isPlan ? Plan.toolName : tools.summary(call)
                await emit(.toolStarted(call, summary: summary))

                var result: ToolResult
                var denied = false
                if Task.isCancelled {
                    result = ToolResult(text: "cancelled by the user", isError: true)
                } else if isPlan {
                    result = Plan.run(call)
                } else if redirected {
                    // The user asked for something else; the rest of this round waits for the model's next move.
                    denied = true
                    result = ToolResult(text: "Skipped: the user asked for something else instead of an earlier tool call.",
                                        isError: true)
                } else {
                    var decision = ApprovalDecision.allow
                    if tools.needsApproval(call) { decision = await approve(call, summary) }
                    switch decision {
                    case .allow:
                        result = await execute(call, emit: emit)
                    case .deny:
                        denied = true
                        result = ToolResult(text: Self.declined, isError: true)
                    case .redirect(let note):
                        denied = true
                        redirected = true
                        result = ToolResult(text: "The user declined to run this tool call and said: \(note)", isError: true)
                    }
                }

                // Every tool call needs a result message, or the next request is rejected by the API.
                let message = ChatMessage(role: .tool, content: result.text, toolCallID: call.id)
                request.messages.append(message)
                await emit(.toolFinished(id: call.id, result: result, denied: denied))
                await emit(.message(message))
            }
            try Task.checkCancellation()

            let queued = await inbox()
            for message in queued {
                request.messages.append(message)
                await emit(.message(message))
            }
        }
        throw AgentError.tooManySteps(maxSteps)
    }

    /// Runs an approved call. Output is forwarded through a stream so chunks stay ordered and all arrive
    /// before the result.
    private func execute(_ call: ToolCall, emit: @escaping @Sendable (AgentEvent) async -> Void) async -> ToolResult {
        let (output, continuation) = AsyncStream<String>.makeStream()
        let id = call.id
        let forwarder = Task {
            for await chunk in output { await emit(.toolOutput(id: id, chunk: chunk)) }
        }
        let result = await tools.run(call) { continuation.yield($0) }
        continuation.finish()
        await forwarder.value
        return result
    }
}
