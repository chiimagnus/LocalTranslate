import Foundation

package struct TranslationTarget: RawRepresentable, Hashable, Sendable {
    package let rawValue: String

    package static let auto = TranslationTarget(rawValue: "auto")!
    package static let zh = TranslationTarget(rawValue: "zh")!
    package static let en = TranslationTarget(rawValue: "en")!

    package init?(rawValue: String) {
        guard rawValue.utf8.allSatisfy({ $0 < 0x80 }) else { return nil }
        let code: String
        switch rawValue.lowercased() {
        case "auto":
            self.rawValue = "auto"
            return
        case "zh-cn", "zh-hans": code = "zh"
        case "zh-tw", "zh-hant": code = "zh-tr"
        case let normalized: code = normalized
        }
        guard let target = Self.supported.first(where: { $0.code.lowercased() == code }) else { return nil }
        self.rawValue = target.code
    }

    func resolved(for source: String) -> TranslationTarget {
        guard self == .auto else { return self }
        return source.range(of: "\\p{Han}", options: .regularExpression) == nil ? .zh : .en
    }

    var language: String {
        guard let target = Self.supported.first(where: { $0.code == rawValue }) else {
            preconditionFailure("Resolve automatic direction before inference")
        }
        return target.name
    }

    package static let supported: [(code: String, name: String)] = [
        ("zh", "Chinese"),
        ("it", "Italian"),
        ("km", "Khmer"),
        ("en", "English"),
        ("de", "German"),
        ("my", "Burmese"),
        ("fr", "French"),
        ("vi", "Vietnamese"),
        ("fa", "Persian"),
        ("pt", "Portuguese"),
        ("ms", "Malay"),
        ("gu", "Gujarati"),
        ("es", "Spanish"),
        ("id", "Indonesian"),
        ("ur", "Urdu"),
        ("ja", "Japanese"),
        ("tl", "Filipino"),
        ("te", "Telugu"),
        ("tr", "Turkish"),
        ("hi", "Hindi"),
        ("mr", "Marathi"),
        ("ru", "Russian"),
        ("zh-TR", "Traditional Chinese"),
        ("he", "Hebrew"),
        ("ar", "Arabic"),
        ("pl", "Polish"),
        ("bn", "Bengali"),
        ("ko", "Korean"),
        ("cs", "Czech"),
        ("ta", "Tamil"),
        ("th", "Thai"),
        ("nl", "Dutch"),
        ("uk", "Ukrainian"),
        ("bo", "Tibetan"),
        ("mn", "Traditional Mongolian"),
        ("yue", "Cantonese"),
        ("kk", "Arabic Kazakh"),
        ("ug", "Uyghur"),
        ("el", "Greek"),
        ("cy", "Welsh"),
        ("si", "Sinhala"),
        ("ro", "Romanian"),
        ("ca", "Catalan"),
        ("pa", "Punjabi"),
        ("hu", "Hungarian"),
        ("gl", "Galician"),
        ("sd", "Sindhi"),
        ("bg", "Bulgarian"),
        ("eu", "Basque"),
        ("as", "Assamese"),
        ("sr", "Serbian"),
        ("af", "Afrikaans"),
        ("or", "Odia"),
        ("hr", "Croatian"),
        ("lb", "Luxembourgish"),
        ("kn", "Kannada"),
        ("sk", "Slovak"),
        ("mt", "Maltese"),
        ("ml", "Malayalam"),
        ("sl", "Slovenian"),
        ("eo", "Esperanto"),
        ("sa", "Sanskrit"),
        ("sq", "Albanian"),
        ("yi", "Yiddish"),
        ("lo", "Lao"),
        ("mk", "Macedonian"),
        ("hy", "Armenian"),
        ("jv", "Javanese"),
        ("be", "Belarusian"),
        ("ka", "Georgian"),
        ("su", "Sundanese"),
        ("lt", "Lithuanian"),
        ("az", "Azerbaijani"),
        ("ceb", "Cebuano"),
        ("lv", "Latvian"),
        ("uz", "Uzbek"),
        ("war", "Waray"),
        ("et", "Estonian"),
        ("ky", "Kyrgyz"),
        ("sw", "Swahili"),
        ("fi", "Finnish"),
        ("tk", "Turkmen"),
        ("am", "Amharic"),
        ("sv", "Swedish"),
        ("tg", "Tajik"),
        ("so", "Somali"),
        ("da", "Danish"),
        ("tt", "Tatar"),
        ("mg", "Malagasy"),
        ("nb", "Norwegian"),
        ("ba", "Bashkir"),
        ("ht", "Haitian Creole"),
        ("nn", "Norwegian Nynorsk"),
        ("ku", "Kurdish"),
        ("kk-Cyrl", "Cyrillic Kazakh"),
        ("is", "Icelandic"),
        ("ckb", "Central Kurdish"),
        ("mn-Cyrl", "Cyrillic Mongolian"),
        ("ga", "Irish"),
        ("ps", "Pashto"),
        ("gd", "Scottish Gaelic"),
        ("ne", "Nepali"),
    ]
}
