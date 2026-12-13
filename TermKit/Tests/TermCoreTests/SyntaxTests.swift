import XCTest
@testable import TermCore

final class SyntaxTests: XCTestCase {
    private func spans(_ text: String, _ language: Syntax.Language) -> [String] {
        let source = text as NSString
        return Syntax.tokens(in: text, language: language).map {
            "\($0.kind.rawValue):" + source.substring(with: NSRange(location: $0.location, length: $0.length))
        }
    }

    func testPythonCommentsStringsKeywordsNumbers() {
        let text = "import os\n\ndef load():\n    url = os.environ[\"DATABASE_URL\"]  # the \"real\" one\n    return 42 if url else None\n"
        XCTAssertEqual(spans(text, Syntax.python), [
            "keyword:import", "keyword:def", "string:\"DATABASE_URL\"", "comment:# the \"real\" one",
            "keyword:return", "number:42", "keyword:if", "keyword:else", "keyword:None",
        ])
    }

    func testJSONKeys() {
        XCTAssertEqual(spans("{\"name\": \"app\", \"port\": 8000, \"debug\": true}", Syntax.json), [
            "key:\"name\"", "string:\"app\"", "key:\"port\"", "number:8000", "key:\"debug\"", "keyword:true",
        ])
    }

    func testRustLifetimesAreNotStrings() {
        XCTAssertEqual(spans("fn f<'a>(x: &'a str) -> char { 'c' }", Syntax.rust),
                       ["keyword:fn", "type:str", "string:'c'"])
    }

    func testEnvFile() {
        XCTAssertEqual(spans("PORT=8000\nexport DB_URL='sqlite:///app.db' # local\n", Syntax.env), [
            "key:PORT", "number:8000", "keyword:export", "key:DB_URL", "string:'sqlite:///app.db'", "comment:# local",
        ])
    }

    func testUnterminatedBlockCommentRunsToTheEnd() {
        let tokens = Syntax.tokens(in: "let a = 1 /* open\nstill", language: Syntax.swift)
        XCTAssertEqual(tokens.last?.kind, .comment)
        XCTAssertEqual(tokens.last.map { $0.location + $0.length }, ("let a = 1 /* open\nstill" as NSString).length)
    }

    func testLanguageByName() {
        XCTAssertEqual(Syntax.language(forFileName: "config.py")?.name, "Python")
        XCTAssertEqual(Syntax.language(forFileName: "src/App.tsx")?.name, "JavaScript")
        XCTAssertEqual(Syntax.language(forFileName: ".env")?.name, "Env")
        XCTAssertEqual(Syntax.language(forFileName: ".env.local")?.name, "Env")
        XCTAssertEqual(Syntax.language(forFileName: "Dockerfile")?.name, "Dockerfile")
        XCTAssertNil(Syntax.language(forFileName: "README.md"))
        XCTAssertNil(Syntax.language(forFileName: "notes"))
    }

    func testEmojiOffsetsAreUTF16() {
        let text = "# 👋 hi\nx = 1"
        let tokens = Syntax.tokens(in: text, language: Syntax.python)
        let source = text as NSString
        XCTAssertEqual(tokens.map { source.substring(with: NSRange(location: $0.location, length: $0.length)) },
                       ["# 👋 hi", "1"])
    }
}
