import Foundation

/// Light syntax colouring for the file editor: comments, strings, numbers and keywords, by the file's
/// name. It is a set of regular expressions, not a parser, so it is fast enough to run on every pause in
/// typing and wrong only in corners (a `#` inside a string in some languages, nested comments).
public enum Syntax {
    public enum Kind: String, Sendable, CaseIterable {
        case comment, string, number, keyword, type, tag, key
    }

    public struct Token: Equatable, Sendable {
        /// UTF-16 offsets, as `NSString` and `NSAttributedString` count.
        public var location: Int
        public var length: Int
        public var kind: Kind

        public init(location: Int, length: Int, kind: Kind) {
            self.location = location
            self.length = length
            self.kind = kind
        }
    }

    public struct Language: Sendable {
        public var name: String
        var lineComment: [String]
        var blockComment: (open: String, close: String)?
        var keywords: [String]
        var types: [String] = []
        /// Backticks are strings (JS template literals, Go raw strings, shell command substitution).
        var backtickStrings = false
        /// Triple-quoted strings (Python, Swift, Kotlin).
        var tripleQuotes = false
        /// `key:` at the start of a line (YAML), `"key":` (JSON), `key =` (TOML, .env).
        var keys: KeyStyle = .none
        /// `<tag` and `</tag>` (HTML, XML).
        var tags = false
        /// What `'` starts: a string, a one-character literal (Rust, where `'a` is also a lifetime), or nothing.
        var singleQuotes: SingleQuote = .string

        enum SingleQuote: Sendable { case string, character, none }

        enum KeyStyle: Sendable { case none, yaml, json, assignment }
    }

    /// The language for a file name, or nil for plain text.
    public static func language(forFileName name: String) -> Language? {
        let lower = (name as NSString).lastPathComponent.lowercased()
        let ext = (lower as NSString).pathExtension
        switch lower {
        case "dockerfile", "containerfile": return dockerfile
        case "makefile", "gnumakefile": return shell
        case ".env", ".bashrc", ".zshrc", ".profile", ".bash_profile": return lower == ".env" ? env : shell
        default: break
        }
        if lower.hasPrefix(".env.") { return env }
        switch ext {
        case "swift": return swift
        case "py", "pyi": return python
        case "js", "jsx", "mjs", "cjs", "ts", "tsx", "mts", "cts": return javascript
        case "go": return go
        case "rs": return rust
        case "c", "h", "cc", "cpp", "cxx", "hpp", "hh", "m", "mm": return c
        case "java", "kt", "kts", "scala", "cs", "dart": return java
        case "rb": return ruby
        case "php": return php
        case "sh", "bash", "zsh", "fish", "ksh": return shell
        case "json", "jsonc", "json5": return json
        case "yaml", "yml": return yaml
        case "toml", "ini", "cfg", "conf": return toml
        case "html", "htm", "xml", "svg", "plist", "vue", "svelte": return markup
        case "css", "scss", "sass", "less": return css
        case "sql": return sql
        case "lua": return lua
        case "md", "markdown": return nil
        default: return nil
        }
    }

    /// Coloured ranges of `text` in `language`, in order, not overlapping.
    public static func tokens(in text: String, language: Language) -> [Token] {
        let source = text as NSString
        let length = source.length
        guard length > 0 else { return [] }
        var tokens: [Token] = []
        // Comments and strings first: once a range is claimed, keywords and numbers inside it are skipped.
        var claimed = IndexSet()

        func claim(_ pattern: String, _ kind: Kind, options: NSRegularExpression.Options = [], group: Int = 0) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            regex.enumerateMatches(in: text, options: [], range: NSRange(location: 0, length: length)) { match, _, _ in
                guard let match else { return }
                let range = match.range(at: group)
                guard range.location != NSNotFound, range.length > 0 else { return }
                let span = range.location..<(range.location + range.length)
                guard !claimed.intersects(integersIn: span) else { return }
                claimed.insert(integersIn: span)
                tokens.append(Token(location: range.location, length: range.length, kind: kind))
            }
        }

