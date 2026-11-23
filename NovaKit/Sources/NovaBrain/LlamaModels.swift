import Foundation
import NovaCore

/// The offline models behind the brain seam: two `llama-server` processes (llama.cpp, Metal) on 127.0.0.1,
/// one chat model and one embedding model, both read from local GGUF files. `--offline` forbids any network
/// access, so it works with no connection. Not Ollama: no daemon, no registry, no model manager.
///
/// Chat: Qwen3-4B-Instruct-2507 Q4_K_M (Apache-2.0, non-thinking, so no hidden reasoning delay).
/// Embeddings: EmbeddingGemma-300M Q8_0. Both picked in NovaBench/docs/LOCAL_MODEL_PICK_2026-11-08.md and measured
/// 10/10 in LOCAL_BRAIN_BENCHMARK_2026-11-08.md.
public final class LlamaModels: LocalModels, @unchecked Sendable {
    public struct Config: Sendable {
        public var chatModel: URL
        public var embedModel: URL
        public var server: URL
        public var chatPort = 58731
        public var embedPort = 58732
        /// Tokens of context for the chat model: enough for one tool spec and one request.
        public var chatContext = 4096

        public init(chatModel: URL, embedModel: URL, server: URL) {
            self.chatModel = chatModel
            self.embedModel = embedModel
            self.server = server
        }

        public static let folder = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Toplet/nova-models")
        public static let chatFile = "Qwen3-4B-Instruct-2507-Q4_K_M.gguf"
        public static let embedFile = "embeddinggemma-300M-Q8_0.gguf"
        static let serverPaths = ["/opt/homebrew/bin/llama-server", "/usr/local/bin/llama-server"]
        /// Where the embedding server's port and key are published for the personal memory (`pm.py`), which runs
        /// as a Claude Code hook outside this app and has no other way to learn a per-launch port. Mode 0600. The
        /// key is already on the server's command line, so this shows nothing a process of this user could not see.
        public static let embedEndpointFile = folder.appendingPathComponent("embed-endpoint.json")
        /// The name the personal memory stores with every vector; change it when the embedding model changes.
        public static let embedModelName = "embeddinggemma-300m"

        /// The default setup when the runtime and both model files are on this Mac; nil when anything is missing.
        public static func installed(fileManager fm: FileManager = .default) -> Config? {
            let chat = folder.appendingPathComponent(chatFile), embed = folder.appendingPathComponent(embedFile)
            guard let server = serverPaths.first(where: { fm.isExecutableFile(atPath: $0) }),
                  complete(chat), complete(embed) else { return nil }
            return Config(chatModel: chat, embedModel: embed, server: URL(fileURLWithPath: server))
        }

        /// A download still running leaves a partial file: only a file of the full published size counts as present.
        static func complete(_ url: URL) -> Bool {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            return size >= (url.lastPathComponent == chatFile ? 2_497_281_120 : 333_590_944)
        }
    }

    private let config: Config
    private let session: URLSession
    private let lock = NSLock()
    private var chatProcess: Process?
    private var embedProcess: Process?
    /// Ports chosen at launch, free at that moment. Fixed ports let any local process squat them (or an orphan
    /// server from a crashed run answer for us), so Nova never adopts a server it did not start itself.
    private var chatPort = 0
    private var embedPort = 0
    /// A fresh secret per instance, passed to both servers with `--api-key` and sent with every request:
    /// whatever else listens on 127.0.0.1 cannot answer for Nova's models.
    private let apiKey = LocalServerAuth.newKey()

    public init(_ config: Config) {
        self.config = config
        LocalServerAuth.reapOrphans(binary: "llama-server", marker: Config.folder.path)
        try? FileManager.default.removeItem(at: Config.embedEndpointFile) // a crashed run's port and key are dead
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.waitsForConnectivity = false
        session = URLSession(configuration: c)
    }

    deinit { stop() }

