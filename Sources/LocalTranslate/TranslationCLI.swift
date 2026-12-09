import Foundation
import TranslationCore

struct TranslationCLI {
    private struct Preferences: Decodable {
        var target: String?
        var glossary: String?
        var context: String?
        var contextFile: String?
        var style: String?
        var instructions: [String]?
        var delimiters: [String]?
        var format: String?
        var jsonPaths: [String]?

        enum CodingKeys: String, CodingKey, CaseIterable {
            case target, glossary, context, style, instructions, delimiters, format
            case contextFile = "context_file"
            case jsonPaths = "json_paths"
        }

        static func load(_ url: URL, allowMissing: Bool) throws -> Self {
            do {
                let data = try Data(contentsOf: url)
                guard let dictionary = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw TranslationError.invalidArguments("配置必须是 JSON 对象。")
                }
                let encodings: [String.Encoding] = [
                    .utf8, .utf16, .utf16BigEndian, .utf16LittleEndian, .utf32, .utf32BigEndian, .utf32LittleEndian
                ]
                guard let source = encodings.lazy.compactMap({ String(data: data, encoding: $0) }).first(where: {
                    $0.utf8.first(where: { ![0x09, 0x0A, 0x0D, 0x20].contains($0) }) == 0x7B && !$0.utf8.contains(0)
                }) else {
                    throw TranslationError.invalidArguments("无法解码 JSON 配置 \(url.path)。")
                }
                guard (try? TranslationStructure.validateSource(source)) != nil else {
                    throw TranslationError.invalidArguments("配置 \(url.path) 不是有效的 JSON。")
                }
                guard memberCount(in: source) == dictionary.count else {
                    throw TranslationError.invalidArguments("配置 \(url.path) 存在重复配置项。")
                }
                let unknown = Set(dictionary.keys).subtracting(CodingKeys.allCases.map(\.rawValue))
                guard unknown.isEmpty else {
                    throw TranslationError.invalidArguments("未知配置项：\(unknown.sorted().joined(separator: ", "))。")
                }
                let nullKeys = dictionary.keys.filter { dictionary[$0] is NSNull }.sorted()
                guard nullKeys.isEmpty else {
                    throw TranslationError.invalidArguments("配置项不能为 null：\(nullKeys.joined(separator: ", "))。")
                }
                return try JSONDecoder().decode(Self.self, from: data)
            } catch let error as CocoaError where allowMissing && error.code == .fileReadNoSuchFile {
                return Self()
            } catch let error as TranslationError {
                throw error
            } catch {
                throw TranslationError.invalidArguments("无法读取配置 \(url.path)：\(error.localizedDescription)")
            }
        }

