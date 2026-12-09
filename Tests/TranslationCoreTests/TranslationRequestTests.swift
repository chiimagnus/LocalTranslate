import XCTest
@testable import TranslationCore

final class TranslationRequestTests: XCTestCase {
    func testAutomaticDirection() throws {
        for text in ["root cause", "a", "SwiftUI", "123", "file descriptor"] {
            XCTAssertEqual(try TranslationRequest(source: text, target: .auto).target, .zh)
        }
        for text in ["中", "根因", "使用 SwiftUI", "𠮷"] {
            XCTAssertEqual(try TranslationRequest(source: text, target: .auto).target, .en)
        }
    }

    func testExplicitDirectionAndUnmodifiedInput() throws {
        let text = "  你好 SwiftUI\n\n  code\n"
        let request = try TranslationRequest(source: text, target: .zh)
        XCTAssertEqual(request.target, .zh)
        XCTAssertEqual(request.source, text)
        XCTAssertTrue(request.prompts[0].hasSuffix(text))
        XCTAssertTrue(request.prompts[0].contains("into Chinese"))
        XCTAssertEqual(try TranslationRequest(source: "word", target: .en).target, .en)
    }

    func testEmptyInput() {
        for text in ["", "  ", "\t\n", "\u{3000}"] {
            XCTAssertThrowsError(try TranslationRequest(source: text, target: .auto))
        }
    }

    func testStructuredOutputRetainsZeroWidthSpacesAtPieceEdges() throws {
        let space = "\u{200B}"
        let text = try TranslationRequest(source: "\t\(space)First || \(space)Second\(space)\r\n", target: .zh, delimiters: ["||"])
        XCTAssertEqual(text.prompts.count, 2)
        XCTAssertEqual(Array(try text.assemble([" \(space)一\n", "\t\(space)二\(space) "]).utf8),
                       Array("\t\(space)一 || \(space)二\(space)\r\n".utf8))

        let source = #"{"label":"\u200B", "keep":"\u0061"}"#
        let json = try TranslationRequest(source: source, target: .zh, format: .json, jsonPaths: ["/label"])
        XCTAssertTrue(json.needsTranslation)
        XCTAssertEqual(Array(try json.assemble([" \(space) "]).utf8), Array(source.utf8))
        XCTAssertThrowsError(try json.assemble(["\u{3000}\t\n"]))
    }

