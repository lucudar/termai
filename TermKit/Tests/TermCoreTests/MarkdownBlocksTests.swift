import XCTest
@testable import TermCore

final class MarkdownBlocksTests: XCTestCase {
    func testParagraphsAndHeadings() {
        let expected: [Markdown.Block] = [
            .heading(level: 1, text: "Title"),
            .paragraph("first line\nsecond line"),
            .heading(level: 2, text: "Next"),
            .paragraph("more"),
        ]
        XCTAssertEqual(Markdown.blocks("# Title\nfirst line\nsecond line\n\n## Next\nmore"), expected)
    }

    func testLists() {
        let text = "- one\n  - nested\n* two\n3. three\n4) four\n- [x] done\n- [ ] open"
        let expected: [Markdown.Block] = [
            .item(marker: "•", depth: 0, text: "one"),
            .item(marker: "•", depth: 1, text: "nested"),
            .item(marker: "•", depth: 0, text: "two"),
            .item(marker: "3.", depth: 0, text: "three"),
            .item(marker: "4.", depth: 0, text: "four"),
            .item(marker: "☑", depth: 0, text: "done"),
            .item(marker: "☐", depth: 0, text: "open"),
        ]
        XCTAssertEqual(Markdown.blocks(text), expected)
    }

    func testIndentedLineGoesOnWithItsItem() {
        let expected: [Markdown.Block] = [
            .item(marker: "1.", depth: 0, text: "first\nstill first"),
            .item(marker: "2.", depth: 0, text: "second"),
        ]
        XCTAssertEqual(Markdown.blocks("1. first\n   still first\n2. second"), expected)
    }

    func testQuoteRuleAndTable() {
        let text = "> quoted\n> more\n\n---\n\n| Name | Size |\n|------|-----:|\n| a.txt | 12 |\n| b | |\nafter"
        let expected: [Markdown.Block] = [
            .quote("quoted\nmore"),
            .rule,
            .table(header: ["Name", "Size"], rows: [["a.txt", "12"], ["b", ""]]),
            .paragraph("after"),
        ]
        XCTAssertEqual(Markdown.blocks(text), expected)
    }

    func testRowsAreAsWideAsTheHeader() {
        let text = "| a | b | c |\n|---|---|---|\n| 1 |\n| 1 | 2 | 3 | 4 |"
        let expected: [Markdown.Block] = [
            .table(header: ["a", "b", "c"], rows: [["1", "", ""], ["1", "2", "3"]]),
        ]
        XCTAssertEqual(Markdown.blocks(text), expected)
    }

    func testLookalikesStayProse() {
        let text = "#hashtag\n**bold** start\n2024. a year\na | b\n---"
        let expected: [Markdown.Block] = [
            .paragraph("#hashtag\n**bold** start\n2024. a year\na | b"),
            .rule,
        ]
        XCTAssertEqual(Markdown.blocks(text), expected)
    }

    func testProseAroundCodeKeepsItsBlocks() {
        let segments = Markdown.segments("## Fix\n- one\n```swift\nlet a = 1\n```\ndone")
        XCTAssertEqual(segments.map(\.isCode), [false, true, false])
        let expected: [Markdown.Block] = [
            .heading(level: 2, text: "Fix"),
            .item(marker: "•", depth: 0, text: "one"),
        ]
        XCTAssertEqual(Markdown.blocks(segments[0].text), expected)
        XCTAssertEqual(segments[1].text, "let a = 1")
        XCTAssertEqual(Markdown.blocks(segments[2].text), [.paragraph("done")])
    }
}
