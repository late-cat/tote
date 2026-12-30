import Foundation
import FoundationModels

/// Decides from the sentence whether a word Tote often mishears was really meant, with the language model
/// built into macOS. Everything stays on the Mac.
enum Chooser {
    static func warmUp() {
        if #available(macOS 26, *), case .available = SystemLanguageModel.default.availability { LanguageModelSession().prewarm() }
    }

    /// Which of the two words fits the gap ("____") in the sentence; nil when there is no clear answer in time.
    /// Blocks, so not for the main thread.
    static func pick(_ sentence: String, _ a: String, _ b: String, within seconds: Double) -> String? {
        guard #available(macOS 26, *), seconds > 0, case .available = SystemLanguageModel.default.availability else { return nil }
        final class Answer: @unchecked Sendable { var text: String? }
        let answer = Answer(), done = DispatchSemaphore(value: 0)
        let task = Task.detached {
            let session = LanguageModelSession(instructions: "You fill a gap in a dictated sentence. Answer with exactly one of the two words offered, nothing else.")
            let reply = try? await session.respond(to: "Sentence: \(sentence)\nWhich word fits the gap, \"\(a)\" or \"\(b)\"?",
                                                   options: GenerationOptions(temperature: 0, maximumResponseTokens: 8))
            answer.text = reply?.content
            done.signal()
        }
        guard done.wait(timeout: .now() + seconds) == .success else {
            task.cancel()
            return nil
        }
        let said = (answer.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).lowercased()
        return [a, b].first { $0.lowercased() == said }
    }
}
