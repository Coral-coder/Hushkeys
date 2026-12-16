import AVFoundation
import WebKit

/// Records the microphone from inside the keyboard through a tiny, nearly invisible web view.
///
/// iOS gives keyboard extensions no microphone of their own, but WebKit's `getUserMedia` records in WebKit's
/// own process. This is the approach Raycast found in November 2026 and KeyboardKit 11.3 and vocaphone now ship.
/// It uses only public APIs, but it works around Apple's limit on keyboard mics, so a future iOS may block it.
/// When it fails, the keyboard falls back to opening the Hushkeys app.
///
/// The mic is on only between `start` and `stop`; the web view itself is created at `start` and thrown away at
/// `stop`, so nothing runs and no audio is held while you're not dictating. If the keyboard goes away or crashes,
/// the page stops the mic by itself after three missed heartbeats (about 3 seconds).
///
/// To leave your music alone as much as WebKit allows: no echo cancellation, noise suppression or auto gain
/// (those switch iOS into call-style voice processing, which turns other audio right down), and the iPhone's
/// own mic even when AirPods are connected, unless you turned on the Bluetooth mic in the app.
@MainActor
final class WebMicCapture: NSObject, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate {
    enum Failure: Error { case noHostView, pageFailed, micRefused(String), timedOut }

    /// 16 kHz mono float samples, delivered on the main thread about 10 times a second.
    var onSamples: ((AVAudioPCMBuffer) -> Void)?

