import Foundation
import TermCore
import UIKit

/// Things only the phone can do for the agent: put text on the clipboard, open a link.
struct DeviceTools: ToolRunning {
    var base: ToolRunning

    /// What the system prompt says about these tools.
    static let promptLines = [
        "copy_to_clipboard puts text on the iPhone's clipboard for the user to paste elsewhere; open_url opens a link in Safari or the app that owns it.",
    ]

    static let clipboard = ToolSpec(
        name: "copy_to_clipboard",
        description: "Put text on the iPhone's clipboard, ready for the user to paste somewhere else: a command, a link, a snippet.",
        parametersJSON: #"{"type":"object","properties":{"text":{"type":"string"}},"required":["text"]}"#)

    static let openURL = ToolSpec(
        name: "open_url",
        description: "Open a link on the iPhone, in Safari or the app that owns it: a page you deployed, a pull request, documentation. The user is asked first.",
        parametersJSON: #"{"type":"object","properties":{"url":{"type":"string"}},"required":["url"]}"#)

    var specs: [ToolSpec] { base.specs + [Self.clipboard, Self.openURL] }

    func needsApproval(_ call: ToolCall) -> Bool {
        switch call.name {
        case "copy_to_clipboard": return false
        case "open_url": return true
        default: return base.needsApproval(call)
        }
    }

    func summary(_ call: ToolCall) -> String {
        switch call.name {
        case "copy_to_clipboard": return "copy \((call.string("text") ?? "").count) characters to the clipboard"
        case "open_url": return "open " + (call.string("url") ?? "")
        default: return base.summary(call)
        }
    }

    func run(_ call: ToolCall, onOutput: @escaping @Sendable (String) -> Void) async -> ToolResult {
        switch call.name {
        case "copy_to_clipboard":
            guard let text = call.string("text"), !text.isEmpty else {
                return ToolResult(text: "missing argument: text", isError: true)
            }
            await MainActor.run { UIPasteboard.general.string = text }
            return ToolResult(text: "copied \(text.count) characters to the clipboard")
        case "open_url":
            let raw = (call.string("url") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
                  ["http", "https", "mailto", "tel"].contains(scheme) else {
                return ToolResult(text: "open_url takes an http(s), mailto or tel link", isError: true)
            }
            let opened = await Self.open(url)
            return opened ? ToolResult(text: "opened \(raw)")
                          : ToolResult(text: "could not open \(raw). the app may be in the background", isError: true)
        default:
            return await base.run(call, onOutput: onOutput)
        }
    }

    @MainActor
    static func open(_ url: URL) async -> Bool {
        await UIApplication.shared.open(url)
    }
}