    /// Stop both servers. Safe to call twice.
    public func stop() {
        lock.lock(); defer { lock.unlock() }
        for p in [chatProcess, embedProcess] { if p?.isRunning == true { p?.terminate() } }
        chatProcess = nil
        embedProcess = nil
        try? FileManager.default.removeItem(at: Config.embedEndpointFile)
    }

    /// Tell the personal memory where the verified embedding server is. Written whole and private (0600), then
    /// moved into place, so a reader never sees half a file.
    private func publishEmbedEndpoint(port: Int, pid: Int32) {
        let body: [String: Any] = ["port": port, "key": apiKey, "model": Config.embedModelName, "pid": Int(pid)]
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else { return }
        let fm = FileManager.default
        let tmp = Config.embedEndpointFile.appendingPathExtension("tmp-\(ProcessInfo.processInfo.processIdentifier)")
        try? fm.removeItem(at: tmp)
        guard fm.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
        if (try? fm.replaceItemAt(Config.embedEndpointFile, withItemAt: tmp)) == nil {
            try? fm.removeItem(at: Config.embedEndpointFile)
            try? fm.moveItem(at: tmp, to: Config.embedEndpointFile)
        }
    }

    // MARK: servers

    private func launch(model: URL, port: Int, extra: [String]) throws -> Process {
        let p = Process()
        p.executableURL = config.server
        p.arguments = ["-m", model.path, "--host", "127.0.0.1", "--port", String(port), "--offline",
                       "--no-webui", "-ngl", "99", "--parallel", "1", "--api-key", apiKey] + extra
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        return p
    }

    /// Returns the port of a server that is ours and ready. Our own process must still be running and must be
    /// the one listening on the port (checked once per launch): a process that grabbed the port between our
    /// choosing it and the server binding it would otherwise answer every request in its place.
    private func ensure(chat: Bool) async throws -> Int {
        let (port, verified) = try startIfNeeded(chat: chat)
        // loading 2.5 GB from disk takes a few seconds the first time
        for _ in 0..<120 {
            guard let pid = runningPID(chat: chat) else { throw BrainError.unavailable }
            if await ready(port) {
                if verified { return port }
                guard LocalServerAuth.listenerPIDs(port: port) == [pid] else {
                    stop(chat: chat)
                    throw BrainError.unavailable
                }
                markVerified(chat: chat)
                if !chat { publishEmbedEndpoint(port: port, pid: pid) }
                return port
            }
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        throw BrainError.unavailable
    }

    private var chatVerified = false
    private var embedVerified = false

    private func runningPID(chat: Bool) -> Int32? {
        lock.lock(); defer { lock.unlock() }
        guard let p = chat ? chatProcess : embedProcess, p.isRunning else { return nil }
        return p.processIdentifier
    }

    private func markVerified(chat: Bool) {
        lock.lock(); defer { lock.unlock() }
        if chat { chatVerified = true } else { embedVerified = true }
    }

    private func stop(chat: Bool) {
        lock.lock(); defer { lock.unlock() }
        let p = chat ? chatProcess : embedProcess
        if p?.isRunning == true { p?.terminate() }
        if chat { chatProcess = nil } else {
            embedProcess = nil
            try? FileManager.default.removeItem(at: Config.embedEndpointFile)
        }
    }

    /// Start the server unless ours is running; returns its port and whether its listener was already verified.
    /// No fallback to a fixed port: without a free port there is no server.
    private func startIfNeeded(chat: Bool) throws -> (Int, Bool) {
        lock.lock(); defer { lock.unlock() }
        if chat {
            if chatProcess?.isRunning == true { return (chatPort, chatVerified) }
            guard let port = LocalServerAuth.freePort() else { throw BrainError.unavailable }
            chatPort = port
            chatVerified = false
            chatProcess = try launch(model: config.chatModel, port: chatPort,
                                     extra: ["--jinja", "-c", String(config.chatContext)])
            return (chatPort, false)
        } else {
            if embedProcess?.isRunning == true { return (embedPort, embedVerified) }
            guard let port = LocalServerAuth.freePort() else { throw BrainError.unavailable }
            embedPort = port
            embedVerified = false
            embedProcess = try launch(model: config.embedModel, port: embedPort, extra: ["--embeddings"])
            return (embedPort, false)
        }
    }

    /// Ready means the model answers an authenticated request (`/health` is open to anyone, so it proves nothing).
    private func ready(_ port: Int) async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/models") else { return false }
        var r = URLRequest(url: url)
        r.timeoutInterval = 1
        r.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        guard let (_, resp) = try? await session.data(for: r) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }

