import Foundation
import TranslationCore
import TranslationEngine

@main
struct LocalTranslate {
    private static let version = "0.1.0"

    private static let help = """
        本地翻译 · Hy-MT3-1.8B-MLX-4bit

        Usage: local-translate [目标语言] [选项]
               local-translate --languages
               local-translate --capture-selection <bundle-id>
               local-translate --speak
               local-translate --help | --version

        Options:
          --to <语言>            目标语言代码，也可使用位置参数；auto 默认中英互译。
          --version             显示当前 CLI 版本。
          --languages           列出模型官方支持的 102 种语言。
          --glossary <路径>      UTF-8 TSV 术语库（原文<TAB>译文）。
          --context <文字>       背景信息，不作为待翻译内容。
          --context-file <路径>  从 UTF-8 文件读取背景信息。
          --style <风格>         academic、technical、formal 等预设，或自定义风格。
          --instruction <文字>   自定义翻译要求，可重复指定。
          --delimiter <符号>     保留指定分隔符，可重复指定（必要时用 --delimiter=符号）。
          --format text|json    JSON 模式保留结构、键名、非字符串数据、占位符及行内代码。
          --json-path <路径>     仅翻译指定 JSON Pointer 字符串值，可重复指定。
          --config <路径>        使用指定 JSON 配置（默认 ~/.config/local-translate/config.json）。
          --no-config           忽略配置文件。
          --capture-selection   读取当前来源 App 的选区，不加载模型、不修改剪贴板。
          --speak               朗读 stdin 文本，使用已安装的中英 Premium 音色。
          --managed             仅供宿主调用：须置于首位，持续发送 SIGURG 维持任务；失联退出 125。

        Input:  从 stdin 读取 UTF-8 原文。每个待译片段含指令最多 \(TranslationRequest.maxInputTokens) tokens。
        Output: stdout 为完整译文；失败时 stderr 为错误信息，非零退出。
        Notes:  本地 MLX Swift GPU 推理，单次调用加载模型；不联网、不写翻译历史。
                模型目录：\(TranslationEngine.modelDirectory.path)

        Example:
          printf '%s' 'root cause' | local-translate zh
          local-translate --to zh --glossary terms.tsv --style academic < article.txt
          local-translate ja --format json < strings.json
        """

    static func main() async {
        var args = Array(CommandLine.arguments.dropFirst())
        let lifetime: ManagedLifetime? = args.first == "--managed" ? ManagedLifetime() : nil
        if lifetime != nil { args.removeFirst() }
        defer { withExtendedLifetime(lifetime) {} }
        do {
            if args == ["--help"] || args == ["-h"] {
                try writeOutput(help + "\n")
                return
            }

            if args == ["--version"] {
                try writeOutput(version + "\n")
                return
            }

            if args == ["--languages"] {
                try writeOutput(TranslationTarget.supported.map { "\($0.code)\t\($0.name)\n" }.joined())
                return
            }
            if args.count == 2, args[0] == "--capture-selection" {
                let text = try SelectionCapture.capture(bundleID: args[1])
                try writeOutput(text)
                return
            }
            if args == ["--speak"] {
                try await SpeechPlayback.speak(try readInput())
                return
            }
            let cli = try TranslationCLI(arguments: args)
            let source = try readInput()
            let request = try cli.request(source: source)
            let translation: String
            if request.needsTranslation {
                translation = try await TranslationEngine.translate(request)
            } else {
                translation = try request.assemble([])
            }
            let newline = request.format == .json || !request.delimiters.isEmpty ? "" : "\n"
            try writeOutput(translation + newline)
        } catch {
            try? FileHandle.standardError.write(contentsOf: Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    private static func readInput() throws -> String {
        let data = try FileHandle.standardInput.readToEnd() ?? Data()
        guard String(data: data, encoding: .utf8) != nil else {
            throw TranslationError.invalidUTF8
        }
        // The strict Foundation decoder validates UTF-8 but strips its BOM.
        return String(decoding: data, as: UTF8.self)
    }

    private static func writeOutput(_ text: String) throws {
        try FileHandle.standardOutput.write(contentsOf: Data(text.utf8))
    }

}
