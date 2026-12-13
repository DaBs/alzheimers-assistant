import XCTest
@testable import AssistantCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Stands in for the backend. Mirrors the behaviour covered by backend/tests.
private actor FakeServer: HTTPTransport {
    var version = 1
    var profileJSON: String
    var online = true
    var logStatus = 200
    private(set) var requests: [URLRequest] = []
    private(set) var received: [[String: String]] = []

    init(profileJSON: String) { self.profileJSON = profileJSON }

    func set(version: Int? = nil, profileJSON: String? = nil, online: Bool? = nil, logStatus: Int? = nil) {
        if let version { self.version = version }
        if let profileJSON { self.profileJSON = profileJSON }
        if let online { self.online = online }
        if let logStatus { self.logStatus = logStatus }
    }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        guard online else { throw URLError(.notConnectedToInternet) }
        requests.append(request)
        guard request.value(forHTTPHeaderField: "Authorization") == "Bearer secret-token" else {
            return (Data(), 401)
        }
        if request.url!.path.hasSuffix("api/device/profile") {
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"\(version)\"" { return (Data(), 304) }
            return (Data("{\"version\": \(version), \"profile\": \(profileJSON)}".utf8), 200)
        }
        guard logStatus == 200 else { return (Data(), logStatus) }
        let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as! [String: Any]
        received.append(contentsOf: body["entries"] as! [[String: String]])
        return (Data("{}".utf8), 200)
    }
}

final class SyncClientTests: XCTestCase {
    private var directory: URL!
    private var profileURL: URL { directory.appendingPathComponent("profile.da.json") }
    private var logURL: URL { directory.appendingPathComponent("samtaler.jsonl") }

    private static let profileJSON = """
    {"assistantName":"Ida","userName":"Mor","caregiverName":"David","timeZone":"Europe/Copenhagen",
     "abilities":{"orientation":true,"personalFacts":true,"conversation":true,"memoryHelp":false},
     "persona":"Rolig.","facts":[{"topic":"Familie","text":"Din søn hedder David."}],
     "dailySchedule":[{"time":"12:00","text":"Frokost","weekdays":null}],
     "phrases":{"didNotHear":"a","doNotKnow":"b","nothingPlanned":"c"},
     "speech":{"rate":0.8,"voiceIdentifier":null}}
    """

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    private func makeClient(_ server: FakeServer, token: String = "secret-token") -> SyncClient {
        SyncClient(configuration: .init(serverURL: URL(string: "https://example.test/base")!, deviceToken: token),
                   transport: server, profileURL: profileURL, logURL: logURL,
                   stateURL: directory.appendingPathComponent("sync-state.json"))
    }

    private func entry(_ heard: String) -> LogEntry {
        LogEntry(date: Date(timeIntervalSince1970: 1_797_184_980), heard: heard, said: "Svar", source: .languageModel)
    }

    func testDownloadsProfileOnceThenUsesVersion() async throws {
        let server = FakeServer(profileJSON: Self.profileJSON)
        let client = makeClient(server)

        let first = await client.sync()
        XCTAssertTrue(first.profileUpdated)
        let profile = try AssistantProfile.load(from: profileURL)
        XCTAssertTrue(profile.abilities.conversation)
        XCTAssertNil(profile.dailySchedule[0].weekdays)

        let second = await client.sync()
        XCTAssertFalse(second.profileUpdated, "Unchanged version must not rewrite the profile")

        await server.set(version: 2)
        let third = await client.sync()
        XCTAssertTrue(third.profileUpdated)

        let url = await server.requests[0].url
        XCTAssertEqual(url?.absoluteString, "https://example.test/base/api/device/profile")
    }

    func testMalformedProfileNeverReplacesWorkingOne() async throws {
        let server = FakeServer(profileJSON: Self.profileJSON)
        let client = makeClient(server)
        await client.sync()
        let good = try Data(contentsOf: profileURL)

        await server.set(version: 2, profileJSON: "{\"assistantName\": 5}")
        let outcome = await client.sync()
        XCTAssertFalse(outcome.profileUpdated)
        XCTAssertEqual(try Data(contentsOf: profileURL), good)
    }

    func testUploadsOnlyNewLogEntries() async {
        let server = FakeServer(profileJSON: Self.profileJSON)
        let client = makeClient(server)
        let log = FileConversationLog(url: logURL)

        await log.record(entry("et"))
        await log.record(entry("to"))
        let first = await client.sync()
        XCTAssertEqual(first.entriesUploaded, 2)

        await log.record(entry("tre"))
        let second = await client.sync()
        XCTAssertEqual(second.entriesUploaded, 1)

        let received = await server.received
        XCTAssertEqual(received.map { $0["heard"] }, ["et", "to", "tre"])
        XCTAssertEqual(received[0]["date"], "2026-12-13T18:03:00Z")
        XCTAssertEqual(received[0]["source"], "languageModel")
    }

    func testOfflineAndServerErrorsAreRetriedLater() async {
        let server = FakeServer(profileJSON: Self.profileJSON)
        let client = makeClient(server)
        await FileConversationLog(url: logURL).record(entry("et"))

        await server.set(online: false)
        let offline = await client.sync()
        XCTAssertEqual(offline, SyncClient.Outcome())

        await server.set(online: true, logStatus: 500)
        let failing = await client.sync()
        XCTAssertEqual(failing.entriesUploaded, 0)

        await server.set(logStatus: 200)
        let recovered = await client.sync()
        XCTAssertEqual(recovered.entriesUploaded, 1)
    }

    func testWrongTokenChangesNothing() async {
        let server = FakeServer(profileJSON: Self.profileJSON)
        let client = makeClient(server, token: "wrong")
        await FileConversationLog(url: logURL).record(entry("et"))
        let outcome = await client.sync()
        XCTAssertEqual(outcome, SyncClient.Outcome())
        XCTAssertFalse(FileManager.default.fileExists(atPath: profileURL.path))
    }

    /// Talks to a real backend over HTTP. Skipped unless ASSISTENT_E2E_URL and
    /// ASSISTENT_E2E_TOKEN are set (CI starts a backend and sets them).
    func testAgainstRealBackend() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["ASSISTENT_E2E_URL"], let url = URL(string: address),
              let token = environment["ASSISTENT_E2E_TOKEN"] else {
            throw XCTSkip("No backend configured")
        }
        let client = SyncClient(configuration: .init(serverURL: url, deviceToken: token),
                                profileURL: profileURL, logURL: logURL,
                                stateURL: directory.appendingPathComponent("sync-state.json"))
        let log = FileConversationLog(url: logURL)
        await log.record(LogEntry(date: Date(), heard: "Hvor er mine nøgler?", said: "Det ved jeg ikke.", source: .fallback))
        await log.record(LogEntry(date: Date(), heard: "Hvad hedder min søn?", said: "Din søn hedder David.", source: .languageModel))

        let first = await client.sync()
        XCTAssertEqual(first, SyncClient.Outcome(profileUpdated: true, entriesUploaded: 2))
        XCTAssertFalse(try AssistantProfile.load(from: profileURL).phrases.doNotKnow.isEmpty)

        let second = await client.sync()
        XCTAssertEqual(second, SyncClient.Outcome())
    }
}
