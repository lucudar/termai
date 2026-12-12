import Foundation

public enum Markdown {
    public struct Segment: Equatable, Sendable {
        public var isCode: Bool
        public var text: String
    }

    /// One block of prose, as a chat shows it. Inline marks (**bold**, `code`, links) stay in the text.
    public enum Block: Equatable, Sendable {
        case paragraph(String)
        /// `level` is 1 for `#`, up to 6.
        case heading(level: Int, text: String)
        /// A list item. `marker` is "•" for a bullet, "3." for a numbered item, "☐" or "☑" for a task.
        /// `depth` counts the nesting from 0.
        case item(marker: String, depth: Int, text: String)
        case quote(String)
        case rule
        /// A table: its header, then the rows, each as wide as the header.
        case table(header: [String], rows: [[String]])
    }

    /// Splits text into prose and fenced code blocks. An unclosed fence (mid-stream) is treated as code.
    public static func segments(_ text: String) -> [Segment] {
        var segments: [Segment] = []
        var current: [Substring] = []
        var inCode = false

        func flush() {
            let joined = current.joined(separator: "\n")
            current = []
            let body = inCode ? joined : joined.trimmingCharacters(in: .newlines)
            if !body.isEmpty { segments.append(Segment(isCode: inCode, text: body)) }
        }

        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                flush()
                inCode.toggle()
            } else {
                current.append(line)
            }
        }
        flush()
        return segments
    }

    /// Splits prose (what `segments` returns outside code) into paragraphs, headings, list items, quotes,
    /// rules and tables. Line breaks inside a paragraph are kept.
    public static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var quote: [String] = []
        var table: [[String]] = []

        // At most one of the three is open at a time.
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: "\n"))) }
            if let header = table.first {
                let rows: [[String]] = table.dropFirst().map { (row: [String]) -> [String] in
                    let padded = row + Array(repeating: "", count: max(0, header.count - row.count))
                    return Array(padded.prefix(header.count))
                }
                blocks.append(.table(header: header, rows: rows))
            }
            paragraph = []
            quote = []
            table = []
        }

        let lines = text.components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                flush()
                continue
            }
            if !table.isEmpty {
                if trimmed.contains("|") {
                    table.append(cells(trimmed))
                    continue
                }
                flush()
            }
            // A header row is a line with a bar whose next line is the `|---|---|` rule.
            if trimmed.contains("|"), index < lines.count, isTableRule(lines[index]) {
                flush()
                table = [cells(trimmed)]
                index += 1
                continue
            }
            let hashes = trimmed.prefix { $0 == "#" }.count
            if (1...6).contains(hashes), trimmed.dropFirst(hashes).hasPrefix(" ") {
                flush()
                let title = trimmed.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
                if !title.isEmpty { blocks.append(.heading(level: hashes, text: title)) }
                continue
            }
            let bare = trimmed.replacingOccurrences(of: " ", with: "")
            if bare.count >= 3, let mark = bare.first, "-*_".contains(mark), bare.allSatisfy({ $0 == mark }) {
                flush()
                blocks.append(.rule)
                continue
            }
            if trimmed.hasPrefix(">") {
                if quote.isEmpty { flush() }
                quote.append(trimmed.dropFirst().trimmingCharacters(in: .whitespaces))
                continue
            }
            if let item = listItem(line: line, trimmed: trimmed) {
                flush()
                blocks.append(item)
                continue
            }
            // An indented line under a list item goes on with that item.
            if paragraph.isEmpty, quote.isEmpty, indent(of: line) >= 2,
               case .item(let marker, let depth, let body)? = blocks.last {
                blocks[blocks.count - 1] = .item(marker: marker, depth: depth, text: body + "\n" + trimmed)
                continue
            }
            if !quote.isEmpty { flush() }
            paragraph.append(trimmed)
        }
        flush()
        return blocks
    }

    /// `- text`, `* text`, `+ text`, `3. text` or `3) text`, with `[ ]` and `[x]` task boxes.
    private static func listItem(line: String, trimmed: String) -> Block? {
        var marker = ""
        var body = ""
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") || trimmed.hasPrefix("• ") {
            marker = "•"
            body = String(trimmed.dropFirst(2))
        } else {
            let digit: ClosedRange<Character> = "0"..."9"
            let digits = trimmed.prefix { digit.contains($0) }
            let rest = trimmed.dropFirst(digits.count)
            guard !digits.isEmpty, digits.count <= 3, rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
            marker = String(digits) + "."
            body = String(rest.dropFirst(2))
        }
        body = body.trimmingCharacters(in: .whitespaces)
        if marker == "•" {
            if body.hasPrefix("[ ] ") {
                marker = "☐"
                body = String(body.dropFirst(4))
            } else if body.hasPrefix("[x] ") || body.hasPrefix("[X] ") {
                marker = "☑"
                body = String(body.dropFirst(4))
            }
        }
        guard !body.isEmpty else { return nil }
        return .item(marker: marker, depth: min(3, indent(of: line) / 2), text: body)
    }

    /// Leading spaces; a tab counts as four.
    private static func indent(of line: String) -> Int {
        var width = 0
        for character in line {
            if character == " " {
                width += 1
            } else if character == "\t" {
                width += 4
            } else {
                break
            }
        }
        return width
    }

    /// The cells of a table row, without the outer bars.
    private static func cells(_ line: String) -> [String] {
        var body = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("|") { body.removeFirst() }
        if body.hasSuffix("|") { body.removeLast() }
        return body.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// `|---|:--:|`, the line under a table's header.
    private static func isTableRule(_ line: String) -> Bool {
        guard line.contains("|"), line.contains("-") else { return false }
        return cells(line).allSatisfy { cell in
            !cell.isEmpty && cell.allSatisfy { $0 == "-" || $0 == ":" }
        }
    }

    public static func export(_ session: Session) -> String {
        var lines = ["# \(session.title)", ""]
        for item in session.transcript {
            switch item.kind {
            case .user: lines.append("**❯ \(item.text)**")
            case .assistant: lines.append(item.text)
            case .tool: lines.append("```\n\(item.title ?? "tool")\n\(item.text)\n```")
            case .info, .error, .thinking: continue
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}
