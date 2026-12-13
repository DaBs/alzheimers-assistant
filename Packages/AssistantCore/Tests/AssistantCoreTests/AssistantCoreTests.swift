import XCTest
@testable import AssistantCore

/// Sunday 13 December 2026, 19:03 in Copenhagen.
private let sundayEvening = Date(timeIntervalSince1970: 1_797_184_980)

private func makeProfile(_ abilities: AssistantProfile.Abilities = .init()) -> AssistantProfile {
    AssistantProfile(
        assistantName: "Ida", userName: "Mor", caregiverName: "David",
        abilities: abilities,
        facts: [.init(topic: "Familie", text: "Din søn hedder David.")],
        dailySchedule: [
            .init(time: "18:00", text: "Aftensmad"),
            .init(time: "12:00", text: "Frokost"),
            .init(time: "10:00", text: "Gymnastik", weekdays: [2]),
        ],
        phrases: .init(didNotHear: "Jeg hørte dig ikke.", doNotKnow: "Det ved jeg ikke.",
                       nothingPlanned: "Der er ikke noget planlagt."))
}

private actor StubModel: LanguageModeling {
    var answer: String
    var fails: Bool
    private(set) var calls: [(instructions: String, history: [Turn], utterance: String)] = []
    init(answer: String = "Din søn hedder David.", fails: Bool = false) {
        self.answer = answer
        self.fails = fails
    }
    func reply(instructions: String, history: [Turn], utterance: String) async throws -> String {
        calls.append((instructions, history, utterance))
        if fails { throw CancellationError() }
        return answer
    }
}

private actor MemoryLog: ConversationLogging {
    private(set) var entries: [LogEntry] = []
    func record(_ entry: LogEntry) async { entries.append(entry) }
}

final class DanishClockTests: XCTestCase {
    let clock = DanishClock(timeZone: TimeZone(identifier: "Europe/Copenhagen")!)

    func testDanishDateAndTime() {
        XCTAssertEqual(clock.fullDate(sundayEvening), "søndag den 13. december 2026")
        XCTAssertEqual(clock.time(sundayEvening), "19.03")
        XCTAssertEqual(clock.partOfDay(sundayEvening), "aften")
        XCTAssertEqual(clock.isoWeekday(sundayEvening), 7)
    }

    func testScheduleIsSortedAndFilteredByWeekday() {
        let items = clock.schedule(for: sundayEvening, in: makeProfile().dailySchedule)
        XCTAssertEqual(items.map(\.text), ["Frokost", "Aftensmad"])
        let tuesday = sundayEvening.addingTimeInterval(2 * 86_400)
        XCTAssertEqual(clock.schedule(for: tuesday, in: makeProfile().dailySchedule).map(\.text),
                       ["Gymnastik", "Frokost", "Aftensmad"])
    }
}

final class QuickAnswersTests: XCTestCase {
    let quick = QuickAnswers(profile: makeProfile(),
                             clock: DanishClock(timeZone: TimeZone(identifier: "Europe/Copenhagen")!))

    func testOrientationQuestions() {
        XCTAssertEqual(quick.answer(to: "Hvad dag er det i dag?", now: sundayEvening),
                       "I dag er det søndag den 13. december 2026.")
        XCTAssertEqual(quick.answer(to: "hvad er klokken", now: sundayEvening),
                       "Klokken er 19.03. Det er aften.")
        XCTAssertEqual(quick.answer(to: "Hvilket år er vi i?", now: sundayEvening), "Vi er i år 2026.")
        XCTAssertEqual(quick.answer(to: "Hvilket aar er det", now: sundayEvening), "Vi er i år 2026.")
        XCTAssertEqual(quick.answer(to: "Hvilken måned er det?", now: sundayEvening), "Det er december.")
        XCTAssertEqual(quick.answer(to: "Hvad skal jeg i dag?", now: sundayEvening),
                       "I dag er det søndag. Klokken 12.00: Frokost. Klokken 18.00: Aftensmad.")
    }

    func testOtherQuestionsAreLeftAlone() {
        XCTAssertNil(quick.answer(to: "Hvad hedder min søn?", now: sundayEvening))
        XCTAssertNil(quick.answer(to: "Hvad arbejdede min mand med?", now: sundayEvening))
        XCTAssertNil(quick.answer(to: "Hvilken dagligstue er det?", now: sundayEvening))
    }

    func testNothingPlanned() {
        var profile = makeProfile()
        profile.dailySchedule = []
        let quick = QuickAnswers(profile: profile, clock: DanishClock(timeZone: .gmt))
        XCTAssertEqual(quick.answer(to: "Hvad sker der i dag?", now: sundayEvening), "Der er ikke noget planlagt.")
    }
}

final class PromptBuilderTests: XCTestCase {
    func build(_ abilities: AssistantProfile.Abilities) -> String {
        PromptBuilder(profile: makeProfile(abilities),
                      clock: DanishClock(timeZone: TimeZone(identifier: "Europe/Copenhagen")!))
            .instructions(now: sundayEvening)
    }

