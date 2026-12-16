import QuartzCore
import UIKit

/// The glowing comet trail that follows a swipe across the letter keys.
///
/// Newest part thickest and brightest, the tail thinning and fading as it ages (about 0.35 s), drawn through a
/// Catmull-Rom curve so it stays smooth between touch samples. It is a UIView, not a bare CALayer, so it is
/// main-actor isolated like the rest of UIKit (UIAccessibility.isReduceMotionEnabled is @MainActor) and
/// passes touches through. Give it the same frame as the view whose coordinates the points are in.
///
/// Cost per frame: four filled CAShapeLayers and one shadow layer get new paths; no images are rendered,
/// implicit animations are off, and the glow's blur uses a shadowPath so Core Animation never has to work
/// out the shape from pixels. With Reduce Motion on: no glow pulse, no tail that chases the finger (the whole
/// swipe is drawn, tapered from start to end), and lifting the finger simply fades it out.
final class SwipeTrailView: UIView {
    /// The trail's colour. A dynamic colour is resolved against this view's traits when set.
    var color: UIColor = .systemBlue { didSet { applyStyle() } }
    /// A soft glow (a blurred shadow) under the newest part of the trail.
    var glows = true { didSet { applyStyle() } }
    /// Width of the trail at the finger, in points.
    var headWidth: CGFloat = 9
    /// How long a point of the trail lasts before the tail has passed it.
    var lifetime: CFTimeInterval = 0.35

    private struct Sample {
        var point: CGPoint
        var time: CFTimeInterval
    }

    /// Layers stacked from the whole trail (bottom) to only the newest part (top), so opacity builds up
    /// towards the finger. Where each starts, as a share of the trail's age (0 is the tail, 1 the finger).
    private static let bandStarts: [CGFloat] = [0, 0.3, 0.55, 0.8]
    private static let bandOpacities: [Float] = [0.35, 0.4, 0.5, 0.8]
    /// The glow sits under the newer part only.
    private static let glowStart: CGFloat = 0.45
    private static let glowRadius: CGFloat = 6
    private static let glowOpacity: Float = 0.85

    private let bands: [CAShapeLayer]
    private let glow = CAShapeLayer()
    private var samples: [Sample] = []
    private var active = false
    private var reduceMotion = false
    private var link: CADisplayLink?

    // Scratch space reused every frame.
    private var centre: [CGPoint] = []
    /// How new each centreline point is: 0 at the tail, 1 at the finger.
    private var fresh: [CGFloat] = []
    private var left: [CGPoint] = []
    private var right: [CGPoint] = []
    private var width: [CGFloat] = []

    override init(frame: CGRect) {
        bands = Self.bandStarts.map { _ in CAShapeLayer() }
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isOpaque = false
        backgroundColor = .clear
        glow.fillColor = nil
        glow.strokeColor = nil
        glow.shadowOffset = .zero
        glow.shadowRadius = Self.glowRadius
        glow.shadowOpacity = Self.glowOpacity
        layer.addSublayer(glow)
        for (index, band) in bands.enumerated() {
            band.strokeColor = nil
            band.lineWidth = 0
            band.fillRule = .nonZero
            band.opacity = Self.bandOpacities[index]
            layer.addSublayer(band)
        }
        centre.reserveCapacity(512)
        fresh.reserveCapacity(512)
        left.reserveCapacity(512)
        right.reserveCapacity(512)
        width.reserveCapacity(512)
        applyStyle()
    }

    required init?(coder: NSCoder) {
        fatalError("SwipeTrailView is made in code")
    }

    // MARK: Following the finger

    /// A swipe starts at `point`. Clears any trail still fading from the last swipe.
    func begin(at point: CGPoint) {
        let now = CACurrentMediaTime()
        layer.removeAnimation(forKey: "fade")
        glow.removeAnimation(forKey: "pulse")
        reduceMotion = UIAccessibility.isReduceMotionEnabled
        active = true
        samples.removeAll(keepingCapacity: true)
        samples.append(Sample(point: point, time: now))
        if reduceMotion {
            stopLink()
        } else {
            startLink()
            if glows { pulse() }
        }
        redraw(now: now)
    }

