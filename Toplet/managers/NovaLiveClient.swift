import Combine
import Foundation
import NovaHost
import SwiftUI

/// One frame of what Nova's pill shows. Nova streams these over a local socket (see Nova's LiveBridge).
struct NovaFrame: Decodable, Equatable {
    var v: Int
    var phase: String
    var headline: String
    var status: String?
    /// Nova's notice (an offline answer, code included, or an approval question). Missing from older Nova builds.
    var toast: String?
    var emotion: String
    var intensity: Double
    var accent: [Double]
    var levels: [Double]
    var voiceLevel: Double
    var micMuted: Bool
    /// Missing from older Nova builds.
    var voiceActive: Bool?
    var face: String
    var label: String

    var accentColor: Color {
        guard accent.count == 3 else { return Color(red: 0.25, green: 0.90, blue: 0.90) }
        return Color(red: accent[0], green: accent[1], blue: accent[2])
    }

    var isLive: Bool { phase != "stopped" && phase != "unavailable" }
}

/// What the notch can ask Nova to do. The raw value is the line sent over the socket.
enum NovaCommand: String {
    case voice, mute, details, dismiss
}

/// Listens to Nova on `~/Library/Application Support/Nova/live.sock` and keeps the latest frame. It
/// reconnects by itself, so it does not matter which app starts first. Words only live in memory.
/// When Toplet runs Nova itself (`NovaIntegration`), the frames come from that built-in Nova instead, in the
/// same format, and the buttons go straight to it.
@MainActor
final class NovaLiveClient: ObservableObject {
    static let shared = NovaLiveClient()

    @Published private(set) var frame: NovaFrame?
    @Published private(set) var isConnected = false
    /// True while the frames come from the Nova running inside Toplet, not from Nova.app.
    @Published private(set) var isBuiltIn = false

    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private var buffer = Data()
    private var retry: Timer?
    private var started = false
    private let decoder = JSONDecoder()
    private var builtIn: NovaHost?
    private var builtInTimer: Timer?
    private var isWatched = false

    private var socketPath: String {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nova/live.sock").path
    }

    func start() {
        guard !started else { return }
        started = true
        connect()
        retry = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if self?.isConnected == false { self?.connect() } }
        }
    }

    func send(_ command: NovaCommand) {
        if let builtIn { builtIn.perform(command.rawValue); return }
        guard fd >= 0 else { return }
        let line = Array((command.rawValue + "\n").utf8)
        if write(fd, line, line.count) < 0 && errno != EAGAIN { disconnect() }
    }

    /// Switches to the Nova running inside Toplet: the socket is closed and not retried while it runs.
    func attachBuiltIn(_ host: NovaHost) {
        disconnect()
        builtIn = host
        isBuiltIn = true
        isConnected = true
        host.setWatched(isWatched)
        readBuiltIn()
        if isWatched { startBuiltInFrames() }
    }

    /// Back to Nova.app's socket (the built-in Nova stopped).
    func detachBuiltIn() {
        builtInTimer?.invalidate()
        builtInTimer = nil
        builtIn = nil
        isBuiltIn = false
        isConnected = false
        frame = nil
    }

    /// The Nova tab is on screen or not. The built-in Nova is read ten times a second only while it is, and polls
    /// parlard less often while it is not, as Nova.app did when nobody was listening.
    func setWatched(_ watched: Bool) {
        guard watched != isWatched else { return }
        isWatched = watched
        guard let builtIn else { return }
        builtIn.setWatched(watched)
        if watched {
            readBuiltIn()
            startBuiltInFrames()
        } else {
            builtInTimer?.invalidate()
            builtInTimer = nil
        }
    }

    private func startBuiltInFrames() {
        guard builtInTimer == nil else { return }
        builtInTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.readBuiltIn() }
        }
    }

    private func readBuiltIn() {
        guard let data = builtIn?.frameJSON(), let decoded = try? decoder.decode(NovaFrame.self, from: data) else { return }
        if decoded != frame { frame = decoded }
    }

    private func connect() {
        guard builtIn == nil else { return }
        let path = socketPath
        guard FileManager.default.fileExists(atPath: path) else { return }
        let sock = socket(AF_UNIX, SOCK_STREAM, 0)
        guard sock >= 0 else { return }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { close(sock); return }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in bytes.enumerated() { raw[i] = UInt8(bitPattern: b) }
        }
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(sock, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard result == 0 else { close(sock); return }
        var on: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(sock, F_SETFL, fcntl(sock, F_GETFL) | O_NONBLOCK)
        fd = sock
        buffer.removeAll()
        let reader = DispatchSource.makeReadSource(fileDescriptor: sock, queue: .main)
        reader.setEventHandler { [weak self] in self?.readAvailable() }
        reader.resume()
        source = reader
        isConnected = true
    }

    private func readAvailable() {
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        let count = read(fd, &chunk, chunk.count)
        if count == 0 || (count < 0 && errno != EAGAIN) { disconnect(); return }
        guard count > 0 else { return }
        buffer.append(contentsOf: chunk[0..<count])
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            if let decoded = try? decoder.decode(NovaFrame.self, from: line), decoded != frame { frame = decoded }
        }
        if buffer.count > 256 * 1024 { buffer.removeAll() }
    }

    private func disconnect() {
        source?.cancel()
        source = nil
        if fd >= 0 { close(fd); fd = -1 }
        isConnected = false
        frame = nil
    }
}