        // One pass over comments and strings together, so whichever starts first wins: `"a # b"` is a string
        // and `# "quoted"` is a comment.
        var alternatives: [(String, Kind)] = []
        if let block = language.blockComment {
            alternatives.append((NSRegularExpression.escapedPattern(for: block.open) + "[\\s\\S]*?(?:" + NSRegularExpression.escapedPattern(for: block.close) + "|$(?![\\s\\S]))", .comment))
        }
        for marker in language.lineComment {
            alternatives.append((NSRegularExpression.escapedPattern(for: marker) + "[^\\n]*", .comment))
        }
        if language.tripleQuotes {
            alternatives.append(("\"\"\"[\\s\\S]*?(?:\"\"\"|$(?![\\s\\S]))", .string))
            alternatives.append(("'''[\\s\\S]*?(?:'''|$(?![\\s\\S]))", .string))
        }
        alternatives.append(("\"(?:[^\"\\\\\\n]|\\\\.)*\"?", .string))
        switch language.singleQuotes {
        case .string: alternatives.append(("'(?:[^'\\\\\\n]|\\\\.)*'?", .string))
        case .character: alternatives.append(("'(?:\\\\.|[^'\\\\\\n])'", .string))
        case .none: break
        }
        if language.backtickStrings {
            alternatives.append(("`(?:[^`\\\\]|\\\\.)*`?", .string))
        }
        let combined = alternatives.map { "(" + $0.0 + ")" }.joined(separator: "|")
        if let regex = try? NSRegularExpression(pattern: combined, options: [.anchorsMatchLines]) {
            regex.enumerateMatches(in: text, options: [], range: NSRange(location: 0, length: length)) { match, _, _ in
                guard let match else { return }
                for (index, alternative) in alternatives.enumerated() {
                    let range = match.range(at: index + 1)
                    guard range.location != NSNotFound, range.length > 0 else { continue }
                    let kind = alternative.1
                    claimed.insert(integersIn: range.location..<(range.location + range.length))
                    tokens.append(Token(location: range.location, length: range.length, kind: kind))
                    break
                }
            }
        }

