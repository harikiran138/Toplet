import AppKit
import Defaults
import SwiftUI

enum NotchVideoSizing {
    /// Open-notch height for the Video tab: room for a 16:9 picture under the tab row.
    static let height: CGFloat = 300
}

/// A video played in the notch, remembered so it can be played again.
struct NotchVideoItem: Codable, Hashable, Defaults.Serializable {
    var id: String
    var title: String
}

/// The Video tab: the picture on the left; the title, position, controls, link field and recent videos on the right.
struct NotchVideoView: View {
    @EnvironmentObject private var vm: DynamicIslandViewModel
    @ObservedObject private var player = NotchVideoPlayer.shared
    @Default(.recentVideos) private var recents
    @State private var link = ""
    @State private var linkIsInvalid = false
    @State private var scrollGestureToken = UUID()
    @FocusState private var linkHasFocus: Bool

    private static let recentLimit = 6

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            picture
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                details
                controls
                linkField
                recentList
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: linkHasFocus) { _, focused in player.isEditingLink = focused }
        .onChange(of: player.title) { _, title in remember(title) }
        .onDisappear {
            player.isEditingLink = false
            vm.setScrollGestureSuppression(false, token: scrollGestureToken)
        }
    }

    @ViewBuilder private var picture: some View {
        ZStack {
            Color.black
            if player.video == nil {
                placeholder(icon: "play.rectangle", text: "Paste a YouTube link to play it here")
            } else if case .failed(let message) = player.phase {
                placeholder(icon: "exclamationmark.triangle", text: message)
            } else {
                NotchVideoSurface()
                if player.phase == .loading { ProgressView().controlSize(.small) }
            }
        }
    }

    private func placeholder(icon: String, text: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 24)).foregroundStyle(.secondary)
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(16)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(player.video == nil ? "No video" : (player.title.isEmpty ? "Loading…" : player.title))
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(2)
            HStack(spacing: 6) {
                Text(Self.clock(player.time))
                Slider(value: Binding(get: { min(player.time, player.duration) }, set: { player.seek(to: $0) }), in: 0...max(player.duration, 1))
                    .controlSize(.mini)
                    .disabled(player.duration == 0)
                    .accessibilityLabel("Position")
                Text(Self.clock(player.duration))
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var controls: some View {
        let canControl = player.phase == .ready
        return HStack(spacing: 6) {
            VideoControlButton(label: "Back 10 seconds", icon: "gobackward.10") { player.skip(by: -10) }.disabled(!canControl)
            VideoControlButton(label: player.isPlaying ? "Pause" : "Play", icon: player.isPlaying ? "pause.fill" : "play.fill") { player.togglePlaying() }.disabled(!canControl)
            VideoControlButton(label: "Forward 10 seconds", icon: "goforward.10") { player.skip(by: 10) }.disabled(!canControl)
            VideoControlButton(label: player.isMuted ? "Unmute" : "Mute", icon: player.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") { player.toggleMuted() }.disabled(!canControl)
            Spacer(minLength: 0)
            if let video = player.video {
                VideoControlButton(label: "Open in browser", icon: "arrow.up.right.square") { NSWorkspace.shared.open(video.watchURL) }
                VideoControlButton(label: "Stop", icon: "xmark") { player.stop() }
            }
        }
    }

    private var linkField: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                TextField("YouTube link", text: $link)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .focused($linkHasFocus)
                    .onSubmit { play(link) }
                    .onChange(of: link) { _, _ in linkIsInvalid = false }
                Button("Paste and Play") { play(NSPasteboard.general.string(forType: .string) ?? "") }
                    .controlSize(.small)
            }
            if linkIsInvalid {
                Text("That isn't a YouTube video link.").font(.system(size: 10)).foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder private var recentList: some View {
        if !recents.isEmpty {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(recents, id: \.id) { item in
                        Button { player.play(YouTubeVideo(id: item.id)) } label: {
                            Label(item.title, systemImage: "play.circle")
                                .font(.system(size: 11))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(item.id == player.video?.id ? .primary : .secondary)
                    }
                }
            }
            // This list scrolls; that scroll must not close the notch.
            .onHover { vm.setScrollGestureSuppression($0, token: scrollGestureToken) }
        }
    }

    private func play(_ text: String) {
        guard let video = YouTubeVideo.parse(text) else {
            linkIsInvalid = true
            return
        }
        link = ""
        linkHasFocus = false
        player.play(video)
    }

    private func remember(_ title: String) {
        guard let id = player.video?.id, !title.isEmpty else { return }
        recents = Array(([NotchVideoItem(id: id, title: title)] + recents.filter { $0.id != id }).prefix(Self.recentLimit))
    }

    private static func clock(_ seconds: Double) -> String {
        let total = seconds.isFinite ? Int(min(max(0, seconds), 86_400 * 365)) : 0
        let hours = total / 3600
        let rest = String(format: "%02d:%02d", total / 60 % 60, total % 60)
        return hours > 0 ? "\(hours):\(rest)" : rest
    }
}

private struct VideoControlButton: View {
    let label: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.white.opacity(0.1)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Shows the shared player's web view while the tab is on screen and hands it back when it goes.
private struct NotchVideoSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        NotchVideoPlayer.shared.attach(to: container)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
        NotchVideoPlayer.shared.park(from: nsView)
    }
}