    func testIncludesFactsDateAndGuardrails() {
        let text = build(.init())
        XCTAssertTrue(text.contains("Familie: Din søn hedder David."))
        XCTAssertTrue(text.contains("søndag den 13. december 2026, klokken 19.03"))
        XCTAssertTrue(text.contains("gæt aldrig"))
        XCTAssertTrue(text.contains("Det ved jeg ikke."))
        XCTAssertTrue(text.contains("Stil ikke spørgsmål tilbage."))
        XCTAssertFalse(text.contains("Gymnastik"), "Tuesday-only item must not appear on a Sunday")
    }

    func testAbilitiesChangeInstructions() {
        let text = build(.init(conversation: true, memoryHelp: true))
        XCTAssertTrue(text.contains("småsnakke"))
        XCTAssertTrue(text.contains("hjælp hende blidt på vej"))
        XCTAssertFalse(text.contains("Stil ikke spørgsmål tilbage."))
    }
}

final class ConversationEngineTests: XCTestCase {
    func testQuickAnswerDoesNotCallModel() async {
        let model = StubModel()
        let log = MemoryLog()
        let engine = ConversationEngine(profile: makeProfile(), languageModel: model, log: log,
                                        now: { sundayEvening })
        let reply = await engine.respond(to: "Hvad er klokken?")
        XCTAssertEqual(reply.source, .quickAnswer)
        let calls = await model.calls
        XCTAssertTrue(calls.isEmpty)
        let entries = await log.entries
        XCTAssertEqual(entries, [LogEntry(date: sundayEvening, heard: "Hvad er klokken?",
                                          said: "Klokken er 19.03. Det er aften.", source: .quickAnswer)])
    }

    func testModelAnswerIsCleanedAndRemembered() async {
        let model = StubModel(answer: "**Din søn** hedder David.\n\n")
        let engine = ConversationEngine(profile: makeProfile(), languageModel: model, now: { sundayEvening })
        let first = await engine.respond(to: "  Hvad hedder min søn? ")
        XCTAssertEqual(first, Reply(text: "Din søn hedder David.", source: .languageModel))
        _ = await engine.respond(to: "Hvor bor han?")
        let calls = await model.calls
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[0].utterance, "Hvad hedder min søn?")
        XCTAssertEqual(calls[1].history, [Turn(user: "Hvad hedder min søn?", assistant: "Din søn hedder David.")])
    }

    func testFallbacks() async {
        let failing = ConversationEngine(profile: makeProfile(), languageModel: StubModel(fails: true))
        let failed = await failing.respond(to: "Hvad hedder min søn?")
        XCTAssertEqual(failed, Reply(text: "Det ved jeg ikke.", source: .fallback))

        let noModel = ConversationEngine(profile: makeProfile(), languageModel: nil)
        let missing = await noModel.respond(to: "Hvad hedder min søn?")
        XCTAssertEqual(missing.source, .fallback)

        let silent = await noModel.respond(to: "   ")
        XCTAssertEqual(silent, Reply(text: "Jeg hørte dig ikke.", source: .fallback))

        let empty = ConversationEngine(profile: makeProfile(), languageModel: StubModel(answer: " \n"))
        let blank = await empty.respond(to: "Hvad hedder min søn?")
        XCTAssertEqual(blank.source, .fallback)
    }

    func testAbilitiesCanBeSwitchedWithoutRestart() async {
        let model = StubModel()
        let engine = ConversationEngine(profile: makeProfile(), languageModel: model, now: { sundayEvening })
        var profile = makeProfile(.init(orientation: false, personalFacts: false))
        await engine.update(profile: profile)
        let off = await engine.respond(to: "Hvad er klokken?")
        XCTAssertEqual(off.source, .fallback, "With every ability off, nothing is computed or generated")

        profile.abilities.conversation = true
        await engine.update(profile: profile)
        let on = await engine.respond(to: "Hvad er klokken?")
        XCTAssertEqual(on.source, .languageModel)
    }
}

final class ProfileAndLogTests: XCTestCase {
    func testBundledProfileDecodes() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/Resources/profile.da.json")
        let profile = try AssistantProfile.load(from: url)
        XCTAssertEqual(profile.timeZone, "Europe/Copenhagen")
        XCTAssertNotNil(TimeZone(identifier: profile.timeZone))
        XCTAssertFalse(profile.phrases.doNotKnow.isEmpty)
    }

    func testFileLogAppends() async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("log.jsonl")
        let log = FileConversationLog(url: url)
        let a = LogEntry(date: sundayEvening, heard: "Hvad er klokken?", said: "Klokken er 19.03.", source: .quickAnswer)
        let b = LogEntry(date: sundayEvening, heard: "", said: "Jeg hørte dig ikke.", source: .fallback)
        await log.record(a)
        await log.record(b)
        let entries = await log.entries()
        XCTAssertEqual(entries, [a, b])
    }
}
