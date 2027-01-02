import UIKit

/// What the key grid asks of the keyboard.
@MainActor
protocol KeyGridHost: AnyObject {
    var shift: ShiftState { get }
    func keyDown(_ kind: KeyKind)
    /// `near`: letter keys close to where the finger landed, with the distance from each key's centre
    /// in key widths, for autocorrect.
    func typeLetter(_ letter: String, near: [Character: Float])
    /// Where the finger landed for the letter about to be typed, from the middle of each nearby letter key,
    /// in key units (x in key widths, y in rows). Sent just before `typeLetter`, for touch calibration.
    func noteTap(_ offsets: [Character: CGVector])
    /// Every key press, by calibration name, with where it landed from the key's middle (x in letter-key
    /// widths, y in rows). Letters only use this to settle the press before; other keys learn from it.
    func noteKeyTap(_ name: String, dx: Double, dy: Double, isLetter: Bool)
    func typeText(_ text: String)
    func deleteBackward(word: Bool)
    func typeSpace()
    func typeReturn()
    func shiftTapped(double: Bool)
    func switchLayer(_ layer: KeyLayer)
    func globe(from view: UIView, with event: UIEvent?)
    func moveCursor(by offset: Int)
    func cursorStep()
    /// `otherwise` runs when the swipe matches no word, so the touch still types something.
    /// `openStart` / `openEnd`: this word of a sentence swiped without lifting came up out of / went on into the
    /// space bar.
    func swiped(_ path: [CGPoint], decoder: SwipeDecoder, openStart: Bool, openEnd: Bool,
                otherwise: @escaping () -> Void)
    /// A sentence swipe ended with the finger lifted on the space bar.
    func swipeSentenceEnded()
    /// The language key: a tap moves to the next language you turned on, a hold picks one from the list.
    func nextLanguage()
    /// A finger went down on a key (for the health notes).
    func keyTouched(_ what: String)
    func pickLanguage(at index: Int)
    func t9Key(_ digit: Int)
    func t9Next()
    /// Touch diagnostics (a switch in the app): one line about what a press became. `problem` marks a press
    /// that typed nothing or something you may not have meant; `checkApp` asks for a look, a moment later,
    /// at whether the app shows what was typed.
    func diagnostic(_ line: String, problem: Bool, tally: KeyGridView.TapTally, checkApp: Bool)
    /// How likely each letter a to z is to come next in the word being typed (log10 odds), or nil when no
    /// guess applies (switched off, not English, a password, or no word starts this way).
    func letterOdds() -> [Float]?
    /// How likely the word being typed is to end right here, on the same scale as `letterOdds` (0 when it isn't
    /// a word yet), or nil when no word is in progress or no guess applies.
    func wordEndOdds() -> Float?
    /// True right after a space, before the next word's first letter: a second space now makes ". ".
    func followsSpace() -> Bool
    /// The next space landed in the top half of the space bar right under this letter's key (nil: it didn't).
    func noteSpaceUnder(_ letter: String?)
    /// The letter right above a period press that landed in the top half of the period key, or nil.
    func notePeriodUnder(_ letter: String?)
}

/// The keys. Drawn and handled in UIKit so several fingers at once work like Apple's keyboard
/// (a second key press commits the first), and so swipes, long presses and the space-bar trackpad
/// all come from the same touches.
final class KeyGridView: UIView {
    weak var host: KeyGridHost?

    struct Config: Equatable {
        var rows: [RowSpec] = []
        var shift: ShiftState = .off
        var returnLabel: String?
        var returnIsAction = false
        var swipeEnabled = true
        /// 0 to 1: how short a slide may start a swipe word.
        var swipeSensitivity = 0.35
        var numberRowHeight: CGFloat = 44
        var rowHeight: CGFloat = 52
        /// Space between keys side by side. Narrower makes every key wider.
        var keyGap: CGFloat = 6
        /// Taken off the bottom row's height: less empty space under the keys, same key size.
        var bottomTrim: CGFloat = 0
        /// Added to the bottom row only: a taller space bar row that reaches lower, under the thumbs.
        var bottomRowExtra: CGFloat = 0
        /// Landscape split: the keys part in the middle, half under each thumb.
        var split = false
        /// Live overlays on the keys: how often each key is pressed, and where you really hit each letter.
        var heatOverlay = false
        var aimOverlay = false
        /// The heat map glows where each finger actually landed, instead of filling the whole key.
        var heatAtFinger = false
        /// Ironbow colours (the Thermal theme) instead of colours from the theme.
        var thermalColors = false
        /// Bumped when the keyboard comes up, so the overlays re-read the saved counts.
        var overlayStamp = 0
        /// Bumped when the theme changes, so the keys repaint.
        var themeVersion = 0
        /// The typing language: what shift types and the long-press choices.
        var language: KeyboardLanguage = KeyboardLanguages.english
        /// The language key's label, and the labels its long press offers (the languages you turned on).
        var languageLabel = ""
        var languageChoices: [String] = []
        /// Shown on the space bar in place of "space" for a moment after a language switch.
        var spaceLabel: String?
        /// Touch diagnostics: report what every press became, on the strip above the keys.
        var diagnostics = false
        /// Writing (Tools > Write): the letter keys make way for a pad you write one letter at a time on.
        var writing = false
        /// Touch correction (Typing settings): 0 off, a press is always the key drawn under the finger; 1 light,
        /// learned aim between letters only; 2 strong, also the likely next letter reaching past its edge, the
        /// space bar's top edge under a letter, and the number row's lower edge going to the row below.
        var touchCorrection = 0
        /// Learned letter sizes (KeyWarp), 1 being normal: each letter's touch area grows or shrinks from its own
        /// middle, in every direction, by this much. Empty, every key is normal.
        var keyWeights: [String: CGFloat] = [:]
        /// The swell you see: each letter's glass grows or shrinks from its middle by this much, so it matches its
        /// touch area ("Likely next letter swells" on), or leaves out the next letter's part (off). Empty: the
        /// glass stays the size it's drawn.
        var gooLook: [String: CGFloat] = [:]
        /// How far each likely next letter's touch area moves toward where you usually land on it, in key widths
        /// and heights; its shadow moves with it, and its glass too when gooLook swells it.
        var keyShifts: [String: CGVector] = [:]
        /// Goo keys (Typing settings): a swelling key's glass melts into its neighbours; swelling keys get
        /// rounder and shrinking ones squarer. Both off, every key keeps the theme's look.
        var gooMelt = false
        var gooRound = false
        /// The furthest a key grows or shrinks (KeyWarp's limit), which a full melt or full rounding matches.
        var gooLimit: CGFloat = 0.5
        /// Touch areas shown as shadows (Typing settings): under each key, a shadow at its touch area's size, so a
        /// key whose touch area grew casts a wider one and one that shrank a narrower one.
        var touchShadows = false
    }

    private(set) var config = Config()

    private struct Placed {
        let spec: KeySpec
        let row: Int
        var visual: CGRect = .zero
        var hit: CGRect = .zero
        /// The touch area before warping: the drawn key with the gaps shared and the edges reached.
        var area: CGRect = .zero
        /// How much this letter's touch area grew (over 1) or shrank (under 1); 1 for every other key.
        var weight: CGFloat = 1
        /// Where this key's touch-area shadow goes: its touch area, with the same gaps as the keys.
        var shade: CGRect = .zero
        let view: KeyView
        /// The key's Liquid Glass, drawn in `glassContainer` behind the key's label.
        var glass: UIVisualEffectView
        /// Goo keys: this key's corner radius, or nil for the theme's.
        var corner: CGFloat?
    }

    private var keys: [Placed] = []
    /// Renders all the keys' glass together, the way iOS 26 groups glass controls. Replaced by a new one
    /// whenever the grid is laid out at another size (rebuildGlass).
    private var glassContainer = UIVisualEffectView(effect: UIGlassContainerEffect())
    /// The touch-area shadows, under the glass.
    private let shadowLayer = CALayer()
    private var shadows: [CALayer] = []
    private let popup = KeyPopupView()
    private let alternates = AlternatesView()
    private let trail = SwipeTrailView()
    /// Writing: the pad in the letter keys' place, and what the last stroke was read as, so that writing over a
    /// misread letter (delete, then the letter again) teaches it how you write that letter.
    private let pad = UIView()
    private let padHint = UILabel()
    private var lastStroke: (shape: [CGPoint], symbol: StrokeRecognizer.Symbol)?
    private var rejectedStroke: [CGPoint]?

    private enum Mode { case tap, swipe, alternates, cursor, delete, globe, inert, stroke }

    /// What became of every finger on the keys since the keyboard opened, written to the health log when it
    /// closes. It shows whether a press you felt was missed reached the keys at all, and if it did, what it
    /// turned into (a slide, an accent pick, a press iOS took back).
    struct TapTally {
        var down = 0, typed = 0, pressedOnDown = 0, swipes = 0, swipesNoWord = 0, spaceSlides = 0, accents = 0
        var iosCancelledKept = 0, iosCancelledLost = 0
        /// Presses that reached the keys late (the phone was busy), and the longest wait, in milliseconds.
        var slow = 0, maxLagMs = 0

        var summary: String? {
            guard down > 0 else { return nil }
            var parts = ["\(down) fingers down", "\(typed) typed on lift", "\(pressedOnDown) delete/shift/globe"]
            if swipes > 0 { parts.append("\(swipes) swipes (\(swipesNoWord) matched no word, typed the first key)") }
            if spaceSlides > 0 { parts.append("\(spaceSlides) space slides moved the cursor") }
            if accents > 0 { parts.append("\(accents) held for accents") }
            if slow > 0 { parts.append("\(slow) reached the keys over 50 ms late (longest \(maxLagMs) ms)") }
            if iosCancelledKept + iosCancelledLost > 0 {
                parts.append("iOS took back \(iosCancelledKept + iosCancelledLost) presses (\(iosCancelledKept) still typed, \(iosCancelledLost) lost)")
            }
            return "taps: " + parts.joined(separator: ", ")
        }
    }
    static var tally = TapTally()

    private final class TouchState {
        var key: Int?
        var start: CGPoint
        /// Where the finger was at its last sample (the iPhone Duo's jump check reads it).
        var last: CGPoint
        var points: [CGPoint]
        var mode: Mode = .tap
        var committed = false
        var cursorAnchor: CGFloat = 0
        var hold: DispatchWorkItem?
        /// Cancels and lets go of the pending hold. The hold's work captures this state, so keeping the work
        /// item after it ran or was cancelled kept every space and accent press alive for good.
        func cancelHold() {
            hold?.cancel()
            hold = nil
        }
        var repeatTimer: Timer?
        var repeats = 0
        let began = CACurrentMediaTime()
        /// How long iOS took to hand this finger to the keys, in milliseconds (diagnostics).
        var lagMs = 0
        /// What happened on the way (diagnostics): slid from a neighbour, calibration moved it, and so on.
        var notes: [String] = []
        /// A sentence swiped without lifting: where the word being swiped starts in `points`, whether it came up
        /// out of the space bar, whether the finger is on the space bar now, and how many words it has typed.
        var segmentStart = 0
        var segmentOpenStart = false
        var onSpace = false
        var sentenceWords = 0
        init(start: CGPoint) { self.start = start; self.last = start; self.points = [start] }
    }

    private var touches: [ObjectIdentifier: TouchState] = [:]
    private var lastShiftTap: Date?

