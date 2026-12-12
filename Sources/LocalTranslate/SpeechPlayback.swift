import AVFoundation
import Foundation

@MainActor
final class SpeechPlayback: NSObject, AVSpeechSynthesizerDelegate {
    enum Failure: LocalizedError {
        case voiceUnavailable(String)
        case cancelled

        var errorDescription: String? {
            switch self {
            case .voiceUnavailable(let name):
                "请在系统设置 → 无障碍 → 阅读与朗读中下载 \(name) 高音质语音。"
            case .cancelled:
                "系统已取消朗读。"
            }
        }
    }

    private let synthesizer = AVSpeechSynthesizer()
    private var completion: CheckedContinuation<Void, any Error>?

    static func voiceIdentifier(for text: String) -> String {
        text.range(of: "\\p{Han}", options: .regularExpression) == nil
            ? "com.apple.voice.premium.en-US.Ava"
            : "com.apple.voice.premium.zh-CN.Lilian"
    }

    static func speak(_ text: String) async throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let identifier = voiceIdentifier(for: text)
        guard let voice = AVSpeechSynthesisVoice(identifier: identifier), voice.quality == .premium else {
            throw Failure.voiceUnavailable(identifier.hasSuffix(".Ava") ? "Ava" : "Lilian")
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        let player = SpeechPlayback()
        try await player.play(utterance)
    }

    private func play(_ utterance: AVSpeechUtterance) async throws {
        synthesizer.delegate = self
        try await withCheckedThrowingContinuation { continuation in
            completion = continuation
            synthesizer.speak(utterance)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finish(.success(())) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finish(.failure(Failure.cancelled)) }
    }

    private func finish(_ result: Result<Void, any Error>) {
        let continuation = completion
        completion = nil
        continuation?.resume(with: result)
    }
}
