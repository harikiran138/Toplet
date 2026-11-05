import AppKit
import Combine
import WebKit

/// Plays one YouTube video through YouTube's own embedded player. There is a single web view for the life of the app, so
/// the sound carries on when the notch closes or the tab changes: the view then waits in a hidden window (`park`) and
/// comes back with `attach`. It keeps no cookies, and anything that leaves the embedded player opens in the browser.
@MainActor
final class NotchVideoPlayer: NSObject, ObservableObject {
    static let shared = NotchVideoPlayer()

    enum Phase: Equatable {
        case idle, loading, ready
        case failed(String)
    }

    @Published private(set) var video: YouTubeVideo?
    @Published private(set) var title = ""
    @Published private(set) var phase = Phase.idle
    @Published private(set) var isPlaying = false
    @Published private(set) var isMuted = false
    @Published private(set) var time: Double = 0
    @Published private(set) var duration: Double = 0
    /// The notch stays open while the link field has the keyboard.
    @Published var isEditingLink = false

    /// YouTube refuses to play embeds that do not say which app is asking.
    private static let referer = "https://app.toplet.toplet"
    private static let messageName = "notchVideo"

    /// Reports the video element's state to `userContentController`. The text of a player error is only ever displayed.
    private static let bridgeScript = """
    (() => {
      const post = m => window.webkit.messageHandlers.\(messageName).postMessage(m);
      let bound = null, lastSecond = -1, reported = false;
      const state = v => post({ kind: 'state', playing: !v.paused && !v.ended, muted: v.muted, time: v.currentTime,
                                duration: isFinite(v.duration) ? v.duration : 0, title: document.title });
      const watch = () => {
        const v = document.querySelector('video');
        if (v && v !== bound) {
          bound = v;
          ['play', 'playing', 'pause', 'ended', 'durationchange', 'volumechange', 'seeked']
            .forEach(name => v.addEventListener(name, () => state(v)));
          v.addEventListener('timeupdate', () => {
            const second = Math.floor(v.currentTime);
            if (second !== lastSecond) { lastSecond = second; state(v); }
          });
          state(v);
        }
        const error = document.querySelector('.ytp-error');
        if (error && !reported && error.getClientRects().length > 0) {
          reported = true;
          post({ kind: 'error', message: (error.innerText || '').trim().split('\\n')[0] });
        }
      };
      new MutationObserver(watch).observe(document.documentElement, { childList: true, subtree: true });
      watch();
    })();
    """

    private lazy var webView: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.bridgeScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        configuration.userContentController.add(self, name: Self.messageName)
        let view = FirstClickWebView(frame: NSRect(x: 0, y: 0, width: 640, height: 360), configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.setValue(false, forKey: "drawsBackground")
        return view
    }()

    /// Off screen: WebKit keeps a video running only while its view is in a window.
    private lazy var parkingWindow: NSWindow = {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 640, height: 360), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.isExcludedFromWindowsMenu = true
        window.canHide = false
        window.orderBack(nil)
        return window
    }()

    func play(_ video: YouTubeVideo) {
        self.video = video
        title = ""
        phase = .loading
        isPlaying = false
        time = 0
        duration = 0
        if webView.window == nil { park(from: nil) }
        var request = URLRequest(url: video.embedURL)
        request.setValue(Self.referer, forHTTPHeaderField: "Referer")
        webView.load(request)
    }

    func stop() {
        video = nil
        title = ""
        phase = .idle
        isPlaying = false
        time = 0
        duration = 0
        webView.loadHTMLString("", baseURL: nil)
    }

    /// Through YouTube's player: it resumes a video element that is paused behind its back.
    func togglePlaying() {
        run("const p = document.getElementById('movie_player'); if (p && p.pauseVideo) { v.paused ? p.playVideo() : p.pauseVideo(); } else { v.paused ? v.play() : v.pause(); }")
    }
    func toggleMuted() { run("v.muted = !v.muted") }
    func skip(by seconds: Double) { run("v.currentTime = Math.max(0, v.currentTime + \(seconds))") }
    func seek(to seconds: Double) { run("v.currentTime = \(max(0, seconds))") }

    private func run(_ action: String) {
        webView.evaluateJavaScript("(() => { const v = document.querySelector('video'); if (v) { \(action); } })()")
    }

    func attach(to container: NSView) {
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        container.addSubview(webView)
    }

    /// `container` is the view being removed; SwiftUI may already have attached the web view to its replacement.
    func park(from container: NSView?) {
        guard container == nil || webView.superview === container, let holder = parkingWindow.contentView else { return }
        webView.removeFromSuperview()
        webView.frame = holder.bounds
        holder.addSubview(webView)
    }

    private func fail(_ message: String) {
        phase = .failed(message)
        isPlaying = false
    }

    private final class FirstClickWebView: WKWebView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}

extension NotchVideoPlayer: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], video != nil else { return }
        if body["kind"] as? String == "error" {
            fail((body["message"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "YouTube can't play this video here.")
            return
        }
        isPlaying = body["playing"] as? Bool ?? false
        isMuted = body["muted"] as? Bool ?? false
        time = body["time"] as? Double ?? 0
        duration = body["duration"] as? Double ?? 0
        if let page = body["title"] as? String {
            let name = page.replacingOccurrences(of: " - YouTube", with: "")
            if !name.isEmpty && name != "YouTube" { title = name }
        }
        if phase == .loading { phase = .ready }
    }
}

extension NotchVideoPlayer: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame == true, let url = action.request.url, url.scheme != "about" else {
            decisionHandler(.allow)
            return
        }
        let host = url.host?.lowercased() ?? ""
        let isYouTube = host == "youtube.com" || host.hasSuffix(".youtube.com")
        if action.navigationType == .linkActivated {
            openInBrowser(url)
            decisionHandler(.cancel)
        } else {
            decisionHandler(isYouTube ? .allow : .cancel)
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { openInBrowser(url) }
        return nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled, video != nil { fail("Couldn't reach YouTube. Check your connection.") }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if video != nil { fail("The player stopped. Play the video again.") }
    }

    private func openInBrowser(_ url: URL) {
        if url.scheme == "https" { NSWorkspace.shared.open(url) }
    }
}
