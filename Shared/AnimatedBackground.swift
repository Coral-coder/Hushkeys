import QuartzCore
import SwiftUI
import UIKit

/// Plays a background that moves: your GIF, or the Pool Light ripples. One Core Animation layer's picture
/// is swapped at the frame's rate (20 a second at most), so nothing is drawn or decoded on the main thread
/// per frame. It holds still on one frame with theme animation off, Reduce Motion on or in Low Power Mode,
/// and does nothing at all while it isn't on screen or the app it's in is in the background.
struct AnimatedBackground: UIViewRepresentable {
    /// Posted when the keyboard is about to show, so a background that missed the host's foreground notice moves again.
    static let keyboardAppeared = Notification.Name("HushkeysKeyboardAppeared")

    enum Source: Equatable {
        case media(FrameSequence)
        case caustics(CausticsLook)

        static func == (a: Source, b: Source) -> Bool {
            switch (a, b) {
            case let (.media(x), .media(y)): return x === y
            case let (.caustics(x), .caustics(y)): return x == y
            default: return false
            }
        }
    }

    var source: Source
    /// The setting for moving backgrounds. Reduce Motion and Low Power Mode are checked as well.
    var animated: Bool

    func makeUIView(context: Context) -> LoopingLayerView { LoopingLayerView() }

    func updateUIView(_ view: LoopingLayerView, context: Context) {
        view.configure(source: source, animated: animated)
    }
}

final class LoopingLayerView: UIView {
    private let picture = CALayer()
    private let water = CAGradientLayer()
    private let light = CALayer()
    private let lightTiles = CALayer()
    private var tiles: [CALayer] = []
    private var tileImage: CGImage?

