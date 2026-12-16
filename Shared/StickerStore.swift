import Foundation
import ImageIO
import UIKit

/// One of your own stickers or GIFs: a PNG or GIF file in the App Group's "stickers" folder.
struct Sticker: Identifiable, Hashable, Sendable {
    let url: URL
    var id: String { url.lastPathComponent }
    /// GIFs play in Messages once pasted; everything else is saved as a still PNG.
    var animated: Bool { url.pathExtension.lowercased() == "gif" }
}

/// Your stickers and GIFs, kept on this iPhone in the App Group so the keyboard can show them. The app adds
/// and removes them; the keyboard only reads them (without Full Access it can only read the App Group).
enum StickerStore {
    static var folder: URL { Prefs.themeGroupFile("stickers") }

    /// The keyboard won't load anything bigger than this to copy it.
    static let maxPasteBytes = 20_000_000

    /// Newest first. Empty when there's no folder yet or it can't be read.
    static func all() -> [Sticker] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
                                                     options: [.skipsHiddenFiles]) else { return [] }
        var dated: [(url: URL, date: Date)] = []
        for url in urls {
            let ext = url.pathExtension.lowercased()
            guard ext == "png" || ext == "gif" else { continue }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            dated.append((url: url, date: date))
        }
        dated.sort { $0.date > $1.date }
        return dated.map { Sticker(url: $0.url) }
    }

    static func remove(_ sticker: Sticker) {
        try? FileManager.default.removeItem(at: sticker.url)
    }

    /// A small picture of the first frame, shrunk while decoding so the full image is never in memory.
    static func thumbnail(_ url: URL, maxPixel: Int) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options), CGImageSourceGetCount(source) > 0 else {
            return nil
        }
        let thumbOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixel),
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions) else { return nil }
        return UIImage(cgImage: image)
    }

    /// The file's bytes for the pasteboard, or nil when it's missing, unreadable or too big.
    static func pasteData(_ sticker: Sticker) -> Data? {
        let size = (try? sticker.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size > 0, size <= maxPasteBytes else { return nil }
        return try? Data(contentsOf: sticker.url, options: .mappedIfSafe)
    }
}

extension Prefs {
    /// GIF search through Giphy. Off unless you turn it on in the app, because it sends the words you search
    /// for (and your Giphy key) off the phone. Nothing else is sent.
    static var gifSearchOn: Bool {
        get { defaults.object(forKey: "gifSearchOn") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "gifSearchOn") }
    }

    /// Your own Giphy API key, from developers.giphy.com. Kept on this iPhone in the App Group.
    static var giphyKey: String {
        get { defaults.string(forKey: "giphyKey") ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "giphyKey") }
    }
}
