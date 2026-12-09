import XCTest
@testable import TranslationCore

final class TranslationStructureTests: XCTestCase {
    func testRendersOnlyValuesAcrossNestedObjectsAndArrays() throws {
        let source = " \r\n{\r\n\t\"title\" : \"Hello\",\r\n\t\"items\": [ {\"name\":\"World\"}, [null, true], {}, [] ]\r\n} \t\n"
        let expected = " \r\n{\r\n\t\"title\" : \"你好\",\r\n\t\"items\": [ {\"name\":\"世界\"}, [null, true], {}, [] ]\r\n} \t\n"
        try assertRendered(source, ["你好", "世界"], expected)
    }

    func testValidatesFragmentsAndRetainsTheirLayout() throws {
        for fragment in ["{}", "[]", "null", "true", "false", "-0", "0.125", "-1.2E+3", #""text""#, #""""#] {
            let source = " \t\r\n" + fragment + "\n"
            try TranslationStructure.validateSource(source)
            let values = try TranslationStructure.stringValues(in: source)
            try assertRendered(source, values, source)
        }
        try assertRendered(" \n\"text\"\t", ["文字"], " \n\"文字\"\t")
        try assertRendered("\u{FEFF} \"text\"", ["文字"], "\u{FEFF} \"文字\"")
    }

    func testRejectsInvalidSourceAcrossAllEntryPoints() {
        let invalid = [
            "", " \n\t", "hello", "[", "{\"key\":}", "{'key':1}", "[1,]", "{\"key\":1,}", "[[0,]]",
            "[1,,2]", "[1\n2]", "true false", "nullx", "01", "-01", "-", "+1", "1.", ".1", "1.e2", "1e", "1e+",
            "[1E-]", "[-00.1]", "[1e+999,]", "[1e+999 false]", #"{"x":1e+999 "y":2}"#, #"{"x":1e+999"y"}"#,
            "{1e+999:0}", "[1e+999x]", "[NaN]", "[Infinity]", #"["text",}"#,
            #""\q""#, #""\uD800""#, #""\uDC00""#, #""\uD800\u0041""#, #"{"\uDC00":null}"#,
            "\"raw\ttab\"", "\"unterminated", "\"unfinished\\", "[0 /* comment */]",
            "\u{00a0}{}", "\u{0}{\u{0}}", "false\u{0}", "```json\n{}\n```", "{}\nExplanation"
        ]
        for source in invalid {
            XCTAssertThrowsError(try TranslationStructure.validateSource(source), source.debugDescription) {
                XCTAssertTrue($0.localizedDescription.contains("原文"), source.debugDescription)
            }
            for paths in [[], ["/value"]] {
                XCTAssertThrowsError(try TranslationStructure.stringValues(in: source, paths: paths), source.debugDescription) {
                    XCTAssertTrue($0.localizedDescription.contains("原文"), source.debugDescription)
                }
                assertRejected(source, [], paths: paths, because: "原文")
            }
        }
    }