    private var source: AnimatedBackground.Source?
    private var wantsMotion = false
    private var hostActive = true
    private var causticFrames: [CGImage] = []
    private var shown = -1
    private var started: CFTimeInterval = 0
    private let ticker = Ticker()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        clipsToBounds = true
        picture.contentsGravity = .resizeAspectFill
        picture.masksToBounds = true
        layer.addSublayer(water)
        layer.addSublayer(light)
        layer.addSublayer(picture)
        light.mask = lightTiles
        water.isHidden = true
        light.isHidden = true
        picture.isHidden = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(conditionsChanged), name: .NSProcessInfoPowerStateDidChange, object: nil)
        center.addObserver(self, selector: #selector(conditionsChanged), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(hostWentAway), name: .NSExtensionHostDidEnterBackground, object: nil)
        center.addObserver(self, selector: #selector(hostCameBack), name: .NSExtensionHostWillEnterForeground, object: nil)
        center.addObserver(self, selector: #selector(keyboardAppeared), name: AnimatedBackground.keyboardAppeared, object: nil)
        #if HUSHKEYS_APP
        // In the app's own preview, the app is the host.
        center.addObserver(self, selector: #selector(hostWentAway), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(hostCameBack), name: UIApplication.willEnterForegroundNotification, object: nil)
        #endif
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(source: AnimatedBackground.Source, animated: Bool) {
        let sourceChanged = source != self.source
        // A new colour for the ripples carries on where they were; anything else starts from the top.
        var restart = true
        if case .caustics = source, case .caustics? = self.source { restart = false }
        self.source = source
        wantsMotion = animated
        if sourceChanged {
            if restart {
                shown = -1
                started = CACurrentMediaTime()
            }
            withoutAnimation { apply(source) }
        }
        updateTicking()
    }

    private func apply(_ source: AnimatedBackground.Source) {
        switch source {
        case .media(let sequence):
            water.isHidden = true
            light.isHidden = true
            picture.isHidden = false
            picture.contents = sequence.still
            shown = 0
        case .caustics(let look):
            picture.isHidden = true
            picture.contents = nil
            water.isHidden = false
            light.isHidden = false
            let colors = look.waterColors
            water.colors = [colors.top.cgColor, colors.bottom.cgColor]
            light.backgroundColor = look.lightColor.cgColor
            light.opacity = Float(look.lightBrightness)
            if causticFrames.isEmpty, let first = Caustics.firstFrame {
                setTiles(first)
                shown = 0
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        withoutAnimation {
            picture.frame = bounds
            water.frame = bounds
            light.frame = bounds
            lightTiles.frame = light.bounds
            layoutTiles()
        }
    }

    /// Enough copies of the ripple tile to cover the view. They all share one picture.
    private func layoutTiles() {
        let size = Caustics.tilePoints
        let columns = Int((bounds.width / size).rounded(.up))
        let rows = Int((bounds.height / size).rounded(.up))
        let needed = max(columns * rows, 0)
        while tiles.count < needed {
            let tile = CALayer()
            tile.contents = tileImage
            lightTiles.addSublayer(tile)
            tiles.append(tile)
        }
        while tiles.count > needed { tiles.removeLast().removeFromSuperlayer() }
        for (i, tile) in tiles.enumerated() {
            tile.frame = CGRect(x: CGFloat(i % max(columns, 1)) * size, y: CGFloat(i / max(columns, 1)) * size,
                                width: size, height: size)
        }
    }

    private func setTiles(_ image: CGImage) {
        tileImage = image
        for tile in tiles { tile.contents = image }
    }

    // MARK: Moving or not

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Being put on screen means a host is showing the keyboard now. The background and foreground
        // notices can come from different apps, so a missed "came back" must not keep the motion stopped.
        if window != nil { hostActive = true }
        updateTicking()
    }

    @objc private func keyboardAppeared() {
        DispatchQueue.main.async { [weak self] in
            self?.hostActive = true
            self?.updateTicking()
        }
    }

    @objc private func conditionsChanged() {
        DispatchQueue.main.async { [weak self] in self?.updateTicking() }
    }

    @objc private func hostWentAway() {
        DispatchQueue.main.async { [weak self] in
            self?.hostActive = false
            self?.updateTicking()
        }
    }

    @objc private func hostCameBack() {
        DispatchQueue.main.async { [weak self] in
            self?.hostActive = true
            self?.updateTicking()
        }
    }

    private var canMove: Bool {
        wantsMotion && hostActive && window != nil && !UIAccessibility.isReduceMotionEnabled
    }

    /// Low Power Mode halves the frame rate instead of stopping the motion.
    private var speed: Float { ProcessInfo.processInfo.isLowPowerModeEnabled ? 0.5 : 1 }

    private func updateTicking() {
        guard let source, canMove else {
            ticker.stop()
            return
        }
        switch source {
        case .media(let sequence):
            guard sequence.count > 1 else { ticker.stop(); return }
            // The GIF's own rate, but never more than 20 frames a second.
            let shortest = sequence.info.delays.map { max($0, BackgroundMedia.minDelay) }.min() ?? 0.1
            ticker.start(fps: Float(min(20, max(4, 1 / shortest))) * speed) { [weak self] now in self?.tick(now) }
        case .caustics:
            if causticFrames.isEmpty {
                // A GIF's display link may still be running from before the switch; nothing moves until the
                // ripple frames are in, so let it go now.
                ticker.stop()
                Caustics.loadFrames { [weak self] frames in
                    // No frames at all would ask again forever (loadFrames answers at once once it has tried).
                    guard let self, !frames.isEmpty else { return }
                    self.causticFrames = frames
                    self.updateTicking()
                }
                return
            }
            ticker.start(fps: Float(Caustics.fps) * speed) { [weak self] now in self?.tick(now) }
        }
    }

    private func tick(_ now: CFTimeInterval) {
        guard let source, window != nil else { ticker.stop(); return }
        let elapsed = now - started
        switch source {
        case .media(let sequence):
            let index = sequence.index(at: elapsed)
            guard index != shown, let image = sequence.image(index) else { return }
            shown = index
            withoutAnimation { picture.contents = image }
        case .caustics:
            guard !causticFrames.isEmpty else { return }
            let index = Int(elapsed * Caustics.fps) % causticFrames.count
            guard index != shown else { return }
            shown = index
            withoutAnimation { setTiles(causticFrames[index]) }
        }
    }

    private func withoutAnimation(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    override func removeFromSuperview() {
        ticker.stop()
        super.removeFromSuperview()
    }
}

/// Owns the display link. The link only holds a weak hop back to this, and stops when this goes away,
/// so a dismissed keyboard never keeps a timer running.
private final class Ticker {
    private var link: CADisplayLink?
    private var hop: Hop?
    private var fps: Float = 0

    func start(fps: Float, _ step: @escaping (CFTimeInterval) -> Void) {
        if link != nil, fps == self.fps { return }
        stop()
        self.fps = fps
        let hop = Hop(step: step)
        let link = CADisplayLink(target: hop, selector: #selector(Hop.fire(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(4, fps), maximum: fps, preferred: fps)
        link.add(to: .main, forMode: .common)
        self.link = link
        self.hop = hop
    }

    func stop() {
        link?.invalidate()
        link = nil
        hop = nil
    }

    deinit { link?.invalidate() }

    private final class Hop: NSObject {
        let step: (CFTimeInterval) -> Void
        init(step: @escaping (CFTimeInterval) -> Void) { self.step = step }
        @objc func fire(_ link: CADisplayLink) { step(link.timestamp) }
    }
}
