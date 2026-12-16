import CoreGraphics
import Foundation
import ImageIO
import UIKit

/// Your own background picture or GIF, shown behind the keys over any theme.
///
/// The app prepares it once (App/BackgroundImport.swift): shrunk to keyboard size, at most 48 frames,
/// each a small JPEG, under about 3 MB in all. It's saved in the App Group as
/// `theme-background/info.json` plus `frame-000.jpg`, `frame-001.jpg` and so on. The keyboard never
/// sees the original file, so it never has to decode a full-size GIF.
struct BackgroundMediaInfo: Codable, Equatable, Sendable {
    /// Seconds each frame shows. One entry for a still picture.
    var delays: [Double]
    /// Frame size in pixels.
    var width: Int
    var height: Int

    var frameCount: Int { delays.count }
    var isAnimated: Bool { delays.count > 1 }
}

enum BackgroundMedia {
    static let maxFrames = 48
    static let minDelay = 0.04
    /// Largest total of all frame files.
    static let maxBytes = 3_000_000

    static var folder: URL { Prefs.backgroundFolder }
    static var infoURL: URL { folder.appendingPathComponent("info.json") }

    static func frameName(_ index: Int) -> String { String(format: "frame-%03d.jpg", index) }

    static func info(in folder: URL = folder) -> BackgroundMediaInfo? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("info.json")) else { return nil }
        guard let info = try? JSONDecoder().decode(BackgroundMediaInfo.self, from: data), info.frameCount > 0 else { return nil }
        return info
    }

    static var exists: Bool { FileManager.default.fileExists(atPath: infoURL.path) }

    /// Deletes the picture and switches the background off.
    static func remove() {
        try? FileManager.default.removeItem(at: folder)
        Prefs.backgroundOverride = false
        Prefs.backgroundStamp = Date().timeIntervalSince1970
    }

    /// The veil laid over your picture: black under light letters, white under dark letters, so the
    /// letters always stand out whatever the picture is.
    static func veilColor(forLabel hex: String) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(hex: hex).getRed(&r, green: &g, blue: &b, alpha: &a)
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return luminance > 0.5 ? .black : .white
    }

    /// Decodes one small JPEG right away (off the drawing path), so showing it costs nothing more.
    static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        return CGImageSourceCreateImageAtIndex(source, 0, options)
    }
}

/// The prepared frames, ready to play. Holds the small JPEG files in memory (under about 3 MB) and keeps
/// only as many decoded frames as fit in `decodedBudget`; the rest are decoded one ahead on a background
/// queue while the previous one shows. Use from the main thread.
final class FrameSequence {
    let info: BackgroundMediaInfo
    /// When each frame ends, counted from the start of the loop.
    let ends: [Double]
    let duration: Double
    /// The first frame, decoded.
    let still: CGImage

    private let files: [Data]
    private var decoded: [Int: CGImage] = [:]
    private var pending: Set<Int> = []
    private let keep: Int
    private static let queue = DispatchQueue(label: "hushkeys.background-frames", qos: .utility)
    /// Decoded frames kept at once, in bytes. A 720 x 612 frame is 1.8 MB, so about four of them.
    static let decodedBudget = 7_000_000

    var count: Int { files.count }

    init?(info: BackgroundMediaInfo, files: [Data]) {
        guard !files.isEmpty, files.count == info.frameCount, let first = BackgroundMedia.decode(files[0]) else { return nil }
        self.info = info
        self.files = files
        still = first
        var total = 0.0
        ends = info.delays.map { total += max($0, BackgroundMedia.minDelay); return total }
        duration = max(total, 0.05)
        let frameBytes = max(info.width * info.height * 4, 1)
        keep = max(2, min(files.count, FrameSequence.decodedBudget / frameBytes))
        decoded[0] = first
    }

    /// Reads the prepared files from the App Group and decodes the first frame. Nil if there are none.
    static func load(from folder: URL = BackgroundMedia.folder) -> FrameSequence? {
        guard let info = BackgroundMedia.info(in: folder) else { return nil }
        var files: [Data] = []
        for i in 0..<info.frameCount {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(BackgroundMedia.frameName(i))) else { return nil }
            files.append(data)
        }
        return FrameSequence(info: info, files: files)
    }

    /// The frame to show `elapsed` seconds into the loop.
    func index(at elapsed: Double) -> Int {
        guard count > 1 else { return 0 }
        let t = elapsed.truncatingRemainder(dividingBy: duration)
        // At most 48 frames: a straight search is fine.
        return ends.firstIndex { t < $0 } ?? (count - 1)
    }

    /// The frame if it's decoded already. Asks for it, and the one after, if not.
    func image(_ index: Int) -> CGImage? {
        if let image = decoded[index] {
            prefetch((index + 1) % count)
            return image
        }
        // The frame wanted now goes on the (serial) queue first, then the one after: queued the other way
        // round, the next frame arrived first and was the first one `trim` dropped when this one landed.
        prefetch(index)
        prefetch((index + 1) % count)
        return nil
    }

    private func prefetch(_ index: Int) {
        guard decoded[index] == nil, !pending.contains(index) else { return }
        pending.insert(index)
        let data = files[index]
        Self.queue.async { [weak self] in
            let image = BackgroundMedia.decode(data)
            DispatchQueue.main.async {
                guard let self else { return }
                self.pending.remove(index)
                guard let image else { return }
                self.decoded[index] = image
                self.trim(around: index)
            }
        }
    }

    /// Drops decoded frames furthest behind `index` until `keep` remain. The first frame always stays.
    private func trim(around index: Int) {
        guard decoded.count > keep else { return }
        let behind = decoded.keys.filter { $0 != 0 }.sorted { a, b in
            (index - a + count) % count > (index - b + count) % count
        }
        for key in behind where decoded.count > keep {
            decoded[key] = nil
        }
    }
}
