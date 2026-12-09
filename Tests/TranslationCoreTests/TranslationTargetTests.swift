import XCTest
@testable import TranslationCore

final class TranslationTargetTests: XCTestCase {
    func testCatalogHas102DistinctTargetsThatRoundTrip() throws {
        let supported = TranslationTarget.supported
        XCTAssertEqual(supported.count, 102)
        XCTAssertEqual(Set(supported.map { $0.code.lowercased() }).count, 102)
        XCTAssertFalse(supported.contains { TranslationTarget(rawValue: $0.code) == .auto })

        for (code, name) in supported {
            for spelling in [code, code.lowercased(), code.uppercased()] {
                let target = try XCTUnwrap(TranslationTarget(rawValue: spelling), spelling)
                XCTAssertEqual(target.rawValue, code)
                XCTAssertEqual(target.language, name)
                XCTAssertEqual(target.resolved(for: "中 Swift"), target)
                XCTAssertEqual(target.resolved(for: "Swift"), target)
            }
        }
    }

    func testOfficialCodesAndNamesArePreserved() throws {
        let targets = [
            ("zh", "Chinese"), ("zh-TR", "Traditional Chinese"), ("yue", "Cantonese"),
            ("kk", "Arabic Kazakh"), ("kk-Cyrl", "Cyrillic Kazakh"),
            ("mn", "Traditional Mongolian"), ("mn-Cyrl", "Cyrillic Mongolian"),
            ("tl", "Filipino"), ("nb", "Norwegian"), ("nn", "Norwegian Nynorsk"),
            ("ku", "Kurdish"), ("ckb", "Central Kurdish"), ("ht", "Haitian Creole"),
        ]
        for (code, name) in targets {
            let target = try XCTUnwrap(TranslationTarget(rawValue: code))
            XCTAssertEqual(target.rawValue, code)
            XCTAssertEqual(target.language, name)
        }
    }

    func testChineseAliasesCanonicalizeWithoutAddingCatalogEntries() throws {
        for (alias, canonicalCode) in [("zh-CN", "zh"), ("zh-Hans", "zh"), ("zh-TW", "zh-TR"), ("zh-Hant", "zh-TR")] {
            let canonical = try XCTUnwrap(TranslationTarget(rawValue: canonicalCode))
            for spelling in [alias, alias.lowercased(), alias.uppercased()] {
                XCTAssertEqual(TranslationTarget(rawValue: spelling), canonical)
                XCTAssertFalse(TranslationTarget.supported.contains { $0.code.lowercased() == spelling.lowercased() })
            }
        }
    }

    func testInvalidCodesAreRejected() {
        for code in ["", " ", " en", "en\n", "--help", "xx", "und", "English", "en-US", "zh-HK", "zh_TW", "fil", "kk-Arab", "mn-Mong",
                     "KO", "kK-Cyrl", "ＳＶ", "еn", "zh‑TW", "en\u{200B}", "en\0"] {
            XCTAssertNil(TranslationTarget(rawValue: code), code)
        }
    }

    func testAutomaticDirection() throws {
        let automatic = try XCTUnwrap(TranslationTarget(rawValue: "AuTo"))
        XCTAssertEqual(automatic, .auto)
        XCTAssertEqual(automatic.rawValue, "auto")
        for source in ["", "root cause", "123", "こんにちは", "한글", "🙂"] {
            XCTAssertEqual(automatic.resolved(for: source), .zh, source)
        }
        for source in ["中", "繁體中文", "SwiftUI 選択", "𠮷", "🙂中"] {
            XCTAssertEqual(automatic.resolved(for: source), .en, source)
        }
    }
}
