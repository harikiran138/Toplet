import Foundation

/// 16 kHz mono 16-bit PCM WAV: the only format the meeting pipeline handles internally (ffmpeg converts the rest).
public struct WavAudio: Sendable {
    public static let rate = 16_000
    /// Raw little-endian 16-bit samples.
    public let pcm: Data

    public var seconds: Double { Double(pcm.count / 2) / Double(Self.rate) }

    public init(pcm: Data) { self.pcm = pcm }

    /// Reads a WAV file; nil unless it is 16 kHz, mono, 16-bit PCM. Walks the chunks, so LIST/metadata chunks are fine.
    public init?(contentsOf url: URL) {
        guard let d = try? Data(contentsOf: url) else { return nil }
        self.init(wav: d)
    }

    public init?(wav d: Data) {
        guard d.count >= 12, d.prefix(4) == Data("RIFF".utf8), d.subdata(in: 8..<12) == Data("WAVE".utf8) else { return nil }
        func u32(_ at: Int) -> Int { Int(d[at]) | Int(d[at + 1]) << 8 | Int(d[at + 2]) << 16 | Int(d[at + 3]) << 24 }
        func u16(_ at: Int) -> Int { Int(d[at]) | Int(d[at + 1]) << 8 }
        var at = 12, formatOK = false
        while at + 8 <= d.count {
            let id = String(decoding: d.subdata(in: at..<at + 4), as: UTF8.self), size = u32(at + 4), body = at + 8
            if id == "fmt " && body + 16 <= d.count {
                formatOK = u16(body) == 1 && u16(body + 2) == 1 && u32(body + 4) == Self.rate && u16(body + 14) == 16
            } else if id == "data" {
                guard formatOK else { return nil }
                let end = min(d.count, body + size)
                pcm = d.subdata(in: body..<(end - (end - body) % 2))
                return
            }
            at = body + size + (size % 2)
        }
        return nil
    }

    /// The stretch from `start` to `end` seconds, as a complete WAV file.
    public func slice(from start: Double, to end: Double) -> Data {
        let total = pcm.count / 2
        let a = max(0, min(total, Int(start * Double(Self.rate)))), b = max(a, min(total, Int(end * Double(Self.rate))))
        return Self.wav(pcm.subdata(in: (a * 2)..<(b * 2)))
    }

    public static func wav(_ pcm: Data) -> Data {
        var d = Data("RIFF".utf8)
        func put32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func put16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        put32(36 + pcm.count)
        d.append(contentsOf: Data("WAVEfmt ".utf8))
        put32(16); put16(1); put16(1); put32(rate); put32(rate * 2); put16(2); put16(16)
        d.append(contentsOf: Data("data".utf8))
        put32(pcm.count)
        d.append(pcm)
        return d
    }
}
