import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where the caregiver backend lives. Sync is off unless this exists.
public struct SyncConfiguration: Codable, Sendable, Equatable {
    public var serverURL: URL
    public var deviceToken: String
    public init(serverURL: URL, deviceToken: String) {
        self.serverURL = serverURL
        self.deviceToken = deviceToken
    }
}

public protocol HTTPTransport: Sendable {
    /// Returns the response body and HTTP status code.
    func send(_ request: URLRequest) async throws -> (Data, Int)
}

public struct URLSessionTransport: HTTPTransport {
    public init() {}
    public func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

/// Keeps the device and the caregiver backend in step. Only text travels:
/// the profile comes down, the conversation log goes up. Never audio.
///
/// Everything here is best effort. With no network the app behaves exactly the
/// same and the next sync catches up.
public actor SyncClient {
    public struct Outcome: Sendable, Equatable {
        public var profileUpdated = false
        public var entriesUploaded = 0
    }

    private struct State: Codable {
        var profileVersion: Int?
        var uploadedLines = 0
    }

    private struct ProfileEnvelope: Decodable {
        var version: Int
        var profile: AssistantProfile
    }

    private struct LogBatch: Encodable {
        var entries: [LogEntry]
    }

    private let configuration: SyncConfiguration
    private let transport: any HTTPTransport
    private let profileURL: URL
    private let logURL: URL
    private let stateURL: URL
    private let batchSize = 200

    /// - Parameters:
    ///   - profileURL: Where a downloaded profile is written. The app reads it from here.
    ///   - logURL: The JSON Lines file written by `FileConversationLog`.
    ///   - stateURL: Small file remembering what has already been synced.
    public init(configuration: SyncConfiguration, transport: any HTTPTransport = URLSessionTransport(),
                profileURL: URL, logURL: URL, stateURL: URL) {
        self.configuration = configuration
        self.transport = transport
        self.profileURL = profileURL
        self.logURL = logURL
        self.stateURL = stateURL
    }

    @discardableResult
    public func sync() async -> Outcome {
        var state = loadState()
        var outcome = Outcome()
        outcome.profileUpdated = (try? await fetchProfile(&state)) ?? false
        outcome.entriesUploaded = (try? await uploadLog(&state)) ?? 0
        return outcome
    }

    private func request(_ path: String, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: configuration.serverURL.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 15
        request.setValue("Bearer \(configuration.deviceToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func fetchProfile(_ state: inout State) async throws -> Bool {
        var request = request("api/device/profile")
        // Only trust the remembered version while the file it produced still exists.
        if let version = state.profileVersion, FileManager.default.fileExists(atPath: profileURL.path) {
            request.setValue("\"\(version)\"", forHTTPHeaderField: "If-None-Match")
        }
        let (data, status) = try await transport.send(request)
        guard status == 200 else { return false }
        // Decoding first means a malformed profile can never replace a working one.
        let envelope = try JSONDecoder().decode(ProfileEnvelope.self, from: data)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: profileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try encoder.encode(envelope.profile).write(to: profileURL, options: .atomic)
        state.profileVersion = envelope.version
        saveState(state)
        return true
    }

    private func uploadLog(_ state: inout State) async throws -> Int {
        guard let text = try? String(contentsOf: logURL, encoding: .utf8) else { return 0 }
        let lines = text.split(separator: "\n")
        // The log only grows. If it is shorter than expected it was replaced, so
        // start over; the server ignores entries it already has.
        if lines.count < state.uploadedLines { state.uploadedLines = 0 }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        var uploaded = 0
        while state.uploadedLines < lines.count {
            let chunk = lines[state.uploadedLines..<min(state.uploadedLines + batchSize, lines.count)]
            let entries = chunk.compactMap { try? decoder.decode(LogEntry.self, from: Data($0.utf8)) }
            if !entries.isEmpty {
                var request = request("api/device/log", method: "POST")
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try encoder.encode(LogBatch(entries: entries))
                let (_, status) = try await transport.send(request)
                guard status == 200 else { break }
            }
            state.uploadedLines += chunk.count
            uploaded += entries.count
            saveState(state)
        }
        return uploaded
    }

    private func loadState() -> State {
        (try? JSONDecoder().decode(State.self, from: Data(contentsOf: stateURL))) ?? State()
    }

    private func saveState(_ state: State) {
        try? FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
    }
}
