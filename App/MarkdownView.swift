import SwiftUI
import TermCore
import UIKit

/// An answer as the chat shows it: prose in the reading face with headings, lists, quotes and tables,
/// and fenced code in boxes with a copy button.
struct MarkdownText: View {
    let text: String
    let palette: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(Markdown.segments(text).enumerated()), id: \.offset) { _, segment in
                if segment.isCode {
                    CodeBlock(code: segment.text, palette: palette)
                } else {
                    ProseBlocks(text: segment.text, palette: palette)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Prose between code blocks: one view per paragraph, heading, list item, quote, rule or table.
private struct ProseBlocks: View {
    let text: String
    let palette: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(Markdown.blocks(text).enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: Markdown.Block) -> some View {
        switch block {
        case .paragraph(let body):
            prose(body, color: palette.text)
        case .heading(let level, let title):
            Text(InlineMarkdown.attributed(title))
                .font(palette.heading(level))
                .foregroundStyle(palette.text)
                .tint(palette.accent)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, level <= 2 ? 6 : 2)
        case .item(let marker, let depth, let body):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker)
                    .font(palette.reading)
                    .foregroundStyle(palette.dim)
                    .monospacedDigit()
                prose(body, color: palette.text)
            }
            .padding(.leading, CGFloat(depth) * 18 + 2)
        case .quote(let body):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(palette.faint.opacity(0.6))
                    .frame(width: 3)
                prose(body, color: palette.dim)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .rule:
            Rectangle()
                .fill(palette.faint.opacity(0.3))
                .frame(height: 1)
                .padding(.vertical, 4)
        case .table(let header, let rows):
            TableBlock(header: header, rows: rows, palette: palette)
        }
    }

    private func prose(_ body: String, color: Color) -> some View {
        Text(InlineMarkdown.attributed(body))
            .font(palette.reading)
            .foregroundStyle(color)
            .tint(palette.accent)
            .lineSpacing(3)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A table that keeps its columns: it scrolls sideways when it is wider than the screen.
private struct TableBlock: View {
    let header: [String]
    let rows: [[String]]
    let palette: Palette

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow {
                    ForEach(Array(header.enumerated()), id: \.offset) { _, cell in
                        cellText(cell)
                            .fontWeight(.semibold)
                            .frame(maxWidth: 240, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Rectangle()
                    .fill(palette.faint.opacity(0.35))
                    .frame(height: 1)
                    .gridCellUnsizedAxes(.horizontal)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            cellText(cell)
                                .frame(maxWidth: 240, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .textSelection(.enabled)
            .padding(12)
        }
        .background(palette.code, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func cellText(_ cell: String) -> Text {
        Text(InlineMarkdown.attributed(cell))
            .font(palette.small)
            .foregroundColor(palette.text)
    }
}

/// Fenced code: monospaced in a box that scrolls sideways, with a button that copies it.
struct CodeBlock: View {
    let code: String
    let palette: Palette
    @State private var copied = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(code).font(palette.mono).foregroundStyle(palette.text).textSelection(.enabled)
                .padding(.vertical, 10)
                .padding(.leading, 12)
                .padding(.trailing, 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.code, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .topTrailing) {
            Button {
                UIPasteboard.general.string = code
                copied = true
                Task {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.dim)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Copy code")
        }
    }
}

/// Inline Markdown for prose: bold, italics, code and links. Blocks are split off before this by
/// `Markdown.segments` and `Markdown.blocks`.
enum InlineMarkdown {
    static func attributed(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
