import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct ToolSpec: Equatable, Sendable {
    public var name: String
    public var description: String
    /// JSON Schema object for the arguments.
    public var parametersJSON: String

    public init(name: String, description: String, parametersJSON: String) {
        self.name = name
        self.description = description
        self.parametersJSON = parametersJSON
    }
}

public struct ChatRequest: Sendable {
    public var baseURL: String
    public var apiKey: String
    public var model: String
    public var messages: [ChatMessage]
    public var tools: [ToolSpec]
    public var authScheme: AuthScheme
    public var headers: [HTTPHeader]
    /// nil sends no reasoning effort, so the provider's default applies.
    public var effort: Effort?
    /// Seconds without new bytes before the request gives up.
    public var idleTimeout: Double
    public var format: APIFormat
    /// Anthropic format only: the answer's token limit.
    public var maxTokens: Int
    /// Marks the system prompt, tools and latest turn as cacheable where the provider supports it
    /// (Anthropic, and Claude models through OpenRouter), so each step of a long run re-reads them cheaply.
    public var promptCaching: Bool

    public init(baseURL: String, apiKey: String, model: String, messages: [ChatMessage], tools: [ToolSpec] = [],
                authScheme: AuthScheme = .bearer, headers: [HTTPHeader] = [], effort: Effort? = nil,
                idleTimeout: Double = Profile.defaultIdleTimeout, format: APIFormat = .openAI,
                maxTokens: Int = Profile.defaultMaxTokens, promptCaching: Bool = false) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.messages = messages
        self.tools = tools
        self.authScheme = authScheme
        self.headers = headers
        self.effort = effort
        self.idleTimeout = idleTimeout
        self.format = format
        self.maxTokens = maxTokens
        self.promptCaching = promptCaching
    }
}

public enum StreamEvent: Equatable, Sendable {
    case text(String)
    /// Reasoning text from models that think out loud before answering.
    case reasoning(String)
    /// A finished thinking block that has to be sent back with the assistant message (Anthropic).
    case reasoningBlock(ReasoningBlock)
    /// A fragment of a tool call; fragments with the same index belong together.
    case toolCallDelta(index: Int, id: String?, name: String?, arguments: String?)
    case usage(input: Int, output: Int)
}

public protocol ChatStreaming: Sendable {
    func streamChat(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error>
}

public enum ClientError: LocalizedError, Equatable {
    case invalidBaseURL(String)

    public var errorDescription: String? {
        switch self {
        case .invalidBaseURL(let value): return "invalid base URL: \(value)"
        }
    }
}

/// Splits a server-sent-events byte stream into `data:` payloads.
public struct SSEParser {
    private var buffer = Data()
    private var dataLines: [String] = []

    public init() {}

    public mutating func feed(_ data: Data) -> [String] {
        buffer.append(data)
        var payloads: [String] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            var line = Data(buffer[buffer.startIndex..<newline])
            buffer = Data(buffer[buffer.index(after: newline)...])
            if line.last == 0x0D { line.removeLast() }
            guard let text = String(data: line, encoding: .utf8) else { continue }
            if text.isEmpty {
                if !dataLines.isEmpty { payloads.append(dataLines.joined(separator: "\n")) }
                dataLines = []
                continue
            }
            // Comments and other fields do not dispatch an event; a blank line does.
            guard text == "data" || text.hasPrefix("data:") else { continue }
            var payload = text.dropFirst(min(5, text.count))
            if payload.first == " " { payload = payload.dropFirst() }
            dataLines.append(String(payload))
        }
        return payloads
    }
}

/// Tracks the provider's explicit end marker, independently of individual content deltas.
struct StreamCompletion {
    var finished = false

    mutating func observe(_ payload: String, anthropic: Bool = false) throws {
        if !anthropic, payload == "[DONE]" { finished = true; return }
        guard let object = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { return }
        if let error = object["error"] {
            let details = error as? [String: Any]
            throw StreamError(message: details?["message"] as? String ?? error as? String ?? "the gateway reported an error")
        }
        if anthropic {
            if object["type"] as? String == "message_stop" { finished = true }
            if let delta = object["delta"] as? [String: Any], let reason = delta["stop_reason"], !(reason is NSNull) {
                finished = true
            }
        } else if let choices = object["choices"] as? [[String: Any]] {
            if choices.contains(where: { $0["finish_reason"] != nil && !($0["finish_reason"] is NSNull) }) { finished = true }
        }
    }

