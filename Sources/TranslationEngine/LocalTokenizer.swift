import Foundation
import MLXLMCommon
import Tokenizers

/// Connect the existing local Hugging Face tokenizer to MLX Swift. No downloader
/// is provided, and the checkpoint's actual chat template is required.
struct LocalTokenizerLoader: MLXLMCommon.TokenizerLoader {
    var preloaded: (any MLXLMCommon.Tokenizer)? = nil

    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        if let preloaded { return preloaded }
        let template = try String(
            contentsOf: directory.appendingPathComponent("chat_template.jinja"),
            encoding: .utf8
        )
        let tokenizer = try await AutoTokenizer.from(modelFolder: directory)
        return LocalTokenizer(upstream: tokenizer, template: template)
    }
}

struct LocalTokenizer: MLXLMCommon.Tokenizer {
    let upstream: any Tokenizers.Tokenizer
    let template: String

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        upstream.encode(text: text, addSpecialTokens: addSpecialTokens)
    }

    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }

    func convertTokenToId(_ token: String) -> Int? { upstream.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { upstream.convertIdToToken(id) }

    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }

    func applyChatTemplate(
        messages: [[String: any Sendable]],
        tools: [[String: any Sendable]]?,
        additionalContext: [String: any Sendable]?
    ) throws -> [Int] {
        try upstream.applyChatTemplate(
            messages: messages,
            chatTemplate: .literal(template),
            addGenerationPrompt: true,
            truncation: false,
            maxLength: nil,
            tools: tools,
            additionalContext: additionalContext
        )
    }
}
