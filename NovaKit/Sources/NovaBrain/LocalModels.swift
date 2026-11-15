import Foundation

/// A tool as a chat model sees it: a function schema, with a name models accept (no dots).
public struct ToolSpec: Equatable, Sendable {
    public var tool: String
    public var description: String
    /// Parameter name → JSON type ("string", "integer").
    public var params: [String: String]

    public init(tool: String, description: String, params: [String: String] = [:]) {
        self.tool = tool
        self.description = description
        self.params = params
    }

    /// "volume.set" → "volume_set": function names with dots confuse some models.
    var functionName: String { tool.replacingOccurrences(of: ".", with: "_") }
}

/// What the local chat model answered: a tool call with arguments, or plain text.
public struct ModelReply: Equatable, Sendable {
    public var function: String?
    public var args: [String: String]
    public var text: String

    public init(function: String? = nil, args: [String: String] = [:], text: String = "") {
        self.function = function
        self.args = args
        self.text = text
    }
}

/// The models behind the brain seam (`SecondBrain`). Nothing in Nova implements this since 2026-11-14, when the
/// Ollama client was removed on purpose; only the self-tests do, with a fake.
public protocol LocalModels: Sendable {
    /// One vector per text, from the embedding model.
    func embed(_ texts: [String]) async throws -> [[Double]]
    /// One turn of the chat model with these tools offered.
    func chat(system: String, user: String, tools: [ToolSpec]) async throws -> ModelReply
}

public enum BrainError: Error, Equatable {
    /// The models did not answer.
    case unavailable
    case badReply
}