    func testGeneratedNumberGrammarAndRawControls() throws {
        for sign in ["", "-", "+"] {
            for integer in ["0", "19", "01", ""] {
                for fraction in ["", ".01", "."] {
                    for exponent in ["", "e+999", "E-999", "e+"] {
                        let number = sign + integer + fraction + exponent
                        let source = #"[ {"n": "# + number + #"}, "Text" ]"#
                        if sign != "+", integer == "0" || integer == "19", fraction != ".", exponent != "e+" {
                            XCTAssertEqual(try TranslationStructure.stringValues(in: source, paths: ["/1"]), ["Text"], number)
                            try assertRendered(source, ["文字"], #"[ {"n": "# + number + #"}, "文字" ]"#, paths: ["/1"])
                        } else {
                            assertRejected(source, [], paths: ["/1"], because: "原文")
                        }
                    }
                }
            }
        }
        for code in 0..<32 {
            let control = String(Unicode.Scalar(code)!)
            let escaped = String(format: #"\u%04x"#, code)
            assertRejected("{\"a\(control)b\":\"Text\"}", [], because: "原文")
            assertRejected("{\"key\":\"a\(control)b\"}", [], because: "原文")
            let source = "{\"a\(escaped)b\":\"keep\",\"keep\":\"a\(escaped)b\"}"
            XCTAssertEqual(try TranslationStructure.stringValues(in: source, paths: ["/a\(control)b"]), ["keep"])
            XCTAssertEqual(try TranslationStructure.stringValues(in: source, paths: ["/keep"]), ["a\(control)b"])
            try assertRendered(source, ["keep", "a\(control)b"], source)
        }
    }

    func testRetainsUnchangedLiteralBytesAndEncodesPlainTranslatedText() throws {
        let source = #"{"\u006B" : "Keep\/\uD83D\uDE00", "replace": "old\\\" text", "controls": "\u0000\r\u2028"}"#
        let translated = "新\n\"文\"\\\u{0001}"
        let expected = #"{"\u006B" : "Keep\/\uD83D\uDE00", "replace": "新\n\"文\"\\\u0001", "controls": "\u0000\r\u2028"}"#
        try assertRendered(source, ["Keep/😀", translated, "\u{0}\r\u{2028}"], expected)
        let rawText = " ```json\r\n{\"injected\":[null,true]}\t``` / 😀 \u{2028} "
        let original = rawText.replacingOccurrences(of: "😀", with: "Text")
        let encoded = String(decoding: try JSONEncoder().encode(original), as: UTF8.self)
        let rendered = try TranslationStructure.renderJSON(source: "[" + encoded + ",null]", values: [rawText])
        XCTAssertEqual(Array(try TranslationStructure.stringValues(in: rendered)[0].utf8), Array(rawText.utf8))
        XCTAssertTrue(rendered.hasSuffix(",null]"))
        try TranslationStructure.validateSource(rendered)
    }

    func testEncodesEveryControlCharacterAndBackslashes() throws {
        let controls = String(String.UnicodeScalarView((0...31).compactMap(Unicode.Scalar.init)))
        let translated = "text" + controls + "\\/\"👩🏽‍💻"
        let rendered = try TranslationStructure.renderJSON(source: #"{"value":"old"}"#, values: [translated])
        XCTAssertEqual(try TranslationStructure.stringValues(in: rendered).map { Array($0.utf8) }, [Array(translated.utf8)])
        XCTAssertFalse(rendered.utf8.contains { $0 < 0x20 })
    }

    func testComparesDecodedUnicodeByUTF8NotCanonicalEquivalence() throws {
        try assertRendered(#"{"\u00e9":"e\u0301"}"#, ["é"], #"{"\u00e9":"é"}"#)
        try assertRendered(#""\u00e9""#, ["e\u{0301}"], "\"e\u{0301}\"")
        try assertRendered(#""\u00e9""#, ["é"], #""\u00e9""#)
    }

    func testPreservesBOMScalarsInsideStringsAndInPointerKeys() throws {
        let bom = "\u{FEFF}"
        for (literal, decoded) in [
            (bom, bom), (bom + "Text", bom + "Text"), (#"\uFEFF"#, bom),
            (#"\n"# + bom + "Text", "\n" + bom + "Text"), (#"\uFEFF"# + bom, bom + bom)
        ] {
            let source = bom + " \"\(literal)\""
            XCTAssertEqual(try TranslationStructure.stringValues(in: source, paths: [""]).map { Array($0.utf8) },
                           [Array(decoded.utf8)])
            try assertRendered(source, [decoded], source, paths: [""])
            try assertRendered(source, [bom + "文字"], bom + " \"\(bom)文字\"", paths: [""])
        }

        let distinct = "{\"\":\"Empty\",\"\(bom)\":\"BOM\"}"
        try assertRendered(distinct, ["空键"], "{\"\":\"空键\",\"\(bom)\":\"BOM\"}", paths: ["/"])
        try assertRendered(distinct, ["译文"], "{\"\":\"Empty\",\"\(bom)\":\"译文\"}", paths: ["/" + bom])
        let duplicate = "{\"\(bom)\":\"Raw\",\"\\uFEFF\":\"Escape\"}"
        assertRejected(duplicate, ["译文"], paths: ["/" + bom], because: "重复键")
    }

    func testPreservesDuplicateKeysByOccurrence() throws {
        let source = #"{ "dup" : "first", "du\u0070": "second", "inner": {"dup": false, "dup": "third"} }"#
        let expected = #"{ "dup" : "一", "du\u0070": "二", "inner": {"dup": false, "dup": "三"} }"#
        try assertRendered(source, ["一", "二", "三"], expected)
    }

    func testPreservesExactNumericSpellingEvenOutsideFoundationNumericRange() throws {
        let wideInteger = String(repeating: "9", count: 1024)
        let source = #"[ -0, -0.00E-0, 1E+02, 0.10, 9007199254740993, 1844674407370955161618446744073709551616, 1e-999, 1e+999, "# +
            wideInteger + #", 0e9999999999999999999999, true, false, null, "Text" ]"#
        let expected = source.replacingOccurrences(of: "Text", with: "文字")
        try assertRendered(source, ["文字"], expected)
        try assertRendered(source, ["文字"], expected, paths: ["/13"])
        try TranslationStructure.validateSource(expected)
        try assertRendered(wideInteger, [], wideInteger)
    }

    func testRejectsMissingOrExtraValuesIncludingEmptyEntries() throws {
        let source = #"["first","","third"]"#
        try assertRendered(source, ["一", "", "三"], #"["一","","三"]"#)
        for values in [[], ["一"], ["一", "三"], ["一", "", "三", "extra"]] {
            assertRejected(source, values, because: "数量不匹配")
        }
        let paths = ["/1", "/1"]
        try assertRendered(source, [""], source, paths: paths)
        assertRejected(source, [], paths: paths, because: "数量不匹配")
        assertRejected(source, ["", ""], paths: paths, because: "数量不匹配")
        assertRejected(#"{"key":2}"#, [""], because: "数量不匹配")
    }

    func testPreservesExactEmptyAndBlankValuesWithoutTrimmingNonblankText() throws {
        let source = #"{"": "", "space": " ", "blank": "\u0020\t\r\n\u3000\u00A0", "name": " Hello "}"#
        try assertRendered(source, ["", " ", " \t\r\n\u{3000}\u{A0}", "\t你好\n"],
                           #"{"": "", "space": " ", "blank": "\u0020\t\r\n\u3000\u00A0", "name": "\t你好\n"}"#)

        let candidates = ["", " ", "\t", "\r\n", "\u{A0}\u{3000}", "\u{2028}", "text"]
        for original in candidates.dropLast() {
            let literal = String(decoding: try JSONEncoder().encode(original), as: UTF8.self)
            for translated in candidates where original != translated {
                assertRejected(literal, [translated], because: "空白")
            }
        }
        for translated in candidates.dropLast() {
            assertRejected(#""Text""#, [translated], paths: [""], because: "空白")
        }
    }

    func testZeroWidthSpaceIsContentNotBlankLayout() throws {
        try assertRendered(#""\u200B""#, ["文字"], #""文字""#)
        try assertRendered(#""Text""#, ["\u{200B}"], "\"\u{200B}\"")
        assertRejected(#""\u200B""#, ["\r\n\u{3000}"], because: "空白")
    }

    func testNamedAndIndexedPlaceholdersCanMoveWithinAValue() throws {
        let source = #""{{ user.name }} ${file} {name} %1$s %2$d %3$@ %s %d %@ {{ user.name }}""#
        let translated = "%3$@，{name}，${file}，%2$d，{{ user.name }}，%s %d %@，%1$s，{{ user.name }}"
        try assertRendered(source, [translated], "\"" + translated + "\"")
        let escapedPercent = "优惠 100%%，%%%s，字面 %%d"
        try assertRendered(#""100%% discount and %%s plus %%%s""#, [escapedPercent], "\"" + escapedPercent + "\"")
    }

    func testRejectsMissingChangedDuplicatedAndRelocatedPlaceholders() {
        for (source, values) in [
            (#""Hi {{var}}""#, ["你好 {var}"]),
            (#""Hi ${var}""#, ["你好 ${other}"]),
            (#""Hi {name}""#, ["你好 {name} {name}"]),
            (#""Hi {name} {name}""#, ["你好 {name}"]),
            (#""Hi %1$s""#, ["你好 %2$s"]),
            (#""Hi %1$s""#, ["你好 %1$d"]),
            (#""Hi %s %d %@""#, ["你好 %d %s %@"]),
            (#""Hi %s""#, ["你好 %%s"]),
            (#""Hi %%s""#, ["你好 %s"]),
            (#""Hi %@""#, ["你好"]),
            (#""100%% done: %d""#, ["100% 已完成：%d"]),
            (#""100% done: %d""#, ["100%% 已完成：%d"]),
            (#"["Hi {name}","Bye"]"#, ["你好", "再见 {name}"])
        ] {
            assertRejected(source, values, because: "变量占位符")
        }
    }

    func testPrintfWidthsAndEntityIntegrity() throws {
        try assertRendered(#""Size %2$*1$.2f bytes %lld %zu""#, ["大小 %2$*1$.2f 字节 %lld %zu"], #""大小 %2$*1$.2f 字节 %lld %zu""#)
        assertRejected(#""Size %lld %zu""#, ["大小 %zu %lld"], because: "变量占位符")
        assertRejected(#""Size %.2f""#, ["大小 %.3f"], because: "变量占位符")
        assertRejected(#""Amount % d""#, ["金额"], because: "变量占位符")
        try assertRendered(#""Save 100%faster!""#, ["速度快 100%！"], #""速度快 100%！""#)
        assertRejected(#""Wait &a;""#, ["等待"], because: "HTML/XML 标签")
        assertRejected(#""Press &lt;Enter&gt; &amp; wait""#, ["按 &lt;回车&gt; 等待"], because: "HTML/XML 标签")
    }

    func testPreservesOrderedTagsIncludingQuotedAttributesAndXMLNames() throws {
        let source = #""Compare 2 < 3: <ns:标题 title=\"x > y\" path='a<b'><em>Hello</em><br/></ns:标题>""#
        let translated = #"<ns:标题 title="x > y" path='a<b'><em>你好</em><br/></ns:标题>：2 < 4"#
        let expected = #""<ns:标题 title=\"x > y\" path='a<b'><em>你好</em><br/></ns:标题>：2 < 4""#
        try assertRendered(source, [translated], expected)
        try assertRendered(#""\u003cem>Hi</em>""#, ["<em>你好</em>"], #""<em>你好</em>""#)
    }

    func testRejectsChangedReorderedOrMovedTags() {
        for translated in [
            "<em>你好</em>", "<p><strong>你好</strong></p>", "<p><em>你好</p></em>",
            "<p><em>你好</em></p><br/>", "<p><em>你好</em>"
        ] {
            assertRejected(#""<p><em>Hello</em></p>""#, [translated], because: "HTML/XML 标签")
        }
        assertRejected(#""<a title='x>y'>Hello</a>""#, ["<a title='x>z'>你好</a>"], because: "HTML/XML 标签")
        assertRejected(#"["<em>Hi</em>","Bye"]"#, ["你好", "<em>再见</em>"], because: "HTML/XML 标签")
        assertRejected("\"<e\u{0301}>Hi</e\u{0301}>\"", ["<é>你好</é>"], because: "HTML/XML 标签")
    }

    func testProtectsXMLNamesOutsideUnicodeLetterCategories() throws {
        for name in ["\u{200C}tag", "my\u{203F}tag", "\u{216B}", "🖋", "tag\u{200D}"] {
            let tag = "<\(name)>"
            let closingTag = "</\(name)>"
            let source = "\"\(tag)Hi {name}\(closingTag)\""
            let translation = "\(tag)你好 {name}\(closingTag)"
            try assertRendered(source, [translation], "\"\(translation)\"")
            assertRejected(source, ["你好 {name}"], because: "HTML/XML 标签")
        }
        try assertRendered(#""2 < 4 and 6 > 5""#, ["2 < 4，6 > 5"], #""2 < 4，6 > 5""#)
    }

    func testCodeSpansAreLiteralAndDoNotConfuseMarkup() throws {
        let source = #""Run `<command> --help` and ``a ` b &amp; <x>``.""#
        let expected = #""运行 `<command> --help` 和 ``a ` b &amp; <x>``。""#
        try assertRendered(source, [#"运行 `<command> --help` 和 ``a ` b &amp; <x>``。"#], expected)
        assertRejected(source, [#"运行 `<command> --帮助` 和 ``a ` b &amp; <x>``。"#], because: "代码")
        assertRejected(#""Hello""#, ["`new`"], because: "代码")
        let value = #"<a title='`x`'>``a ` b``</a> &amp; `unmatched"#
        let expectedLiterals = ["<a title='`x`'>", "``a ` b``", "</a>", "&amp;"]
        XCTAssertEqual(TranslationStructure.literalRanges(in: value).map { String(value.unicodeScalars[$0]) }, expectedLiterals)
        let escaped = #"\`literal and <b>text</b>"#
        XCTAssertEqual(TranslationStructure.literalRanges(in: escaped).map { String(escaped.unicodeScalars[$0]) }, ["<b>", "</b>"])
    }

    func testLongAttributeCannotDisableTagValidation() throws {
        let openingTag = "<a data=" + String(repeating: "x", count: 262_144) + ">"
        let source = "\"\(openingTag)Hello</a>\""
        try assertRendered(source, ["\(openingTag)你好</a>"], "\"\(openingTag)你好</a>\"")
        XCTAssertThrowsError(try TranslationStructure.renderJSON(source: source, values: ["你好"])) {
            XCTAssertTrue($0.localizedDescription.contains("HTML/XML 标签"))
        }

        let manyAttributes = (0..<262_144).map { " data-attr\($0)=\"v\"" }.joined()
        let largeSource = String(decoding: try JSONEncoder().encode("<a\(manyAttributes)>Hello</a>"), as: UTF8.self)
        XCTAssertThrowsError(try TranslationStructure.renderJSON(source: largeSource, values: ["你好"])) {
            XCTAssertTrue($0.localizedDescription.contains("HTML/XML 标签"))
        }
    }

    func testDeeplyNestedContainersAndManyValueReplacements() throws {
        let prefix = String(repeating: #"{"items":[ "#, count: 256)
        let suffix = String(repeating: " ]}", count: 256)
        let elements = Array(repeating: #""Hello {name}",null"#, count: 256).joined(separator: ", ")
        let source = prefix + elements + suffix
        let expected = source.replacingOccurrences(of: "Hello", with: "你好")
        try assertRendered(source, Array(repeating: "你好 {name}", count: 256), expected)
        let path = String(repeating: "/items/0", count: 256)
        try assertRendered(source, ["Hello {name}"], source, paths: [path])
        assertRejected(source + "]", [], because: "原文")
    }

    func testStringValuesFollowSourceOrderAndExcludeKeysAndNonStrings() throws {
        let source = #"{"z":" First ","a":[null,{},["Nested"],{"name":"\u4E16\u754C"},true,[""]],"z":"Last","number":5}"#
        XCTAssertEqual(try TranslationStructure.stringValues(in: source), [" First ", "Nested", "世界", "", "Last"])
        XCTAssertEqual(try TranslationStructure.stringValues(
            in: source, paths: ["/a/5/0", "/a/3/name", "/a/2/0", "/a/3/name"]
        ), ["Nested", "世界", ""])
        for fragment in ["{}", "[]", "null", "true", "-4.1"] {
            XCTAssertEqual(try TranslationStructure.stringValues(in: fragment), [])
        }
    }

    func testRootPointerAndEmptyObjectKeysAndValues() throws {
        XCTAssertEqual(try TranslationStructure.stringValues(in: " \n\" text \"\t", paths: ["", ""]), [" text "])
        XCTAssertEqual(try TranslationStructure.stringValues(in: #""""#, paths: [""]), [""])
        try assertRendered("\u{FEFF} \t\"text\"\n", ["文字"], "\u{FEFF} \t\"文字\"\n", paths: [""])
        try assertRendered(#""""#, [""], #""""#, paths: [""])
        assertRejected(#""""#, ["字"], paths: [""], because: "空白")

        let source = #"{"":"Top","outer":{"":"Second","other":""}}"#
        let expected = #"{"":"一","outer":{"":"二","other":""}}"#
        XCTAssertEqual(try TranslationStructure.stringValues(in: source, paths: ["/outer/", "/"]), ["Top", "Second"])
        try assertRendered(source, ["一", "二"], expected, paths: ["/outer/", "/"])
        XCTAssertEqual(try TranslationStructure.stringValues(in: #"{"":{"":"Nested empty keys"}}"#, paths: ["//"]),
                       ["Nested empty keys"])
    }

    func testPointerMatchesEscapedKeysAndExactUnicode() throws {
        let source = #"{"a\/b":{"m~n":"A"},"~1":"B","\/":"C","\u00e9":"D","e\u0301":"E","\u0301":"F","/\u0301":"G","\u0000":"H","%2F":"I","01":"J","-":"K"}"#
        let paths = ["/a~1b/m~0n", "/~01", "/~1", "/é", "/e\u{0301}", "/\u{0301}", "/~1\u{0301}", "/\u{0}", "/%2F", "/01", "/-"]
        XCTAssertEqual(try TranslationStructure.stringValues(in: source, paths: paths.reversed()),
                       ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K"])
        XCTAssertEqual(try TranslationStructure.stringValues(in: source, paths: ["/e\u{0301}", "/é"]), ["D", "E"])
        let composed = source.replacingOccurrences(of: #""D""#, with: #""四""#)
        let decomposed = source.replacingOccurrences(of: #""E""#, with: #""五""#)
        try assertRendered(source, ["四"], composed, paths: ["/é"])
        try assertRendered(source, ["五"], decomposed, paths: ["/e\u{0301}"])
    }

    func testOnlySelectedArrayValuesChangeAndOtherBytesStayIntact() throws {
        let source = #" { "items": [false, {"label":"Hello","id":"\u0061bc","url":"https:\/\/example.test\/en"}, ["World"],[]], "label": "Other" } "#
        let paths = ["/items/2/0", "/items/1/label", "/items/1/label"]
        let expected = source.replacingOccurrences(of: "Hello", with: "你好").replacingOccurrences(of: "World", with: "世界")
        try assertRendered(source, ["你好", "世界"], expected, paths: paths)
        try assertRendered(source, ["Hello", "World"], source, paths: paths)
        assertRejected(source, ["你好", "世界", "Other"], paths: paths, because: "数量不匹配")
    }

    func testSelectedStringsStillEnforcePlaceholdersTagsAndBlankness() throws {
        let source = #"{"text":"<em>Hello {name}</em>","other":""}"#
        let paths = ["/text"]
        try assertRendered(source, ["<em>你好 {name}</em>"], #"{"text":"<em>你好 {name}</em>","other":""}"#, paths: paths)
        assertRejected(source, ["<em>你好 {user}</em>"], paths: paths, because: "变量占位符")
        assertRejected(source, ["<b>你好 {name}</b>"], paths: paths, because: "HTML/XML 标签")
        assertRejected(source, ["\t"], paths: paths, because: "空白")
    }

    func testRejectsAmbiguousPointerAtAnyLevelButAllowsUnrelatedDuplicateKeys() throws {
        let source = #"{"dup":"First","du\u0070":null,"parent":{"label":"Text"},"parent":{"other":"Other"},"ok":{"label":"Hello"}}"#
        for path in ["/dup", "/parent/label", "/parent/other"] {
            XCTAssertThrowsError(try TranslationStructure.stringValues(in: source, paths: ["/ok/label", path]), path) {
                XCTAssertTrue($0.localizedDescription.contains("重复键"))
            }
            assertRejected(source, ["你好"], paths: ["/ok/label", path], because: "重复键")
        }
        let expected = source.replacingOccurrences(of: "Hello", with: "你好")
        XCTAssertEqual(try TranslationStructure.stringValues(in: source, paths: ["/ok/label"]), ["Hello"])
        try assertRendered(source, ["你好"], expected, paths: ["/ok/label"])
    }

    func testBothAPIsRejectInvalidMissingAndNonStringPointers() {
        let source = #"{"items":["Text",{},[],null,5,true],"a~2":"Literal","a~":"Tilde","":"Empty key"}"#
        for path in [
            "", "items/0", "#/items/0", " /items/0", "/missing", "/items", "/items/0/next", "/items/0/",
            "/items/1", "/items/2", "/items/3", "/items/4", "/items/5", "/items/6", "/items/01", "/items/00",
            "/items/-", "/items/-1", "/items/+0", "/items/0.0", "/items/０", "/items/ 0", "/items/", "/items/%30",
            "/items/9999999999999999999999999999999999999", "/a~2", "/a~", "/a~00", "/items/~1", "/items/0 "
        ] {
            XCTAssertThrowsError(try TranslationStructure.stringValues(in: source, paths: ["/items/0", path]), path) {
                XCTAssertTrue($0.localizedDescription.contains("JSON Pointer"), $0.localizedDescription)
            }
            assertRejected(source, ["文字"], paths: ["/items/0", path], because: "JSON Pointer")
        }
        for (fragment, path) in [("null", ""), ("42", ""), ("true", ""), ("[]", "/0"), ("{}", "/"), (#""Text""#, "/")] {
            XCTAssertThrowsError(try TranslationStructure.stringValues(in: fragment, paths: [path]))
            assertRejected(fragment, [], paths: [path], because: "JSON Pointer")
        }
    }

    func testSelectsBoundaryIndicesInDeeplyNestedArrays() throws {
        let depth = 128
        let prefix = String(repeating: "[", count: depth)
        let suffix = String(repeating: "]", count: depth)
        let values = [#""First""#] + Array(repeating: "false", count: 510) + [#""Last""#]
        let source = prefix + values.joined(separator: ",") + suffix
        let parent = String(repeating: "/0", count: depth - 1)
        let paths = [parent + "/511", parent + "/0", parent + "/511"]
        XCTAssertEqual(try TranslationStructure.stringValues(in: source, paths: paths), ["First", "Last"])
        let expected = source.replacingOccurrences(of: "Last", with: "末尾")
        try assertRendered(source, ["First", "末尾"], expected, paths: paths)
        assertRejected(source, ["末尾"], paths: [parent + "/512"], because: "JSON Pointer")
    }

    private func assertRendered(_ source: String, _ values: [String], _ expected: String,
                                paths: [String] = [],
                                file: StaticString = #filePath, line: UInt = #line) throws {
        let result = try TranslationStructure.renderJSON(source: source, values: values, paths: paths)
        XCTAssertEqual(Array(result.utf8), Array(expected.utf8), file: file, line: line)
    }

    private func assertRejected(_ source: String, _ values: [String], paths: [String] = [], because reason: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try TranslationStructure.renderJSON(source: source, values: values, paths: paths),
                             "source: \(source.debugDescription), values: \(values.debugDescription), paths: \(paths.debugDescription)",
                             file: file, line: line) {
            XCTAssertTrue($0.localizedDescription.contains(reason), $0.localizedDescription, file: file, line: line)
        }
    }
}
