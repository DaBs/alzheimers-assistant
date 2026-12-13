import AssistantCore
import Foundation
import SwiftUI

/// Runs the loop: listen, think, speak. All decisions about what to say live in
/// `ConversationEngine`; this class only wires the device services to it.
@MainActor
final class TalkViewModel: ObservableObject {
    enum State: Equatable {
        case idle, listening, thinking, speaking, needsPermission
    }

    @Published private(set) var state: State = .idle
    /// The last thing the assistant said, shown in large type.
    @Published private(set) var spokenText = ""

    private let recognizer = AppleSpeechRecognizer()
    private let synthesizer = AppleSpeechSynthesizer()
    private let engine: ConversationEngine
    private var profile: AssistantProfile
    /// `nil` unless a sync configuration has been placed on the device.
    private let sync: SyncClient?

    init() {
        let profile = ProfileStore.load()
        self.profile = profile
        self.engine = ConversationEngine(
            profile: profile,
            languageModel: AppleLanguageModel(),
            log: FileConversationLog(url: ProfileStore.logURL))
        self.sync = ProfileStore.syncConfiguration.map {
            SyncClient(configuration: $0, profileURL: ProfileStore.overrideURL,
                       logURL: ProfileStore.logURL, stateURL: ProfileStore.syncStateURL)
        }
    }

    func prepare() async {
        syncInBackground()
        if await !recognizer.requestPermissions() {
            state = .needsPermission
        }
    }

    func buttonTapped() {
        switch state {
        case .idle:
            Task { await runOnce() }
        case .needsPermission:
            Task {
                state = await recognizer.requestPermissions() ? .idle : .needsPermission
            }
        case .listening, .thinking, .speaking:
            // Extra taps while busy are ignored on purpose, so that nothing she
            // does can interrupt or confuse the exchange.
            break
        }
    }

    private func runOnce() async {
        // Pick up profile edits without restarting the app.
        let latest = ProfileStore.load()
        if latest != profile {
            profile = latest
            await engine.update(profile: latest)
        }

        state = .listening
        let heard = (try? await recognizer.listenOnce()) ?? ""

        state = .thinking
        let reply = await engine.respond(to: heard)

        state = .speaking
        spokenText = reply.text
        await synthesizer.speak(reply.text, settings: profile.speech)

        state = .idle
        syncInBackground()
    }

    /// Fetches profile changes and uploads the log. Never blocks or shows anything.
    private func syncInBackground() {
        guard let sync else { return }
        Task.detached(priority: .utility) { await sync.sync() }
    }
}

/// Finds the profile and the conversation log on disk.
enum ProfileStore {
    private static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Assistent", isDirectory: true)
    }

    /// A profile placed here (later: by sync from the dashboard) wins over the bundled one.
    static var overrideURL: URL { supportDirectory.appendingPathComponent("profile.da.json") }
    static var logURL: URL { supportDirectory.appendingPathComponent("samtaler.jsonl") }
    static var syncStateURL: URL { supportDirectory.appendingPathComponent("sync-state.json") }

    /// Sync is off unless `sync.json` exists: {"serverURL": "https://...", "deviceToken": "..."}
    static var syncConfiguration: SyncConfiguration? {
        let url = supportDirectory.appendingPathComponent("sync.json")
        return try? JSONDecoder().decode(SyncConfiguration.self, from: Data(contentsOf: url))
    }

    static func load() -> AssistantProfile {
        if let profile = try? AssistantProfile.load(from: overrideURL) {
            return profile
        }
        if let url = Bundle.main.url(forResource: "profile.da", withExtension: "json"),
           let profile = try? AssistantProfile.load(from: url) {
            return profile
        }
        // Last resort so the app never shows an error screen.
        return AssistantProfile(
            assistantName: "Ida", userName: "dig", caregiverName: "din familie",
            phrases: .init(didNotHear: "Jeg hørte dig ikke helt. Prøv at sige det igen.",
                           doNotKnow: "Det ved jeg desværre ikke.",
                           nothingPlanned: "Der er ikke noget planlagt i dag."))
    }
}
