import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The agent's long-term notes, one per line in a small text file. `remember` adds to them, the system
/// prompt shows them, and they outlive compaction and new topics.
public struct MemoryStore: Sendable {
    public let file: URL
    /// Characters the notes may take in total: they ride along with every request.
    public static let limit = 6_000

    public init(file: URL) {
        self.file = file
    }

    public func load() -> String {
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Replaces the notes. Empty text removes the file.
    public func save(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data((trimmed + "\n").utf8).write(to: file, options: .atomic)
    }

    public var notes: [String] {
        load().split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// More for the agent to do, on top of any tool box: search the web, call APIs, keep long-term notes,
/// and tidy files in the on-device workspace.
public struct ExtraTools: ToolRunning {
    public var base: ToolRunning
    /// The on-device workspace while the file tools act there. Nil when they act on an SSH project, where
    /// the shell moves and deletes files.
    public var workspace: URL?
    public var memory: MemoryStore?

    public init(base: ToolRunning, workspace: URL?, memory: MemoryStore?) {
        self.base = base
        self.workspace = workspace
        self.memory = memory
    }

    /// Calls that are asked about every time: a standing yes would cover too much.
    public static let askEveryTime: Set<String> = ["http_request", "delete_file", "move_file"]

    /// What the system prompt says about these tools.
    public static let promptLines = [
        "web_search finds pages and fetch_url reads them; http_request calls APIs with any method, headers and a body.",
        "remember saves a one-line note to long-term memory when the user states something lasting: their stack, servers, naming, how they like things done. Your notes are shown to you in every request, so do not ask again for what they already hold; forget removes a note that no longer holds.",
    ]

    static let webSearch = ToolSpec(
        name: "web_search",
        description: "Search the web. Returns titles, links and short descriptions; read a page with fetch_url.",
        parametersJSON: #"{"type":"object","properties":{"query":{"type":"string"},"max_results":{"type":"integer","description":"Default 8, at most 20"}},"required":["query"]}"#)

    static let httpRequest = ToolSpec(
        name: "http_request",
        description: "Send an HTTP request with any method, headers and body, for APIs and webhooks: POST, PUT, PATCH, DELETE, or a GET that needs headers. Returns the status and the body as text. Use fetch_url to simply read a page.",
        parametersJSON: #"{"type":"object","properties":{"method":{"type":"string","enum":["GET","POST","PUT","PATCH","DELETE","HEAD"]},"url":{"type":"string"},"headers":{"type":"array","items":{"type":"string"},"description":"One per header, as Name: value"},"body":{"type":"string","description":"The request body; JSON goes in as text"},"timeout_seconds":{"type":"number","description":"Default 30, max 120"}},"required":["method","url"]}"#)

    static let rememberNote = ToolSpec(
        name: "remember",
        description: "Save a one-line note to long-term memory: a fact, preference or decision the user will expect you to know in later topics. The notes are shown to you at the start of every request and outlive compaction. Never store passwords, keys or tokens.",
        parametersJSON: #"{"type":"object","properties":{"note":{"type":"string"}},"required":["note"]}"#)

    static let forgetNote = ToolSpec(
        name: "forget",
        description: "Remove notes from long-term memory: every note that contains the given text.",
        parametersJSON: #"{"type":"object","properties":{"note":{"type":"string","description":"The note, or a part of it"}},"required":["note"]}"#)

    static let deleteFile = ToolSpec(
        name: "delete_file",
        description: "Delete a file or an empty folder in the on-device workspace.",
        parametersJSON: #"{"type":"object","properties":{"path":{"type":"string","description":"Relative to the workspace root"},"recursive":{"type":"boolean","description":"Delete a folder together with everything in it"}},"required":["path"]}"#)

    static let moveFile = ToolSpec(
        name: "move_file",
        description: "Move or rename a file or folder in the on-device workspace. Missing folders on the way are created; an existing destination is never overwritten.",
        parametersJSON: #"{"type":"object","properties":{"from":{"type":"string"},"to":{"type":"string"}},"required":["from","to"]}"#)

    var extras: [ToolSpec] {
        var list = [Self.webSearch, Self.httpRequest]
        if memory != nil { list += [Self.rememberNote, Self.forgetNote] }
        if workspace != nil { list += [Self.deleteFile, Self.moveFile] }
        return list
    }

    func isExtra(_ name: String) -> Bool {
        extras.contains(where: { $0.name == name })
    }

    public var specs: [ToolSpec] { base.specs + extras }

    /// Notes stay inside the app, so they are saved without asking. The rest reaches out or deletes.
    public func needsApproval(_ call: ToolCall) -> Bool {
        guard isExtra(call.name) else { return base.needsApproval(call) }
        return call.name != "remember" && call.name != "forget"
    }

    public func summary(_ call: ToolCall) -> String {
        guard isExtra(call.name) else { return base.summary(call) }
        switch call.name {
        case "web_search":
            return "search " + Self.oneLine(call.string("query") ?? "")
        case "http_request":
            return (call.string("method") ?? "GET").uppercased() + " " + (call.string("url") ?? "")
        case "remember":
            return "remember: " + Self.oneLine(call.string("note") ?? "")
        case "forget":
            return "forget: " + Self.oneLine(call.string("note") ?? "")
        case "delete_file":
            return "delete " + (call.string("path") ?? "") + (call.flag("recursive") ? " with its contents" : "")
        case "move_file":
            return "move " + (call.string("from") ?? "") + " → " + (call.string("to") ?? "")
        default:
            return call.name
        }
    }

    /// What an approval prompt shows under an http_request: its headers and the start of its body.
    public static func preview(_ call: ToolCall) -> String? {
        guard call.name == "http_request" else { return nil }
        var lines = headers(of: call).map { $0.0 + ": " + $0.1 }
        if let body = call.string("body"), !body.isEmpty {
            if !lines.isEmpty { lines.append("") }
            lines.append(body.count > 1_500 ? String(body.prefix(1_500)) + "…" : body)
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    public func run(_ call: ToolCall, onOutput: @escaping @Sendable (String) -> Void) async -> ToolResult {
        guard isExtra(call.name) else { return await base.run(call, onOutput: onOutput) }
        do {
            switch call.name {
            case "web_search": return try await search(call)
            case "http_request": return try await sendRequest(call)
            case "remember": return remember(call)
            case "forget": return forget(call)
            case "delete_file": return try deleteFile(call)
            case "move_file": return try moveFile(call)
            default: return ToolResult(text: "unknown tool: \(call.name)", isError: true)
            }
        } catch is CancellationError {
            return ToolResult(text: "cancelled", isError: true)
        } catch {
            return ToolResult(text: "error: \(error.localizedDescription)", isError: true)
        }
    }

    static func oneLine(_ text: String, limit: Int = 100) -> String {
        let line = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return line.count > limit ? String(line.prefix(limit - 1)) + "…" : line
    }

    // MARK: Web

    private func search(_ call: ToolCall) async throws -> ToolResult {
        let query = (call.string("query") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { throw ToolError(message: "missing argument: query") }
        let count = min(max(call.integer("max_results") ?? 8, 1), 20)
        var found: [WebSearch.Result] = []
        var problem = "no results in the page"
        for endpoint in WebSearch.endpoints {
            try Task.checkCancellation()
            guard let url = WebSearch.address(endpoint, query: query) else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            request.setValue(WebSearch.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("text/html", forHTTPHeaderField: "Accept")
            request.setValue("en-US,en;q=0.8", forHTTPHeaderField: "Accept-Language")
            do {
                let (status, body) = try await HTTP.collect(request, limit: 600_000)
                found = WebSearch.parse(String(decoding: body, as: UTF8.self))
                if !found.isEmpty { break }
                problem = "HTTP \(status), no results in the page"
            } catch {
                problem = error.localizedDescription
            }
        }
        try Task.checkCancellation()
        guard !found.isEmpty else {
            return ToolResult(text: "no results for \(query) (\(problem)). try other words, or fetch_url a site you know", isError: true)
        }
        return ToolResult(text: WebSearch.render(Array(found.prefix(count))))
    }

    /// The headers of an http_request call: a list of `Name: value`, or an object from models that send one.
    static func headers(of call: ToolCall) -> [(String, String)] {
        let value = call.argumentValues["headers"]
        var pairs: [(String, String)] = []
        if let object = value as? [String: Any] {
            for name in object.keys.sorted() {
                if let text = object[name] as? String {
                    pairs.append((name, text))
                } else if let number = object[name] as? NSNumber {
                    pairs.append((name, number.stringValue))
                }
            }
            return pairs
        }
        var lines: [String] = []
        if let list = value as? [Any] {
            lines = list.compactMap { $0 as? String }
        } else if let text = value as? String {
            lines = text.components(separatedBy: "\n")
        }
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            let text = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { pairs.append((name, text)) }
        }
        return pairs
    }

    private func sendRequest(_ call: ToolCall) async throws -> ToolResult {
        let method = (call.string("method") ?? "GET").uppercased()
        guard ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD"].contains(method) else {
            throw ToolError(message: "unsupported method: \(method)")
        }
        guard let raw = call.string("url"), let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host != nil else {
            throw ToolError(message: "only http and https URLs are supported")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = min(max(call.number("timeout_seconds") ?? 30, 1), 120)
        for (name, value) in Self.headers(of: call) { request.setValue(value, forHTTPHeaderField: name) }
        if let body = call.string("body"), !body.isEmpty, method != "GET", method != "HEAD" {
            request.httpBody = Data(body.utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                let json = body.hasPrefix("{") || body.hasPrefix("[")
                request.setValue(json ? "application/json" : "text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
            }
        }
        let (status, data) = try await HTTP.collect(request, limit: 400_000)
        let text = String(decoding: data, as: UTF8.self)
        return ToolResult(text: "HTTP \(status)\n" + Truncate.middle(text), isError: !(200..<400).contains(status))
    }

    // MARK: Memory

    private func remember(_ call: ToolCall) -> ToolResult {
        guard let memory else { return ToolResult(text: "memory is not available here", isError: true) }
        let note = Self.oneLine(call.string("note") ?? "", limit: 400)
        guard !note.isEmpty else { return ToolResult(text: "missing argument: note", isError: true) }
        var notes = memory.notes
        if notes.contains(where: { $0.caseInsensitiveCompare(note) == .orderedSame }) {
            return ToolResult(text: "already remembered")
        }
        notes.append(note)
        let text = notes.joined(separator: "\n")
        guard text.count <= MemoryStore.limit else {
            return ToolResult(text: "memory is full (\(MemoryStore.limit) characters). forget a note that no longer matters, then try again", isError: true)
        }
        memory.save(text)
        return ToolResult(text: "remembered (\(notes.count) notes in memory)")
    }

    private func forget(_ call: ToolCall) -> ToolResult {
        guard let memory else { return ToolResult(text: "memory is not available here", isError: true) }
        let text = Self.oneLine(call.string("note") ?? "", limit: 400)
        guard !text.isEmpty else { return ToolResult(text: "missing argument: note", isError: true) }
        let notes = memory.notes
        let kept = notes.filter { !$0.localizedCaseInsensitiveContains(text) }
        guard kept.count < notes.count else { return ToolResult(text: "no note contains: \(text)", isError: true) }
        memory.save(kept.joined(separator: "\n"))
        return ToolResult(text: "forgot \(notes.count - kept.count), \(kept.count) left in memory")
    }

    // MARK: Workspace files

    private func workspacePath(_ call: ToolCall, _ key: String, in workspace: URL) throws -> (path: String, url: URL) {
        let path = (call.string(key) ?? "").trimmingCharacters(in: .whitespaces)
        guard !path.isEmpty else { throw ToolError(message: "missing argument: \(key)") }
        let url = try WorkspacePath.resolve(path, in: workspace)
        guard url.path != workspace.standardizedFileURL.resolvingSymlinksInPath().path else {
            throw ToolError(message: "that is the workspace itself: \(path)")
        }
        return (path, url)
    }

    private func deleteFile(_ call: ToolCall) throws -> ToolResult {
        guard let workspace else { throw ToolError(message: "delete_file works in the on-device workspace") }
        let target = try workspacePath(call, "path", in: workspace)
        let files = FileManager.default
        var isDirectory: ObjCBool = false
        guard files.fileExists(atPath: target.url.path, isDirectory: &isDirectory) else {
            throw ToolError(message: "no such file or folder: \(target.path)")
        }
        if isDirectory.boolValue, !call.flag("recursive") {
            let count = ((try? files.contentsOfDirectory(atPath: target.url.path)) ?? []).count
            guard count == 0 else {
                throw ToolError(message: "\(target.path) is a folder with \(count) items; pass recursive: true to delete it with them")
            }
        }
        try files.removeItem(at: target.url)
        return ToolResult(text: "deleted \(target.path)")
    }

    private func moveFile(_ call: ToolCall) throws -> ToolResult {
        guard let workspace else { throw ToolError(message: "move_file works in the on-device workspace") }
        let source = try workspacePath(call, "from", in: workspace)
        let destination = try workspacePath(call, "to", in: workspace)
        let files = FileManager.default
        guard files.fileExists(atPath: source.url.path) else {
            throw ToolError(message: "no such file or folder: \(source.path)")
        }
        guard !files.fileExists(atPath: destination.url.path) else {
            throw ToolError(message: "\(destination.path) already exists")
        }
        try files.createDirectory(at: destination.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.moveItem(at: source.url, to: destination.url)
        return ToolResult(text: "moved \(source.path) to \(destination.path)")
    }
}

/// Web search without an API key, through DuckDuckGo's HTML pages.
enum WebSearch {
    struct Result: Equatable {
        var title: String
        var url: String
        var snippet: String
    }

    static let endpoints = ["https://html.duckduckgo.com/html/", "https://lite.duckduckgo.com/lite/"]
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

    static func address(_ endpoint: String, query: String) -> URL? {
        guard var components = URLComponents(string: endpoint) else { return nil }
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        // A plus sign in a query string means a space; keep the user's own (c++) as one.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    /// Reads the results out of the page: every result link goes through `/l/?uddg=<the real address>`.
    static func parse(_ html: String) -> [Result] {
        guard let anchor = try? NSRegularExpression(pattern: #"<a\b([^>]*)>([\s\S]*?)</a>"#, options: [.caseInsensitive]),
              let link = try? NSRegularExpression(pattern: #"href\s*=\s*["']([^"']+)["']"#, options: [.caseInsensitive]) else {
            return []
        }
        var results: [Result] = []
        var positions: [String: Int] = [:]
        for match in anchor.matches(in: html, options: [], range: NSRange(html.startIndex..., in: html)) {
            guard let attributesRange = Range(match.range(at: 1), in: html),
                  let bodyRange = Range(match.range(at: 2), in: html) else { continue }
            let attributes = String(html[attributesRange])
            guard attributes.contains("uddg="),
                  let found = link.firstMatch(in: attributes, options: [], range: NSRange(attributes.startIndex..., in: attributes)),
                  let hrefRange = Range(found.range(at: 1), in: attributes),
                  let address = target(String(attributes[hrefRange])) else { continue }
            let text = plain(String(html[bodyRange]))
            if attributes.contains("result__snippet") {
                if let index = positions[address] { results[index].snippet = text }
            } else if attributes.contains("result__url") {
                continue
            } else if positions[address] == nil, !text.isEmpty {
                positions[address] = results.count
                results.append(Result(title: text, url: address, snippet: ""))
            }
        }
        return results
    }

    /// The address behind a redirect link, or nil for ads and links back to the search engine.
    static func target(_ href: String) -> String? {
        var link = href.replacingOccurrences(of: "&amp;", with: "&")
        if link.hasPrefix("//") { link = "https:" + link }
        guard let components = URLComponents(string: link),
              let value = components.queryItems?.first(where: { $0.name == "uddg" })?.value,
              let url = URL(string: value), let host = url.host?.lowercased(),
              url.scheme == "http" || url.scheme == "https",
              !host.hasSuffix("duckduckgo.com") else { return nil }
        return value
    }

    static func plain(_ html: String) -> String {
        var text = ToolBox.stripHTML(html)
        for (entity, value) in [("&#x27;", "'"), ("&#x2F;", "/"), ("&apos;", "'")] {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        return text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    }

    static func render(_ results: [Result]) -> String {
        results.enumerated().map { index, result -> String in
            var lines = ["\(index + 1). \(result.title)", "   \(result.url)"]
            if !result.snippet.isEmpty { lines.append("   \(result.snippet)") }
            return lines.joined(separator: "\n")
        }
        .joined(separator: "\n")
    }
}
