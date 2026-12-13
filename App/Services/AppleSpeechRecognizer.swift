import AssistantCore
import AVFoundation
import Speech

/// Danish speech recognition with Apple's recognizer, forced to stay on the device.
///
/// This is the starting point that needs no model download. It sits behind
/// `SpeechRecognizing` so a Danish fine-tuned Whisper model can replace it once
/// we have compared them on real recordings.
@MainActor
final class AppleSpeechRecognizer: SpeechRecognizing {
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "da-DK"))
    private let audioEngine = AVAudioEngine()

    /// Stop this long after she last said something.
    private let pauseAfterSpeech: Duration = .seconds(2)
    /// Give up this long after starting if nothing at all was heard.
    private let pauseBeforeSpeech: Duration = .seconds(8)

    func requestPermissions() async -> Bool {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        let microphone = await AVAudioApplication.requestRecordPermission()
        return speech && microphone
    }

    func listenOnce() async throws -> String {
        guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            throw RecognizerError.unavailable
        }

        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        #endif

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // Strictly local: audio is never sent to Apple's servers.
        request.requiresOnDeviceRecognition = true

        let input = audioEngine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
            request.append(buffer)
        }
        audioEngine.prepare()
        try audioEngine.start()
        defer {
            audioEngine.stop()
            input.removeTap(onBus: 0)
        }

        return await withCheckedContinuation { (continuation: CheckedContinuation<String, Never>) in
            var latest = ""
            var finished = false
            var silenceTimer: Task<Void, Never>?
            var task: SFSpeechRecognitionTask?

            func finish() {
                guard !finished else { return }
                finished = true
                silenceTimer?.cancel()
                request.endAudio()
                task?.cancel()
                continuation.resume(returning: latest)
            }

            func restartTimer(_ pause: Duration) {
                silenceTimer?.cancel()
                silenceTimer = Task { @MainActor in
                    try? await Task.sleep(for: pause)
                    if !Task.isCancelled { finish() }
                }
            }

            task = recognizer.recognitionTask(with: request) { result, error in
                let text = result?.bestTranscription.formattedString
                let isFinal = result?.isFinal ?? false
                Task { @MainActor in
                    if let text, !finished {
                        latest = text
                        restartTimer(self.pauseAfterSpeech)
                    }
                    if isFinal || error != nil { finish() }
                }
            }
            restartTimer(pauseBeforeSpeech)
        }
    }

    enum RecognizerError: Error {
        case unavailable
    }
}
