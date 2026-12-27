import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Your own stickers and GIFs, from Photos or Files, kept on this iPhone in the App Group. In the keyboard,
/// the smiley shows them; a tap copies one to paste, since iOS only lets a keyboard type text.
struct StickersScreen: View {
    @State private var stickers: [Sticker] = []
    @State private var picked: [PhotosPickerItem] = []
    @State private var choosingFiles = false
    @State private var working = false
    @State private var problem: String?
    @State private var gifSearch = Prefs.gifSearchOn
    @State private var giphyKey = Prefs.giphyKey

    private let columns = [GridItem(.adaptive(minimum: 76), spacing: 10)]

    var body: some View {
        Form {
            Section {
                PhotosPicker(selection: $picked, maxSelectionCount: 20, matching: .images, preferredItemEncoding: .current) {
                    Label("Add from Photos", systemImage: "photo.on.rectangle")
                }
                .disabled(working)
                Button {
                    choosingFiles = true
                } label: {
                    Label("Add from Files", systemImage: "folder")
                }
                .disabled(working)
                if working {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Adding").foregroundStyle(.secondary)
                    }
                }
                if let problem {
                    Text(problem).font(.footnote).foregroundStyle(.red)
                }
            } header: {
                Text("Add")
            } footer: {
                Text("Pictures and animated GIFs. Animated PNG and WebP are turned into GIFs. Kept on this iPhone only. In the keyboard, tap the smiley, then Stickers or GIFs, and tap one to copy it, then paste it into your message. iOS doesn't let a keyboard put a picture into a message by itself, and copying needs Allow Full Access.")
            }

            Section {
                if stickers.isEmpty {
                    Text("None yet.").foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(stickers) { sticker in
                            StickerTile(sticker: sticker)
                                .contextMenu {
                                    Button("Remove", role: .destructive) { remove(sticker) }
                                }
                        }
                    }
                    .padding(.vertical, 6)
                }
            } header: {
                Text("Yours (\(stickers.count))")
            } footer: {
                Text("Touch and hold one to remove it. GIFs also show in the keyboard's GIFs tab.")
            }

            Section {
                Toggle(isOn: $gifSearch) {
                    InfoLabel("GIF search", "When on, the keyboard can search Giphy for GIFs using your own Giphy API key. It sends the words you search for, and your key, off the phone; nothing else is sent. Off by default.")
                }
                    .onChange(of: gifSearch) { _, on in Prefs.gifSearchOn = on }
                if gifSearch {
                    TextField("Giphy API key", text: $giphyKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))
                        .onChange(of: giphyKey) { _, key in Prefs.giphyKey = key }
                }
            } header: {
                Text("GIF search")
            } footer: {
                Text("Off unless you turn it on. When on, the words you search for go to Giphy with your Giphy key, and nothing else about you (Giphy still sees your internet address, like any website). Get a free key at developers.giphy.com: make an app there and copy its API key here. Needs Allow Full Access.")
            }
        }
        .navigationTitle("Stickers and GIFs")
        .onChange(of: picked) { _, items in
            Task { await importPhotos(items) }
        }
        .fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            Task { await importFiles(result) }
        }
        .task { await reload() }
    }

    private func reload() async {
        stickers = await Task.detached(priority: .userInitiated) { StickerStore.all() }.value
    }

    private func remove(_ sticker: Sticker) {
        StickerStore.remove(sticker)
        stickers.removeAll { $0.id == sticker.id }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty, !working else { return }
        picked = []
        working = true
        problem = nil
        var failed = 0
        for item in items {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    failed += 1
                    continue
                }
                try await StickerImport.add(data)
            } catch {
                failed += 1
            }
        }
        working = false
        if failed > 0 { problem = "Couldn't add \(failed) of them." }
        await reload()
    }

    private func importFiles(_ result: Result<[URL], any Error>) async {
        switch result {
        case .failure(let error):
            problem = "Couldn't open those files: \(error.localizedDescription)"
        case .success(let urls):
            guard !urls.isEmpty, !working else { return }
            working = true
            problem = nil
            var failed = 0
            for url in urls {
                let access = url.startAccessingSecurityScopedResource()
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                let data = size <= StickerImport.maxSourceBytes ? (try? Data(contentsOf: url)) : nil
                if access { url.stopAccessingSecurityScopedResource() }
                guard let data else {
                    failed += 1
                    continue
                }
                do { try await StickerImport.add(data) } catch { failed += 1 }
            }
            working = false
            if failed > 0 { problem = "Couldn't add \(failed) of them." }
            await reload()
        }
    }
}

