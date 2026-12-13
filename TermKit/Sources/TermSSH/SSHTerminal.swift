import Citadel
import Foundation
import NIOCore
import NIOSSH

/// An interactive shell on a pseudo-terminal: what `ssh host` gives on a computer. Full-screen programs
/// (vim, htop, less, tmux) work, because the server sees a real terminal of the size the app reports.
/// Bytes go in with `write`, the terminal's size with `resize`; what the shell prints arrives in `onOutput`.
public final class SSHTerminalSession: @unchecked Sendable {
    enum Input: Sendable {
        case bytes([UInt8])
        case resize(cols: Int, rows: Int)
    }

    private let inputs: AsyncStream<Input>.Continuation
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    init(inputs: AsyncStream<Input>.Continuation) {
        self.inputs = inputs
    }

    func attach(_ task: Task<Void, Never>) {
        lock.lock()
        self.task = task
        lock.unlock()
    }

    /// Keys and pasted text, as the terminal encodes them.
    public func write(_ bytes: [UInt8]) {
        inputs.yield(.bytes(bytes))
    }

    public func write(_ text: String) {
        write(Array(text.utf8))
    }

    /// The terminal's new size in characters; full-screen programs redraw for it.
    public func resize(cols: Int, rows: Int) {
        guard cols > 0, rows > 0 else { return }
        inputs.yield(.resize(cols: cols, rows: rows))
    }

    /// Ends the shell's channel. The connection stays open for other channels.
    public func close() {
        inputs.finish()
        lock.lock()
        let task = self.task
        lock.unlock()
        task?.cancel()
    }
}

extension SSHConnection {
    /// Opens a login shell on a pseudo-terminal. `directory`, when given, is where it starts (a `cd` is sent
    /// first and the screen cleared). `onExit` runs once, with nil when the shell ended by itself.
    @available(macOS 15.0, *)
    public func openTerminal(
        cols: Int,
        rows: Int,
        term: String = "xterm-256color",
        directory: String? = nil,
        onOutput: @escaping @Sendable ([UInt8]) -> Void,
        onExit: @escaping @Sendable (Error?) -> Void
    ) -> SSHTerminalSession {
        let (stream, continuation) = AsyncStream<SSHTerminalSession.Input>.makeStream(bufferingPolicy: .unbounded)
        let session = SSHTerminalSession(inputs: continuation)
        if let directory, !directory.isEmpty {
            // A leading space keeps the line out of bash's history (HISTCONTROL=ignorespace is common).
            session.write(" cd -- \(Self.shellPath(directory)) 2>/dev/null; clear\n")
        }
        let client = self.client
        let request = SSHChannelRequestEvent.PseudoTerminalRequest(
            wantReply: true,
            term: term,
            terminalCharacterWidth: max(cols, 10),
            terminalRowHeight: max(rows, 4),
            terminalPixelWidth: 0,
            terminalPixelHeight: 0,
            terminalModes: SSHTerminalModes([:]))
        let task = Task {
            do {
                try await client.withPTY(request) { inbound, outbound in
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        group.addTask {
                            for try await chunk in inbound {
                                switch chunk {
                                case .stdout(let buffer), .stderr(let buffer):
                                    onOutput(Array(buffer: buffer))
                                }
                            }
                        }
                        group.addTask {
                            for await input in stream {
                                switch input {
                                case .bytes(let bytes):
                                    try await outbound.write(ByteBuffer(bytes: bytes))
                                case .resize(let cols, let rows):
                                    try await outbound.changeSize(cols: cols, rows: rows, pixelWidth: 0, pixelHeight: 0)
                                }
                            }
                        }
                        // Whichever ends first ends the session: the shell exited, or the app closed it.
                        _ = try await group.next()
                        group.cancelAll()
                    }
                }
                onExit(nil)
            } catch is CancellationError {
                onExit(nil)
            } catch is SSHClient.CommandFailed {
                // The shell's own exit status; ending with `exit 1` is not an error worth showing.
                onExit(nil)
            } catch {
                onExit(error)
            }
        }
        session.attach(task)
        return session
    }

    /// `~/app` stays expandable by the shell; anything else is single-quoted.
    static func shellPath(_ path: String) -> String {
        func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        if path == "~" { return "~" }
        if path.hasPrefix("~/") { return "~/" + quote(String(path.dropFirst(2))) }
        return quote(path)
    }
}
