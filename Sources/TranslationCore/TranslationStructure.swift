import Foundation

package enum TranslationStructure {
    static func isLayoutWhitespace(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { $0.properties.isWhitespace }
    }

    package static func validateSource(_ source: String) throws {
        _ = try tokens(in: Array(source.utf8))
    }

    // Lex literal code spans, tags and entities, not an entire Markdown or HTML document.
    // A code span owns its whole range, including any angle brackets inside.
    static func literalRanges(in text: String) -> [Range<String.Index>] {
        let scalars = text.unicodeScalars
        let codeClosures = backtickClosures(in: scalars)
        var cursor = scalars.startIndex
        var ranges: [Range<String.Index>] = []
        while cursor < scalars.endIndex {
            let start = cursor
            if let end = codeClosures[start] {
                ranges.append(start..<end)
                cursor = end
                continue
            }
            let scalar = scalars[cursor]
            scalars.formIndex(after: &cursor)
            if scalar == "<" {
                if cursor < scalars.endIndex, scalars[cursor] == "/" {
                    scalars.formIndex(after: &cursor)
                }
                guard cursor < scalars.endIndex, isXMLNameStart(scalars[cursor]) else { continue }
                scalars.formIndex(after: &cursor)
                while cursor < scalars.endIndex, isXMLNameCharacter(scalars[cursor]) {
                    scalars.formIndex(after: &cursor)
                }
                guard cursor < scalars.endIndex,
                      scalars[cursor].properties.isWhitespace || scalars[cursor] == "/" || scalars[cursor] == ">"
                else { continue }
                var quote: Unicode.Scalar?
                while cursor < scalars.endIndex {
                    let c = scalars[cursor]
                    if let current = quote {
                        if c == current { quote = nil }
                    } else if c == "\"" || c == "'" {
                        quote = c
                    } else if c == "<" {
                        break
                    } else if c == ">" {
                        scalars.formIndex(after: &cursor)
                        ranges.append(start..<cursor)
                        break
                    }
                    scalars.formIndex(after: &cursor)
                }
            } else if scalar == "&" {
                if cursor < scalars.endIndex, scalars[cursor] == "#" {
                    scalars.formIndex(after: &cursor)
                    let hexadecimal = cursor < scalars.endIndex && (scalars[cursor] == "x" || scalars[cursor] == "X")
                    if hexadecimal { scalars.formIndex(after: &cursor) }
                    let digits = cursor
                    while cursor < scalars.endIndex {
                        let n = scalars[cursor].value
                        guard (48...57).contains(n) || (hexadecimal && ((65...70).contains(n) || (97...102).contains(n))) else { break }
                        scalars.formIndex(after: &cursor)
                    }
                    guard cursor != digits else { continue }
                } else {
                    guard cursor < scalars.endIndex, isXMLNameStart(scalars[cursor]) else { continue }
                    scalars.formIndex(after: &cursor)
                    while cursor < scalars.endIndex, isXMLNameCharacter(scalars[cursor]) {
                        scalars.formIndex(after: &cursor)
                    }
                }
                if cursor < scalars.endIndex, scalars[cursor] == ";" {
                    scalars.formIndex(after: &cursor)
                    ranges.append(start..<cursor)
                }
            }
        }
        return ranges
    }

    // Index matching backtick runs once. A literal span closes at the next
    // run of the same length; inner shorter or longer runs belong to its body.
    // Backslash escapes outside a span suppress an opening run, not a closing run.
    // The outer lexer still gives a previously opened HTML/XML tag precedence.
    private static func backtickClosures(in scalars: String.UnicodeScalarView) -> [String.Index: String.Index] {
        guard scalars.contains("`") else { return [:] }
        var runs: [(start: String.Index, end: String.Index, length: Int, escaped: Bool)] = []
        var cursor = scalars.startIndex
        var backslashes = 0
        while cursor < scalars.endIndex {
            if scalars[cursor] == "`" {
                let start = cursor
                var length = 0
                while cursor < scalars.endIndex, scalars[cursor] == "`" {
                    length += 1
                    scalars.formIndex(after: &cursor)
                }
                runs.append((start, cursor, length, backslashes % 2 != 0))
                backslashes = 0
            } else {
                backslashes = scalars[cursor] == "\\" ? backslashes + 1 : 0
                scalars.formIndex(after: &cursor)
            }
        }
        var nextEndByLength: [Int: String.Index] = [:]
        var closures: [String.Index: String.Index] = [:]
        for run in runs.reversed() {
            if !run.escaped, let end = nextEndByLength[run.length] {
                closures[run.start] = end
            }
            nextEndByLength[run.length] = run.end
        }
        return closures
    }

    private static func isXMLNameStart(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 58, 65...90, 95, 97...122, 0xC0...0xD6, 0xD8...0xF6, 0xF8...0x2FF,
             0x370...0x37D, 0x37F...0x1FFF, 0x200C...0x200D, 0x2070...0x218F,
             0x2C00...0x2FEF, 0x3001...0xD7FF, 0xF900...0xFDCF, 0xFDF0...0xFFFD,
             0x10000...0xEFFFF:
            true
        default:
            false
        }
    }

    private static func isXMLNameCharacter(_ scalar: Unicode.Scalar) -> Bool {
        if isXMLNameStart(scalar) { return true }
        return switch scalar.value {
        case 45, 46, 48...57, 0xB7, 0x300...0x36F, 0x203F...0x2040: true
        default: false
        }
    }

    static func stringValues(in source: String, paths: [String] = []) throws -> [String] {
        try valueTokens(in: Array(source.utf8), paths: paths).map { $0.text }
    }

    static func renderJSON(source: String, values: [String], paths: [String] = []) throws -> String {
        let original = Array(source.utf8)
        let selected = try valueTokens(in: original, paths: paths)
        guard values.count == selected.count else {
            throw Failure.valueCount(expected: selected.count, actual: values.count)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        var result: [UInt8] = []
        var copiedThrough = 0

        for (sourceValue, translated) in zip(selected, values) {
            if sourceValue.text.utf8.elementsEqual(translated.utf8) { continue }
            let offset = sourceValue.range.lowerBound
            guard !sourceValue.text.allSatisfy(isLayoutWhitespace), !translated.allSatisfy(isLayoutWhitespace) else {
                throw Failure.blankString(offset)
            }
            guard try placeholders(in: sourceValue.text, offset: offset) == placeholders(in: translated, offset: offset) else {
                throw Failure.placeholders(offset)
            }
            let sourceLiterals = literalRanges(in: sourceValue.text).map { Array(String(sourceValue.text.unicodeScalars[$0]).utf8) }
            let translatedLiterals = literalRanges(in: translated).map { Array(String(translated.unicodeScalars[$0]).utf8) }
            guard sourceLiterals == translatedLiterals else { throw Failure.literals(offset) }

            result.append(contentsOf: original[copiedThrough..<offset])
            result.append(contentsOf: try encoder.encode(translated))
            copiedThrough = sourceValue.range.upperBound
        }
        guard copiedThrough > 0 else { return source }
        result.append(contentsOf: original[copiedThrough...])
        return String(decoding: result, as: UTF8.self)
    }

    private static func valueTokens(in bytes: [UInt8], paths: [String]) throws -> [(range: Range<Int>, text: String)] {
        let sourceTokens = try tokens(in: bytes)
        let selected = try selectedStrings(in: sourceTokens, paths: paths)
        return sourceTokens.enumerated().compactMap { index, token in
            guard let text = token.string,
                  selected?.contains(index) ?? !isKey(at: index, in: sourceTokens) else { return nil }
            return (token.range, text)
        }
    }

    private struct Token {
        let range: Range<Int>
        let marker: UInt8
        let string: String?
    }

    private static func isKey(at index: Int, in tokens: [Token]) -> Bool {
        index + 1 < tokens.count && tokens[index + 1].marker == UInt8(ascii: ":")
    }

    private static func selectedStrings(in tokens: [Token], paths: [String]) throws -> Set<Int>? {
        guard !paths.isEmpty else { return nil }
        var containers: [Int] = []
        var members: [Int: [[UInt8]: [Int]]] = [:]
        for (index, token) in tokens.enumerated() {
            switch token.marker {
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                containers.removeLast()
            case UInt8(ascii: ":"):
                guard let parent = containers.last, index > 0, let key = tokens[index - 1].string else {
                    throw Failure.invalidSource
                }
                let escaped = key.replacingOccurrences(of: "~", with: "~0", options: .literal)
                    .replacingOccurrences(of: "/", with: "~1", options: .literal)
                members[parent, default: [:]][Array(escaped.utf8), default: []].append(index + 1)
            case UInt8(ascii: ","):
                continue
            default:
                if let parent = containers.last, tokens[parent].marker == UInt8(ascii: "[") {
                    let position = members[parent]?.count ?? 0
                    members[parent, default: [:]][Array(String(position).utf8)] = [index]
                }
                if token.marker == UInt8(ascii: "{") || token.marker == UInt8(ascii: "[") {
                    containers.append(index)
                }
            }
        }

        var selected: Set<Int> = []
        let slash = UInt8(ascii: "/")
        for path in paths {
            guard path.isEmpty || path.utf8.first == slash else { throw Failure.invalidPath(path) }
            var index = 0
            for component in path.utf8.split(separator: slash, omittingEmptySubsequences: false).dropFirst() {
                guard let matches = members[index]?[Array(component)] else { throw Failure.invalidPath(path) }
                guard matches.count == 1 else { throw Failure.ambiguousPath(path) }
                index = matches[0]
            }
            guard index < tokens.count, tokens[index].string != nil else { throw Failure.invalidPath(path) }
            selected.insert(index)
        }
        return selected
    }

    private static func tokens(in bytes: [UInt8]) throws -> [Token] {
        guard !bytes.contains(0) else { throw Failure.invalidSource }
        let stringDecoder = JSONDecoder()
        var validationBytes = bytes
        var cursor = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        var result: [Token] = []
        while cursor < bytes.count {
            let byte = bytes[cursor]
            if isWhitespace(byte) {
                cursor += 1
                continue
            }
            let start = cursor
            cursor += 1
            var string: String?
            switch byte {
            case UInt8(ascii: "\""):
                while cursor < bytes.count, bytes[cursor] != UInt8(ascii: "\"") {
                    cursor += bytes[cursor] == UInt8(ascii: "\\") ? 2 : 1
                }
                guard cursor < bytes.count else { throw Failure.invalidSource }
                cursor += 1
                guard let decoded = try? stringDecoder.decode(String.self, from: Data(bytes[start..<cursor])) else {
                    throw Failure.invalidSource
                }
                string = decoded
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                if result.last?.marker == UInt8(ascii: ",") {
                    throw Failure.invalidSource
                }
            default:
                if !isPunctuation(byte) {
                    while cursor < bytes.count, !isWhitespace(bytes[cursor]), !isPunctuation(bytes[cursor]) {
                        cursor += 1
                    }
                    if byte == UInt8(ascii: "-") || (0x30...0x39).contains(byte) {
                        let number = String(decoding: bytes[start..<cursor], as: UTF8.self)
                        guard number.wholeMatch(of: /-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?/) != nil else {
                            throw Failure.invalidSource
                        }
                        validationBytes[start] = UInt8(ascii: "0")
                        for offset in (start + 1)..<cursor {
                            validationBytes[offset] = UInt8(ascii: " ")
                        }
                    }
                }
            }
            result.append(Token(range: start..<cursor, marker: byte, string: string))
        }
        guard (try? JSONSerialization.jsonObject(with: Data(validationBytes), options: .fragmentsAllowed)) != nil else {
            throw Failure.invalidSource
        }
        return result
    }

    private static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    private static func isPunctuation(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "{"), UInt8(ascii: "}"), UInt8(ascii: "["), UInt8(ascii: "]"),
             UInt8(ascii: ","), UInt8(ascii: ":"), UInt8(ascii: "\""): true
        default: false
        }
    }

    private static let variables = try! NSRegularExpression(
        pattern: #"\{\{[ \t]*[A-Za-z_][\w.-]*[ \t]*\}\}|\$?\{[A-Za-z_][\w.-]*\}|%%|(?!(?<=[0-9])% ?[A-Za-z]{2})%(?:[1-9][0-9]*\$)?[-+ #0']*(?:[0-9]+|\*(?:[1-9][0-9]*\$)?)?(?:\.(?:[0-9]+|\*(?:[1-9][0-9]*\$)?))?(?:hh|ll|[hljztLq])?[diuoxXfFeEgGaAcsp@]"#
    )


    static func containsPlaceholder(in text: String) -> Bool {
        variables.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) != nil
    }

    private static func matches(_ expression: NSRegularExpression, in text: String, offset: Int) throws -> [String] {
        let value = text as NSString
        let range = NSRange(location: 0, length: value.length)
        var result: [String] = []
        var failed = false
        expression.enumerateMatches(in: text, options: .reportCompletion, range: range) { match, flags, _ in
            if let match { result.append(value.substring(with: match.range)) }
            if flags.contains(.internalError) { failed = true }
        }
        guard !failed else { throw Failure.validationLimit(offset) }
        return result
    }

    private static func placeholders(in text: String, offset: Int) throws -> (positional: [[UInt8]], named: [[UInt8]]) {
        var positional: [[UInt8]] = []
        var named: [[UInt8]] = []
        for token in try matches(variables, in: text, offset: offset) {
            if token.hasPrefix("%"), token != "%%",
               token.range(of: #"^%[1-9][0-9]*\$"#, options: .regularExpression) == nil {
                positional.append(Array(token.utf8))
            } else {
                named.append(Array(token.utf8))
            }
        }
        return (positional, named.sorted { $0.lexicographicallyPrecedes($1) })
    }

    private enum Failure: LocalizedError {
        case invalidSource
        case invalidPath(String), ambiguousPath(String)
        case valueCount(expected: Int, actual: Int), blankString(Int), placeholders(Int), literals(Int), validationLimit(Int)

        var errorDescription: String? {
            switch self {
            case .invalidSource: "原文不是有效的 JSON。"
            case .invalidPath(let path): "JSON Pointer \(String(reflecting: path)) 无效或未指向原文字符串。"
            case .ambiguousPath(let path): "JSON Pointer \(String(reflecting: path)) 经过了重复键，无法唯一定位。"
            case .valueCount(let expected, let actual): "译文字符串数量不匹配：需要 \(expected) 项，收到 \(actual) 项。"
            case .blankString(let offset): "空或纯空白的 JSON 字符串不得改变；非空白字符串不得译为空白（原文 UTF-8 字节偏移 \(offset)）。"
            case .placeholders(let offset): "译文改变了 JSON 字符串中的变量占位符（原文 UTF-8 字节偏移 \(offset)）。"
            case .literals(let offset): "译文改变了 JSON 字符串中的 HTML/XML 标签、实体或行内代码（原文 UTF-8 字节偏移 \(offset)）。"
            case .validationLimit(let offset): "无法完成 JSON 字符串的变量占位符和 HTML/XML 标签检查（原文 UTF-8 字节偏移 \(offset)）。"
            }
        }
    }
}
