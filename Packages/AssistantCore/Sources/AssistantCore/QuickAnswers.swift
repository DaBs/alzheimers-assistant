import Foundation

/// Answers the simplest orientation questions without a language model.
///
/// These answers must always be right and always be worded the same way, so
/// they are computed, never generated.
public struct QuickAnswers: Sendable {
    let profile: AssistantProfile
    let clock: DanishClock

    public init(profile: AssistantProfile, clock: DanishClock) {
        self.profile = profile
        self.clock = clock
    }

    public func answer(to utterance: String, now: Date) -> String? {
        // Padded with spaces so phrases only match whole words:
        // "hvad ar" must not match "hvad arbejdede han med".
        let text = " " + Self.normalize(utterance) + " "
        func has(_ needles: String...) -> Bool { needles.contains { text.contains(" " + $0 + " ") } }

        if has("hvad skal jeg", "hvad skal vi", "hvad sker der i dag", "hvad skal der ske",
               "planer i dag", "planen i dag", "planen for i dag", "program i dag") {
            let items = clock.schedule(for: now, in: profile.dailySchedule)
            guard !items.isEmpty else { return profile.phrases.nothingPlanned }
            return "I dag er det \(clock.weekdayName(now)). " + items.map { clock.spoken($0) + "." }.joined(separator: " ")
        }
        if has("hvad er klokken", "hvad klokken er", "hvad tid er det", "hvor mange er klokken") {
            return "Klokken er \(clock.time(now)). Det er \(clock.partOfDay(now))."
        }
        if has("hvilket ar", "hvad ar", "hvilket arstal", "hvad arstal") {
            return "Vi er i år \(clock.year(now))."
        }
        if has("hvilken maned", "hvad maned") {
            return "Det er \(clock.monthName(now))."
        }
        if has("hvad dag", "hvilken dag", "hvilken ugedag", "hvad dato", "hvilken dato", "hvad er datoen", "dags dato") {
            return "I dag er det \(clock.fullDate(now))."
        }
        return nil
    }

    /// Lowercases, drops punctuation and folds å to a, so that speech recognition
    /// spelling variants ("hvilket aar", "Hvilket år?") still match. Phrases in
    /// `answer(to:now:)` are therefore written with a instead of å.
    static func normalize(_ text: String) -> String {
        let lowered = text.lowercased()
            .replacingOccurrences(of: "aa", with: "a")
            .replacingOccurrences(of: "å", with: "a")
        let kept = lowered.unicodeScalars.map { scalar -> Character in
            CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar)
                ? Character(scalar) : " "
        }
        return String(kept).split(separator: " ").joined(separator: " ")
    }
}