    /// The finger moved to `point`.
    func add(_ point: CGPoint) {
        guard active else { return }
        let now = CACurrentMediaTime()
        if let last = samples.last, hypot(point.x - last.point.x, point.y - last.point.y) < 0.5 { return }
        samples.append(Sample(point: point, time: now))
        // The tail retracts with time anyway; this only bounds the work on a long, slow swipe.
        let cap = reduceMotion ? 320 : 160
        if samples.count > cap { samples.removeFirst(samples.count - cap) }
        // With motion, the display link draws once per frame; without, draw now.
        if reduceMotion { redraw(now: now) }
    }

    /// The finger lifted: the trail fades out.
    func end() {
        guard active else { return }
        active = false
        let now = CACurrentMediaTime()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        if reduceMotion {
            // A plain fade of the trail as drawn; it is cleared at the next begin or cancel.
            fade.duration = 0.2
        } else {
            // The comet flies on: the head starts ageing now and the tail catches it up.
            if !samples.isEmpty { samples[samples.count - 1].time = now }
            fade.duration = lifetime
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            startLink()
        }
        layer.add(fade, forKey: "fade")
    }

    /// Takes the trail away at once, with no fade.
    func cancel() {
        active = false
        stopLink()
        samples.removeAll(keepingCapacity: true)
        layer.removeAnimation(forKey: "fade")
        glow.removeAnimation(forKey: "pulse")
        clearPaths()
    }

    // MARK: Style

    private func applyStyle() {
        let resolved = color.resolvedColor(with: traitCollection).cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for band in bands { band.fillColor = resolved }
        glow.shadowColor = resolved
        glow.isHidden = !glows
        CATransaction.commit()
    }

    /// A short bloom of the glow as the swipe starts. Never with Reduce Motion.
    private func pulse() {
        let radius = CABasicAnimation(keyPath: "shadowRadius")
        radius.fromValue = Self.glowRadius * 2.4
        radius.toValue = Self.glowRadius
        let opacity = CABasicAnimation(keyPath: "shadowOpacity")
        opacity.fromValue = 1
        opacity.toValue = Self.glowOpacity
        let group = CAAnimationGroup()
        group.animations = [radius, opacity]
        group.duration = 0.28
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        glow.add(group, forKey: "pulse")
    }

    // MARK: Frame clock

    private func startLink() {
        guard link == nil else { return }
        let proxy = DisplayLinkProxy()
        proxy.target = self
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    fileprivate func tick() {
        redraw(now: CACurrentMediaTime())
    }

    // MARK: Drawing

    private func redraw(now: CFTimeInterval) {
        if !reduceMotion {
            // Drop what the tail has passed. While the finger is down its own point always stays.
            let cutoff = now - lifetime
            var drop = 0
            let keep = active ? 1 : 0
            while drop < samples.count - keep, samples[drop].time < cutoff { drop += 1 }
            if drop > 0 { samples.removeFirst(drop) }
        }
        guard !samples.isEmpty else {
            clearPaths()
            stopLink()
            layer.removeAnimation(forKey: "fade")
            return
        }
        buildCentreline(now: now)
        buildEdges()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, band) in bands.enumerated() {
            band.path = ribbon(from: Self.bandStarts[index])
        }
        glow.shadowPath = glows ? ribbon(from: Self.glowStart) : nil
        CATransaction.commit()
    }

