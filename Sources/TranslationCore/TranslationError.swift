import Foundation

package enum TranslationError: LocalizedError {
    case invalidArguments(String)
    case invalidUTF8
    case emptyInput
    case missingModel(String)
    case inputTooLong
    case incompleteOutput
    case invalidOutput(String)

    package var errorDescription: String? {
        switch self {
        case .invalidArguments(let message): "\(message) 请查看 local-translate --help。"
        case .invalidUTF8: "原文不是有效的 UTF-8 文本。"
        case .emptyInput: "请输入需要翻译的文字。"
        case .missingModel(let path): "未找到本地翻译模型：\(path)"
        case .inputTooLong: "某个翻译片段与指令超出本地翻译的输入限制，请缩减上下文或分段翻译。"
        case .incompleteOutput: "翻译没有完整结束，请分段或重新翻译。"
        case .invalidOutput(let message): message
        }
    }
}