    private func post(_ port: Int, _ path: String, _ body: [String: Any]) async throws -> [String: Any] {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { throw BrainError.unavailable }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await session.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw BrainError.badReply }
        return json
    }

    /// Load the chat model now with a one-word turn, so the first spoken request is not the one that waits for
    /// the 2.5 GB file to load (22 s cold in the check, about 1.2 s warm). Failure is silent: the next real turn retries.
    public func prewarm() async {
        _ = try? await chat(system: "Reply with one word.", user: "hi", tools: [])
        _ = try? await embed(["hi"]) // also starts the embedding server, which publishes its endpoint for the memory
    }

    // MARK: LocalModels

    public func embed(_ texts: [String]) async throws -> [[Double]] {
        guard !texts.isEmpty else { return [] }
        let port = try await ensure(chat: false)
        let json = try await post(port, "/v1/embeddings", ["input": texts, "model": "embed"])
        guard let rows = json["data"] as? [[String: Any]] else { throw BrainError.badReply }
        let vectors = rows.sorted { ($0["index"] as? Int ?? 0) < ($1["index"] as? Int ?? 0) }
            .compactMap { ($0["embedding"] as? [Double]) }
        guard vectors.count == texts.count else { throw BrainError.badReply }
        return vectors
    }

    public func chat(system: String, user: String, tools: [ToolSpec]) async throws -> ModelReply {
        let port = try await ensure(chat: true)
        var body: [String: Any] = [
            "model": "chat",
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
            "temperature": 0, "max_tokens": tools.isEmpty ? 220 : 120,
        ]
        if !tools.isEmpty {
            body["tools"] = tools.map(Self.schema)
            body["tool_choice"] = "auto"
        }
        let json = try await post(port, "/v1/chat/completions", body)
        guard let message = ((json["choices"] as? [[String: Any]])?.first?["message"]) as? [String: Any] else {
            throw BrainError.badReply
        }
        let text = (message["content"] as? String) ?? ""
        guard let call = (message["tool_calls"] as? [[String: Any]])?.first,
              let fn = call["function"] as? [String: Any], let name = fn["name"] as? String else {
            return ModelReply(text: text)
        }
        return ModelReply(function: name, args: Self.arguments(fn["arguments"]), text: text)
    }

    /// The tool as the chat template wants it (OpenAI function schema).
    static func schema(_ spec: ToolSpec) -> [String: Any] {
        let props = spec.params.mapValues { ["type": $0] }
        return ["type": "function", "function": [
            "name": spec.functionName, "description": spec.description,
            "parameters": ["type": "object", "properties": props, "required": spec.params.keys.sorted()],
        ] as [String: Any]]
    }

    /// Arguments arrive as a JSON string or an object; values of any type become the strings the tools take.
    static func arguments(_ raw: Any?) -> [String: String] {
        var object = raw as? [String: Any]
        if object == nil, let s = raw as? String, let d = s.data(using: .utf8) {
            object = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
        }
        var out: [String: String] = [:]
        for (k, v) in object ?? [:] {
            if let s = v as? String { out[k] = s }
            else if let n = v as? NSNumber { out[k] = n.stringValue }
        }
        return out
    }
}
