import Foundation
import MLXLMCommon
import XCTest
@testable import TranslationEngine
@testable import TranslationCore

final class LocalTokenizerTests: XCTestCase {
    func testModelPromptMatchesReferenceTokenizer() async throws {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/share/models/Hy-MT3-1.8B-MLX-4bit", isDirectory: true)
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("tokenizer.json").path) else {
            throw XCTSkip("Local Hy-MT3 model is not installed")
        }
        let tokenizer = try await LocalTokenizerLoader().load(from: directory)
        // Reference: the installed model's official Transformers tokenizer and
        // chat template, with add_generation_prompt=true, evaluated offline.
        let fixtures: [(String, TranslationTarget, [Int])] = [
            ("root cause", .zh, [
                120000, 120006, 26403, 252, 1873, 2602, 1079, 8251, 13, 10306,
                369, 444, 1029, 1370, 3602, 252, 17960, 1398, 2553, 1232, 5682,
                12509, 1015, 9238, 3568, 120007
            ]),
            ("鲁棒性", .en, [
                120000, 120006, 26403, 252, 1873, 2602, 1079, 4717, 13, 10306,
                369, 444, 1029, 1370, 3602, 252, 17960, 1398, 2553, 1232, 5682,
                12509, 1015, 8872, 15252, 616, 120007
            ]),
            ("hello, world!\n你好", .en, [
                120000, 120006, 26403, 252, 1873, 2602, 1079, 4717, 13, 10306,
                369, 444, 1029, 1370, 3602, 252, 17960, 1398, 2553, 1232, 5682,
                12509, 1015, 24495, 11, 2385, 4073, 17687, 120007
            ])
        ]
        for (source, target, expected) in fixtures {
            let request = try TranslationRequest(source: source, target: target)
            let actual = try tokenizer.applyChatTemplate(
                messages: [["role": "user", "content": request.prompts[0]]],
                tools: nil,
                additionalContext: nil
            )
            XCTAssertEqual(actual, expected, source)
        }
        XCTAssertEqual(tokenizer.eosTokenId, 120020)
    }

    func testExactBytePromptReuseAndTokenLimit() async throws {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/share/models/Hy-MT3-1.8B-MLX-4bit", isDirectory: true)
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("tokenizer.json").path) else {
            throw XCTSkip("Local Hy-MT3 model is not installed")
        }
        let tokenizer = try await LocalTokenizerLoader().load(from: directory)
        let prompts = ["Save", "Save", "é", "e\u{0301}", "Save", "é"]
        let plan = try TranslationEngine.tokenizedPrompts(prompts, using: tokenizer)
        XCTAssertEqual(plan.positions, [0, 0, 1, 2, 0, 1])
        XCTAssertEqual(plan.tokens.count, 3)
        for (prompt, index) in zip(prompts, plan.positions) {
            let reference = try tokenizer.applyChatTemplate(
                messages: [["role": "user", "content": prompt]], tools: nil, additionalContext: nil
            )
            XCTAssertEqual(plan.tokens[index], reference)
        }
        let repeated = try TranslationEngine.tokenizedPrompts(Array(repeating: "Save", count: 10_000), using: tokenizer)
        XCTAssertEqual(repeated.tokens.count, 1)
        XCTAssertEqual(repeated.positions, Array(repeating: 0, count: 10_000))

        let overhead = try tokenizer.applyChatTemplate(
            messages: [["role": "user", "content": ""]], tools: nil, additionalContext: nil
        ).count
        let fitting = String(repeating: "word ", count: TranslationRequest.maxInputTokens - overhead).dropLast()
        let exact = try TranslationEngine.tokenizedPrompts([String(fitting)], using: tokenizer)
        XCTAssertEqual(exact.tokens[0].count, TranslationRequest.maxInputTokens)
        XCTAssertThrowsError(try TranslationEngine.tokenizedPrompts(["Save", String(fitting) + " word"], using: tokenizer)) { error in
            guard case TranslationError.inputTooLong = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testMissingLocalTemplateFailsWithoutLoadingModel() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            _ = try await LocalTokenizerLoader().load(from: directory)
            XCTFail("A missing local chat template must fail")
        } catch {
            XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("chat_template.jinja").path))
        }
    }
}