        switch language.keys {
        case .yaml:
            claim("^[ \\t-]*([A-Za-z0-9_.\\-/\"' ]+?)[ \\t]*:(?=[ \\t]|$)", .key, options: [.anchorsMatchLines], group: 1)
        case .json:
            // A string followed by a colon is a key: it was claimed as a string above, so recolour it.
            if let regex = try? NSRegularExpression(pattern: "(\"(?:[^\"\\\\\\n]|\\\\.)*\")\\s*:", options: []) {
                regex.enumerateMatches(in: text, options: [], range: NSRange(location: 0, length: length)) { match, _, _ in
                    guard let range = match?.range(at: 1), range.location != NSNotFound else { return }
                    if let index = tokens.firstIndex(where: { $0.location == range.location && $0.length == range.length }) {
                        tokens[index].kind = .key
                    }
                }
            }
        case .assignment:
            claim("^[ \\t]*(?:export[ \\t]+)?([A-Za-z_][A-Za-z0-9_.\\-]*)[ \\t]*=", .key, options: [.anchorsMatchLines], group: 1)
            claim("^[ \\t]*(\\[[^\\]\\n]*\\])", .type, options: [.anchorsMatchLines], group: 1)
        case .none:
            break
        }
        if language.tags {
            claim("</?([A-Za-z][A-Za-z0-9:_\\-]*)", .tag, group: 1)
        }
        if !language.keywords.isEmpty {
            let words = language.keywords.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
            claim("(?<![A-Za-z0-9_$@.])(?:" + words + ")(?![A-Za-z0-9_$])", .keyword)
        }
        if !language.types.isEmpty {
            let words = language.types.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
            claim("(?<![A-Za-z0-9_$])(?:" + words + ")(?![A-Za-z0-9_$])", .type)
        }
        claim("(?<![A-Za-z0-9_$.])(?:0[xX][0-9a-fA-F_]+|0[bB][01_]+|[0-9][0-9_]*(?:\\.[0-9_]+)?(?:[eE][+-]?[0-9]+)?)(?![A-Za-z0-9_])", .number)
        return tokens.sorted { $0.location < $1.location }
    }

    // MARK: Languages

    static let literals = ["true", "false", "null", "nil", "None", "True", "False", "undefined", "self", "this", "super"]

    public static let swift = Language(
        name: "Swift", lineComment: ["//"], blockComment: ("/*", "*/"),
        keywords: ["func", "let", "var", "if", "else", "guard", "return", "for", "in", "while", "repeat", "switch", "case",
                   "default", "break", "continue", "struct", "class", "enum", "protocol", "extension", "import", "init",
                   "deinit", "throws", "throw", "try", "catch", "do", "async", "await", "public", "private", "internal",
                   "fileprivate", "open", "static", "final", "override", "mutating", "where", "some", "any", "typealias",
                   "inout", "defer", "lazy", "weak", "unowned", "actor", "nonisolated", "is", "as"] + literals,
        types: ["String", "Int", "Double", "Bool", "Array", "Dictionary", "Set", "Optional", "Void", "Any", "Self", "URL", "Data"],
        tripleQuotes: true)
    public static let python = Language(
        name: "Python", lineComment: ["#"], blockComment: nil,
        keywords: ["def", "class", "return", "if", "elif", "else", "for", "while", "in", "not", "and", "or", "is",
                   "import", "from", "as", "with", "try", "except", "finally", "raise", "pass", "break", "continue",
                   "lambda", "yield", "async", "await", "global", "nonlocal", "assert", "del", "match", "case"] + literals,
        types: ["int", "str", "float", "bool", "list", "dict", "set", "tuple", "bytes", "object"],
        tripleQuotes: true)
    public static let javascript = Language(
        name: "JavaScript", lineComment: ["//"], blockComment: ("/*", "*/"),
        keywords: ["function", "const", "let", "var", "if", "else", "return", "for", "while", "do", "switch", "case",
                   "default", "break", "continue", "class", "extends", "new", "import", "export", "from", "as", "async",
                   "await", "try", "catch", "finally", "throw", "typeof", "instanceof", "in", "of", "delete", "void",
                   "yield", "interface", "type", "enum", "implements", "public", "private", "protected", "readonly",
                   "static", "declare", "namespace", "keyof"] + literals,
        types: ["string", "number", "boolean", "any", "unknown", "never", "Promise", "Array", "Record", "object"],
        backtickStrings: true)
    public static let go = Language(
        name: "Go", lineComment: ["//"], blockComment: ("/*", "*/"),
        keywords: ["func", "package", "import", "var", "const", "type", "struct", "interface", "map", "chan", "if",
                   "else", "for", "range", "switch", "case", "default", "break", "continue", "return", "go", "defer",
                   "select", "fallthrough", "goto"] + literals,
        types: ["string", "int", "int64", "int32", "uint", "byte", "rune", "float64", "bool", "error", "any"],
        backtickStrings: true)
    public static let rust = Language(
        name: "Rust", lineComment: ["//"], blockComment: ("/*", "*/"),
        keywords: ["fn", "let", "mut", "const", "static", "if", "else", "match", "for", "while", "loop", "in", "return",
                   "break", "continue", "struct", "enum", "trait", "impl", "pub", "use", "mod", "crate", "where", "as",
                   "ref", "move", "async", "await", "dyn", "unsafe", "type", "Self"] + literals,
        types: ["String", "str", "i32", "i64", "u8", "u32", "u64", "usize", "f64", "bool", "Vec", "Option", "Result", "Box"],
        singleQuotes: .character)
    public static let c = Language(
        name: "C", lineComment: ["//"], blockComment: ("/*", "*/"),
        keywords: ["if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "return",
                   "struct", "union", "enum", "typedef", "static", "const", "extern", "sizeof", "goto", "volatile",
                   "inline", "class", "public", "private", "protected", "virtual", "template", "typename", "namespace",
                   "using", "new", "delete", "auto", "#include", "#define", "#if", "#ifdef", "#ifndef", "#endif",
                   "#else", "#pragma", "@interface", "@implementation", "@end", "@property"] + literals,
        types: ["int", "char", "void", "float", "double", "long", "short", "unsigned", "signed", "bool", "size_t"])
    public static let java = Language(
        name: "Java", lineComment: ["//"], blockComment: ("/*", "*/"),
        keywords: ["class", "interface", "enum", "extends", "implements", "public", "private", "protected", "static",
                   "final", "abstract", "void", "new", "return", "if", "else", "for", "while", "do", "switch", "case",
                   "default", "break", "continue", "try", "catch", "finally", "throw", "throws", "import", "package",
                   "fun", "val", "var", "when", "object", "data", "override", "suspend", "is", "as", "in"] + literals,
        types: ["String", "int", "long", "double", "float", "boolean", "char", "byte", "List", "Map", "Int", "Unit"],
        tripleQuotes: true)
    public static let ruby = Language(
        name: "Ruby", lineComment: ["#"], blockComment: nil,
        keywords: ["def", "class", "module", "end", "if", "elsif", "else", "unless", "while", "until", "for", "in",
                   "do", "return", "yield", "begin", "rescue", "ensure", "raise", "require", "include", "attr_accessor",
                   "then", "case", "when", "and", "or", "not"] + literals)
    public static let php = Language(
        name: "PHP", lineComment: ["//", "#"], blockComment: ("/*", "*/"),
        keywords: ["function", "class", "public", "private", "protected", "static", "return", "if", "else", "elseif",
                   "foreach", "for", "while", "as", "new", "echo", "use", "namespace", "try", "catch", "throw", "array",
                   "fn", "match"] + literals)
    public static let shell = Language(
        name: "Shell", lineComment: ["#"], blockComment: nil,
        keywords: ["if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done", "case", "esac", "in",
                   "function", "return", "local", "export", "readonly", "set", "unset", "echo", "exit", "source", "sudo"],
        backtickStrings: true)
    public static let json = Language(
        name: "JSON", lineComment: [], blockComment: nil, keywords: ["true", "false", "null"], keys: .json)
    public static let yaml = Language(
        name: "YAML", lineComment: ["#"], blockComment: nil, keywords: ["true", "false", "null", "yes", "no", "on", "off"],
        keys: .yaml)
    public static let toml = Language(
        name: "TOML", lineComment: ["#", ";"], blockComment: nil, keywords: ["true", "false"], keys: .assignment)
    public static let env = Language(
        name: "Env", lineComment: ["#"], blockComment: nil, keywords: ["export"], keys: .assignment)
    public static let markup = Language(
        name: "HTML", lineComment: [], blockComment: ("<!--", "-->"), keywords: [], tags: true)
    public static let css = Language(
        name: "CSS", lineComment: [], blockComment: ("/*", "*/"),
        keywords: ["@media", "@import", "@keyframes", "!important", "@tailwind", "@apply"])
    public static let sql = Language(
        name: "SQL", lineComment: ["--"], blockComment: ("/*", "*/"),
        keywords: ["SELECT", "FROM", "WHERE", "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE", "CREATE", "TABLE",
                   "DROP", "ALTER", "INDEX", "JOIN", "LEFT", "RIGHT", "INNER", "OUTER", "ON", "AND", "OR", "NOT", "NULL",
                   "AS", "ORDER", "BY", "GROUP", "HAVING", "LIMIT", "PRIMARY", "KEY", "REFERENCES", "DEFAULT", "UNIQUE",
                   "select", "from", "where", "insert", "into", "values", "update", "set", "delete", "create", "table",
                   "join", "on", "and", "or", "not", "null", "as", "order", "by", "group", "limit"])
    public static let lua = Language(
        name: "Lua", lineComment: ["--"], blockComment: nil,
        keywords: ["function", "local", "end", "if", "then", "else", "elseif", "for", "while", "do", "return", "in",
                   "repeat", "until", "and", "or", "not", "nil", "true", "false"])
    public static let dockerfile = Language(
        name: "Dockerfile", lineComment: ["#"], blockComment: nil,
        keywords: ["FROM", "RUN", "CMD", "COPY", "ADD", "ENV", "ARG", "WORKDIR", "EXPOSE", "ENTRYPOINT", "USER",
                   "VOLUME", "LABEL", "HEALTHCHECK", "AS", "SHELL", "STOPSIGNAL", "ONBUILD"])
}
