import Foundation

/// A tool as the local model sees it: Ollama's function schema, with a name it accepts (no dots).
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

/// The local models Nova's second brain uses, behind a protocol so the self-tests run without Ollama.
public protocol LocalModels: Sendable {
    /// One vector per text, from the embedding model.
    func embed(_ texts: [String]) async throws -> [[Double]]
    /// One turn of the chat model with these tools offered.
    func chat(system: String, user: String, tools: [ToolSpec]) async throws -> ModelReply
}

/// Ollama on this Mac (`http://127.0.0.1:11434`). Models stay loaded for ten minutes after use.
public struct OllamaModels: LocalModels {
    public var embedModel: String
    public var chatModel: String
    var base = URL(string: "http://127.0.0.1:11434")!
    /// Long enough for a cold model load (~4 s measured); a missing Ollama fails at once (connection refused).
    var timeout: TimeInterval = 10

    public init(embedModel: String = "embeddinggemma", chatModel: String = "qwen3:4b-instruct-2507-q4_K_M") {
        self.embedModel = embedModel
        self.chatModel = chatModel
    }

    public func embed(_ texts: [String]) async throws -> [[Double]] {
        let body: [String: Any] = ["model": embedModel, "input": texts, "keep_alive": "10m"]
        let json = try await post("api/embed", body)
        guard let vectors = json["embeddings"] as? [[Double]], vectors.count == texts.count else { throw BrainError.badReply }
        return vectors
    }

    public func chat(system: String, user: String, tools: [ToolSpec]) async throws -> ModelReply {
        let schemas: [[String: Any]] = tools.map { spec in
            ["type": "function", "function": [
                "name": spec.functionName, "description": spec.description,
                "parameters": ["type": "object",
                               "properties": spec.params.mapValues { ["type": $0] },
                               "required": Array(spec.params.keys)],
            ]]
        }
        let body: [String: Any] = [
            "model": chatModel, "stream": false, "keep_alive": "10m", "options": ["temperature": 0],
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
            "tools": schemas,
        ]
        let json = try await post("api/chat", body)
        guard let message = json["message"] as? [String: Any] else { throw BrainError.badReply }
        let text = (message["content"] as? String) ?? ""
        guard let call = (message["tool_calls"] as? [[String: Any]])?.first,
              let function = call["function"] as? [String: Any], let name = function["name"] as? String else {
            return ModelReply(text: text)
        }
        let raw = (function["arguments"] as? [String: Any]) ?? [:]
        return ModelReply(function: name, args: raw.mapValues { "\($0)" }, text: text)
    }

    private func post(_ path: String, _ body: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw BrainError.unavailable }
        return json
    }
}

public enum BrainError: Error, Equatable {
    /// Ollama isn't running, or the model isn't pulled.
    case unavailable
    case badReply
}