    func testWhitespaceWithCombiningContentStillHasAPrompt() throws {
        for content in [" \u{0301}", "\u{3000}\u{0301}", " \u{200D}"] {
            let source = "\"\(content)\""
            let request = try TranslationRequest(source: source, target: .zh, format: .json)
            XCTAssertTrue(request.needsTranslation)
            XCTAssertEqual(Array(try request.assemble([content]).utf8), Array(source.utf8))
            XCTAssertEqual(try request.assemble(["文字"]), #""文字""#)
        }
    }

    func testLiteralDelimitersCanCutGraphemesAndRejectShiftedBoundaries() throws {
        for (source, markers, first, last) in [
            ("Xa\u{0301}Y", ["a"], "X", "\u{0301}Y"),
            ("X👩🏽‍💻Y", ["🏽‍"], "X👩", "💻Y"),
            ("X🇸🇬Y", ["🇸"], "X", "🇬Y"),
            ("X☀️Y", ["☀", "️"], "X", "Y"),
            ("X\r\nY", ["\n"], "X", "Y"),
            ("X\u{0}Y", ["\u{0}"], "X", "Y")
        ] {
            let text = try TranslationRequest(source: source, target: .zh, delimiters: markers)
            XCTAssertEqual(text.prompts.count, 2, source.debugDescription)
            XCTAssertTrue(text.prompts[0].utf8.suffix(first.utf8.count).elementsEqual(first.utf8))
            XCTAssertTrue(text.prompts[1].utf8.suffix(last.utf8.count).elementsEqual(last.utf8))
            XCTAssertEqual(Array(try text.assemble([first, last]).utf8), Array(source.utf8))
        }
        let overlap = try TranslationRequest(source: "Aaba B abaab C ab D", target: .zh, delimiters: ["ab", "aba"])
        XCTAssertEqual(try overlap.assemble(["甲", "乙", "丙", "丁"]), "甲aba 乙 abaab 丙 ab 丁")
        XCTAssertThrowsError(try overlap.assemble(["甲ab", "乙", "丙", "丁"]))
    }

    func testJSONMarkupIsNotSentToModel() throws {
        let source = #"{"label":"<a href=\"https://example.test?a=1&amp;b=2\"><b>Open file</b></a>","keep":42}"#
        let request = try TranslationRequest(source: source, target: .zh, format: .json)
        XCTAssertEqual(request.prompts.count, 1)
        XCTAssertTrue(request.prompts[0].hasSuffix("Open file"))
        XCTAssertFalse(request.prompts[0].contains("href"))
        XCTAssertEqual(try request.assemble(["打开文件"]), source.replacingOccurrences(of: "Open file", with: "打开文件"))
        XCTAssertThrowsError(try request.assemble(["<i>打开文件</i>"]))

        let entities = try TranslationRequest(source: #""Press &lt;Enter&gt; &amp; wait.""#, target: .zh, format: .json)
        XCTAssertEqual(entities.prompts.count, 3)
        XCTAssertEqual(try entities.assemble(["按下", "回车", "等待。"]), #""按下 &lt;回车&gt; &amp; 等待。""#)
        let markupOnly = #""<b>&#160;</b>""#
        let noText = try TranslationRequest(source: markupOnly, target: .zh, format: .json)
        XCTAssertFalse(noText.needsTranslation)
        XCTAssertEqual(try noText.assemble([]), markupOnly)
        XCTAssertThrowsError(try TranslationRequest(source: #""x<b>Hi</b>""#, target: .zh, delimiters: ["x<b"], format: .json))
        let inside = try TranslationRequest(source: #""<a title='x|y'>Open|Close</a>""#, target: .zh, delimiters: ["|"], format: .json)
        XCTAssertEqual(inside.prompts.count, 2)
        XCTAssertEqual(try inside.assemble(["打开", "关闭"]), #""<a title='x|y'>打开|关闭</a>""#)
    }

    func testJSONCodeSpansOwnTheirEntireLiteralRange() throws {
        let source = #"["Use `.github/features/<slug>/` now.","``value `x` <tag> &amp;``","<a title='`x`'>Open `<command> --help`</a>"]"#
        let request = try TranslationRequest(source: source, target: .zh, format: .json)
        XCTAssertEqual(request.prompts.count, 3)
        XCTAssertTrue(request.prompts[0].hasSuffix("Use"))
        XCTAssertTrue(request.prompts[1].hasSuffix("now."))
        XCTAssertTrue(request.prompts[2].hasSuffix("Open"))
        XCTAssertEqual(try request.assemble(["使用", "即可。", "打开"]),
                       #"["使用 `.github/features/<slug>/` 即可。","``value `x` <tag> &amp;``","<a title='`x`'>打开 `<command> --help`</a>"]"#)
        let explicit = try TranslationRequest(source: source, target: .zh,
            delimiters: ["`.github/features/<slug>/`"], format: .json)
        XCTAssertEqual(try explicit.assemble(["使用", "即可。", "打开"]),
                       #"["使用 `.github/features/<slug>/` 即可。","``value `x` <tag> &amp;``","<a title='`x`'>打开 `<command> --help`</a>"]"#)
        let codeOnly = try TranslationRequest(source: #""`<command> --help`""#, target: .zh, format: .json)
        XCTAssertFalse(codeOnly.needsTranslation)
        XCTAssertEqual(try codeOnly.assemble([]), #""`<command> --help`""#)
    }

    func testCodeSpanDelimiterBoundaries() throws {
        let source = #""Before `a|b`|After""#
        let request = try TranslationRequest(source: source, target: .zh, delimiters: ["|"], format: .json)
        XCTAssertEqual(request.prompts.count, 2)
        XCTAssertEqual(try request.assemble(["之前", "之后"]), #""之前 `a|b`|之后""#)
        XCTAssertThrowsError(try TranslationRequest(source: source, target: .zh,
            delimiters: ["b`|"], format: .json))
        XCTAssertThrowsError(try request.assemble(["`new`", "之后"]))
    }

    func testManyShortDelimitersBeforeARareDelimiter() throws {
        let source = String(repeating: "||", count: 8_192) + "<end>"
        let text = try TranslationRequest(source: source, target: .zh, delimiters: ["<end>", "||"])
        XCTAssertFalse(text.needsTranslation)
        XCTAssertEqual(Array(try text.assemble([]).utf8), Array(source.utf8))
    }
}