    /// What the key frames were last worked out for. A key press moves the popup, which makes UIKit lay this
    /// view out again; with nothing else changed, that's skipped so a tap costs no relayout.
    private struct LayoutKey: Equatable {
        var size: CGSize
        var rows: [RowSpec]
        var numberRowHeight: CGFloat
        var rowHeight: CGFloat
        var keyGap: CGFloat
        var bottomTrim: CGFloat
        var bottomRowExtra: CGFloat
        var split: Bool
        var touchCorrection: Int
        var keyWeights: [String: CGFloat]
        var gooLook: [String: CGFloat]
        var keyShifts: [String: CGVector]
        var gooMelt: Bool
        var gooRound: Bool
        var gooLimit: CGFloat
        var touchShadows: Bool
    }
    private var laidOut: LayoutKey?
    /// The glass tint and corner each key was last given, so glass is only re-set when it really changes.
    /// Re-setting a glass effect makes it fade back in, which looked like keys vanishing.
    private var glassTints: [UIColor?] = []
    private var glassRadius: Double = -1
    /// Each key's glass corner as last set (goo keys round some), so a corner is only set when it changes.
    private var glassCorners: [Double] = []
    /// The glass container's merge distance as last set: 0 (keys never melt together) unless goo melting is on.
    private var glassSpacing: CGFloat = 0
    /// The bounds size the glass was last built for. When the grid is laid out at another size (the open
    /// iPhone Duo lays the keyboard out at the cover screen's width first and at its own a moment later;
    /// turning the phone; a taller or shorter keyboard), the glass is built again from nothing at that size.
    private var glassContainerSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        clipsToBounds = false
        backgroundColor = .clear
        trail.isUserInteractionEnabled = false
        addSubview(trail)
        glassContainer.isUserInteractionEnabled = false
        glassContainer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        glassContainer.clipsToBounds = false
        glassContainer.contentView.clipsToBounds = false
        glassContainer.frame = bounds
        // Keys sit 6 points apart: with no merge distance, neighbouring keys' glass never melts together.
        let containerEffect = UIGlassContainerEffect()
        containerEffect.spacing = 0
        glassContainer.effect = containerEffect
        addSubview(glassContainer)
        layer.insertSublayer(shadowLayer, below: glassContainer.layer)
        popup.isHidden = true
        alternates.isHidden = true
        pad.isUserInteractionEnabled = false
        pad.isHidden = true
        pad.layer.cornerRadius = 12
        pad.layer.cornerCurve = .continuous
        pad.layer.borderWidth = 1
        padHint.text = "write"
        padHint.font = .systemFont(ofSize: 13, weight: .medium)
        padHint.textAlignment = .center
        pad.addSubview(padHint)
        insertSubview(pad, aboveSubview: glassContainer)
        addSubview(popup)
        addSubview(alternates)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: KeyGridView, _) in view.refreshColors() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Builds the glass again from nothing at the grid's size now: a new container and a new glass view for
    /// every key, where the old ones were.
    ///
    /// Why (Jan 2, from her reports and the layout, not seen in a debugger): on the open iPhone Duo the
    /// keyboard is laid out at the cover screen's 461 points and, about 20 ms later, at its own 655, so the
    /// glass was made at 461 and then stretched. A band 461 points wide in the middle of 655 runs from 97 to
    /// 558. The keys she named as losing their glass, 0, P, L and backspace, are exactly the ones whose glass
    /// starts at or past 558, and she sees it on the left edge too; their letters, which aren't glass, stay.
    /// So glass stretched from one size to another keeps drawing only where the old size reached. Re-setting
    /// the container's effect and re-attaching the keys past the old edge (build 87) didn't bring them back,
    /// so nothing of the old glass is kept: the container and every key's glass start out at the final size.
    private func rebuildGlass(spacing: CGFloat) {
        let old = glassContainer
        let effect = UIGlassContainerEffect()
        effect.spacing = spacing
        let fresh = UIVisualEffectView(effect: effect)
        fresh.isUserInteractionEnabled = false
        fresh.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        fresh.clipsToBounds = false
        fresh.contentView.clipsToBounds = false
        fresh.frame = bounds
        fresh.isHidden = old.isHidden
        // Where the old one was: over the touch-area shadows, under the writing pad and the keys' labels.
        insertSubview(fresh, aboveSubview: old)
        for i in keys.indices {
            let was = keys[i].glass
            let glass = UIVisualEffectView()
            glass.isUserInteractionEnabled = false
            glass.frame = was.frame
            glass.isHidden = was.isHidden
            fresh.contentView.addSubview(glass)
            keys[i].glass = glass
        }
        old.removeFromSuperview()
        glassContainer = fresh
        glassSpacing = spacing
        // Every key's glass is new: its tint and corners are set again below.
        glassTints = Array(repeating: nil, count: keys.count)
        glassCorners = Array(repeating: -1, count: keys.count)
        glassRadius = -1
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Off screen (closed, or an app switch): fingers iOS never reported lifting are dropped, so a stale
        // press can't type later, keep a delete repeating, or stop swipes (which need exactly one finger).
        if window == nil { cancelAllTouches(); stopHeatLink(); liveHeat.removeAll(); clearSpots(); return }
        if Theme.glass { refreshGlass() }
        guard Theme.vfd else { return }
        // The screen's scale is known now, so the dot grid can be drawn at the right size.
        refreshColors()
        keys.forEach { $0.view.setNeedsLayout() }
    }

    func apply(_ new: Config) {
        guard new != config else { return }
        let rebuild = new.rows != config.rows
        let overlaysChanged = new.heatOverlay != config.heatOverlay || new.aimOverlay != config.aimOverlay
            || new.heatAtFinger != config.heatAtFinger
            || new.thermalColors != config.thermalColors || new.overlayStamp != config.overlayStamp
        config = new
        // Fingers already down when the layout changes (letters back after a space on the symbols page,
        // typed fast) still type: they're read again on the new keys instead of being dropped.
        var held: [TouchState] = []
        if rebuild {
            held = touches.values.filter { $0.mode == .tap && !$0.committed }
            rebuildKeys(keeping: held)
        }
        refreshLabels()
        refreshWriting()
        refreshShadows()
        if overlaysChanged || rebuild { refreshOverlays(reload: overlaysChanged) }
        setNeedsLayout()
        if !held.isEmpty {
            layoutIfNeeded()
            for state in held {
                state.key = keyIndex(at: state.start)
                if let k = state.key { keys[k].view.setPressed(true) }
            }
        }
    }

    // MARK: Live overlays

    /// Live heat: each touch warms the key you hit (and a little of the keys around it), and the warmth fades
    /// away over a few seconds. Kept per key position, only for keys that are warm, and repainted by a display
    /// link that runs only while something is still warm, so an idle keyboard does no work.
    private var liveHeat: [Int: CGFloat] = [:]
    private var heatLink: CADisplayLink?
    private var lastHeatTick: CFTimeInterval = 0
    /// Seconds for the heat to fall to about a third.
    private static let heatFade: Double = 2.2

    private func refreshOverlays(reload: Bool) {
        let heatOn = config.heatOverlay && !Theme.vfd
        let aimOn = config.aimOverlay && !Theme.vfd
        if !heatOn { liveHeat.removeAll(); stopHeatLink() }
        if !heatOn || !config.heatAtFinger { clearSpots() }
        if config.heatAtFinger { liveHeat.removeAll() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, key) in keys.enumerated() {
            paintHeat(i, on: heatOn)
            placeAim(key, on: aimOn)
        }
        CATransaction.commit()
    }

    private func paintHeat(_ i: Int, on: Bool) {
        guard keys.indices.contains(i) else { return }
        guard on, !config.heatAtFinger, let t = liveHeat[i], t > 0.02 else { keys[i].view.setHeat(nil); return }
        keys[i].view.setHeat(heatShade(min(t, 1)))
    }

    /// The heat colours, worked out once per theme and light or dark (32 steps), so the 20-a-second fade only
    /// looks one up. Before build 40 every warm key built three theme colours and blended them on every frame.
    private var heatTable: (thermal: Bool, theme: Int, style: Int, colors: [CGColor])?
    private static let heatSteps = 32

    private func heatShade(_ t: CGFloat) -> CGColor {
        let thermal = config.thermalColors, theme = config.themeVersion
        let style = traitCollection.userInterfaceStyle.rawValue
        if heatTable == nil || heatTable?.thermal != thermal || heatTable?.theme != theme || heatTable?.style != style {
            heatTable = (thermal, theme, style, (0..<Self.heatSteps).map {
                heatColor(CGFloat($0) / CGFloat(Self.heatSteps - 1)).cgColor
            })
        }
        let colors = heatTable?.colors ?? []
        guard !colors.isEmpty else { return heatColor(t).cgColor }
        return colors[min(max(Int((t * CGFloat(Self.heatSteps - 1)).rounded()), 0), colors.count - 1)]
    }

    private func heatColor(_ t: CGFloat) -> UIColor {
        if config.thermalColors { return HeatColors.ironbow(t).withAlphaComponent(0.2 + 0.7 * t) }
        // From the theme: its trail colour when cool, its highlight colour, then its alarm red when hot.
        let cool = Theme.swipeTrail.resolvedColor(with: traitCollection).withAlphaComponent(1)
        let warm = Theme.action.resolvedColor(with: traitCollection)
        let hot = Theme.listening.resolvedColor(with: traitCollection)
        let color = t < 0.5 ? HeatColors.mix(cool, warm, t * 2) : HeatColors.mix(warm, hot, (t - 0.5) * 2)
        return color.withAlphaComponent(0.15 + 0.6 * t)
    }

    /// A touch on key `k`: warm it at once, warm its neighbours a little, and start the fade.
    private func countHeat(_ k: Int) {
        guard config.heatOverlay, !Theme.vfd, keys.indices.contains(k) else { return }
        let centre = CGPoint(x: keys[k].visual.midX, y: keys[k].visual.midY)
        let reach = max(unit, 1) * 1.6
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in keys.indices {
            let add: CGFloat
            if i == k {
                add = 0.55
            } else {
                let d = hypot(keys[i].visual.midX - centre.x, keys[i].visual.midY - centre.y)
                guard d < reach else { continue }
                add = 0.18 * (1 - d / reach)
            }
            liveHeat[i] = min(1.4, (liveHeat[i] ?? 0) + add)
            paintHeat(i, on: true)
        }
        CATransaction.commit()
        startHeatLink()
    }

    private func startHeatLink() {
        guard heatLink == nil, window != nil else { return }
        let link = CADisplayLink(target: HeatTicker(self), selector: #selector(HeatTicker.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 20, preferred: 20)
        lastHeatTick = CACurrentMediaTime()
        link.add(to: .main, forMode: .common)
        heatLink = link
    }

    private func stopHeatLink() {
        heatLink?.invalidate()
        heatLink = nil
    }

    fileprivate func heatTick(_ now: CFTimeInterval) {
        let dt = max(0, min(now - lastHeatTick, 0.25))
        lastHeatTick = now
        let keep = CGFloat(exp(-dt / Self.heatFade))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, t) in liveHeat {
            let next = t * keep
            if next < 0.02 {
                liveHeat[i] = nil
                if keys.indices.contains(i) { keys[i].view.setHeat(nil) }
            } else {
                liveHeat[i] = next
                paintHeat(i, on: true)
            }
        }
        CATransaction.commit()
        if spotsWarm { fadeSpots(keep: Float(keep)) }
        if liveHeat.isEmpty && !spotsWarm { stopHeatLink() }
    }

    // MARK: Heat where the finger lands

    /// A coarse grid over the keys (one cell every 6 points) that each touch warms in a soft round spot where
    /// the finger landed. Drawn as one small picture scaled up smoothly, so a touch costs one stamp and each fade
    /// step one pass over about 1,500 cells, and nothing runs once it has cooled.
    private let spotLayer = CALayer()
    private var spots: [Float] = []
    private var spotCols = 0, spotRows = 0
    private var spotsWarm = false
    private static let spotCell: CGFloat = 6
    private var spotPalette: (thermal: Bool, theme: Int, style: Int, rgba: [(UInt8, UInt8, UInt8, UInt8)])?

    private func stampSpot(at p: CGPoint) {
        guard config.heatOverlay, !Theme.vfd else { return }
        let cols = Int((bounds.width / Self.spotCell).rounded(.up)), rows = Int((bounds.height / Self.spotCell).rounded(.up))
        guard cols > 0, rows > 0 else { return }
        if cols != spotCols || rows != spotRows {
            spotCols = cols
            spotRows = rows
            spots = [Float](repeating: 0, count: cols * rows)
        }
        let r = max(unit * 0.42, 10) / Self.spotCell
        let cx = p.x / Self.spotCell, cy = p.y / Self.spotCell
        let x0 = max(0, Int(cx - r)), x1 = min(cols - 1, Int(cx + r))
        let y0 = max(0, Int(cy - r)), y1 = min(rows - 1, Int(cy + r))
        guard x0 <= x1, y0 <= y1 else { return }
        for y in y0...y1 {
            for x in x0...x1 {
                let dx = (CGFloat(x) + 0.5 - cx) / r, dy = (CGFloat(y) + 0.5 - cy) / r
                let d2 = dx * dx + dy * dy
                guard d2 < 1 else { continue }
                let i = y * cols + x
                spots[i] = min(1.4, spots[i] + Float(0.6 * (1 - d2)))
            }
        }
        spotsWarm = true
        drawSpots()
        startHeatLink()
    }

    private func fadeSpots(keep: Float) {
        var warm = false
        for i in spots.indices where spots[i] > 0 {
            let next = spots[i] * keep
            if next < 0.02 { spots[i] = 0 } else { spots[i] = next; warm = true }
        }
        spotsWarm = warm
        drawSpots()
    }

    private func clearSpots() {
        spots = []
        spotCols = 0
        spotRows = 0
        spotsWarm = false
        spotLayer.contents = nil
        spotLayer.isHidden = true
    }

    private func drawSpots() {
        let cols = spotCols, rows = spotRows
        guard spotsWarm, cols > 0, rows > 0,
              let ctx = CGContext(data: nil, width: cols, height: rows, bitsPerComponent: 8, bytesPerRow: cols * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let buffer = ctx.data?.bindMemory(to: UInt8.self, capacity: cols * rows * 4) else {
            spotLayer.contents = nil
            spotLayer.isHidden = true
            return
        }
        let palette = spotColors()
        let top = palette.count - 1
        for i in 0..<(cols * rows) {
            let t = spots[i]
            let c = t > 0.02 ? palette[min(top, Int(min(t, 1) * Float(top)))] : (0, 0, 0, 0)
            buffer[i * 4] = c.0
            buffer[i * 4 + 1] = c.1
            buffer[i * 4 + 2] = c.2
            buffer[i * 4 + 3] = c.3
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if spotLayer.superlayer == nil {
            spotLayer.magnificationFilter = .linear
        }
        // Over the keys (they are added under the popup), under the key popup and accent list.
        if spotLayer.superlayer !== layer { layer.insertSublayer(spotLayer, below: popup.layer) }
        if spotLayer.frame != bounds { spotLayer.frame = bounds }
        spotLayer.contents = ctx.makeImage()
        spotLayer.isHidden = false
        CATransaction.commit()
    }

    /// The heat colours as premultiplied bytes, worked out once per theme and light or dark.
    private func spotColors() -> [(UInt8, UInt8, UInt8, UInt8)] {
        let thermal = config.thermalColors, theme = config.themeVersion
        let style = traitCollection.userInterfaceStyle.rawValue
        if let p = spotPalette, p.thermal == thermal, p.theme == theme, p.style == style { return p.rgba }
        let rgba: [(UInt8, UInt8, UInt8, UInt8)] = (0..<Self.heatSteps).map { step in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            heatColor(CGFloat(step) / CGFloat(Self.heatSteps - 1)).getRed(&r, green: &g, blue: &b, alpha: &a)
            func byte(_ v: CGFloat) -> UInt8 { UInt8(max(0, min(255, (v * 255).rounded()))) }
            return (byte(r * a), byte(g * a), byte(b * a), byte(a))
        }
        spotPalette = (thermal, theme, style, rgba)
        return rgba
    }

    private func placeAim(_ key: Placed, on: Bool) {
        guard on, let name = Self.calibrationName(key.spec.kind) else { key.view.setAim(nil); return }
        let aim: (dx: Double, dy: Double)
        if case .letter = key.spec.kind, let c = name.first {
            aim = TouchCalibration.shared.offset(for: c)
        } else if Prefs.tuneAllKeys {
            aim = TouchCalibration.shared.offset(named: name)
        } else {
            key.view.setAim(nil); return
        }
        guard aim.dx != 0 || aim.dy != 0 else { key.view.setAim(nil); return }
        let point = CGPoint(x: key.visual.width / 2 + CGFloat(aim.dx) * unit,
                            y: key.visual.height / 2 + CGFloat(aim.dy) * max(config.rowHeight, 1))
        key.view.setAim(point, color: Theme.label.resolvedColor(with: traitCollection))
    }

    /// After a word, calibration may have learned: move the aim dots (40 layer moves, no layout).
    private func refreshAim() {
        guard config.aimOverlay, !Theme.vfd else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for key in keys { placeAim(key, on: true) }
        CATransaction.commit()
    }

    // MARK: Building and laying out

    private func rebuildKeys(keeping held: [TouchState] = []) {
        let keep = Set(held.map(ObjectIdentifier.init))
        for (id, state) in touches where !keep.contains(ObjectIdentifier(state)) {
            end(state)
            touches[id] = nil
        }
        for state in held {
            state.cancelHold()
            state.key = nil
        }
        popup.isHidden = true
        alternates.isHidden = true
        trail.cancel()
        // Glass is kept and reused across layouts (letters, 123, #+=): a new glass view fades in from nothing,
        // which made keys blink out when switching.
        var spare = keys.map(\.glass)
        let oldTints = glassTints
        keys.forEach { $0.view.removeFromSuperview() }
        keys = []
        laidOut = nil
        var tints: [UIColor?] = []
        for (r, row) in config.rows.enumerated() {
            for spec in row.keys {
                let view = KeyView()
                insertSubview(view, belowSubview: popup)
                let glass: UIVisualEffectView
                if !spare.isEmpty {
                    glass = spare.removeFirst()
                    tints.append(tints.count < oldTints.count ? oldTints[tints.count] : nil)
                } else {
                    glass = UIVisualEffectView()
                    glass.isUserInteractionEnabled = false
                    glassContainer.contentView.addSubview(glass)
                    tints.append(nil)
                }
                keys.append(Placed(spec: spec, row: r, view: view, glass: glass))
            }
        }
        spare.forEach { $0.removeFromSuperview() }
        glassTints = tints
        // Reused glass keeps its corners; new glass needs them set.
        if tints.count > oldTints.count { glassRadius = -1 }
    }

    private func refreshLabels() {
        popup.applyTheme()
        alternates.applyTheme()
        refreshColors()
        for key in keys { key.view.configure(kind: key.spec.kind, config: config, numberRow: config.rows[key.row].isNumberRow) }
    }

    /// Writing on: letter keys hidden and the pad over the space they took; off: the keys as they were.
    private func refreshWriting() {
        var area = CGRect.null
        for key in keys {
            let isLetter: Bool = { if case .letter = key.spec.kind { return true }; return false }()
            let hide = config.writing && isLetter
            if key.view.isHidden != hide { key.view.isHidden = hide; key.glass.isHidden = hide }
            if hide, key.visual.width > 0 { area = area.union(key.visual) }
        }
        pad.isHidden = area.isNull
        guard !area.isNull else { return }
        pad.frame = area
        padHint.frame = pad.bounds
        refreshPadColors()
    }

    private func refreshPadColors() {
        let label = Theme.label.resolvedColor(with: traitCollection)
        pad.backgroundColor = Theme.key.resolvedColor(with: traitCollection).withAlphaComponent(0.35)
        pad.layer.borderColor = label.withAlphaComponent(0.18).cgColor
        padHint.textColor = label.withAlphaComponent(0.3)
    }

    /// Lays the touch-area shadows under the keys: one per key shown, the theme's key shadow colour, soft.
    private func refreshShadows() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let show = config.touchShadows && !Theme.vfd
        if shadowLayer.isHidden != !show { shadowLayer.isHidden = !show }
        guard show else { return }
        if shadowLayer.frame != bounds { shadowLayer.frame = bounds }
        while shadows.count < keys.count {
            let shade = CALayer()
            shade.shadowOffset = CGSize(width: 0, height: 1.5)
            shade.shadowRadius = 3
            shade.shadowOpacity = 0.4
            shadowLayer.addSublayer(shade)
            shadows.append(shade)
        }
        while shadows.count > keys.count { shadows.removeLast().removeFromSuperlayer() }
        let color = Theme.keyShadow.resolvedColor(with: traitCollection).cgColor
        for (i, key) in keys.enumerated() {
            let shade = shadows[i]
            let hidden = key.view.isHidden || key.shade.width <= 0
            if shade.isHidden != hidden { shade.isHidden = hidden }
            guard !hidden else { continue }
            if shade.frame != key.shade { shade.frame = key.shade }
            shade.shadowPath = UIBezierPath(roundedRect: CGRect(origin: .zero, size: key.shade.size),
                                            cornerRadius: key.corner ?? Theme.keyCorner).cgPath
            shade.shadowColor = color
        }
    }

    private func refreshColors() {
        refreshShadows()
        trail.color = Theme.swipeTrail.resolvedColor(with: traitCollection).withAlphaComponent(0.9)
        if !pad.isHidden { refreshPadColors() }
        // Amber VFD: the whole grid is one panel of unlit dots; keys light the dots they cover.
        backgroundColor = Theme.vfd ? UIColor(patternImage: VFD.unlitTile(scale: VFD.scale(traitCollection))) : .clear
        keys.forEach { $0.view.refreshShadow() }
        refreshGlass()
        popup.refreshShadow()
        alternates.refreshShadow()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        trail.frame = bounds
        if glassContainer.frame != bounds {
            UIView.performWithoutAnimation {
                glassContainer.frame = bounds
                glassContainer.layoutIfNeeded()
            }
        }
        let layoutKey = LayoutKey(size: bounds.size, rows: config.rows,
                                  numberRowHeight: config.numberRowHeight, rowHeight: config.rowHeight,
                                  keyGap: config.keyGap, bottomTrim: config.bottomTrim, bottomRowExtra: config.bottomRowExtra,
                                  split: config.split, touchCorrection: config.touchCorrection,
                                  keyWeights: config.keyWeights, gooLook: config.gooLook, keyShifts: config.keyShifts, gooMelt: config.gooMelt, gooRound: config.gooRound,
                                  gooLimit: config.gooLimit, touchShadows: config.touchShadows)
        guard layoutKey != laidOut else { return }
        laidOut = layoutKey
        let side: CGFloat = 3
        let gap = config.keyGap
        // Split: a gap in the middle a quarter of the width wide; keys left of the middle stay, the rest move
        // right, and a key that spans the middle (the space bar) stretches across.
        let splitGap: CGFloat = config.split ? (bounds.width * 0.26).rounded() : 0
        let unit = (bounds.width - side * 2 - splitGap) / 10
        keyUnit = unit
        let middle = side + 5 * unit
        var y: CGFloat = 0
        var index = 0
        for (r, row) in config.rows.enumerated() {
            let isLast = r == config.rows.count - 1
            let height = (row.isNumberRow ? config.numberRowHeight : config.rowHeight)
                + (isLast ? config.bottomRowExtra - config.bottomTrim : 0)
            let vgap: CGFloat = row.isNumberRow ? 7 : 10
            var x = side + row.indent * unit
            let count = row.keys.count
            var cells: [CGRect] = []
            var placement: [Int] = []   // -1 left half, 1 right half, 0 spans the middle
            // Keys are drawn at their normal widths and never move; only the touch areas warp (KeyWarp).
            for spec in row.keys {
                var cell = CGRect(x: x, y: y, width: spec.width * unit, height: height)
                x += cell.width
                var where_ = -1
                if splitGap > 0 {
                    if cell.width >= unit * 2.5, cell.minX < middle - 1, cell.maxX > middle + 1 {
                        cell.size.width += splitGap
                        where_ = 0
                    } else if cell.midX > middle + 0.5 {
                        cell.origin.x += splitGap
                        where_ = 1
                    }
                }
                cells.append(cell)
                placement.append(where_)
            }
            for (i, cell) in cells.enumerated() {
                var hit = cell
                // No dead space: the outer keys reach the edges, and every key reaches its neighbours.
                if i == 0 { hit.size.width += hit.minX; hit.origin.x = 0 }
                if i == count - 1 { hit.size.width = bounds.width - hit.minX }
                // Split: the keys on each side of the gap share it between them.
                if splitGap > 0, i + 1 < count, placement[i] == -1, placement[i + 1] == 1 { hit.size.width += splitGap / 2 }
                if splitGap > 0, i > 0, placement[i] == 1, placement[i - 1] == -1 {
                    hit.origin.x -= splitGap / 2; hit.size.width += splitGap / 2
                }
                if r == 0 { hit.size.height += hit.minY; hit.origin.y = 0 }
                // Strong touch correction only: taps that land a little high on the top letter row are letters,
                // not digits, so the number row gives up the lower part of its touch area to the row below it.
                // That put the bottom of each drawn digit on the letter under it (a 4 typed as R), so below
                // strong every key's touch area is the key as drawn, with the gaps shared.
                let numberRowBias = config.touchCorrection >= 2 ? config.numberRowHeight * 0.3 : 0
                if row.isNumberRow, r + 1 < config.rows.count { hit.size.height -= numberRowBias }
                if r > 0, config.rows[r - 1].isNumberRow { hit.origin.y -= numberRowBias; hit.size.height += numberRowBias }
                var visual = cell.insetBy(dx: gap / 2, dy: vgap / 2)
                // The bottom row keeps its full key height; the trim comes out of the gap under it.
                if isLast { visual.size.height = max(10, cell.height + config.bottomTrim - vgap) }
                keys[index].visual = visual
                keys[index].area = hit
                var shade = cell.insetBy(dx: gap / 2, dy: vgap / 2)
                if isLast { shade.size.height = visual.height }
                // A letter's touch area grows or shrinks from the middle of the key as drawn, in every direction,
                // so it reaches as far past each of its sides (up, down, left and right) and overlaps the
                // neighbours it grows into; where two overlap, the bigger one takes the tap (owner(of:)). Its
                // shadow does the same. Every other key keeps its touch area as it is.
                var swell: CGFloat = 1
                var look: CGFloat = 1
                var move = CGPoint.zero
                let centre = CGPoint(x: visual.midX, y: visual.midY)
                func grown(_ r: CGRect, _ w: CGFloat) -> CGRect {
                    CGRect(x: centre.x - (centre.x - r.minX) * w, y: centre.y - (centre.y - r.minY) * w,
                           width: r.width * w, height: r.height * w)
                }
                if case .letter(let l) = row.keys[i].kind, Self.letterSlot(l) != nil {
                    let name = l.lowercased()
                    if let w = config.keyWeights[name], w > 0, w != 1 {
                        swell = w
                        hit = grown(hit, w)
                        shade = grown(shade, w)
                    }
                    if let w = config.gooLook[name], w > 0 { look = w }
                    if let v = config.keyShifts[name] {
                        move = CGPoint(x: v.dx * visual.width, y: v.dy * visual.height)
                        hit = hit.offsetBy(dx: move.x, dy: move.y)
                        shade = shade.offsetBy(dx: move.x, dy: move.y)
                    }
                }
                keys[index].weight = swell
                keys[index].hit = hit
                keys[index].shade = shade
                keys[index].view.frame = keys[index].visual
                // Goo keys: the glass you see grows or shrinks from the key's middle with its look (the touch
                // area's size when "Likely next letter swells" is on), so a swelling key overlaps its neighbours
                // and the glass container melts touching glass into one blob. Its glass also reaches into the gap
                // toward its neighbours, and its corners round as it swells or square up as it shrinks. The
                // label stays where the key is drawn.
                let reach = max(-1, min(1, (look - 1) / max(config.gooLimit, 0.05)))
                var glassFrame = look != 1 ? grown(visual, look) : visual
                // The glass follows its touch area's move only while it swells with it, so with the look off the
                // keys you see stay where they're drawn.
                if move != .zero, look != 1, look == swell { glassFrame = glassFrame.offsetBy(dx: move.x, dy: move.y) }
                if config.gooMelt, reach > 0.01 {
                    glassFrame = glassFrame.insetBy(dx: -reach * max(0, gap / 2 - 0.5), dy: 0)
                }
                if bounds.width > 0 {
                    let maxW = min(glassFrame.width, bounds.width)
                    let clampedX = min(max(0, glassFrame.minX), bounds.width - maxW)
                    glassFrame = CGRect(x: clampedX, y: glassFrame.minY, width: maxW, height: glassFrame.height)
                }
                keys[index].glass.frame = glassFrame
                if config.gooRound, abs(reach) > 0.01 {
                    let base = Theme.keyCorner
                    let round = min(glassFrame.width, glassFrame.height) / 2
                    keys[index].corner = reach > 0 ? base + max(0, round - base) * reach : base * (1 + 0.7 * reach)
                } else {
                    keys[index].corner = nil
                }
                keys[index].view.corner = keys[index].corner.map { min($0, min(visual.width, visual.height) / 2) }
                index += 1
            }
            y += height
        }
        refreshWriting()
        refreshOverlays(reload: false)
        refreshColors()
        noteLayout()
    }

    /// Touch log, on every new layout (size, rows or key size changed: folding, opening, turning the phone): how
    /// wide the keys were laid out, where that sits on the screen, and every key whose touch area doesn't hold the
    /// middle of the key as drawn (there should never be one).
    private func noteLayout() {
        guard config.diagnostics else { return }
        var line = "keys laid out \(Int(bounds.width))x\(Int(bounds.height)) pt"
        if let window {
            let inWindow = convert(bounds, to: window)
            line += ", x \(Int(inWindow.minX)) to \(Int(inWindow.maxX)) of a \(Int(window.bounds.width)) pt window"
            if let screen = window.windowScene?.screen {
                let onScreen = convert(bounds, to: screen.coordinateSpace)
                line += ", x \(Int(onScreen.minX)) to \(Int(onScreen.maxX)) of a \(Int(screen.bounds.width))x\(Int(screen.bounds.height)) pt screen"
            }
        } else {
            line += ", not on screen yet"
        }
        var wrong: [String] = []
        for i in keys.indices {
            let middle = CGPoint(x: keys[i].visual.midX, y: keys[i].visual.midY)
            let holder = owner(of: middle)
            if holder != i { wrong.append("\(diagName(i)) drawn over \(diagName(holder))'s touch area") }
        }
        if wrong.isEmpty {
            diag(line + "; every key's touch area matches where it's drawn", problem: false)
        } else if !config.keyWeights.isEmpty {
            // Touch areas warp and drawn keys don't, so a key's middle can sit in a neighbour's grown touch area
            // (only with growth past double, more than the 90% the setting allows).
            diag(line + "; touch areas warped: " + wrong.joined(separator: ", "), problem: false)
        } else {
            diag(line + "; MISMATCH: " + wrong.joined(separator: ", "), problem: true)
        }
    }

    /// Tints each key's glass from the theme. Only touches a key whose tint or corner changed, so typing stays
    /// smooth and glass never re-appears mid-typing.
    private func refreshGlass() {
        // Never animated: a glass effect set inside an animation fades in, and glass that starts faded out
        // can stay invisible on iOS 26.1 and later.
        UIView.performWithoutAnimation { applyGlass() }
    }

    private func applyGlass() {
        if glassContainer.frame != bounds {
            glassContainer.frame = bounds
            glassContainer.layoutIfNeeded()
        }
        if glassContainer.isHidden != !Theme.glass { glassContainer.isHidden = !Theme.glass }
        // Wait until the grid is in a window with real dimensions before installing UIGlassEffect:
        // creating glass at 0x0 or while detached leaves UIKit's container clipped or invisible.
        guard Theme.glass, window != nil, bounds.width > 1, bounds.height > 1 else { return }
        // Goo melting: glass closer than this to its neighbour runs into it. Below the gap between keys, so only
        // a swelling key's glass, which reaches into the gap, melts. Off, nothing melts (as always before).
        let spacing: CGFloat = config.gooMelt ? config.keyGap * 0.8 : 0
        let previousSize = glassContainerSize
        let sizeChanged = abs(bounds.width - previousSize.width) > 0.5
            || abs(bounds.height - previousSize.height) > 0.5
        // Glass built for another size: none of it is kept (see rebuildGlass).
        if sizeChanged, previousSize.width > 1, previousSize.height > 1 { rebuildGlass(spacing: spacing) }
        if spacing != glassSpacing || sizeChanged {
            glassSpacing = spacing
            glassContainerSize = bounds.size
            let containerEffect = UIGlassContainerEffect()
            containerEffect.spacing = spacing
            glassContainer.effect = containerEffect
            glassContainer.setNeedsLayout()
            glassContainer.layoutIfNeeded()
        }
        let radius = Double(Theme.keyCorner)
        if glassTints.count != keys.count { glassTints = Array(repeating: nil, count: keys.count); glassRadius = -1 }
        let cornersChanged = radius != glassRadius
        glassRadius = radius
        if glassCorners.count < keys.count {
            glassCorners += Array(repeating: -1, count: keys.count - glassCorners.count)
        } else if glassCorners.count > keys.count {
            glassCorners.removeLast(glassCorners.count - keys.count)
        }
        for (i, key) in keys.enumerated() {
            let tint = glassTint(for: key.spec.kind)
            if key.glass.effect == nil || !Self.same(glassTints[i], tint) {
                let effect = UIGlassEffect(style: .regular)
                effect.tintColor = tint
                key.glass.effect = effect
                glassTints[i] = tint
            }
            let corner = key.corner.map { Double($0) } ?? radius
            if cornersChanged || glassCorners[i] != corner {
                key.glass.cornerConfiguration = .corners(radius: .fixed(corner))
                glassCorners[i] = corner
            }
        }
    }

    private static func same(_ a: UIColor?, _ b: UIColor?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?):
            // Compared by value: two colours made the same way aren't always isEqual (colour spaces), and a
            // false "changed" re-sets the glass, which makes it fade out and back in.
            if a.isEqual(b) { return true }
            var x: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            var y: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            guard a.getRed(&x.0, green: &x.1, blue: &x.2, alpha: &x.3),
                  b.getRed(&y.0, green: &y.1, blue: &y.2, alpha: &y.3) else { return false }
            return abs(x.0 - y.0) < 0.004 && abs(x.1 - y.1) < 0.004 && abs(x.2 - y.2) < 0.004 && abs(x.3 - y.3) < 0.004
        default: return false
        }
    }

    private func glassTint(for kind: KeyKind) -> UIColor? {
        func soft(_ color: UIColor, max limit: CGFloat) -> UIColor {
            let resolved = color.resolvedColor(with: traitCollection)
            return resolved.withAlphaComponent(min(resolved.cgColor.alpha, limit))
        }
        if case .ret = kind, config.returnIsAction { return soft(Theme.action, max: 0.85) }
        if Theme.hasBackground { return soft(kind.isSpecial ? Theme.special : Theme.key, max: 0.35) }
        // System theme: Apple's key colours, lightly. Untinted glass took on whatever was behind the keyboard
        // and could all but vanish against it; a tint keeps every key visible on any backdrop.
        return kind.isSpecial ? soft(Theme.special, max: 0.45) : soft(Theme.key, max: 0.5)
    }

    var preferredHeight: CGFloat {
        config.rows.reduce(0) { $0 + ($1.isNumberRow ? config.numberRowHeight : config.rowHeight) }
            + config.bottomRowExtra - config.bottomTrim
    }

    /// The name a key goes by in calibration and the heat map, or nil for keys that aren't tuned.
    nonisolated static func calibrationName(_ kind: KeyKind) -> String? {
        switch kind {
        case .letter(let l): return l.lowercased()
        case .text(let t): return t.count <= 3 ? t.lowercased() : nil
        case .space: return "space"
        case .ret: return "return"
        case .delete: return "delete"
        case .shift: return "shift"
        case .layer(let layer):
            switch layer {
            case .letters: return "abc"
            case .moreSymbols: return "#+="
            case .symbols, .numberPad: return "123"
            }
        case .t9(let digit): return "t9-\(digit)"
        case .globe, .language, .t9Next: return nil
        }
    }

    /// `landing`: the finger just came down here (only then may the top edge of the space bar go to a letter).
    /// The key whose touch area holds `point`. Letters' touch areas grow and shrink from their middles, so they
    /// can overlap each other: there the letter that grew more takes it, and at equal size the one whose middle
    /// is nearer. A letter never takes from any other key (space, shift, delete, a digit): those keep their
    /// touch areas as drawn. Where a letter shrank and no neighbour grew over the space it gave up, that space
    /// goes to the nearest letter. Nil past every touch area.
    private func owner(of point: CGPoint) -> Int? {
        var best: Int?
        for i in keys.indices where keys[i].hit.contains(point) {
            guard Self.warps(keys[i].spec.kind) else { return i }
            if let b = best {
                if keys[i].weight > keys[b].weight
                    || (keys[i].weight == keys[b].weight && middleDistance(point, i) < middleDistance(point, b)) { best = i }
            } else {
                best = i
            }
        }
        if let best { return best }
        guard keys.contains(where: { Self.warps($0.spec.kind) && $0.area.contains(point) }) else { return nil }
        return keys.indices.filter { Self.warps(keys[$0].spec.kind) }
            .min { distance(point, keys[$0].hit) < distance(point, keys[$1].hit) }
    }

    /// A-z letters only: the keys whose touch areas warp.
    private static func warps(_ kind: KeyKind) -> Bool {
        if case .letter(let l) = kind { return letterSlot(l) != nil }
        return false
    }

    /// How far `point` is from key `i`'s middle as drawn, in key widths and heights.
    private func middleDistance(_ point: CGPoint, _ i: Int) -> CGFloat {
        let v = keys[i].visual
        let dx = (point.x - v.midX) / max(v.width, 1), dy = (point.y - v.midY) / max(v.height, 1)
        return dx * dx + dy * dy
    }

    private func keyIndex(at point: CGPoint, landing: Bool = false) -> Int? {
        if let i = owner(of: point) {
            // A touch inside a key's own area always goes to that key. Build 33 to 39 could hand it to a
            // neighbouring space, shift, delete, return or 123 key (or from those to a letter) when the learned
            // aim pointed that way. That redirect is gone; what was learned is kept and still shows as aim dots.
            // Touch calibration: if your taps usually land a little low or to one side, read this tap as if it
            // landed where you aimed. Only ever between letter keys, never onto space, shift or a digit.
            // Touch correction off: the key drawn under the finger, always.
            guard config.touchCorrection > 0 else { return i }
            if keys[i].spec.kind == .space {
                return landing && !config.writing && config.touchCorrection >= 2 ? letterOverSpace(i, at: point) ?? i : i
            }
            guard case .letter = keys[i].spec.kind else { return i }
            // Half the learned offset, and never more than a sixth of a key, so a tap near an edge still types
            // the key it's on unless your aim is clearly off.
            let full = TouchCalibration.shared.overallOffset()
            let aim = (dx: min(max(full.dx / 2, -1.0 / 6), 1.0 / 6), dy: min(max(full.dy / 2, -1.0 / 6), 1.0 / 6))
            guard aim.dx != 0 || aim.dy != 0 else { return likelier(than: i, at: point) }
            let moved = CGPoint(x: point.x - CGFloat(aim.dx) * unit, y: point.y - CGFloat(aim.dy) * max(config.rowHeight, 1))
            if let j = owner(of: moved), case .letter = keys[j].spec.kind {
                return likelier(than: j, at: point)
            }
            return likelier(than: i, at: point)
        }
        // Below the last row or past an edge: the nearest key.
        return keys.indices.min { distance(point, keys[$0].hit) < distance(point, keys[$1].hit) }
    }

    /// When `keyIndex` last handed a tap from the letter under it to a likelier neighbour: that letter (diagnostics).
    private var likelyMovedFrom: Int?

    /// Likely letters reach past their edges. A tap on the outer edge of letter key `k` goes to the neighbouring
    /// letter instead when the words that start with what you've typed so far make that letter far likelier
    /// next ("qi" with the finger on i's left edge: u). The middle of every key always types that key: a
    /// neighbour reaches at most about a fifth of a key past its edge, short of the middle 60%. Letters only,
    /// never space, shift, delete or a digit. The letter shown can still be wrong; the whole word is read again
    /// from where every finger landed when you press space.
    private func likelier(than k: Int, at point: CGPoint) -> Int {
        guard config.touchCorrection >= 2, case .letter(let l) = keys[k].spec.kind, let own = Self.letterSlot(l)
        else { return k }
        let v = keys[k].visual
        if abs(point.x - v.midX) <= v.width * 0.3, abs(point.y - v.midY) <= v.height * 0.3 { return k }
        guard let odds = host?.letterOdds(), odds.count == 26 else { return k }
        let mine = odds[own]
        var best = k
        var bestOdds = mine
        for j in keys.indices where j != k {
            guard case .letter(let m) = keys[j].spec.kind, let slot = Self.letterSlot(m) else { continue }
            // How many times likelier, in powers of ten: twice as likely is 0.3, thirty times 1.5.
            let lead = odds[slot] - mine
            guard lead > 0.3, odds[slot] > bestOdds else { continue }
            let reach = CGFloat(min(1, lead / 1.5))
            let w = keys[j].visual
            guard w.insetBy(dx: -unit * 0.22 * reach, dy: -w.height * 0.3 * reach).contains(point) else { continue }
            best = j
            bestOdds = odds[slot]
        }
        if best != k { likelyMovedFrom = k }
        return best
    }

    /// The letter keys sitting right above the space bar, each with how far across it reaches.
    private func lettersOverSpace(_ s: Int) -> [(index: Int, slot: Int, visual: CGRect)] {
        let bar = keys[s].visual
        return keys.indices.compactMap { j -> (index: Int, slot: Int, visual: CGRect)? in
            guard case .letter(let m) = keys[j].spec.kind, let slot = Self.letterSlot(m) else { return nil }
            let w = keys[j].visual
            // The row just above: its keys end a key gap above the bar, not a whole row.
            guard w.maxY <= bar.minY + 1, bar.minY - w.maxY < config.rowHeight * 0.5,
                  w.maxX > bar.minX, w.minX < bar.maxX else { return nil }
            return (index: j, slot: slot, visual: w)
        }
    }

    /// A word that isn't finished yet can't end with a space, so the letter over the space bar reaches a little way
    /// down into the bar's top edge, the same way a likely next letter reaches into its neighbour ("missi" with
    /// the thumb on the line between n and space: n). Only when that letter is clearly likelier next than the
    /// word ending here (or right after a space, where a second space would make ". "), never in the bar's lower
    /// four fifths.
    private func letterOverSpace(_ s: Int, at point: CGPoint) -> Int? {
        let bar = keys[s].visual
        guard point.y < bar.minY + bar.height * 0.2, let odds = host?.letterOdds(), odds.count == 26,
              let above = lettersOverSpace(s).first(where: { point.x >= $0.visual.minX && point.x <= $0.visual.maxX })
        else { return nil }
        let reach: CGFloat
        if let end = host?.wordEndOdds() {
            // Mid-word: how many times likelier the letter is than the word ending here, in powers of ten.
            let lead = odds[above.slot] - end
            guard lead > 0.3 else { return nil }
            reach = CGFloat(min(1, lead / 1.5))
        } else if host?.followsSpace() == true {
            // Just after a space, a second space would turn it into ". " and the letter would be lost:
            // the edge of the bar right under a letter is the first letter of the next word.
            reach = 1
        } else {
            return nil
        }
        guard point.y <= above.visual.maxY + above.visual.height * 0.3 * reach else { return nil }
        likelyMovedFrom = s
        return above.index
    }

    /// The letter whose key is right above a space press that landed in the top half of the bar, for reading
    /// "a d" as "and" once the next word shows the space made no sense.
    private func letterUnderSpace(_ s: Int, at point: CGPoint) -> String? {
        let bar = keys[s].visual
        guard point.y < bar.midY,
              let above = lettersOverSpace(s).first(where: { point.x >= $0.visual.minX && point.x <= $0.visual.maxX }),
              case .letter(let l) = keys[above.index].spec.kind else { return nil }
        return l
    }

    /// a to z as 0 to 25, for a letter key's label.
    nonisolated static func letterSlot(_ label: String) -> Int? {
        guard label.unicodeScalars.count == 1, let a = label.lowercased().unicodeScalars.first?.value,
              a >= 97, a <= 122 else { return nil }
        return Int(a) - 97
    }

    private func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return hypot(dx, dy)
    }

    /// Width of one letter key, as last laid out (narrower when split).
    private var keyUnit: CGFloat = 32
    private var unit: CGFloat { keyUnit }

    /// Letter key centres, for the swipe decoder.
    private var letterCentres: [Character: CGPoint] {
        var result: [Character: CGPoint] = [:]
        for key in keys {
            if case .letter(let l) = key.spec.kind, let c = l.first {
                result[c] = CGPoint(x: key.visual.midX, y: key.visual.midY)
            }
        }
        return result
    }

    /// Letter keys within reach of `point`, with how far it is from each key's centre in key widths
    /// (rows count as one key apart).
    private func lettersNear(_ point: CGPoint) -> [Character: Float] {
        var result: [Character: Float] = [:]
        let rowStep = max(config.rowHeight, 1)
        for key in keys {
            guard case .letter(let l) = key.spec.kind, let c = l.lowercased().first else { continue }
            // Measured from where you really hit this key on average (touch calibration), not its drawn middle.
            let aim = TouchCalibration.shared.offset(for: c)
            let dx = (point.x - key.visual.midX) / max(unit, 1) - CGFloat(aim.dx)
            let dy = (point.y - key.visual.midY) / rowStep - CGFloat(aim.dy)
            let d = Float(hypot(dx, dy))
            if d < 1.8 { result[c] = min(result[c] ?? .infinity, d) }
        }
        return result
    }

    /// The raw offsets of `point` from each nearby letter key's drawn middle, for learning calibration.
    private func tapOffsets(_ point: CGPoint) -> [Character: CGVector] {
        var result: [Character: CGVector] = [:]
        let rowStep = max(config.rowHeight, 1)
        for key in keys {
            guard case .letter(let l) = key.spec.kind, let c = l.lowercased().first else { continue }
            let dx = (point.x - key.visual.midX) / max(unit, 1)
            let dy = (point.y - key.visual.midY) / rowStep
            if abs(dx) < 1.5 && abs(dy) < 1.5 { result[c] = CGVector(dx: dx, dy: dy) }
        }
        return result
    }

    // MARK: Touches

    override func touchesBegan(_ set: Set<UITouch>, with event: UIEvent?) {
        for touch in set {
            // A new finger down commits keys still held by other fingers, like Apple's keyboard.
            // That includes the space bar and return, so a space typed while the next letter goes down
            // isn't lost or typed after that letter.
            for state in touches.values where state.mode == .tap && !state.committed {
                guard let k = state.key else { continue }
                let kind = keys[k].spec.kind
                if kind.isCharacter || kind == .space || kind == .ret {
                    if config.diagnostics { state.notes.append("next finger came down first") }
                    commit(state)
                }
            }
            let point = touch.location(in: self)
            let state = TouchState(start: point)
            touches[ObjectIdentifier(touch)] = state
            Self.tally.down += 1
            // touch.timestamp is when the screen felt the finger, on the same clock as CACurrentMediaTime.
            state.lagMs = max(0, Int((CACurrentMediaTime() - touch.timestamp) * 1000))
            if state.lagMs > 50 { Self.tally.slow += 1 }
            Self.tally.maxLagMs = max(Self.tally.maxLagMs, state.lagMs)
            land(state, at: point, with: event)
        }
    }

    /// A finger has come down at `point`: finds its key and starts whatever that key does on touch (delete,
    /// shift and the globe act at once; a letter shows its popup and may arm its hold).
    /// `again`: the same press, read a second time where it jumped to (the iPhone Duo only, see `jumped`).
    private func land(_ state: TouchState, at point: CGPoint, with event: UIEvent?, again: Bool = false) {
        likelyMovedFrom = nil
        guard let k = keyIndex(at: point, landing: true) else {
            state.mode = .inert
            diag("no keys laid out yet, press dropped", problem: true)
            return
        }
        if config.writing, case .letter = keys[k].spec.kind {
            // Writing: a finger on the pad starts a stroke, read as a letter when it lifts.
            state.mode = .stroke
            state.cancelHold()
            bringSubviewToFront(trail)
            trail.begin(at: point)
            return
        }
        state.key = k
        let kind = keys[k].spec.kind
        if config.diagnostics {
            // Where the finger landed in the keys' own space, so a log shows a finger that lands on one key
            // as drawn but is read on another.
            state.notes.append("finger at x \(Int(point.x)) y \(Int(point.y)) of \(Int(bounds.width))x\(Int(bounds.height))")
            if let from = likelyMovedFrom {
                state.notes.append("likelier next letter than \(diagName(from))")
            } else if let under = owner(of: point) {
                if under != k { state.notes.append("calibration moved it from \(diagName(under))") }
            } else {
                state.notes.append("landed outside the keys, nearest is \(diagName(k))")
            }
            if touches.count > 1 { state.notes.append("\(touches.count) fingers down") }
        }
        if kind == .delete || kind == .shift || kind == .globe {
            Self.tally.pressedOnDown += 1
            diag("\(diagName(k)) on touch  lag \(state.lagMs)ms" + diagNotes(state), problem: state.lagMs > 50)
        }
        // A press read again where it jumped to (the iPhone Duo) has already clicked once.
        if !again { host?.keyDown(kind) }
        keys[k].view.setPressed(true)
        if config.heatAtFinger { stampSpot(at: point) } else { countHeat(k) }
        if let name = Self.calibrationName(kind) {
            let v = keys[k].visual
            host?.noteKeyTap(name, dx: Double((point.x - v.midX) / max(unit, 1)),
                             dy: Double((point.y - v.midY) / max(config.rowHeight, 1)),
                             isLetter: { if case .letter = kind { return true }; return false }())
        }
        host?.keyTouched(kind == .shift ? "shift" : (kind.isCharacter ? "letter" : "key"))
        switch kind {
        case .globe:
            state.mode = .globe
            host?.globe(from: self, with: event)
        case .delete:
            state.mode = .delete
            strokeDeleted()
            host?.deleteBackward(word: false)
            startRepeating(state)
        case .shift:
            state.mode = .inert
            let double = lastShiftTap.map { Date().timeIntervalSince($0) < 0.35 } ?? false
            lastShiftTap = double ? nil : Date()
            host?.shiftTapped(double: double)
        case .space:
            scheduleHold(state, after: 0.45) { [weak self] in self?.enterCursorMode(state) }
        case .letter, .text:
            showPopup(for: k)
            if !Layouts.alternates(for: kind, shifted: config.shift != .off, language: config.language).isEmpty {
                scheduleHold(state, after: 0.38) { [weak self] in self?.showAlternates(state) }
            }
        case .language:
            if config.languageChoices.count > 1 {
                scheduleHold(state, after: 0.45) { [weak self] in self?.showAlternates(state) }
            }
        case .ret, .layer, .t9, .t9Next:
            break
        }
    }

    override func touchesMoved(_ set: Set<UITouch>, with event: UIEvent?) {
        for touch in set {
            guard let state = touches[ObjectIdentifier(touch)] else { continue }
            let point = touch.location(in: self)
            if state.mode == .tap, !state.committed, let jump = jumped(state, touch, with: event) {
                reland(state, at: point, jump: jump, with: event)
                state.last = point
                continue
            }
            state.last = point
            switch state.mode {
            case .tap:
                // Already typed because another finger came down: this finger lifting changes nothing.
                guard !state.committed, let k = state.key else { continue }
                let kind = keys[k].spec.kind
                let moved = hypot(point.x - state.start.x, point.y - state.start.y)
                if case .letter = kind, config.swipeEnabled, touches.count == 1, moved > swipeStartDistance,
                   keyIndex(at: point) != k {
                    // A swipe starts only once the finger has clearly left the key it came down on, so a
                    // tap that drifts a little as it lands or lifts stays a tap.
                    enterSwipe(state, at: point)
                } else if kind == .space, abs(point.x - state.start.x) > 30 {
                    // A thumb drifts a little on a quick space tap; only a real slide moves the cursor.
                    enterCursorMode(state)
                } else if kind.isCharacter, moved > unit * 0.5, let now = keyIndex(at: point), now != k,
                          keys[now].spec.kind.isCharacter {
                    // Sliding onto a neighbour types that one instead, like Apple's keyboard. A finger that
                    // rolls a few points as it lifts near a key's edge keeps the key it came down on.
                    keys[k].view.setPressed(false)
                    if config.diagnostics { state.notes.append("slid off \(diagName(k))") }
                    state.key = now
                    keys[now].view.setPressed(true)
                    showPopup(for: now)
                    state.cancelHold()
                    if !Layouts.alternates(for: keys[now].spec.kind, shifted: config.shift != .off,
                                           language: config.language).isEmpty {
                        scheduleHold(state, after: 0.38) { [weak self] in self?.showAlternates(state) }
                    }
                }
            case .swipe:
                if let last = state.points.last, hypot(point.x - last.x, point.y - last.y) > 2 {
                    state.points.append(point)
                    trail.add(point)
                    sentenceStep(state, at: point)
                }
            case .stroke:
                if let last = state.points.last, hypot(point.x - last.x, point.y - last.y) > 1.5 {
                    state.points.append(point)
                    trail.add(point)
                }
            case .alternates:
                if alternates.select(atX: convert(point, to: alternates).x) { host?.cursorStep() }
            case .cursor:
                let step: CGFloat = 9
                let offset = Int((point.x - state.cursorAnchor) / step)
                if offset != 0 {
                    host?.moveCursor(by: offset)
                    host?.cursorStep()
                    state.cursorAnchor += CGFloat(offset) * step
                }
            case .globe:
                host?.globe(from: self, with: event)
            case .delete, .inert:
                break
            }
        }
    }

    override func touchesEnded(_ set: Set<UITouch>, with event: UIEvent?) {
        for touch in set {
            guard let state = touches.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            if state.mode == .tap, !state.committed, let jump = jumped(state, touch, with: event) {
                reland(state, at: touch.location(in: self), jump: jump, with: event)
            }
            state.cancelHold()
            state.repeatTimer?.invalidate()
            switch state.mode {
            case .tap:
                if !state.committed { commit(state) }
            case .swipe:
                trail.end()
                if state.sentenceWords > 0 {
                    // The end of a sentence swiped without lifting: the last word, unless the finger was lifted
                    // on the space bar, where the words so far are all there is.
                    if state.onSpace {
                        host?.swipeSentenceEnded()
                    } else {
                        swipeWord(state, Array(state.points[min(state.segmentStart, state.points.count - 1)...]), openEnd: false)
                    }
                } else if isFlickedTap(state) {
                    // A quick, short slide is a tap that skidded: type the key it came down on.
                    state.mode = .tap
                    if config.diagnostics { state.notes.append("skidded, read as a tap") }
                    commit(state)
                } else {
                    Self.tally.swipes += 1
                    let from = diagName(state.key)
                    let span = Int(state.points.map { hypot($0.x - state.start.x, $0.y - state.start.y) }.max() ?? 0)
                    // A slide that matches no word types the key it came down on instead of nothing.
                    var fallback: (letter: String, near: [Character: Float])?
                    if let k = state.key, keys.indices.contains(k), case .letter(let l) = keys[k].spec.kind {
                        fallback = (l, lettersNear(state.start))
                    }
                    diag("swipe from \(from), \(span)pt, \(Int((CACurrentMediaTime() - state.began) * 1000))ms", problem: false)
                    host?.swiped(state.points, decoder: SwipeDecoder(keys: letterCentres, unit: unit),
                                 openStart: false, openEnd: false) { [weak self] in
                        guard let fallback else { return }
                        Self.tally.swipesNoWord += 1
                        self?.diag("swipe from \(from) matched no word, typed \(from)", problem: true, checkApp: true)
                        self?.host?.typeLetter(fallback.letter, near: fallback.near)
                    }
                }
            case .alternates:
                if let k = state.key, keys.indices.contains(k), keys[k].spec.kind == .language {
                    if let index = alternates.selectedIndex { host?.pickLanguage(at: index) }
                } else if let choice = alternates.selected {
                    diag("held \(diagName(state.key)) for accents, typed \(choice)", problem: false, checkApp: true)
                    host?.typeText(choice)
                } else {
                    diag("held \(diagName(state.key)) for accents, lifted off the list: nothing typed", problem: true)
                }
                alternates.isHidden = true
            case .stroke:
                trail.end()
                state.points.append(touch.location(in: self))
                finishStroke(state.points)
            case .globe:
                host?.globe(from: self, with: event)
            case .cursor:
                UIView.animate(withDuration: 0.15) { self.keys.forEach { $0.view.alpha = 1 } }
                diag("space became a cursor slide (\(Int(abs((touch.location(in: self).x) - state.start.x)))pt): no space typed",
                     problem: true)
            case .delete, .inert:
                break
            }
            if let k = state.key { keys[k].view.setPressed(false) }
            if touches.values.allSatisfy({ $0.mode != .tap }) { popup.isHidden = true }
        }
    }

    /// The iPhone Duo only (no other iPhone is touched by this). How far this press's position jumped between
    /// two samples in a row, when that is farther than a key's width, and nil otherwise.
    ///
    /// On the open Duo, upright after a turn, one press on backspace typed "NL": the only way these keys type
    /// those capitals is the word list's "NL" as a swiped word, which takes a slide that starts by N and ends
    /// by L. L is the letter nearest backspace, and N sits about one sideways-minus-upright width (146 pt) to
    /// its left. So the press was handed to the keys by N, and its next sample was on backspace, where the
    /// finger was. A finger can't cross a key between two samples (they come 8 to 17 ms apart), so a jump that
    /// far is the same press reported in the wrong place first. Why iOS reports it there isn't known.
    ///
    /// The first sample since the last one these keys saw is the one compared, so samples that arrive late
    /// and bundled (a busy moment) still count one by one and a real, fast slide is left alone.
    private func jumped(_ state: TouchState, _ touch: UITouch, with event: UIEvent?) -> CGFloat? {
        guard DuoScreen.isDuo else { return nil }
        let next = (event?.coalescedTouches(for: touch)?.first ?? touch).location(in: self)
        let jump = hypot(next.x - state.last.x, next.y - state.last.y)
        return jump > max(unit, 44) ? jump : nil
    }

    /// The iPhone Duo only: a press that jumped (see `jumped`) is read again where it jumped to, as if it had
    /// come down there. What it had started on the key it was first read on (the pressed look, the popup, a
    /// pending hold) is dropped, and nothing was typed for it yet.
    private func reland(_ state: TouchState, at point: CGPoint, jump: CGFloat, with event: UIEvent?) {
        state.cancelHold()
        if let k = state.key, keys.indices.contains(k) { keys[k].view.setPressed(false) }
        popup.isHidden = true
        if config.diagnostics {
            state.notes.append("jumped \(Int(jump))pt between two samples from \(diagName(state.key)), read again where it went")
        }
        state.key = nil
        state.start = point
        state.last = point
        state.points = [point]
        land(state, at: point, with: event, again: true)
    }

    override func touchesCancelled(_ set: Set<UITouch>, with event: UIEvent?) {
        for touch in set {
            guard let state = touches.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            if state.mode == .globe { host?.globe(from: self, with: event) }
            // A stroke iOS took back part way is dropped, not read: half a letter reads as the wrong one.
            if state.mode == .stroke { diag("iOS took back a stroke part way: nothing typed", problem: true); continue }
            // iOS takes a touch back for its own gestures (the bottom edge, the sides). A press on a letter,
            // space or return that hadn't become a slide or an accent pick was still a press on that key, so it
            // types. Builds 34 to 40 only kept ones shorter than 0.4 s, and never return.
            if state.mode == .tap, !state.committed, let k = state.key, keys.indices.contains(k),
               keys[k].spec.kind == .space || keys[k].spec.kind == .ret || keys[k].spec.kind.isCharacter {
                Self.tally.iosCancelledKept += 1
                if config.diagnostics { state.notes.append("iOS took it back, typed anyway") }
                commit(state)
                keys[k].view.setPressed(false)
                continue
            }
            if state.mode != .inert, !state.committed {
                Self.tally.iosCancelledLost += 1
                diag("iOS took back \(diagName(state.key)) mid-\(state.mode): LOST", problem: true)
            }
            end(state)
        }
        popup.isHidden = true
        alternates.isHidden = true
        trail.end()
    }

    private func cancelAllTouches() {
        touches.values.forEach(end)
        touches = [:]
        popup.isHidden = true
        alternates.isHidden = true
        trail.cancel()
    }

    private func end(_ state: TouchState) {
        if state.mode == .cursor { keys.forEach { $0.view.alpha = 1 } }
        state.cancelHold()
        state.repeatTimer?.invalidate()
        if let k = state.key, keys.indices.contains(k) { keys[k].view.setPressed(false) }
    }

    private func commit(_ state: TouchState) {
        state.committed = true
        lastStroke = nil
        rejectedStroke = nil
        guard let k = state.key else { return }
        Self.tally.typed += 1
        keys[k].view.setPressed(false)
        popup.isHidden = true
        state.cancelHold()
        let handled = CACurrentMediaTime()
        defer { if config.diagnostics { diagCommit(state, k, handled) } }
        switch keys[k].spec.kind {
        case .letter(let l):
            host?.noteTap(tapOffsets(state.start))
            host?.typeLetter(l, near: lettersNear(state.start))
        case .text(let t):
            // The period sits right under a letter (m on most layouts): a press on its top half may be that letter.
            if t == "." { host?.notePeriodUnder(letterUnderSpace(k, at: state.start)) }
            host?.typeText(t)
        case .space:
            // Where the space landed only mends a split word once the next word shows it ("a d" -> "and", "poi t"
            // -> "point"); the space itself always types. So it's noted at every touch-correction strength.
            host?.noteSpaceUnder(letterUnderSpace(k, at: state.start))
            host?.typeSpace()
            refreshAim()
        case .ret: host?.typeReturn(); refreshAim()
        case .layer(let layer): host?.switchLayer(layer)
        case .language: host?.nextLanguage()
        case .t9(let digit): host?.t9Key(digit)
        case .t9Next: host?.t9Next()
        default: break
        }
    }

    // MARK: Diagnostics

    private func diag(_ line: @autoclosure () -> String, problem: Bool, checkApp: Bool = false) {
        guard config.diagnostics else { return }
        host?.diagnostic(line(), problem: problem, tally: Self.tally, checkApp: checkApp)
    }

    private func diagNotes(_ state: TouchState) -> String {
        state.notes.isEmpty ? "" : "  (" + state.notes.joined(separator: ", ") + ")"
    }

    /// One line for a press that typed: the key, how late it reached the keys, how long the finger was down,
    /// where it landed from the key's middle (keys across, rows down) and how long typing it took.
    private func diagCommit(_ state: TouchState, _ k: Int, _ handled: CFTimeInterval) {
        let now = CACurrentMediaTime()
        let v = keys[k].visual
        let dx = (state.start.x - v.midX) / max(unit, 1)
        let dy = (state.start.y - v.midY) / max(config.rowHeight, 1)
        let held = Int((handled - state.began) * 1000) + state.lagMs
        let took = Int((now - handled) * 1000)
        var line = "\(diagName(k))  lag \(state.lagMs)ms  held \(held)ms  off \(String(format: "%+.2f,%+.2f", dx, dy))"
        if took > 8 { line += "  took \(took)ms" }
        // Measured against this key's own size: the space bar is about five letters wide, so a tap one letter
        // right of its centre is well inside it (build 42 to 45 measured every key against one letter).
        let edge = abs(state.start.x - v.midX) > v.width * 0.42 || abs(state.start.y - v.midY) > v.height * 0.42
        if edge { state.notes.append("near the edge") }
        diag(line + diagNotes(state), problem: state.lagMs > 50 || took > 30 || state.notes.contains { $0.hasPrefix("calibration") || $0.hasPrefix("landed outside") || $0.hasPrefix("iOS") },
             checkApp: true)
    }

    private func diagName(_ k: Int?) -> String {
        guard let k, keys.indices.contains(k) else { return "nothing" }
        switch keys[k].spec.kind {
        case .letter(let l): return l
        case .text(let t): return t
        case .space: return "space"
        case .ret: return "return"
        case .delete: return "delete"
        case .shift: return "shift"
        case .globe: return "globe"
        case .layer: return "layer key"
        case .language: return "language key"
        case .t9(let d): return "keypad \(d)"
        case .t9Next: return "keypad next"
        }
    }

    // MARK: Hold, repeat, swipe, cursor

    private func scheduleHold(_ state: TouchState, after delay: TimeInterval, _ action: @escaping () -> Void) {
        state.cancelHold()
        let item = DispatchWorkItem { MainActor.assumeIsolated { action() } }
        state.hold = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func startRepeating(_ state: TouchState) {
        scheduleHold(state, after: 0.45) { [weak self, weak state] in
            guard let self, let state, state.mode == .delete else { return }
            state.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.085, repeats: true) { [weak self, weak state] timer in
                MainActor.assumeIsolated {
                    guard let self, let state else { timer.invalidate(); return }
                    state.repeats += 1
                    // After about a second of holding, whole words go, a little slower.
                    if state.repeats > 12 {
                        if state.repeats % 3 == 0 { self.host?.deleteBackward(word: true) }
                    } else {
                        self.host?.deleteBackward(word: false)
                    }
                }
            }
        }
    }

    /// How far a finger slides from where it landed before it becomes a swipe: 1.4 keys at the
    /// least sensitive setting down to 0.7 at the most.
    private var swipeStartDistance: CGFloat {
        let keys = 1.4 - 0.7 * CGFloat(min(1, max(0, config.swipeSensitivity)))
        return max(unit * keys, 24)
    }

    /// A slide that was over in a blink and never went far: a tap, not a word.
    private func isFlickedTap(_ state: TouchState) -> Bool {
        let quick = CACurrentMediaTime() - state.began < 0.2
        let span = state.points.map { hypot($0.x - state.start.x, $0.y - state.start.y) }.max() ?? 0
        return quick && span < unit * 1.6 && state.key != nil
    }

    private func enterSwipe(_ state: TouchState, at point: CGPoint) {
        state.cancelHold()
        state.mode = .swipe
        popup.isHidden = true
        if let k = state.key { keys[k].view.setPressed(false) }
        state.points = [state.start, point]
        bringSubviewToFront(trail)
        trail.begin(at: state.start)
        trail.add(point)
    }

    /// Sentence swipe: going down into the space bar ends the word swiped so far (it's typed right then), and
    /// coming back up out of it starts the next one, all without lifting. The finger has to go a quarter of
    /// the way into the space bar, so a swipe along the bottom letter row that dips a little stays one word.
    private func sentenceStep(_ state: TouchState, at point: CGPoint) {
        guard let s = keys.firstIndex(where: { $0.spec.kind == .space }) else { return }
        let bar = keys[s].visual
        if !state.onSpace {
            guard bar.contains(point), point.y > bar.minY + bar.height * 0.25 else { return }
            state.onSpace = true
            let end = state.points.count - 1
            let start = min(state.segmentStart, end)
            // The word so far, up to the last point before the finger reached the bar.
            var cut = end
            while cut > start, bar.contains(state.points[cut]) { cut -= 1 }
            swipeWord(state, Array(state.points[start...cut]), openEnd: true)
        } else if point.y < bar.minY {
            // Back up on the letters: the next word starts here.
            state.onSpace = false
            state.segmentStart = state.points.count - 1
            state.segmentOpenStart = true
        }
    }

    /// Types one word of a sentence swipe.
    private func swipeWord(_ state: TouchState, _ path: [CGPoint], openEnd: Bool) {
        state.sentenceWords += 1
        Self.tally.swipes += 1
        let number = state.sentenceWords
        diag("sentence swipe word \(number), \(path.count) points", problem: false)
        host?.swiped(path, decoder: SwipeDecoder(keys: letterCentres, unit: unit),
                     openStart: state.segmentOpenStart, openEnd: openEnd) { [weak self] in
            Self.tally.swipesNoWord += 1
            self?.diag("sentence swipe word \(number) matched no word, nothing typed", problem: true)
        }
    }

    private func enterCursorMode(_ state: TouchState) {
        guard state.mode == .tap else { return }
        state.cancelHold()
        state.mode = .cursor
        Self.tally.spaceSlides += 1
        state.cursorAnchor = state.start.x
        host?.cursorStep()
        // Trackpad: the keys go blank while you slide, like Apple's keyboard.
        UIView.animate(withDuration: 0.15) { self.keys.forEach { $0.view.alpha = 0.25 } }
    }

    // MARK: Writing

    /// A stroke on the writing pad has ended: type what it was read as.
    private func finishStroke(_ points: [CGPoint]) {
        guard let read = StrokeRecognizer.shared.recognise(points), let best = read.matches.first else {
            diag("a dot on the writing pad: nothing typed", problem: false)
            return
        }
        switch best.symbol {
        case .space:
            lastStroke = nil
            rejectedStroke = nil
            host?.keyDown(.space)
            host?.noteSpaceUnder(nil)
            host?.typeSpace()
        case .delete:
            host?.keyDown(.delete)
            strokeDeleted()
            host?.deleteBackward(word: false)
        case .letter(let l):
            // A letter written right after deleting a misread one: the misread stroke was this letter.
            if let rejected = rejectedStroke { StrokeRecognizer.shared.learn(rejected, as: best.symbol) }
            rejectedStroke = nil
            lastStroke = (read.shape, best.symbol)
            // The next likeliest letters go with it, nearer the closer they were, so autocorrect can still mend a
            // misread letter from the rest of the word, the way it does for a tap between two keys.
            var near: [Character: Float] = [:]
            for match in read.matches.prefix(4) {
                guard case .letter(let other) = match.symbol, let c = other.first else { continue }
                let d = Float((match.distance - best.distance) * 10)
                if d < 1.8 { near[c] = d }
            }
            host?.keyDown(.letter(l))
            host?.noteTap([:])
            host?.typeLetter(l, near: near)
        }
        if config.diagnostics {
            let others = read.matches.dropFirst().prefix(2)
                .map { "\($0.symbol.key) \(String(format: "%.2f", $0.distance))" }.joined(separator: ", ")
            diag("wrote \(best.symbol.key) \(String(format: "%.2f", best.distance))  next: \(others)", problem: false,
                 checkApp: true)
        }
    }

    /// Delete right after a written letter: that stroke was misread, and the letter written next is what it was.
    private func strokeDeleted() {
        if let last = lastStroke, case .letter = last.symbol { rejectedStroke = last.shape } else { rejectedStroke = nil }
        lastStroke = nil
    }

    // MARK: Popups

    private func showPopup(for k: Int) {
        guard keys[k].spec.kind.isCharacter else { popup.isHidden = true; return }
        let text = keys[k].view.title
        let key = keys[k].visual
        let width = max(key.width + 12, 44)
        let height = key.height * 1.15
        var x = key.midX - width / 2
        x = min(max(0, x), bounds.width - width)
        popup.frame = CGRect(x: x, y: key.minY - height - 4, width: width, height: height)
        popup.show(text)
    }

    private func showAlternates(_ state: TouchState) {
        guard state.mode == .tap, let k = state.key else { return }
        let isLanguage = keys[k].spec.kind == .language
        var options = isLanguage ? config.languageChoices
            : Layouts.alternates(for: keys[k].spec.kind, shifted: config.shift != .off, language: config.language)
        guard !options.isEmpty else { return }
        state.mode = .alternates
        Self.tally.accents += 1
        popup.isHidden = true
        host?.cursorStep()
        let key = keys[k].visual
        var cell = max(key.width, 30)
        // The language list fits across the keyboard however many languages are on.
        if isLanguage { cell = max(24, min(max(key.width, 44), (bounds.width - 4) / CGFloat(options.count))) }
        let width = cell * CGFloat(options.count)
        var x = key.midX - cell / 2
        if x + width > bounds.width - 2 {
            var isPinyinLetter = false
            if case .letter = keys[k].spec.kind {
                isPinyinLetter = config.language.input == .pinyinSimplified || config.language.input == .pinyinTraditional
            }
            if isPinyinLetter, options.count > 1 {
                // Pinyin tones on a key near the right edge (u, i, o): the list opens to the left instead, the
                // tones still in order (ō ó ǒ ò) and the key's own letter last, under the finger, so letting go
                // without moving types the plain letter as it does on the keys further left.
                options = Array(options.dropFirst()) + [options[0]]
                x = max(2, key.midX + cell / 2 - width)
            } else {
                x = max(2, bounds.width - 2 - width)
            }
        }
        alternates.frame = CGRect(x: x, y: key.minY - key.height - 8, width: width, height: key.height + 4)
        alternates.show(options, cellWidth: cell)
        _ = alternates.select(atX: alternates.convert(state.start, from: self).x)
        bringSubviewToFront(alternates)
    }
}

