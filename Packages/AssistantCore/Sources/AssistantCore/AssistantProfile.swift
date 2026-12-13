import Foundation

/// Everything that shapes how the assistant behaves for one person.
///
/// The profile is plain JSON so it can be edited by hand today and pushed from
/// the caregiver dashboard later. Changing behaviour should never require a new
/// app build: switch abilities on and off, edit the persona, add facts.
public struct AssistantProfile: Codable, Sendable, Equatable {
    /// What the assistant calls itself.
    public var assistantName: String
    /// What the assistant calls the person it helps.
    public var userName: String
    /// Who to point to when the assistant cannot help, e.g. "David".
    public var caregiverName: String
    /// IANA time zone used for every date and time she hears.
    public var timeZone: String
    public var abilities: Abilities
    /// Free-text Danish description of tone and manner, added to the instructions.
    public var persona: String
    /// The only things the assistant is allowed to "know" about her life.
    public var facts: [Fact]
    public var dailySchedule: [ScheduleItem]
    public var phrases: Phrases
    public var speech: SpeechSettings

    public struct Abilities: Codable, Sendable, Equatable {
        /// Answer day, date, time and "what is happening today" directly, without a model.
        public var orientation: Bool
        /// Answer questions about her life from `facts`.
        public var personalFacts: Bool
        /// Allow open, friendly small talk beyond answering questions.
        public var conversation: Bool
        /// Gently help her recall things by offering cues from `facts`.
        public var memoryHelp: Bool

        public init(orientation: Bool = true, personalFacts: Bool = true,
                    conversation: Bool = false, memoryHelp: Bool = false) {
            self.orientation = orientation
            self.personalFacts = personalFacts
            self.conversation = conversation
            self.memoryHelp = memoryHelp
        }

        /// Whether any ability needs the language model.
        public var needsLanguageModel: Bool { personalFacts || conversation || memoryHelp }
    }

    public struct Fact: Codable, Sendable, Equatable {
        public var topic: String
        public var text: String
        public init(topic: String, text: String) {
            self.topic = topic
            self.text = text
        }
    }

    public struct ScheduleItem: Codable, Sendable, Equatable {
        /// 24-hour "HH:mm".
        public var time: String
        public var text: String
        /// ISO weekdays, 1 = Monday ... 7 = Sunday. `nil` means every day.
        public var weekdays: [Int]?
        public init(time: String, text: String, weekdays: [Int]? = nil) {
            self.time = time
            self.text = text
            self.weekdays = weekdays
        }
    }

    /// Fixed Danish sentences used when no generated answer is appropriate.
    public struct Phrases: Codable, Sendable, Equatable {
        public var didNotHear: String
        public var doNotKnow: String
        public var nothingPlanned: String
        public init(didNotHear: String, doNotKnow: String, nothingPlanned: String) {
            self.didNotHear = didNotHear
            self.doNotKnow = doNotKnow
            self.nothingPlanned = nothingPlanned
        }
    }

    public struct SpeechSettings: Codable, Sendable, Equatable {
        /// 1.0 is the system's normal speed. Lower is slower.
        public var rate: Double
        /// Optional specific system voice identifier. `nil` picks the default Danish voice.
        public var voiceIdentifier: String?
        public init(rate: Double = 0.85, voiceIdentifier: String? = nil) {
            self.rate = rate
            self.voiceIdentifier = voiceIdentifier
        }
    }

    public init(assistantName: String, userName: String, caregiverName: String,
                timeZone: String = "Europe/Copenhagen", abilities: Abilities = .init(),
                persona: String = "", facts: [Fact] = [], dailySchedule: [ScheduleItem] = [],
                phrases: Phrases, speech: SpeechSettings = .init()) {
        self.assistantName = assistantName
        self.userName = userName
        self.caregiverName = caregiverName
        self.timeZone = timeZone
        self.abilities = abilities
        self.persona = persona
        self.facts = facts
        self.dailySchedule = dailySchedule
        self.phrases = phrases
        self.speech = speech
    }

    public static func load(from url: URL) throws -> AssistantProfile {
        try JSONDecoder().decode(AssistantProfile.self, from: Data(contentsOf: url))
    }
}
