import Foundation

/// The TCP ports a server listens on, for the preview's list of what can be opened.
public enum ListeningPorts {
    /// POSIX sh: `ss` where it exists (Linux), `netstat` otherwise (BSD, macOS, BusyBox). Prints nothing when
    /// neither is there.
    public static let command = "ss -ltnH 2>/dev/null || netstat -ltn 2>/dev/null || netstat -an -p tcp 2>/dev/null"

    /// Ports in listening lines of `ss -ltnH` or `netstat -ltn`/`netstat -an`, without SSH, sorted. The local
    /// address is the first `host:port`, `host.port` (BSD) or `*.port` field of the line.
    public static func parse(_ output: String, excluding excluded: Set<Int> = [22]) -> [Int] {
        var ports = Set<Int>()
        for line in output.split(whereSeparator: \.isNewline) {
            let text = String(line)
            guard text.uppercased().contains("LISTEN") else { continue }
            for field in text.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
                guard let separator = field.lastIndex(where: { $0 == ":" || $0 == "." }) else { continue }
                let tail = field[field.index(after: separator)...]
                let head = field[..<separator]
                guard !head.isEmpty, !tail.isEmpty, tail.allSatisfy(\.isNumber), let port = Int(tail),
                      (1...65_535).contains(port) else { continue }
                if !excluded.contains(port) { ports.insert(port) }
                break
            }
        }
        return ports.sorted()
    }
}