/// One key: a rounded rectangle with a thin shadow and a label or symbol.
final class KeyView: UIView {
    private let label = UILabel()
    private let icon = UIImageView()
    private var special = false
    private var action = false
    private var shiftOn = false
    private(set) var title = ""
    /// Amber VFD: the dots, and what they show.
    private let dots = VFDCanvasView()
    private var isPressed = false
    private var vfdFace = (label: "", color: VFDFrame.text, maxSize: 2)
    /// Live heat map fill and calibration dot, drawn under the label.
    private let heatLayer = CALayer()
    private let aimLayer = CALayer()

    override var frame: CGRect {
        didSet { if Theme.vfd && frame != oldValue { renderVFD() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        dots.isHidden = true
        addSubview(dots)
        layer.cornerRadius = Theme.keyCorner
        layer.cornerCurve = .continuous
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 0
        layer.shadowOpacity = 1
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        icon.contentMode = .center
        heatLayer.cornerCurve = .continuous
        heatLayer.isHidden = true
        layer.addSublayer(heatLayer)
        aimLayer.bounds = CGRect(x: 0, y: 0, width: 7, height: 7)
        aimLayer.cornerRadius = 3.5
        aimLayer.borderWidth = 1
        aimLayer.isHidden = true
        layer.addSublayer(aimLayer)
        addSubview(label)
        addSubview(icon)
    }

    func setHeat(_ color: CGColor?) {
        let hidden = color == nil
        if heatLayer.isHidden != hidden { heatLayer.isHidden = hidden }
        if let color, heatLayer.backgroundColor !== color { heatLayer.backgroundColor = color }
    }

    func setAim(_ point: CGPoint?, color: UIColor = .white) {
        guard let point else { aimLayer.isHidden = true; return }
        aimLayer.isHidden = false
        aimLayer.position = point
        aimLayer.backgroundColor = color.withAlphaComponent(0.85).cgColor
        aimLayer.borderColor = color.withAlphaComponent(0.35).cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Goo keys: this key's own corner radius, or nil for the theme's.
    var corner: CGFloat? {
        didSet {
            guard corner != oldValue else { return }
            layer.cornerRadius = cornerSize
            heatLayer.cornerRadius = cornerSize
            refreshShadow()
        }
    }
    var cornerSize: CGFloat { corner ?? Theme.keyCorner }

    func configure(kind: KeyKind, config: KeyGridView.Config, numberRow: Bool) {
        layer.cornerRadius = cornerSize
        layer.shadowOpacity = Theme.keyBorders && !Theme.glass ? 1 : 0
        special = kind.isSpecial
        action = false
        shiftOn = false
        label.isHidden = false
        label.numberOfLines = 1
        icon.isHidden = true
        let letterFont = Theme.font(size: numberRow ? 19 : 23)
        let smallFont = Theme.font(size: 16)
        let symbol = UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)
        func show(symbolNamed name: String) {
            label.isHidden = true
            icon.isHidden = false
            icon.image = UIImage(systemName: name, withConfiguration: symbol)
        }
        switch kind {
        case .letter(let l):
            title = config.shift == .off ? l : config.language.shifted(l)
            label.text = title
            label.font = letterFont
        case .text(let t):
            title = t
            label.text = t
            label.font = t.count > 1 ? smallFont : letterFont
        case .shift:
            shiftOn = config.shift != .off
            show(symbolNamed: config.shift == .locked ? "capslock.fill" : (config.shift == .on ? "shift.fill" : "shift"))
            accessibilityLabel = "Shift"
        case .delete:
            show(symbolNamed: "delete.left")
        case .globe:
            show(symbolNamed: "globe")
        case .space:
            title = config.spaceLabel ?? "space"
            label.text = title
            label.font = smallFont
        case .language:
            title = config.languageLabel
            label.text = title
            label.font = smallFont
            accessibilityLabel = "Next language"
        case .ret:
            action = config.returnIsAction
            if let text = config.returnLabel {
                title = text
                label.text = text
                label.font = smallFont
            } else {
                show(symbolNamed: "return")
            }
        case .t9(let digit):
            let letters = T9.letters[digit] ?? ""
            title = digit == 1 ? "1 .,?!" : "\(digit) \(letters)"
            let text = NSMutableAttributedString(string: "\(digit)", attributes: [.font: Theme.font(size: 20)])
            text.append(NSAttributedString(string: "\n" + (digit == 1 ? ".,?!" : letters.uppercased()),
                                           attributes: [.font: Theme.font(size: 11)]))
            label.numberOfLines = 2
            label.attributedText = text
            accessibilityLabel = title
        case .t9Next:
            show(symbolNamed: "arrow.triangle.2.circlepath")
            accessibilityLabel = "Next word"
        case .layer(let layer):
            switch layer {
            case .letters: title = "ABC"
            case .symbols: title = "123"
            case .moreSymbols: title = "#+="
            case .numberPad: title = "123"
            }
            label.text = title
            label.font = smallFont
        }
        if Theme.vfd {
            label.isHidden = true
            icon.isHidden = true
            dots.isHidden = false
            dots.colors = Theme.vfdColors
            layer.cornerRadius = 0
            layer.shadowOpacity = 0
            vfdFace = Self.face(kind: kind, title: title, config: config)
        } else {
            dots.isHidden = true
            dots.frameData = nil
        }
        setPressed(false)
    }

    /// The label, colour and largest text size a key shows on the VFD panel.
    private static func face(kind: KeyKind, title: String, config: KeyGridView.Config) -> (label: String, color: UInt8, maxSize: Int) {
        switch kind {
        case .letter: return (title.uppercased(), VFDFrame.text, 2)
        case .text(let t): return (t.uppercased(), VFDFrame.text, t.count > 1 ? 1 : 2)
        case .shift: return (config.shift == .locked ? "⇪" : "⇧", VFDFrame.highlight, 2)
        case .delete: return ("⌫", VFDFrame.highlight, 2)
        case .globe: return ("◎", VFDFrame.highlight, 2)
        case .space: return (title.uppercased(), VFDFrame.dim, 1)
        case .language: return (title.uppercased(), VFDFrame.highlight, 1)
        case .ret:
            if let text = config.returnLabel { return (text.uppercased(), VFDFrame.highlight, 1) }
            return ("⏎", VFDFrame.highlight, 2)
        case .layer: return (title.uppercased(), VFDFrame.highlight, 1)
        case .t9: return (title.uppercased(), VFDFrame.text, 1)
        case .t9Next: return ("⟳", VFDFrame.highlight, 2)
        }
    }

    /// Lights the dots this key covers. Cells are counted from the grid's top-left, so every key
    /// lines up with the unlit dots behind it.
    private func renderVFD() {
        guard Theme.vfd, !dots.isHidden else { return }
        let cells = VFDCanvasView.cells(in: frame, scale: VFD.scale(traitCollection))
        // The return key with an action and shift while on are lit; pressing flips a key.
        let inverted = (action || shiftOn) != isPressed
        dots.origin = cells.origin
        dots.frameData = VFDFrame.key(cols: cells.cols, rows: cells.rows, label: vfdFace.label,
                                      maxSize: vfdFace.maxSize, color: vfdFace.color, inverted: inverted)
    }

    func setPressed(_ pressed: Bool) {
        isPressed = pressed
        if Theme.vfd {
            backgroundColor = .clear
            renderVFD()
            return
        }
        let base: UIColor
        if action { base = Theme.action }
        else if shiftOn { base = Theme.key }
        else { base = special ? Theme.special : Theme.key }
        let pressedColor: UIColor = action ? Theme.action.withAlphaComponent(0.7) : (special || shiftOn ? Theme.key : Theme.special)
        if Theme.glass {
            // The glass behind the key is the key; pressing lightens it.
            backgroundColor = pressed ? Theme.label.withAlphaComponent(0.18) : .clear
        } else if Theme.keyBorders || action || shiftOn {
            backgroundColor = pressed ? pressedColor : base
        } else {
            // Borderless: no key shapes, only a soft highlight under the finger.
            backgroundColor = pressed ? Theme.special : .clear
        }
        let text: UIColor = action ? Theme.actionLabel : Theme.label
        label.textColor = text
        icon.tintColor = text
        if Theme.glow {
            // A soft glow in the letter colour while the key is held.
            layer.shadowColor = (pressed ? Theme.label : Theme.keyShadow).resolvedColor(with: traitCollection).cgColor
            layer.shadowRadius = pressed ? 9 : 0
            layer.shadowOffset = pressed ? .zero : CGSize(width: 0, height: 1)
            layer.shadowOpacity = pressed ? 0.9 : (Theme.keyBorders && !Theme.glass ? 1 : 0)
        }
    }

    func refreshShadow() {
        guard !(Theme.glow && layer.shadowRadius > 0), !Theme.vfd else { return }
        layer.shadowColor = Theme.keyShadow.resolvedColor(with: traitCollection).cgColor
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: cornerSize).cgPath
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: 2, dy: 0)
        icon.frame = bounds
        heatLayer.frame = bounds
        heatLayer.cornerRadius = cornerSize
        dots.frame = bounds
        renderVFD()
        refreshShadow()
    }
}