    /// Smooth points along the trail, each with how new it is (0 at the tail, 1 at the finger).
    private func buildCentreline(now: CFTimeInterval) {
        centre.removeAll(keepingCapacity: true)
        fresh.removeAll(keepingCapacity: true)
        let count = samples.count

        func newness(_ index: Int) -> CGFloat {
            // While the finger is down, its own point is always brand new.
            if active, index == count - 1 { return 1 }
            return CGFloat(max(0, min(1, 1 - (now - samples[index].time) / lifetime)))
        }

        for i in 0..<count {
            let p1 = samples[i].point
            let u1 = newness(i)
            guard i + 1 < count else {
                centre.append(p1)
                fresh.append(u1)
                break
            }
            let p0 = samples[max(i - 1, 0)].point
            let p2 = samples[i + 1].point
            let p3 = samples[min(i + 2, count - 1)].point
            let u2 = newness(i + 1)
            let steps = max(1, min(5, Int(hypot(p2.x - p1.x, p2.y - p1.y) / 5)))
            for k in 0..<steps {
                let t = CGFloat(k) / CGFloat(steps)
                centre.append(Self.catmullRom(p0, p1, p2, p3, t))
                fresh.append(u1 + (u2 - u1) * t)
            }
        }

        if reduceMotion {
            // No ageing: taper by how far along the swipe each point is.
            var run: CGFloat = 0
            for i in centre.indices {
                if i > 0 { run += hypot(centre[i].x - centre[i - 1].x, centre[i].y - centre[i - 1].y) }
                fresh[i] = run
            }
            for i in fresh.indices { fresh[i] = run > 0 ? fresh[i] / run : 1 }
        }
    }

    /// The two edges of the ribbon, from each point's width and the direction of travel there.
    private func buildEdges() {
        left.removeAll(keepingCapacity: true)
        right.removeAll(keepingCapacity: true)
        width.removeAll(keepingCapacity: true)
        let count = centre.count
        var tangent = CGVector(dx: 1, dy: 0)
        for i in 0..<count {
            let a = centre[max(i - 1, 0)], b = centre[min(i + 1, count - 1)]
            let dx = b.x - a.x, dy = b.y - a.y
            let length = hypot(dx, dy)
            if length > 0.001 { tangent = CGVector(dx: dx / length, dy: dy / length) }
            // Thick at the finger, down to a hairline at the tail.
            let w = headWidth * (0.1 + 0.9 * pow(fresh[i], 1.4))
            let half = w / 2
            let p = centre[i]
            left.append(CGPoint(x: p.x - tangent.dy * half, y: p.y + tangent.dx * half))
            right.append(CGPoint(x: p.x + tangent.dy * half, y: p.y - tangent.dx * half))
            width.append(w)
        }
    }

    /// The ribbon from the first point at least `start` new up to the finger, with a round cap at the finger.
    private func ribbon(from start: CGFloat) -> CGPath? {
        let count = centre.count
        guard count > 0 else { return nil }
        var first = 0
        while first < count, fresh[first] < start { first += 1 }
        guard first < count else { return nil }
        let last = count - 1
        let path = CGMutablePath()
        let head = centre[last]
        let radius = width[last] / 2
        guard first < last, radius > 0 else {
            path.addEllipse(in: CGRect(x: head.x - radius, y: head.y - radius, width: radius * 2, height: radius * 2))
            return path
        }
        path.move(to: left[first])
        for i in (first + 1)...last { path.addLine(to: left[i]) }
        // Round cap: from the left edge, through the direction of travel, to the right edge.
        let leftAngle = atan2(left[last].y - head.y, left[last].x - head.x)
        let capSteps = 8
        for k in 1..<capSteps {
            let angle = leftAngle - .pi * CGFloat(k) / CGFloat(capSteps)
            path.addLine(to: CGPoint(x: head.x + radius * cos(angle), y: head.y + radius * sin(angle)))
        }
        for i in stride(from: last, through: first, by: -1) { path.addLine(to: right[i]) }
        path.closeSubpath()
        return path
    }

    private func clearPaths() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for band in bands { band.path = nil }
        glow.shadowPath = nil
        CATransaction.commit()
    }

    private static func catmullRom(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, _ t: CGFloat) -> CGPoint {
        let t2 = t * t, t3 = t2 * t
        func axis(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
            0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t2 + (3 * b - a - 3 * c + d) * t3)
        }
        return CGPoint(x: axis(p0.x, p1.x, p2.x, p3.x), y: axis(p0.y, p1.y, p2.y, p3.y))
    }
}

/// CADisplayLink keeps a strong hold on its target; this go-between holds the trail weakly, so the trail can
/// go away while a link is still running, and stops the link when it does.
@MainActor
private final class DisplayLinkProxy: NSObject {
    weak var target: SwipeTrailView?

    @objc func tick(_ link: CADisplayLink) {
        guard let target else {
            link.invalidate()
            return
        }
        target.tick()
    }
}