    func validate() throws {
        guard finished else { throw StreamError.incomplete }
    }
}

/// Client for OpenAI-compatible `/chat/completions` and `/models`.
public struct OpenAIClient: ChatStreaming {
    public init() {}

    static func endpoint(_ baseURL: String, _ path: String) throws -> URL {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + path), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host != nil else {
            throw ClientError.invalidBaseURL(baseURL)
        }
        return url
    }

    /// Puts the key where the gateway expects it, then adds the custom headers.
    static func authorize(_ urlRequest: inout URLRequest, apiKey: String, scheme: AuthScheme, headers: [HTTPHeader]) {
        if !apiKey.isEmpty {
            switch scheme {
            case .bearer: urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            case .xAPIKey: urlRequest.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            }
        }
        for header in headers {
            let name = header.name.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            urlRequest.setValue(header.value, forHTTPHeaderField: name)
        }
    }

    static func isOpenRouter(_ baseURL: String) -> Bool {
        let host = URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased() ?? ""
        return host == "openrouter.ai" || host.hasSuffix(".openrouter.ai")
    }

    /// Claude models, which take Anthropic-style `cache_control` markers through OpenRouter.
    static func isClaude(_ model: String) -> Bool {
        let model = model.lowercased()
        return model.contains("claude") || model.hasPrefix("anthropic/")
    }

    /// Turns a message's text into a content part carrying a cache breakpoint.
    static func markCache(_ message: inout [String: Any]) {
        let marker = ["type": "ephemeral"]
        if let text = message["content"] as? String {
            guard !text.isEmpty else { return }
            message["content"] = [["type": "text", "text": text, "cache_control": marker] as [String: Any]]
        } else if var parts = message["content"] as? [[String: Any]],
                  let last = parts.lastIndex(where: { $0["type"] as? String == "text" }) {
            parts[last]["cache_control"] = marker
            message["content"] = parts
        }
    }

    static func encodeMessage(_ message: ChatMessage) -> [String: Any] {
        var object: [String: Any] = ["role": message.role.rawValue, "content": message.content]
        if let images = message.images, !images.isEmpty {
            // Vision input: the text and each image as content parts.
            var parts: [[String: Any]] = []
            if !message.content.isEmpty { parts.append(["type": "text", "text": message.content]) }
            for url in images { parts.append(["type": "image_url", "image_url": ["url": url]]) }
            object["content"] = parts
        }
        if let calls = message.toolCalls, !calls.isEmpty {
            object["tool_calls"] = calls.map { call -> [String: Any] in
                ["id": call.id, "type": "function",
                 "function": ["name": call.name, "arguments": call.arguments.isEmpty ? "{}" : call.arguments]]
            }
        }
        if let id = message.toolCallID { object["tool_call_id"] = id }
        return object
    }

    static func body(for request: ChatRequest) throws -> Data {
        var encoded = request.messages.map(encodeMessage)
        if request.promptCaching, isOpenRouter(request.baseURL), isClaude(request.model) {
            // Two breakpoints: the system prompt, and the newest user turn so the next step re-reads the run.
            if let system = encoded.firstIndex(where: { $0["role"] as? String == "system" }) { markCache(&encoded[system]) }
            if let user = encoded.lastIndex(where: { $0["role"] as? String == "user" }) { markCache(&encoded[user]) }
        }
        var object: [String: Any] = [
            "model": request.model,
            "stream": true,
            "stream_options": ["include_usage": true],
            "messages": encoded,
        ]
        if let effort = request.effort {
            if isOpenRouter(request.baseURL) {
                // OpenRouter takes a reasoning object, and its top level is xhigh.
                object["reasoning"] = ["effort": effort == .max ? Effort.xhigh.rawValue : effort.rawValue]
            } else {
                object["reasoning_effort"] = effort.rawValue
            }
        }
        if !request.tools.isEmpty {
            object["tools"] = request.tools.map { tool -> [String: Any] in
                let parameters = (try? JSONSerialization.jsonObject(with: Data(tool.parametersJSON.utf8))) ?? [String: Any]()
                return ["type": "function",
                        "function": ["name": tool.name, "description": tool.description, "parameters": parameters]]
            }
        }
        return try JSONSerialization.data(withJSONObject: object)
    }

    static func urlRequest(for request: ChatRequest) throws -> URLRequest {
        var urlRequest = URLRequest(url: try endpoint(request.baseURL, "/chat/completions"))
        urlRequest.httpMethod = "POST"
        // URLRequest's timeout is the longest gap between bytes, which is what a stream idle timeout means.
        urlRequest.timeoutInterval = request.idleTimeout > 0 ? request.idleTimeout : Profile.defaultIdleTimeout
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        authorize(&urlRequest, apiKey: request.apiKey, scheme: request.authScheme, headers: request.headers)
        urlRequest.httpBody = try body(for: request)
        return urlRequest
    }

    /// Decodes one `data:` payload of a streamed chat completion.
    public static func decode(_ payload: String) -> [StreamEvent] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { return [] }
        var events: [StreamEvent] = []
        if let choices = object["choices"] as? [[String: Any]], let delta = choices.first?["delta"] as? [String: Any] {
            // Providers name it `reasoning_content` (DeepSeek, vLLM) or `reasoning` (OpenRouter and others).
            if let thinking = (delta["reasoning_content"] as? String) ?? (delta["reasoning"] as? String), !thinking.isEmpty {
                events.append(.reasoning(thinking))
            }
            if let text = delta["content"] as? String, !text.isEmpty {
                events.append(.text(text))
            }
            for (position, call) in ((delta["tool_calls"] as? [[String: Any]]) ?? []).enumerated() {
                let function = call["function"] as? [String: Any]
                events.append(.toolCallDelta(
                    index: (call["index"] as? NSNumber)?.intValue ?? position,
                    id: call["id"] as? String,
                    name: function?["name"] as? String,
                    arguments: function?["arguments"] as? String))
            }
        }
        if let usage = object["usage"] as? [String: Any] {
            let input = (usage["prompt_tokens"] as? NSNumber)?.intValue ?? 0
            let output = (usage["completion_tokens"] as? NSNumber)?.intValue ?? 0
            if input > 0 || output > 0 { events.append(.usage(input: input, output: output)) }
        }
        return events
    }

    public func streamChat(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        // Gateways set to the Anthropic format get the same history converted for /messages.
        if request.format == .anthropic { return AnthropicClient().streamChat(request) }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let urlRequest = try Self.urlRequest(for: request)
                    var parser = SSEParser()
                    var completion = StreamCompletion()
                    var status = 0
                    var errorBody = Data()
                    for try await chunk in HTTP.stream(urlRequest) {
                        switch chunk {
                        case .status(let code):
                            status = code
                        case .data(let data):
                            guard (200..<300).contains(status) else {
                                errorBody.append(data)
                                continue
                            }
                            for payload in parser.feed(data) {
                                try completion.observe(payload)
                                for event in Self.decode(payload) { continuation.yield(event) }
                            }
                        }
                    }
                    try Task.checkCancellation()
                    guard (200..<300).contains(status) else { throw APIError.from(status: status, body: errorBody) }
                    try completion.validate()
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Model IDs advertised by the endpoint's `/models`.
    public func listModels(baseURL: String, apiKey: String, authScheme: AuthScheme = .bearer,
                           headers: [HTTPHeader] = [], format: APIFormat = .openAI, timeout: TimeInterval = 30) async throws -> [String] {
        // Anthropic pages /models at 20 entries unless asked for more.
        let path = format == .anthropic ? "/models?limit=1000" : "/models"
        var urlRequest = URLRequest(url: try Self.endpoint(baseURL, path))
        urlRequest.timeoutInterval = timeout
        Self.authorize(&urlRequest, apiKey: apiKey, scheme: authScheme,
                       headers: format == .anthropic ? AnthropicClient.versioned(headers) : headers)
        let (status, body) = try await HTTP.collect(urlRequest)
        guard (200..<300).contains(status) else { throw APIError.from(status: status, body: body) }
        let object = try? JSONSerialization.jsonObject(with: body)
        let entries = ((object as? [String: Any])?["data"] as? [[String: Any]]) ?? (object as? [[String: Any]]) ?? []
        return entries.compactMap { $0["id"] as? String }.sorted()
    }
}
