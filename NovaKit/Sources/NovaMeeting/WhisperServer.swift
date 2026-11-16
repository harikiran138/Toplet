import Foundation
import NovaCore

/// A whisper.cpp server Nova starts itself, kept warm so each piece of speech does not reload the 574 MB model.
/// It listens on a port free at launch, and it is used only after `lsof` shows Nova's own process as the one
/// listening there (whisper-server has no API key, so ownership is the check).
public final class WhisperServer: @unchecked Sendable {
    public enum Failure: Error { case notInstalled, didNotStart, notOurs, badReply(String) }

    public struct Result: Sendable {
        public var decode: LanguageDecode
        /// Detection probabilities by language code; empty when the language was forced.
        public var probabilities: [String: Double]
    }

    private let server: URL
    private let model: URL
    private let lock = NSLock()
    private var process: Process?
    private var port = 0
    private let session: URLSession

    public init(server: URL, model: URL) {
        self.server = server
        self.model = model
        LocalServerAuth.reapOrphans(binary: "whisper-server", marker: model.deletingLastPathComponent().path)
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 180
        session = URLSession(configuration: c)
    }

    deinit { stop() }

    public func stop() {
        lock.lock(); defer { lock.unlock() }
        if process?.isRunning == true { process?.terminate() }
        process = nil
    }

    private func ensure() async throws -> Int {
        let (p, pid, fresh): (Int, Int32, Bool) = try {
            lock.lock(); defer { lock.unlock() }
            if let running = process, running.isRunning { return (port, running.processIdentifier, false) }
            guard let free = LocalServerAuth.freePort() else { throw Failure.didNotStart }
            let proc = Process()
            proc.executableURL = server
            proc.arguments = ["-m", model.path, "--host", "127.0.0.1", "--port", String(free), "-t", "6"]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try proc.run()
            process = proc
            port = free
            return (free, proc.processIdentifier, true)
        }()
        guard fresh else { return p }
        for _ in 0..<240 {
            guard process?.isRunning == true else { throw Failure.didNotStart }
            if let url = URL(string: "http://127.0.0.1:\(p)/"), let (_, r) = try? await session.data(from: url),
               (r as? HTTPURLResponse)?.statusCode == 200 {
                guard LocalServerAuth.listenerPIDs(port: p) == [pid] else { stop(); throw Failure.notOurs }
                return p
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        stop()
        throw Failure.didNotStart
    }

    /// Transcribes one WAV piece. `language` nil lets Whisper detect it (and report the probabilities).
    public func transcribe(_ wav: Data, language: String?, prompt: String? = nil) async throws -> Result {
        let port = try await ensure()
        var fields = ["response_format": "verbose_json", "temperature": "0", "language": language ?? "auto"]
        if let prompt { fields["prompt"] = prompt }
        let boundary = "nova-" + UUID().uuidString
        var body = Data()
        for (k, v) in fields {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"piece.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        guard let url = URL(string: "http://127.0.0.1:\(port)/inference") else { throw Failure.didNotStart }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (data, resp) = try await session.upload(for: r, from: body)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.badReply("status \((resp as? HTTPURLResponse)?.statusCode ?? 0)") }
        return try Self.parse(data, forced: language)
    }

    /// Reads whisper-server's verbose_json.
    public static func parse(_ data: Data, forced: String?) throws -> Result {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.badReply("not JSON") }
        if let error = json["error"] as? String { throw Failure.badReply(error) }
        let probs = (json["language_probabilities"] as? [String: Any] ?? [:]).compactMapValues { ($0 as? NSNumber)?.doubleValue }
        let segments = json["segments"] as? [[String: Any]] ?? []
        var weighted = 0.0, tokens = 0
        for s in segments {
            let n = max(1, (s["tokens"] as? [Any])?.count ?? 1)
            weighted += ((s["avg_logprob"] as? NSNumber)?.doubleValue ?? -1) * Double(n)
            tokens += n
        }
        let text = tidy(json["text"] as? String ?? "")
        let detected = forced ?? probs.max(by: { $0.value < $1.value })?.key ?? "en"
        return Result(decode: LanguageDecode(language: detected, text: text, meanLogProb: tokens > 0 ? weighted / Double(tokens) : -9),
                      probabilities: forced == nil ? probs : [:])
    }

    /// Whisper's segment joins: a line break can fall inside an Indian-script word (before a vowel sign), and a
    /// space can land before punctuation. Join the word, drop the space, collapse runs of spaces.
    public static func tidy(_ raw: String) -> String {
        var out = String.UnicodeScalarView()
        let scalars = Array(raw.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            if c == "\n" || c == " " {
                var j = i
                while j < scalars.count, scalars[j] == "\n" || scalars[j] == " " { j += 1 }
                let next = j < scalars.count ? scalars[j] : nil
                let category = next?.properties.generalCategory
                let joinsWord = scalars[i..<j].contains("\n") && (category == .nonspacingMark || category == .spacingMark)
                let beforePunctuation = next.map { ".,?!;:।".unicodeScalars.contains($0) } ?? true
                if !joinsWord && !beforePunctuation && !out.isEmpty { out.append(" ") }
                i = j
            } else { out.append(c); i += 1 }
        }
        return String(out)
    }
}