/// The enlarged letter shown above a key while it's held.
final class KeyPopupView: UIView {
    private let label = UILabel()
    private let dots = VFDCanvasView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        dots.drawUnlit = true
        dots.isHidden = true
        addSubview(dots)
        backgroundColor = Theme.key
        layer.cornerRadius = 9
        layer.cornerCurve = .continuous
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 2
        layer.shadowOpacity = 0.35
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 32)
        label.textColor = Theme.label
        label.adjustsFontSizeToFitWidth = true
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ text: String) {
        label.text = text
        if Theme.vfd {
            // A lit outline around the letter, three times the size, on the same dot grid.
            let cells = VFDCanvasView.cells(in: frame, scale: VFD.scale(traitCollection))
            let face = text.uppercased()
            let (fitted, size) = VFDFrame.fit(face, w: cells.cols, h: cells.rows, maxSize: 3, margin: 3)
            var dotsFrame = VFDFrame(cols: cells.cols, rows: cells.rows)
            dotsFrame.box(0, 0, cells.cols, cells.rows, VFDFrame.highlight)
            dotsFrame.centered(fitted, 0, 0, cells.cols, cells.rows, size: size, VFDFrame.text)
            dots.colors = Theme.vfdColors
            dots.origin = cells.origin
            dots.frameData = dotsFrame
            dots.frame = bounds
            dots.setNeedsDisplay()
        }
        isHidden = false
        superview?.bringSubviewToFront(self)
    }

    func refreshShadow() { layer.shadowColor = Theme.keyShadow.resolvedColor(with: traitCollection).cgColor }

    func applyTheme() {
        backgroundColor = Theme.vfd ? .black : Theme.key
        label.textColor = Theme.label
        label.font = Theme.font(size: 32)
        label.isHidden = Theme.vfd
        dots.isHidden = !Theme.vfd
        layer.cornerRadius = Theme.vfd ? 0 : 9
        layer.shadowOpacity = Theme.vfd ? 0 : 0.35
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: 4, dy: 2)
        dots.frame = bounds
    }
}

