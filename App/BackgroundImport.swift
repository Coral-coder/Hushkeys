import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Prepares a picture or animated GIF (animated PNG and WebP work too) for the keyboard background, in the
/// app, where there's memory to spare. The keyboard only ever loads the small result. See `BackgroundMedia`.
///
/// - Cropped to the keyboard's shape from the middle, and never made bigger than it was.
/// - Stills up to 1290 x 1080 pixels; animations up to 720 x 604, at most 48 frames (spread evenly through
///   the animation when it has more, each kept frame showing for the frames it stands in for).
/// - Each frame's own delay is kept, but never under 0.04 seconds.
/// - Saved as JPEG frames under about 3 MB in all, lowering quality, then size, until it fits.
enum BackgroundImport {
    enum Failure: LocalizedError {
        case unreadable, unsaved

        var errorDescription: String? {
            switch self {
            case .unreadable: return "Couldn't read that picture."
            case .unsaved: return "Couldn't save that picture."
            }
        }
    }

    static let stillBox = CGSize(width: 1290, height: 1080)
    static let animatedBox = CGSize(width: 720, height: 604)

    /// Reads `data`, prepares it and saves it in the App Group in place of any earlier picture.
    /// Slow for long GIFs: call it off the main thread.
    static func prepare(_ data: Data) throws -> BackgroundMediaInfo {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { throw Failure.unreadable }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { throw Failure.unreadable }

        var frames: [CGImage] = []
        var delays: [Double] = []
        if count == 1 {
            guard let still = stillFrame(source).flatMap({ fit($0, box: stillBox) }) else { throw Failure.unreadable }
            frames = [still]
            delays = [1]
        } else {
            let picks = count <= BackgroundMedia.maxFrames
                ? Array(0..<count)
                : (0..<BackgroundMedia.maxFrames).map { $0 * count / BackgroundMedia.maxFrames }
            for (k, index) in picks.enumerated() {
                let next = k + 1 < picks.count ? picks[k + 1] : count
                let span = (index..<next).reduce(0.0) { $0 + delay(source, $1) }
                let frame: CGImage? = autoreleasepool {
                    CGImageSourceCreateImageAtIndex(source, index, nil).flatMap { fit($0, box: animatedBox) }
                }
                guard let frame else { continue }
                frames.append(frame)
                delays.append(max(span, BackgroundMedia.minDelay))
            }
            guard !frames.isEmpty else { throw Failure.unreadable }
        }

        // Fit under the size limit: lower quality first, then smaller frames.
        var files: [Data] = []
        var quality = 0.78
        var attempt = 0
        while true {
            files = frames.compactMap { jpeg($0, quality: quality) }
            guard files.count == frames.count else { throw Failure.unsaved }
            let total = files.reduce(0) { $0 + $1.count }
            if total <= BackgroundMedia.maxBytes || attempt >= 8 { break }
            attempt += 1
            if quality > 0.5 {
                quality -= 0.14
            } else {
                // Every frame must survive: fewer frames than delays makes the keyboard refuse the background,
                // and none at all would crash on frames[0] below.
                let smaller = frames.compactMap { shrink($0, by: 0.8) }
                guard smaller.count == frames.count else { throw Failure.unsaved }
                frames = smaller
            }
        }

        let info = BackgroundMediaInfo(delays: delays, width: frames[0].width, height: frames[0].height)
        try save(info: info, files: files)
        return info
    }

    // MARK: Reading

    /// A still picture turned upright and shrunk while decoding, no bigger than needed to cover `stillBox`.
    private static func stillFrame(_ source: CGImageSource) -> CGImage? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        var width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        var height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        // Orientations 5 to 8 are turned a quarter, so width and height swap once upright.
        if let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue, orientation >= 5 {
            swap(&width, &height)
        }
        var longest = max(stillBox.width, stillBox.height) * 2
        if width > 0, height > 0 {
            let scale = min(1, max(stillBox.width / width, stillBox.height / height))
            longest = max(width, height) * scale
        }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int(longest.rounded(.up))),
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    /// How long frame `index` shows. Very short or missing delays mean 0.1 seconds, as browsers do.
    private static func delay(_ source: CGImageSource, _ index: Int) -> Double {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let kinds: [(CFString, CFString, CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
            (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
        ]
        for (dictionary, unclamped, clamped) in kinds {
            guard let values = properties?[dictionary] as? [CFString: Any] else { continue }
            let seconds = (values[unclamped] as? NSNumber)?.doubleValue ?? (values[clamped] as? NSNumber)?.doubleValue
            if let seconds { return seconds < 0.011 ? 0.1 : seconds }
        }
        return 0.1
    }

    // MARK: Shaping

    /// Crops to the keyboard's shape from the middle and shrinks to `box`, never enlarging.
    /// Transparent parts become black.
    private static func fit(_ image: CGImage, box: CGSize) -> CGImage? {
        let iw = CGFloat(image.width), ih = CGFloat(image.height)
        guard iw > 0, ih > 0 else { return nil }
        let aspect = box.width / box.height
        var cw = iw, ch = iw / aspect
        if ch > ih { ch = ih; cw = ih * aspect }
        let scale = min(1, box.width / cw)
        let outW = max(1, Int((cw * scale).rounded())), outH = max(1, Int((ch * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: outW, height: outH))
        let dw = iw * scale, dh = ih * scale
        ctx.draw(image, in: CGRect(x: (CGFloat(outW) - dw) / 2, y: (CGFloat(outH) - dh) / 2, width: dw, height: dh))
        return ctx.makeImage()
    }

    private static func shrink(_ image: CGImage, by factor: CGFloat) -> CGImage? {
        let box = CGSize(width: CGFloat(image.width) * factor, height: CGFloat(image.height) * factor)
        return fit(image, box: box)
    }

    // MARK: Saving

    private static func jpeg(_ image: CGImage, quality: Double) -> Data? {
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }

    /// Writes into a fresh folder, then swaps it in, so the keyboard never reads half a picture.
    private static func save(info: BackgroundMediaInfo, files: [Data]) throws {
        let fm = FileManager.default
        let staging = Prefs.themeGroupFile("theme-background-new")
        try? fm.removeItem(at: staging)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            for (i, data) in files.enumerated() {
                try data.write(to: staging.appendingPathComponent(BackgroundMedia.frameName(i)), options: .atomic)
            }
            try JSONEncoder().encode(info).write(to: staging.appendingPathComponent("info.json"), options: .atomic)
            try? fm.removeItem(at: BackgroundMedia.folder)
            try fm.moveItem(at: staging, to: BackgroundMedia.folder)
        } catch {
            try? fm.removeItem(at: staging)
            throw Failure.unsaved
        }
        Prefs.backgroundStamp = Date().timeIntervalSince1970
        Prefs.backgroundOverride = true
    }
}
