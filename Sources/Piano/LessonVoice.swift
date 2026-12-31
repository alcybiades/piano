import AVFoundation

/// Speaks one sentence at a time, and says when it is done.
@MainActor
final class LessonVoice: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var done: (() -> Void)?
    private var wait: Task<Void, Never>?
    private lazy var voice: AVSpeechSynthesisVoice? = {
        let language = AVSpeechSynthesisVoice.currentLanguageCode().hasPrefix("en") ? AVSpeechSynthesisVoice.currentLanguageCode() : "en-US"
        // The better voices are optional downloads, so take the best one that is here.
        return AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .max { $0.quality.rawValue < $1.quality.rawValue }.flatMap { $0.quality == .default ? nil : $0 } ?? AVSpeechSynthesisVoice(language: language)
    }()
    override init() { super.init(); synthesizer.delegate = self }

    /// With the voice off, it leaves time to read before moving on.
    func say(_ text: String, aloud: Bool, then done: @escaping () -> Void) {
        stop(); self.done = done
        if aloud {
            let line = AVSpeechUtterance(string: Self.spoken(text)); line.voice = voice; line.rate = AVSpeechUtteranceDefaultSpeechRate * 0.98
            synthesizer.speak(line)
        } else {
            let seconds = 0.7 + Double(text.count) * 0.018
            wait = Task { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); if !Task.isCancelled { finish() } }
        }
    }
    func stop() { done = nil; wait?.cancel(); wait = nil; if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) } }
    private func finish() { let call = done; done = nil; call?() }
    /// Written music signs, as words.
    static func spoken(_ text: String) -> String {
        text.replacingOccurrences(of: "♭", with: " flat").replacingOccurrences(of: "♯", with: " sharp").replacingOccurrences(of: " ms", with: " milliseconds")
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let text = utterance.speechString
        Task { @MainActor in if !self.synthesizer.isSpeaking, utterance.speechString == text { self.finish() } }
    }
}