/// The row of accented letters or extra symbols shown on a long press. Slide to pick, lift to type.
final class AlternatesView: UIView {
    private var labels: [UILabel] = []
    private var options: [String] = []
    private var cell: CGFloat = 30
    private(set) var selectedIndex: Int?

    var selected: String? { selectedIndex.map { options[$0] } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = Theme.key
        layer.cornerRadius = 9
        layer.cornerCurve = .continuous
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 3
        layer.shadowOpacity = 0.4
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ options: [String], cellWidth: CGFloat) {
        self.options = options
        cell = cellWidth
        labels.forEach { $0.removeFromSuperview() }
        labels = options.enumerated().map { index, text in
            let label = UILabel()
            label.text = text
            label.textAlignment = .center
            label.font = Theme.font(size: 24)
            label.textColor = Theme.label
            label.layer.cornerRadius = Theme.vfd ? 0 : 7
            label.layer.cornerCurve = .continuous
            label.clipsToBounds = true
            label.frame = CGRect(x: CGFloat(index) * cellWidth + 2, y: 3, width: cellWidth - 4, height: bounds.height - 6)
            addSubview(label)
            return label
        }
        selectedIndex = nil
        isHidden = false
    }

    /// Highlights the choice under `x`; returns true when the choice changed.
    func select(atX x: CGFloat) -> Bool {
        guard !options.isEmpty else { return false }
        let index = min(max(0, Int(x / cell)), options.count - 1)
        guard index != selectedIndex else { return false }
        selectedIndex = index
        for (i, label) in labels.enumerated() {
            label.backgroundColor = i == index ? Theme.action : .clear
            label.textColor = i == index ? Theme.actionLabel : Theme.label
        }
        return true
    }

    func applyTheme() {
        backgroundColor = Theme.vfd ? .black : Theme.key
        layer.cornerRadius = Theme.vfd ? 0 : 9
        layer.borderWidth = Theme.vfd ? 1 : 0
        layer.borderColor = Theme.vfd ? Theme.action.cgColor : nil
        layer.shadowOpacity = Theme.vfd ? 0 : 0.4
    }

    func refreshShadow() { layer.shadowColor = Theme.keyShadow.resolvedColor(with: traitCollection).cgColor }
}

/// Holds the key grid weakly for the heat display link, which would otherwise keep it alive.
private final class HeatTicker: NSObject {
    weak var grid: KeyGridView?
    init(_ grid: KeyGridView) { self.grid = grid }
    @MainActor @objc func tick(_ link: CADisplayLink) {
        guard let grid else { link.invalidate(); return }
        grid.heatTick(link.timestamp)
    }
}