        private static func memberCount(in validatedJSON: String) -> Int {
            var depth = 0
            var count = 0
            var quoted = false
            var escaped = false
            for byte in validatedJSON.utf8 {
                switch byte {
                case _ where escaped: escaped = false
                case 0x22: quoted.toggle()
                case _ where quoted: escaped = byte == 0x5C
                case 0x7B, 0x5B: depth += 1
                case 0x7D, 0x5D: depth -= 1
                case 0x3A where depth == 1: count += 1
                default: break
                }
            }
            return count
        }
    }

    private let target: TranslationTarget
    private let glossary: [GlossaryEntry]
    private let context: String?
    private let style: String?
    private let instructions: [String]
    private let delimiters: [String]
    private let format: TranslationFormat
    private let jsonPaths: [String]

    static let defaultConfigURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/local-translate/config.json")

    init(
        arguments: [String], defaultConfigURL: URL = Self.defaultConfigURL,
        workingDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    ) throws {
        var overrides = Preferences()
        var configPath: String?
        var noConfig = false
        var index = 0
        var scalarOptions: Set<String> = []

        func setTarget(_ value: String) throws {
            guard overrides.target == nil else { throw TranslationError.invalidArguments("只能指定一个目标语言。") }
            overrides.target = value
        }

        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            if !argument.hasPrefix("-") {
                try setTarget(argument)
                continue
            }
            let pair = argument.unicodeScalars.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let flag = String(pair[0])
            if flag == "--no-config" {
                guard pair.count == 1, !noConfig else { throw TranslationError.invalidArguments("无效或重复的 --no-config。") }
                noConfig = true
                continue
            }
            guard ["--to", "--glossary", "--context", "--context-file", "--style", "--instruction",
                   "--delimiter", "--format", "--json-path", "--config"].contains(flag) else {
                throw TranslationError.invalidArguments("未知参数 \(flag)。")
            }
            let value: String
            if pair.count == 2 {
                value = String(pair[1])
            } else {
                guard index < arguments.count, !arguments[index].hasPrefix("--") else {
                    throw TranslationError.invalidArguments("\(flag) 缺少参数值。")
                }
                value = arguments[index]
                index += 1
            }
            guard flag == "--json-path" || (!value.isEmpty && (flag == "--delimiter" || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)) else {
                throw TranslationError.invalidArguments("\(flag) 参数值不能为空。")
            }
            if !["--instruction", "--delimiter", "--json-path"].contains(flag), !scalarOptions.insert(flag).inserted {
                throw TranslationError.invalidArguments("重复参数 \(flag)。")
            }
            switch flag {
            case "--to": try setTarget(value)
            case "--glossary": overrides.glossary = value
            case "--context": overrides.context = value
            case "--context-file": overrides.contextFile = value
            case "--style": overrides.style = value
            case "--instruction":
                overrides.instructions = (overrides.instructions ?? []) + [value]
            case "--delimiter":
                overrides.delimiters = (overrides.delimiters ?? []) + [value]
            case "--format": overrides.format = value
            case "--json-path": overrides.jsonPaths = (overrides.jsonPaths ?? []) + [value]
            case "--config": configPath = value
            default: preconditionFailure("Validated flag")
            }
        }
        guard !(noConfig && configPath != nil) else {
            throw TranslationError.invalidArguments("--no-config 与 --config 不能同时使用。")
        }
        guard !(overrides.context != nil && overrides.contextFile != nil) else {
            throw TranslationError.invalidArguments("--context 与 --context-file 不能同时使用。")
        }

        let configURL = try configPath.map { try Self.fileURL($0, relativeTo: workingDirectory) } ?? defaultConfigURL
        let config = try noConfig ? Preferences() : Preferences.load(configURL, allowMissing: configPath == nil)
        let configDirectory = configURL.deletingLastPathComponent()
        guard !(config.context != nil && config.contextFile != nil) else {
            throw TranslationError.invalidArguments("配置中 context 与 context_file 不能同时使用。")
        }
        let targetCode = overrides.target ?? config.target ?? "auto"
        guard let target = TranslationTarget(rawValue: targetCode) else {
            throw TranslationError.invalidArguments("不支持的目标语言 \(targetCode)，请使用 --languages 查询。")
        }
        self.target = target
        let formatName = overrides.format ?? config.format ?? "text"
        guard let format = TranslationFormat(rawValue: formatName.lowercased()) else {
            throw TranslationError.invalidArguments("不支持的格式 \(formatName)，可选 text 或 json。")
        }
        self.format = format
        jsonPaths = overrides.jsonPaths ?? (overrides.format != nil && format == .text ? [] : config.jsonPaths ?? [])
        guard format == .json || jsonPaths.isEmpty else {
            throw TranslationError.invalidArguments("--json-path 仅适用于 JSON 格式。")
        }
        guard Set(jsonPaths.map { Data($0.utf8) }).count == jsonPaths.count else {
            throw TranslationError.invalidArguments("JSON 路径不得重复。")
        }
        style = overrides.style ?? config.style
        instructions = overrides.instructions ?? config.instructions ?? []
        delimiters = overrides.delimiters ?? config.delimiters ?? []
        guard instructions.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              style.map({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? true,
              !delimiters.contains(where: \.isEmpty), Set(delimiters.map { Data($0.utf8) }).count == delimiters.count else {
            throw TranslationError.invalidArguments("风格、指令和分隔符不能为空；分隔符不得重复。")
        }
        if let path = overrides.glossary ?? config.glossary {
            let directory = overrides.glossary != nil ? workingDirectory : configDirectory
            glossary = try Self.readGlossary(Self.fileURL(path, relativeTo: directory))
        } else {
            glossary = []
        }

        if let inline = overrides.context {
            context = inline
        } else if let path = overrides.contextFile {
            context = try Self.readText(Self.fileURL(path, relativeTo: workingDirectory))
        } else if let inline = config.context {
            context = inline
        } else if let path = config.contextFile {
            context = try Self.readText(Self.fileURL(path, relativeTo: configDirectory))
        } else {
            context = nil
        }
        if let context, context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw TranslationError.invalidArguments("上下文不能为空。")
        }
    }

    func request(source: String) throws -> TranslationRequest {
        try TranslationRequest(
            source: source, target: target, glossary: glossary, context: context,
            style: style, instructions: instructions, delimiters: delimiters, format: format, jsonPaths: jsonPaths
        )
    }

    private static func fileURL(_ path: String, relativeTo directory: URL) throws -> URL {
        guard !path.isEmpty, !path.utf8.contains(0) else {
            throw TranslationError.invalidArguments("文件路径不能为空或包含 NUL。")
        }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, relativeTo: directory).standardizedFileURL
    }

    private static func readText(_ url: URL) throws -> String {
        do {
            return try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw TranslationError.invalidArguments("无法读取 UTF-8 文件 \(url.path)：\(error.localizedDescription)")
        }
    }

    private static func readGlossary(_ url: URL) throws -> [GlossaryEntry] {
        var text = try readText(url)
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        var entries: [GlossaryEntry] = []
        var seen: [String: String] = [:]
        var firstRow = true
        for (index, line) in lines.enumerated() {
            if !line.contains("\t"), line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            let columns = line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            defer { firstRow = false }
            if firstRow && columns.map({ $0.lowercased() }) == ["source", "target"] { continue }
            guard columns.count == 2, columns.allSatisfy({ !$0.isEmpty }) else {
                throw TranslationError.invalidArguments("术语库 \(url.path) 第 \(index + 1) 行必须包含两个非空的 TSV 字段。")
            }
            let key = columns[0].precomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            if let previous = seen[key] {
                guard previous == columns[1] else {
                    throw TranslationError.invalidArguments("术语库 \(url.path) 第 \(index + 1) 行存在冲突译法。")
                }
                continue
            }
            seen[key] = columns[1]
            entries.append(GlossaryEntry(source: columns[0], target: columns[1]))
        }
        return entries
    }
}
