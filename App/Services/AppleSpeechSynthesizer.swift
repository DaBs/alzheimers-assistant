import AssistantCore
import AVFoundation

/// Speaks with the built-in Danish system voice. Works offline with no download
/// beyond the voice itself. A more natural Danish voice can replace it behind
/// `SpeechSynthesizing` later.
@MainActor
final class AppleSpeechSynthesizer: NSObject, SpeechSynthesizing, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var continuation: CheckedContinuation<Void, Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String, settings: AssistantProfile.SpeechSettings) async {
        guard !text.isEmpty else { return }

        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        #endif

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = settings.voiceIdentifier.flatMap(AVSpeechSynthesisVoice.init(identifier:))
            ?? Self.bestDanishVoice()
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * Float(settings.rate)

        await withCheckedContinuation { continuation in
            self.continuation = continuation
            synthesizer.speak(utterance)
        }
    }

    /// Prefers the highest quality Danish voice installed on the device.
    private static func bestDanishVoice() -> AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == "da-DK" }
            .max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: "da-DK")
    }

    private func finished() {
        continuation?.resume()
        continuation = nil
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finished() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finished() }
    }
}
