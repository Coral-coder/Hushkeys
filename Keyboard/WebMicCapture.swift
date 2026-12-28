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
    private weak var webHost: UIView?
    private var webReady = false
    private var heartbeat: Timer?
    private var warmTimer: Timer?
    private var startContinuation: CheckedContinuation<Void, Error>?
    private var pageLoaded: CheckedContinuation<Void, Error>?
    private var attempt = 0

    /// How long a stopped web view stays warm (mic closed, audio context closed) for instant follow-up takes.
    private static let warmSeconds: TimeInterval = 20

    /// Starts recording. `host` must be in the keyboard's window, or WebKit throttles the page.
    func start(in host: UIView) async throws {
        warmTimer?.invalidate()
        warmTimer = nil
        let canReuse = webReady && webView != nil && webHost === host && webView?.superview === host
        if canReuse {
            stop(keepWarm: true)
            warmTimer?.invalidate()
            warmTimer = nil
        } else {
            teardown()
        }
        attempt += 1
        let thisAttempt = attempt
        let web: WKWebView
        if canReuse, let existing = webView {
            web = existing
            MicTrace.step("reusing warm web view, asking for the mic")
        } else {
            let config = WKWebViewConfiguration()
            config.allowsInlineMediaPlayback = true
            config.mediaTypesRequiringUserActionForPlayback = []
            config.websiteDataStore = .nonPersistent()
            config.userContentController.add(WeakHandler(self), name: "mic")
            let created = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
            created.alpha = 0.01
            created.isUserInteractionEnabled = false
            created.isAccessibilityElement = false
            created.uiDelegate = self
            created.navigationDelegate = self
            host.addSubview(created)
            webView = created
            webHost = host
            webReady = false
            web = created

            // An https base URL makes the page a secure origin, which getUserMedia requires. Nothing is fetched.
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                pageLoaded = cont
                created.loadHTMLString(Self.page, baseURL: URL(string: "https://hushkeys-mic.invalid/"))
            }
            // Stopped while the page finished loading: the web view is gone, so never ask it for the mic.
            guard attempt == thisAttempt else { throw CancellationError() }
            webReady = true
            MicTrace.step("web page loaded, asking for the mic")
        }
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

    /// Stops the mic at once. With `keepWarm`, keeps the idle web view mounted briefly so a quick follow-up
    /// dictation skips WebContent cold start; all audio tracks and the AudioContext are closed immediately.
    func stop(keepWarm: Bool = false) {
        // Ends any start still in progress (see the checks in `start`) and its 8-second timer.
        attempt += 1
        heartbeat?.invalidate()
        heartbeat = nil
        warmTimer?.invalidate()
        warmTimer = nil
        finishStart(.failure(CancellationError()))
        if let pageLoaded { self.pageLoaded = nil; pageLoaded.resume(throwing: CancellationError()) }
        guard let web = webView else { return }
        web.evaluateJavaScript("hk.stop()") { _, _ in }
        if keepWarm && webReady {
            let timer = Timer(timeInterval: Self.warmSeconds, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.teardown() }
            }
            RunLoop.main.add(timer, forMode: .common)
            warmTimer = timer
        } else {
            teardown()
        }
    }

    /// Destroys the web view immediately and releases its resources. Safe to call when already stopped.
    func teardown() {
        attempt += 1
        heartbeat?.invalidate()
        heartbeat = nil
        warmTimer?.invalidate()
        warmTimer = nil
        finishStart(.failure(CancellationError()))
        if let pageLoaded { self.pageLoaded = nil; pageLoaded.resume(throwing: CancellationError()) }
        webReady = false
        webHost = nil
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
        case "pcm16":
            if let data = (body["pcm"] as? String).flatMap({ Data(base64Encoded: $0) }) { deliverInt16(data) }
        case "pcm":
            if let data = (body["pcm"] as? String).flatMap({ Data(base64Encoded: $0) }) { deliverFloat32(data) }
        default: break
        }
    }

    private func deliverInt16(_ data: Data) {
        let count = data.count / MemoryLayout<Int16>.size
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(count)),
              let channel = buffer.floatChannelData?[0] else { return }
        let scale: Float = 1.0 / 32768.0
        data.withUnsafeBytes { raw in
            for i in 0..<count {
                let sample = raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self).littleEndian
                channel[i] = Float(sample) * scale
            }
        }
        buffer.frameLength = AVAudioFrameCount(count)
        onSamples?(buffer)
    }

    private func deliverFloat32(_ data: Data) {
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

    /// The page: records with getUserMedia, downsamples to 16 kHz mono using reusable typed buffers, posts
    /// compact base64 Int16 PCM chunks (half the IPC size of Float32), and stops itself when the heartbeat stops.
    private static let page = """
    <!doctype html><html><head><meta charset="utf-8"></head><body><script>
    const hk = (() => {
      let stream = null, ctx = null, node = null, src = null, lastPing = 0, watchdog = null;
      const target = 16000;
      let scratch = new Float32Array(8192), carryLen = 0, out16 = new Int16Array(2048);
      const post = (m) => window.webkit.messageHandlers.mic.postMessage(m);
      function stop() {
        if (watchdog) { clearInterval(watchdog); watchdog = null; }
        if (node) { node.disconnect(); node.onaudioprocess = null; node = null; }
        if (src) { src.disconnect(); src = null; }
        if (stream) { stream.getTracks().forEach(t => t.stop()); stream = null; }
        if (ctx) { ctx.close(); ctx = null; }
        carryLen = 0;
      }
      function toBase64(bytes) {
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
            const total = carryLen + input.length;
            if (total > scratch.length) {
              const grown = new Float32Array(total);
              if (carryLen) grown.set(scratch.subarray(0, carryLen), 0);
              scratch = grown;
            }
            scratch.set(input, carryLen);
            const n = Math.floor(total / step);
            if (n > out16.length) out16 = new Int16Array(n);
            for (let i = 0; i < n; i++) {
              const a = Math.floor(i * step), b = Math.min(total, Math.floor((i + 1) * step));
              let sum = 0; for (let j = a; j < b; j++) sum += scratch[j];
              const v = sum / Math.max(1, b - a);
              const q = Math.round(v * 32767);
              out16[i] = q > 32767 ? 32767 : (q < -32768 ? -32768 : q);
            }
            const used = Math.floor(n * step);
            carryLen = total - used;
            if (carryLen > 0) scratch.copyWithin(0, used, total);
            if (n) post({ kind: 'pcm16', pcm: toBase64(new Uint8Array(out16.buffer, 0, n * 2)) });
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