private struct StickerTile: View {
    var sticker: Sticker
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.secondary.opacity(0.12))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(4)
            }
            if sticker.animated {
                Text("GIF")
                    .font(.caption2.bold())
                    .padding(.horizontal, 4)
                    .background(.thinMaterial, in: Capsule())
                    .padding(4)
            }
        }
        .frame(height: 76)
        .task(id: sticker.id) {
            let url = sticker.url
            image = await Task.detached(priority: .userInitiated) { StickerStore.thumbnail(url, maxPixel: 200) }.value
        }
    }
}

/// Saves a picture as a sticker in the App Group: stills as PNG (up to 1024 pixels, transparency kept),
/// animations as GIF. A GIF under 15 MB is kept as it is; other animations are turned into a GIF of up to
/// 120 frames, made smaller until it's under 15 MB.
enum StickerImport {
    enum Failure: LocalizedError {
        case unreadable, unsaved

        var errorDescription: String? {
            switch self {
            case .unreadable: return "Couldn't read that picture."
            case .unsaved: return "Couldn't save that picture."
            }
        }
    }

    static let maxSourceBytes = 100_000_000
    static let maxGIFBytes = 15_000_000
    private static let stillMaxPixel = 1024
    private static let animatedSizes = [480, 360, 240]
    private static let maxFrames = 120

    /// Prepares and saves it off the main thread.
    static func add(_ data: Data) async throws {
        try await Task.detached(priority: .userInitiated) { try StickerImport.save(data) }.value
    }

    static func save(_ data: Data) throws {
        guard data.count <= maxSourceBytes else { throw Failure.unreadable }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { throw Failure.unreadable }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { throw Failure.unreadable }
        do {
            try FileManager.default.createDirectory(at: StickerStore.folder, withIntermediateDirectories: true)
        } catch {
            throw Failure.unsaved
        }
        let name = UUID().uuidString
        if count > 1 {
            let isGIF = (CGImageSourceGetType(source) as String?) == UTType.gif.identifier
            var gif: Data?
            if isGIF && data.count <= maxGIFBytes {
                gif = data
            } else {
                for size in animatedSizes {
                    guard let made = makeGIF(source, count: count, maxPixel: size) else { continue }
                    gif = made
                    if made.count <= maxGIFBytes { break }
                }
            }
            guard let gif, gif.count <= maxGIFBytes else { throw Failure.unsaved }
            try write(gif, to: StickerStore.folder.appendingPathComponent(name + ".gif"))
        } else {
            guard let image = frame(source, index: 0, maxPixel: stillMaxPixel), let png = pngData(image) else {
                throw Failure.unreadable
            }
            try write(png, to: StickerStore.folder.appendingPathComponent(name + ".png"))
        }
    }

    private static func write(_ data: Data, to url: URL) throws {
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw Failure.unsaved
        }
    }

    /// One frame, turned upright and shrunk while decoding.
    private static func frame(_ source: CGImageSource, index: Int, maxPixel: Int) -> CGImage? {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, index, options)
    }

    private static func pngData(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }

    /// An animated GIF from any animation ImageIO reads. Frames past `maxFrames` are spread evenly, each kept
    /// frame showing for the frames it stands in for. A frame that won't decode repeats the one before.
    private static func makeGIF(_ source: CGImageSource, count: Int, maxPixel: Int) -> Data? {
        let picks = count <= maxFrames ? Array(0..<count) : (0..<maxFrames).map { $0 * count / maxFrames }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out as CFMutableData, UTType.gif.identifier as CFString,
                                                                 picks.count, nil) else { return nil }
        let fileProperties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary
        CGImageDestinationSetProperties(destination, fileProperties)
        var previous: CGImage?
        for (k, index) in picks.enumerated() {
            let next = k + 1 < picks.count ? picks[k + 1] : count
            let span = (index..<next).reduce(0.0) { $0 + delay(source, $1) }
            let decoded: CGImage? = autoreleasepool { frame(source, index: index, maxPixel: maxPixel) }
            guard let image = decoded ?? previous else { return nil }
            previous = image
            let frameProperties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: max(span, 0.02)]] as CFDictionary
            CGImageDestinationAddImage(destination, image, frameProperties)
        }
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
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
}
