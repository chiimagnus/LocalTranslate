import Foundation

package enum TranslationFormat: String, Sendable {
    case text, json
}

package struct GlossaryEntry: Equatable, Sendable {
    let source: String
    let target: String

    package init(source: String, target: String) {
        self.source = source
        self.target = target
    }

    func matches(_ text: String) -> Bool {
        // Match canonically equivalent text without modifying the original.
        // Spaced scripts use word boundaries; CJK text has no such boundaries.
        let term = source.precomposedStringWithCanonicalMapping
        let word = "[\\p{Latin}\\p{Greek}\\p{Cyrillic}\\p{N}\\p{M}_]"
        let left = term.first.map { String($0).range(of: word, options: .regularExpression) != nil } ?? false
        let right = term.last.map { String($0).range(of: word, options: .regularExpression) != nil } ?? false
        let pattern = (left ? "(?<!\(word))" : "")
            + NSRegularExpression.escapedPattern(for: term)
            + (right ? "(?!\(word))" : "")
        return text.precomposedStringWithCanonicalMapping.range(
            of: pattern, options: [.regularExpression, .caseInsensitive]
        ) != nil
    }
}

package struct TranslationRequest: Sendable {
    let source: String
    let target: TranslationTarget
    let glossary: [GlossaryEntry]
    let context: String?
    let style: String?
    let instructions: [String]
    package let delimiters: [String]
    package let format: TranslationFormat
    let jsonPaths: [String]
    package let prompts: [String]
    private let fields: [Field]

    package static let maxInputTokens = 4096
    package static let maxOutputTokens = 8192

    package init(
        source: String, target: TranslationTarget, glossary: [GlossaryEntry] = [],
        context: String? = nil, style: String? = nil, instructions: [String] = [],
        delimiters: [String] = [], format: TranslationFormat = .text, jsonPaths: [String] = []
    ) throws {
        guard !source.isEmpty,
              format == .json || !delimiters.isEmpty || !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TranslationError.emptyInput
        }
        guard format == .json || jsonPaths.isEmpty else {
            throw TranslationError.invalidArguments("JSON 路径只适用于 JSON 格式。")
        }
        let values = format == .json ? try TranslationStructure.stringValues(in: source, paths: jsonPaths) : [source]
        guard !delimiters.contains(where: \.isEmpty), Set(delimiters.map { Data($0.utf8) }).count == delimiters.count else {
            throw TranslationError.invalidArguments("分隔符不得为空或重复。")
        }
        let layouts = values.map { Self.split($0, at: delimiters) }
        guard Set(layouts.flatMap(\.markers).map { Data($0.utf8) }) == Set(delimiters.map { Data($0.utf8) }) else {
            throw TranslationError.invalidArguments("指定的分隔符未全部出现在原文中（重叠时优先匹配较长的分隔符）。")
        }
        let preserveLayout = format == .json || !delimiters.isEmpty
        let fields = try zip(values, layouts).map { value, explicitLayout in
            // Tags and entities are syntax, not language. Lex their exact
            // ranges rather than searching the entire field for each tag.
            let layout = format == .json ? Self.splitMarkup(value, at: delimiters) : explicitLayout
            if format == .json, !delimiters.isEmpty {
                let withinMarkers = layout.markers.flatMap { Self.split($0, at: delimiters).markers }
                guard withinMarkers.map({ Data($0.utf8) }) == explicitLayout.markers.map({ Data($0.utf8) }) else {
                    throw TranslationError.invalidArguments("分隔符不能跨越 HTML/XML 标签或实体边界。")
                }
            }
            return Field(
                parts: layout.parts.map { Piece($0, preserveWhitespace: preserveLayout) },
                markers: layout.markers, explicitMarkers: explicitLayout.markers
            )
        }
        let resolved = target.resolved(for: values.joined(separator: "\n"))
        let styleDescription = style.map { Self.styles[$0.lowercased()] ?? $0 }
        var promptByText: [Data: String] = [:]
        var usedTerms = Set<Int>()
        let prompts = fields.flatMap { field in
            field.parts.filter { !$0.text.isEmpty }.map { piece in
                let key = Data(piece.text.utf8)
                if let prompt = promptByText[key] { return prompt }
                let terms = glossary.enumerated().compactMap { index, entry -> GlossaryEntry? in
                    guard entry.matches(piece.text) else { return nil }
                    usedTerms.insert(index)
                    return entry
                }
                let prompt = Self.makePrompt(
                    text: piece.text, language: resolved.language,
                    glossary: terms, context: context,
                    style: styleDescription, instructions: instructions,
                    preserveCode: format == .json
                )
                promptByText[key] = prompt
                return prompt
            }
        }
        let terms = glossary.enumerated().compactMap { usedTerms.contains($0.offset) ? $0.element : nil }
        guard prompts.allSatisfy({
            $0.range(of: #"<｜hy_[^>\r\n]*｜>"#, options: .regularExpression) == nil
        }) else {
            throw TranslationError.invalidArguments("翻译内容或配置包含模型保留控制标记。")
        }

        self.source = source
        self.target = resolved
        self.glossary = terms
        self.context = context
        self.style = styleDescription
        self.instructions = instructions
        self.delimiters = delimiters
        self.format = format
        self.jsonPaths = jsonPaths
        self.prompts = prompts
        self.fields = fields
    }

    package var needsTranslation: Bool { !prompts.isEmpty }

    private struct Piece: Sendable {
        let prefix: String
        let text: String
        let suffix: String

        init(_ source: String, preserveWhitespace: Bool) {
            guard preserveWhitespace else {
                prefix = ""
                text = source
                suffix = ""
                return
            }
            let leading = source.prefix(while: TranslationStructure.isLayoutWhitespace)
            let remainder = source[leading.endIndex...]
            let trailingCount = remainder.reversed().prefix(while: TranslationStructure.isLayoutWhitespace).count
            prefix = String(leading)
            text = String(remainder.dropLast(trailingCount))
            suffix = String(remainder.suffix(trailingCount))
        }
    }

    private struct Field: Sendable {
        let parts: [Piece]
        let markers: [String]
        let explicitMarkers: [String]
    }

    private static let styles: [String: String] = [
        "academic": "rigorous, natural academic prose with precise terminology",
        "formal": "formal and professional prose",
        "technical": "precise technical language",
        "literal": "faithful, close to the original wording and structure",
        "business": "concise, professional business language",
        "conversational": "natural conversational language",
        "storytelling": "fluent narrative prose that preserves the author's voice",
        "elegant": "elegant, idiomatic literary prose",
        "humorous": "natural language preserving the original humor",
    ]

    // Use Hy-MT3's official text, terminology, context, style and personalization
    // templates. For delimiters/JSON the model translates text pieces only;
    // Swift owns the structural bytes instead of asking the model to copy them.
    // https://github.com/Tencent-Hunyuan/Hy-MT3#hy-mt3-translation-task-instruction-examples-chinese-english-comparison
    private static func makePrompt(
        text: String, language: String, glossary: [GlossaryEntry], context: String?,
        style: String?, instructions: [String], preserveCode: Bool
    ) -> String {
        let defaultInstruction = "Translate the following text into \(language). Note that you should only output the translated result without any additional explanation:"
        let glossaryText = glossary.map { "\($0.source) translates to \($0.target)" }.joined(separator: "\n")
        var constraints: [String] = []
        if !glossary.isEmpty {
            constraints.append("Reference the following translations:\n\(glossaryText)")
        }
        if let context {
            constraints.append("Use the following background information as context; do not translate the background itself:\n\(context)")
        }
        if let style {
            constraints.append("The translation style must strictly conform to [\(style)].")
        }
        constraints.append(contentsOf: instructions)
        if preserveCode && TranslationStructure.containsPlaceholder(in: text) {
            constraints.append("Preserve every variable placeholder and HTML/XML tag exactly. Translate only the natural-language text.")
        }

        if constraints.isEmpty { return defaultInstruction + "\n\n" + text }
        if instructions.isEmpty, constraints.count == 1 {
            if !glossary.isEmpty {
                return "Reference the following translations:\n\(glossaryText)\n\nTranslate the following text into \(language). Note that you must ONLY output the translated result without any additional explanation:\n\n\(text)"
            }
            if let style {
                return "Please translate the following text into \(language). Note that the translation style must strictly conform to [\(style)]:\n\n\(text)"
            }
            if let context {
                return "[Background Information]\n\(context)\n\nPlease translate the following text into \(language), taking the provided background information into consideration.\n\n[Source Text]\n\(text)"
            }
        }
        // Keep every option before the source, as in the ordinary translation
        // template. The small model can otherwise translate the task list itself.
        return (constraints + [defaultInstruction, text]).joined(separator: "\n\n")
    }

    package func assemble(_ translations: [String]) throws -> String {
        guard translations.count == prompts.count else { throw TranslationError.incompleteOutput }
        if prompts.isEmpty { return source }
        let preserveLayout = format == .json || !delimiters.isEmpty
        var cursor = 0
        let values = try fields.map { field -> String in
            var parts: [String] = []
            for piece in field.parts {
                var part = piece.prefix
                if !piece.text.isEmpty {
                    let output = translations[cursor]
                    let translation = preserveLayout ? Piece(output, preserveWhitespace: true).text
                        : output.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !translation.isEmpty else { throw TranslationError.incompleteOutput }
                    part += translation
                    cursor += 1
                }
                parts.append(part + piece.suffix)
            }
            let result = zip(parts, field.markers).map { $0 + $1 }.joined() + (parts.last ?? "")
            // Re-split to catch newly generated or shifted delimiter boundaries.
            let rendered = format == .json ? Self.splitMarkup(result, at: delimiters) : Self.split(result, at: delimiters)
            guard rendered.markers.map({ Data($0.utf8) }) == field.markers.map({ Data($0.utf8) }),
                  rendered.parts.map({ Data($0.utf8) }) == parts.map({ Data($0.utf8) }),
                  delimiters.isEmpty || Self.split(result, at: delimiters).markers.map({ Data($0.utf8) })
                    == field.explicitMarkers.map({ Data($0.utf8) }) else {
                throw TranslationError.invalidOutput("译文引入了额外分隔符或改变了空段。")
            }
            return result
        }
        if format == .json {
            return try TranslationStructure.renderJSON(source: source, values: values, paths: jsonPaths)
        }
        return values[0]
    }

    private static func splitMarkup(_ text: String, at delimiters: [String]) -> (markers: [String], parts: [String]) {
        let ranges = TranslationStructure.markupRanges(in: text)
        guard !ranges.isEmpty else { return split(text, at: delimiters) }
        let scalars = text.unicodeScalars
        var cursor = scalars.startIndex
        var markers: [String] = []
        var parts: [String] = []
        for range in ranges {
            let plain = split(String(scalars[cursor..<range.lowerBound]), at: delimiters)
            parts.append(contentsOf: plain.parts)
            markers.append(contentsOf: plain.markers)
            markers.append(String(scalars[range]))
            cursor = range.upperBound
        }
        let tail = split(String(scalars[cursor...]), at: delimiters)
        parts.append(contentsOf: tail.parts)
        markers.append(contentsOf: tail.markers)
        return (markers, parts)
    }

    private static func split(_ text: String, at delimiters: [String]) -> (markers: [String], parts: [String]) {
        guard !delimiters.isEmpty else { return ([], [text]) }
        let source = text as NSString
        let length = source.length
        var candidates = delimiters.map { (marker: $0, range: source.range(of: $0, options: .literal)) }
        var start = 0
        var markers: [String] = []
        var parts: [String] = []
        while let match = candidates.min(by: {
            if $0.range.location != $1.range.location { return $0.range.location < $1.range.location }
            return $0.range.length > $1.range.length
        }), match.range.location != NSNotFound {
            parts.append(source.substring(with: NSRange(location: start, length: match.range.location - start)))
            markers.append(match.marker)
            start = NSMaxRange(match.range)
            let remaining = NSRange(location: start, length: length - start)
            for index in candidates.indices where candidates[index].range.location < start {
                candidates[index].range = source.range(of: candidates[index].marker, options: .literal, range: remaining)
            }
        }
        parts.append(source.substring(from: start))
        return (markers, parts)
    }
}