    static let sampleRate: Double = 16_000
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1,
                                      interleaved: false)!

    private var webView: WKWebView?
    private var heartbeat: Timer?
    private var startContinuation: CheckedContinuation<Void, Error>?
    private var pageLoaded: CheckedContinuation<Void, Error>?
    private var attempt = 0

    /// Starts recording. `host` must be in the keyboard's window, or WebKit throttles the page.
    func start(in host: UIView) async throws {
        stop()
        attempt += 1
        let thisAttempt = attempt
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(WeakHandler(self), name: "mic")
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
        web.alpha = 0.01
        web.isUserInteractionEnabled = false
        web.isAccessibilityElement = false
        web.uiDelegate = self
        web.navigationDelegate = self
        host.addSubview(web)
        webView = web

        // An https base URL makes the page a secure origin, which getUserMedia requires. Nothing is fetched.
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            pageLoaded = cont
            web.loadHTMLString(Self.page, baseURL: URL(string: "https://hushkeys-mic.invalid/"))
        }
        // Stopped while the page finished loading: the web view is gone, so never ask it for the mic.
        guard attempt == thisAttempt else { throw CancellationError() }
        MicTrace.step("web page loaded, asking for the mic")
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            startContinuation = cont
            web.evaluateJavaScript("hk.start(\(Prefs.bluetoothMic ? "true" : "false"))") { _, _ in }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(8))
                guard let self, self.attempt == thisAttempt else { return }
                self.finishStart(.failure(Failure.timedOut))
            }
        }
        // Stopped just as the mic opened: stop() already closed it, so no heartbeat may start.
        guard attempt == thisAttempt else { throw CancellationError() }
        MicTrace.step("web view mic open")
        let beat = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.webView?.evaluateJavaScript("hk.ping()") { _, _ in } }
        }
        // Common modes: a timer in the default mode doesn't fire while a scroll view (emoji, Assist) is dragged
        // or coasting, and the page stops the mic after about 3 seconds without a ping.
        RunLoop.main.add(beat, forMode: .common)
        heartbeat = beat
    }

    /// Stops the mic at once and removes the web view. Safe to call more than once.
    func stop() {
        // Ends any start still in progress (see the checks in `start`) and its 8-second timer.
        attempt += 1
        heartbeat?.invalidate()
        heartbeat = nil
        finishStart(.failure(CancellationError()))
        if let pageLoaded { self.pageLoaded = nil; pageLoaded.resume(throwing: CancellationError()) }
        guard let web = webView else { return }
        webView = nil
        web.evaluateJavaScript("hk.stop()") { _, _ in }
        web.configuration.userContentController.removeScriptMessageHandler(forName: "mic")
        web.stopLoading()
        web.removeFromSuperview()
    }

    private func finishStart(_ result: Result<Void, Error>) {
        guard let cont = startContinuation else { return }
        startContinuation = nil
        cont.resume(with: result)
    }

    // MARK: WebKit

    /// WebKit asks this before it opens the mic. Answering "prompt", or WebKit not finding this method, makes WebKit
    /// build its own "Allow … to use your microphone?" alert, and iOS forbids alerts in keyboards, which closed the
    /// keyboard in builds 18 and 19. So this is the plain completion-handler form with its Objective-C name spelled
    /// out, it answers straight away, and it never answers "prompt". Only our own page is ever loaded in this web view.
    @objc(webView:requestMediaCapturePermissionForOrigin:initiatedByFrame:type:decisionHandler:)
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        let grant = type == .microphone
        MicTrace.step("web view asked for the mic (\(origin.host.isEmpty ? "no host" : origin.host)), "
                      + (grant ? "granted" : "refused, not mic only"))
        decisionHandler(grant ? .grant : .deny)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let cont = pageLoaded { pageLoaded = nil; cont.resume() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if let cont = pageLoaded { pageLoaded = nil; cont.resume(throwing: Failure.pageFailed) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if let cont = pageLoaded { pageLoaded = nil; cont.resume(throwing: Failure.pageFailed) }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
        switch kind {
        case "started": finishStart(.success(()))
        case "step": MicTrace.step("page: " + (body["step"] as? String ?? ""))
        case "error": finishStart(.failure(Failure.micRefused(body["error"] as? String ?? "unknown")))
        case "pcm":
            if let data = (body["pcm"] as? String).flatMap({ Data(base64Encoded: $0) }) { deliver(data) }
        default: break
        }
    }

    private func deliver(_ data: Data) {
        let count = data.count / MemoryLayout<Float>.size
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(count)),
              let channel = buffer.floatChannelData?[0] else { return }
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            memcpy(channel, base, count * MemoryLayout<Float>.size)
        }
        buffer.frameLength = AVAudioFrameCount(count)
        onSamples?(buffer)
    }

    /// The page: records with getUserMedia, downsamples to 16 kHz mono, posts base64 float32 chunks,
    /// and stops itself when the heartbeat stops.
    private static let page = """
    <!doctype html><html><head><meta charset="utf-8"></head><body><script>
    const hk = (() => {
      let stream = null, ctx = null, node = null, src = null, lastPing = 0, watchdog = null;
      const target = 16000;
      let carry = [];
      const post = (m) => window.webkit.messageHandlers.mic.postMessage(m);
      function stop() {
        if (watchdog) { clearInterval(watchdog); watchdog = null; }
        if (node) { node.disconnect(); node.onaudioprocess = null; node = null; }
        if (src) { src.disconnect(); src = null; }
        if (stream) { stream.getTracks().forEach(t => t.stop()); stream = null; }
        if (ctx) { ctx.close(); ctx = null; }
        carry = [];
      }
      function toBase64(f32) {
        const bytes = new Uint8Array(f32.buffer);
        let s = '';
        for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
        return btoa(s);
      }
      const plain = { echoCancellation: false, noiseSuppression: false, autoGainControl: false, channelCount: 1 };
      const remote = /bluetooth|airpods|beats|headset|hands-?free|hfp/i;
      async function start(allowBluetooth) {
        stop();
        try {
          post({ kind: 'step', step: 'getUserMedia' });
          stream = await navigator.mediaDevices.getUserMedia({ audio: plain });
          post({ kind: 'step', step: 'got the mic: ' + ((stream.getAudioTracks()[0] || {}).label || 'unnamed') });
          const track = stream.getAudioTracks()[0];
          if (!allowBluetooth && track && remote.test(track.label || '')) {
            // A headset mic was picked: switch to the iPhone's own mic.
            const inputs = (await navigator.mediaDevices.enumerateDevices()).filter(d => d.kind === 'audioinput');
            const builtIn = inputs.find(d => /iphone|built-?in/i.test(d.label)) || inputs.find(d => !remote.test(d.label));
            if (builtIn && builtIn.deviceId !== (track.getSettings().deviceId || '')) {
              stream.getTracks().forEach(t => t.stop());
              stream = await navigator.mediaDevices.getUserMedia({ audio: { ...plain, deviceId: { exact: builtIn.deviceId } } });
            }
          }
          post({ kind: 'step', step: 'starting audio' });
          ctx = new AudioContext();
          await ctx.resume();
          src = ctx.createMediaStreamSource(stream);
          node = ctx.createScriptProcessor(4096, 1, 1);
          const step = ctx.sampleRate / target;
          node.onaudioprocess = (e) => {
            const input = e.inputBuffer.getChannelData(0);
            const all = carry.length ? Float32Array.from([...carry, ...input]) : input;
            const n = Math.floor(all.length / step);
            const out = new Float32Array(n);
            for (let i = 0; i < n; i++) {
              const a = Math.floor(i * step), b = Math.min(all.length, Math.floor((i + 1) * step));
              let sum = 0; for (let j = a; j < b; j++) sum += all[j];
              out[i] = sum / Math.max(1, b - a);
            }
            carry = Array.from(all.subarray(Math.floor(n * step)));
            if (n) post({ kind: 'pcm', pcm: toBase64(out) });
          };
          src.connect(node); node.connect(ctx.destination);
          lastPing = Date.now();
          watchdog = setInterval(() => { if (Date.now() - lastPing > 3200) stop(); }, 500);
          post({ kind: 'started' });
        } catch (err) {
          stop();
          post({ kind: 'error', error: String(err && err.name || err) });
        }
      }
      return { start, stop, ping: () => { lastPing = Date.now(); } };
    })();
    window.addEventListener('pagehide', () => hk.stop());
    </script></body></html>
    """
}

/// WKUserContentController keeps its handlers strongly; this breaks the cycle.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
