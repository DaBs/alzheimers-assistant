import Foundation

public struct Reply: Sendable, Equatable {
    public var text: String
    public var source: LogEntry.Source
}

/// Decides what to say back. Holds no platform code, so it is fully testable.
public actor ConversationEngine {
    private var profile: AssistantProfile
    private var clock: DanishClock
    private let languageModel: (any LanguageModeling)?
    private let log: (any ConversationLogging)?
    private let now: @Sendable () -> Date
    private var history: [Turn] = []
    private var lastExchange: Date?

    /// How many earlier exchanges the model sees.
    private let historyLimit = 4
    /// After this long without talking, earlier exchanges are forgotten.
    private let historyLifetime: TimeInterval = 10 * 60

    public init(profile: AssistantProfile,
                languageModel: (any LanguageModeling)? = nil,
                log: (any ConversationLogging)? = nil,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.profile = profile
        self.clock = DanishClock(timeZone: TimeZone(identifier: profile.timeZone) ?? .current)
        self.languageModel = languageModel
        self.log = log
        self.now = now
    }

    public var currentProfile: AssistantProfile { profile }

    /// Swap in a new profile, e.g. after the caregiver changed it.
    public func update(profile: AssistantProfile) {
        self.profile = profile
        self.clock = DanishClock(timeZone: TimeZone(identifier: profile.timeZone) ?? .current)
    }

    public func respond(to utterance: String) async -> Reply {
        let date = now()
        let heard = utterance.trimmingCharacters(in: .whitespacesAndNewlines)
        let reply = await makeReply(to: heard, at: date)
        await log?.record(LogEntry(date: date, heard: heard, said: reply.text, source: reply.source))
        return reply
    }

    private func makeReply(to heard: String, at date: Date) async -> Reply {
        guard !heard.isEmpty else {
            return Reply(text: profile.phrases.didNotHear, source: .fallback)
        }
        if profile.abilities.orientation,
           let answer = QuickAnswers(profile: profile, clock: clock).answer(to: heard, now: date) {
            return Reply(text: answer, source: .quickAnswer)
        }
        guard profile.abilities.needsLanguageModel, let languageModel else {
            return Reply(text: profile.phrases.doNotKnow, source: .fallback)
        }
        if let last = lastExchange, date.timeIntervalSince(last) > historyLifetime {
            history.removeAll()
        }
        let instructions = PromptBuilder(profile: profile, clock: clock).instructions(now: date)
        do {
            let raw = try await languageModel.reply(instructions: instructions, history: history, utterance: heard)
            let text = Self.cleanForSpeech(raw)
            guard !text.isEmpty else {
                return Reply(text: profile.phrases.doNotKnow, source: .fallback)
            }
            history.append(Turn(user: heard, assistant: text))
            history = Array(history.suffix(historyLimit))
            lastExchange = date
            return Reply(text: text, source: .languageModel)
        } catch {
            return Reply(text: profile.phrases.doNotKnow, source: .fallback)
        }
    }

    /// Removes formatting a model may add that should never be read aloud.
    static func cleanForSpeech(_ text: String) -> String {
        var cleaned = text
        for marker in ["**", "__", "`", "#", "*"] {
            cleaned = cleaned.replacingOccurrences(of: marker, with: "")
        }
        return cleaned
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
