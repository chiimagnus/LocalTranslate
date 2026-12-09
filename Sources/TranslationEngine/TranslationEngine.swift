import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import TranslationCore

package enum TranslationEngine {
    package static let modelDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".local/share/models/Hy-MT3-1.8B-MLX-4bit", isDirectory: true)

    // Each prompt is an independent, seeded generation. Repeated labels in a
    // structured document should share one translation, not reload the KV cache
    // and generate the same result for every occurrence.
    static func tokenizedPrompts(
        _ prompts: [String], using tokenizer: any MLXLMCommon.Tokenizer
    ) throws -> (tokens: [[Int]], positions: [Int]) {
        var indexByPrompt: [Data: Int] = [:]
        var unique: [[Int]] = []
        var positions: [Int] = []
        for prompt in prompts {
            let key = Data(prompt.utf8)
            if let index = indexByPrompt[key] {
                positions.append(index)
                continue
            }
            let tokens = try tokenizer.applyChatTemplate(
                messages: [["role": "user", "content": prompt]], tools: nil, additionalContext: nil
            )
            guard tokens.count <= TranslationRequest.maxInputTokens else {
                throw TranslationError.inputTooLong
            }
            let index = unique.count
            indexByPrompt[key] = index
            positions.append(index)
            unique.append(tokens)
        }
        return (unique, positions)
    }

    package static func translate(_ request: TranslationRequest) async throws -> String {
        guard FileManager.default.fileExists(atPath: modelDirectory.appendingPathComponent("model.safetensors").path) else {
            throw TranslationError.missingModel(modelDirectory.path)
        }
        let tokenizer = try await LocalTokenizerLoader().load(from: modelDirectory)
        // Preflight every distinct piece before loading model weights. The
        // text-only MLX LLM processor uses precisely this tokenizer/template.
        let plan = try tokenizedPrompts(request.prompts, using: tokenizer)
        let container = try await LLMModelFactory.shared.loadContainer(
            from: modelDirectory,
            using: LocalTokenizerLoader(preloaded: tokenizer)
        )
        var translations: [String] = []
        for tokens in plan.tokens {
            let input = LMInput(tokens: MLXArray(tokens))
            let inputCount = tokens.count
            let parameters = GenerateParameters(
                maxTokens: min(TranslationRequest.maxOutputTokens, max(128, inputCount * 4)),
                temperature: 0.7,
                topP: 0.6,
                topK: 20,
                repetitionPenalty: 1.05,
                seed: 42
            )
            let stream = try await container.generate(input: input, parameters: parameters)
            var result = ""
            var completed = false
            for await generation in stream {
                switch generation {
                case .chunk(let text): result += text
                case .info(let info):
                    if case .stop = info.stopReason { completed = true }
                default: break
                }
            }
            guard completed else { throw TranslationError.incompleteOutput }
            translations.append(result)
        }
        return try request.assemble(plan.positions.map { translations[$0] })
    }
}
