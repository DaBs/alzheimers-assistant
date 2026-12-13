import AssistantCore
import FoundationModels

/// Apple's on-device language model. Needs Apple Intelligence switched on with
/// Danish as its language. When it is not available this throws, and the engine
/// falls back to a fixed Danish phrase.
struct AppleLanguageModel: LanguageModeling {
    func reply(instructions: String, history: [Turn], utterance: String) async throws -> String {
        guard case .available = SystemLanguageModel.default.availability else {
            throw ModelError.unavailable
        }
        // A fresh session each time keeps the context small and predictable.
        // Recent exchanges are passed along as text instead.
        let session = LanguageModelSession(instructions: instructions)
        var prompt = ""
        if !history.isEmpty {
            prompt += "Tidligere i samtalen:\n"
            for turn in history {
                prompt += "Hun sagde: \(turn.user)\nDu svarede: \(turn.assistant)\n"
            }
            prompt += "\n"
        }
        prompt += "Hun siger nu: \(utterance)"
        let response = try await session.respond(to: prompt)
        return response.content
    }

    enum ModelError: Error {
        case unavailable
    }
}
