import SwiftUI
import UIKit

// MARK: - Typing from the emoji section

extension KeyboardModel {
    /// Types an emoji where the cursor is. The section stays open so more can follow.
    func insertEmoji(_ emoji: String) {
        guard !emoji.isEmpty else { return }
        afterListening { [weak self] in
            guard let self, let proxy = self.proxy() else { return }
            self.feedback.keyDown(.text(""))
            self.markUndoPoint()
            proxy.insertText(emoji)
            self.clearWordState()
            self.refresh()
        }
    }

    /// The delete key in the emoji section.
    func deleteFromEmojiPanel() {
        keyDown(.delete)
        deleteBackward(word: false)
    }
}

extension Prefs {
    /// Emoji you picked in the emoji section, newest first (with the skin tone you used).
    static var emojiRecents: [String] {
        get { defaults.stringArray(forKey: "emojiRecents") ?? [] }
        set { defaults.set(Array(newValue.prefix(EmojiCatalog.recentLimit)), forKey: "emojiRecents") }
    }

    /// The skin tone last picked for each emoji that has them: plain emoji to the version you chose.
    static var emojiTones: [String: String] {
        get { (defaults.dictionary(forKey: "emojiTones") as? [String: String]) ?? [:] }
        set { defaults.set(newValue, forKey: "emojiTones") }
    }
}

// MARK: - The section

/// Emoji, your stickers and your GIFs, shown in place of the keys at the same height. Opened with the smiley
/// next to the panel arrow; ABC goes back to the keys.
struct EmojiPanel: View {
    @ObservedObject var model: KeyboardModel

    enum Pane: String, CaseIterable, Identifiable {
        case emoji = "Emoji", stickers = "Stickers", gifs = "GIFs"
        var id: String { rawValue }
    }

    @State private var pane: Pane = .emoji
    @State private var catalog: EmojiCatalog.Loaded?
    @State private var category = ""
    @State private var recents: [String] = []
    /// What the Recently used page shows: taken when you open it, so emoji don't jump under your finger.
    @State private var recentsShown: [String] = []
    @State private var tones: [String: String] = [:]
    @State private var toneChoice: EmojiItem?
    @State private var searching = false
    @State private var query = ""

    var body: some View {
        Group {
            if searching {
                searchPane
            } else {
                browse
            }
        }
        .overlay { toneOverlay }
        .clipped()
        .onAppear(perform: start)
        .task { await loadCatalog() }
    }

    private func start() {
        recents = Prefs.emojiRecents
        recentsShown = recents
        tones = Prefs.emojiTones
        if category.isEmpty { category = recents.isEmpty ? "smileys" : EmojiCatalog.recentsID }
    }

    private func loadCatalog() async {
        guard catalog == nil else { return }
        let loaded = await Task.detached(priority: .userInitiated) { EmojiCatalog.shared }.value
        catalog = loaded
        // The plainer list (no bundled file) has no "smileys" page.
        if category != EmojiCatalog.recentsID, !loaded.categories.contains(where: { $0.id == category }) {
            category = loaded.categories.first?.id ?? EmojiCatalog.recentsID
        }
    }

    // MARK: Browsing

    private var browse: some View {
        VStack(spacing: 0) {
            header
                .frame(height: 30)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
                .frame(height: 36)
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            ForEach(Pane.allCases) { item in
                Button { pane = item } label: {
                    Text(item.rawValue)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(pane == item ? Color.hkLabel : Color.hkSecondary)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(pane == item ? Color.hkKey.opacity(0.7) : Color.clear, in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 4)
            if pane == .emoji {
                Text(EmojiCatalog.title(category))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.hkSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Button { searching = true; query = "" } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.hkLabel)
                        .frame(width: 36, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(catalog == nil)
                .accessibilityLabel("Search emoji")
            }
        }
        .padding(.horizontal, 6)
    }

    @ViewBuilder
    private var content: some View {
        switch pane {
        case .emoji: emojiGrid
        case .stickers:
            StickerGrid(model: model, animatedOnly: false,
                        empty: "Add your own stickers in the Hushkeys app, under Stickers and GIFs.")
        case .gifs: GifPane(model: model)
        }
    }

    @ViewBuilder
    private var emojiGrid: some View {
        if let catalog {
            let items = itemsFor(category, in: catalog)
            if items.isEmpty {
                PanelHint(text: category == EmojiCatalog.recentsID ? "Emoji you use show up here." : "Nothing here yet.")
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 40, maximum: 60), spacing: 0)], spacing: 0) {
                        ForEach(items, id: \.emoji) { item in
                            cell(item, size: 28)
                        }
                    }
                    .padding(.horizontal, 4)
                    if !catalog.fromFile {
                        Text("Basic list: the full emoji list file is missing from this build.")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.hkSecondary)
                            .padding(.vertical, 6)
                    }
                }
                .id(category)
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func itemsFor(_ id: String, in catalog: EmojiCatalog.Loaded) -> [EmojiItem] {
        if id == EmojiCatalog.recentsID {
            return recentsShown.map { EmojiItem(emoji: $0, name: "", tones: []) }
        }
        return catalog.categories.first(where: { $0.id == id })?.items ?? []
    }

    /// One emoji: tap to type it (in the skin tone you last picked), hold for its skin tones.
    private func cell(_ item: EmojiItem, size: CGFloat) -> some View {
        let shown = shownEmoji(item)
        return Text(shown)
            .font(.system(size: size))
            .frame(maxWidth: .infinity, minHeight: size + 14)
            .contentShape(Rectangle())
            .onTapGesture { typeEmoji(shown) }
            .onLongPressGesture(minimumDuration: 0.35) {
                if !item.tones.isEmpty {
                    model.keyDown(.text(""))
                    toneChoice = item
                }
            }
            .accessibilityLabel(item.name.isEmpty ? shown : item.name)
            .accessibilityAddTraits(.isButton)
    }

    private func shownEmoji(_ item: EmojiItem) -> String {
        guard !item.tones.isEmpty, let chosen = tones[item.emoji] else { return item.emoji }
        return chosen
    }

    private func typeEmoji(_ emoji: String) {
        model.insertEmoji(emoji)
        recents.removeAll { $0 == emoji }
        recents.insert(emoji, at: 0)
        if recents.count > EmojiCatalog.recentLimit { recents.removeLast(recents.count - EmojiCatalog.recentLimit) }
        Prefs.emojiRecents = recents
    }

    private var footer: some View {
        HStack(spacing: 2) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { model.emojiOpen = false }
            } label: {
                Text("ABC")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.hkLabel)
                    .frame(width: 48, height: 32)
                    .background(Color.hkSpecial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to keys")

            if pane == .emoji {
                categoryBar
            } else {
                Spacer(minLength: 0)
            }

            Button { model.deleteFromEmojiPanel() } label: {
                Image(systemName: "delete.left")
                    .font(.system(size: 17))
                    .foregroundStyle(Color.hkLabel)
                    .frame(width: 46, height: 32)
                    .background(Color.hkSpecial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete")
        }
        .padding(.horizontal, 4)
    }

    private var categoryIDs: [String] {
        let loaded = catalog?.categories.map { $0.id } ?? EmojiCatalog.order
        return [EmojiCatalog.recentsID] + loaded
    }

    private var categoryBar: some View {
        HStack(spacing: 0) {
            ForEach(categoryIDs, id: \.self) { id in
                Button {
                    if id == EmojiCatalog.recentsID { recentsShown = recents }
                    category = id
                } label: {
                    Image(systemName: EmojiCatalog.icon(id))
                        .font(.system(size: 15, weight: category == id ? .semibold : .regular))
                        .foregroundStyle(category == id ? Color.hkLabel : Color.hkSecondary)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(EmojiCatalog.title(id))
            }
        }
    }

    // MARK: Skin tones

    @ViewBuilder
    private var toneOverlay: some View {
        if let item = toneChoice {
            ZStack(alignment: .top) {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture { toneChoice = nil }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach([item.emoji] + item.tones, id: \.self) { variant in
                            Text(variant)
                                .font(.system(size: 30))
                                .frame(width: 46, height: 46)
                                .background(variant == shownEmoji(item) ? Color.hkKey : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .contentShape(Rectangle())
                                .onTapGesture { pickTone(variant, for: item) }
                        }
                    }
                    .padding(6)
                }
                .frame(height: 58)
                .background(Color.hkSpecial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .hkShadow, radius: 3, x: 0, y: 1)
                .padding(.horizontal, 8)
                .padding(.top, 30)
            }
        }
    }

    private func pickTone(_ variant: String, for item: EmojiItem) {
        if variant == item.emoji { tones.removeValue(forKey: item.emoji) } else { tones[item.emoji] = variant }
        Prefs.emojiTones = tones
        toneChoice = nil
        typeEmoji(variant)
    }

    // MARK: Search

    /// A keyboard can't type into its own text box, so search has its own small set of letter keys.
    private var searchPane: some View {
        GeometryReader { geo in
            let top: CGFloat = 30
            let strip: CGFloat = 44
            let keyHeight = max(24, (geo.size.height - top - strip - 2) / 4)
            VStack(spacing: 0) {
                searchTop
                    .frame(height: top)
                searchResults
                    .frame(height: strip)
                MiniKeys(keyHeight: keyHeight, width: geo.size.width) { key in typeSearch(key) }
            }
        }
    }

    private var searchTop: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(Color.hkSecondary)
            Text(query.isEmpty ? "Search emoji" : query)
                .font(.system(size: 15))
                .foregroundStyle(query.isEmpty ? Color.hkSecondary : Color.hkLabel)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 4)
            Button("Done") {
                searching = false
                query = ""
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color.hkLabel)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
    }

    @ViewBuilder
    private var searchResults: some View {
        let items: [EmojiItem] = {
            guard let catalog else { return [] }
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                return recents.map { EmojiItem(emoji: $0, name: "", tones: []) }
            }
            return EmojiCatalog.search(query, in: catalog)
        }()
        if items.isEmpty {
            Text(query.isEmpty ? "Type a word, like heart or cat" : "No emoji found")
                .font(.system(size: 13))
                .foregroundStyle(Color.hkSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(items, id: \.emoji) { item in
                        cell(item, size: 26)
                            .frame(width: 44)
                    }
                }
                .padding(.horizontal, 4)
            }
        }
    }

    private func typeSearch(_ key: MiniKeys.Key) {
        model.keyDown(.text(""))
        switch key {
        case .letter(let letter):
            if query.count < 40 { query += letter }
        case .space:
            if !query.isEmpty && !query.hasSuffix(" ") { query += " " }
        case .delete:
            if !query.isEmpty { query.removeLast() }
        }
    }
}

/// A short grey line in the middle of the section.
private struct PanelHint: View {
    var text: String
    var body: some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(Color.hkSecondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Letter keys for typing an emoji search.
private struct MiniKeys: View {
    enum Key { case letter(String), space, delete }

    var keyHeight: CGFloat
    var width: CGFloat
    var tap: (Key) -> Void

    private let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]

    var body: some View {
        let keyWidth = max(20, (width - 8) / 10)
        VStack(spacing: 0) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(Array(row).map(String.init), id: \.self) { letter in
                        key(letter, width: keyWidth) { tap(.letter(letter)) }
                    }
                }
            }
            HStack(spacing: 0) {
                key("space", width: keyWidth * 7) { tap(.space) }
                key(nil, width: keyWidth * 1.6) { tap(.delete) }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// A key with a label, or the delete symbol when `label` is nil.
    private func key(_ label: String?, width: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let label {
                    Text(label).font(.system(size: label.count > 1 ? 14 : 17))
                } else {
                    Image(systemName: "delete.left").font(.system(size: 15))
                }
            }
            .foregroundStyle(Color.hkLabel)
            .frame(width: max(1, width - 4), height: max(1, keyHeight - 6))
            .background(label == nil ? Color.hkSpecial : Color.hkKey,
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .frame(width: width, height: keyHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label ?? "Delete")
    }
}

// MARK: - Stickers and GIFs

/// Small pictures of your stickers, made with ImageIO at thumbnail size and kept in a small cache.
@MainActor
private enum StickerThumbs {
    static let cache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 48
        return cache
    }()

    static func image(for url: URL) async -> UIImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        let made = await Task.detached(priority: .userInitiated) { StickerStore.thumbnail(url, maxPixel: 160) }.value
        if let made { cache.setObject(made, forKey: url as NSURL) }
        return made
    }
}

/// Your stickers (or only the animated ones, for the GIFs tab). A tap copies one for you to paste, because
/// a keyboard can only type text into the field.
private struct StickerGrid: View {
    @ObservedObject var model: KeyboardModel
    var animatedOnly: Bool
    var empty: String

    @State private var stickers: [Sticker]?
    @State private var message: String?
    @State private var messageClear: Task<Void, Never>?

    var body: some View {
        ZStack(alignment: .bottom) {
            grid
            if let message {
                Text(message)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(uiColor: Theme.actionLabel))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color(uiColor: Theme.action), in: Capsule())
                    .padding(.bottom, 6)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .task { await load() }
        .onDisappear { messageClear?.cancel() }
    }

    @ViewBuilder
    private var grid: some View {
        if let stickers {
            if stickers.isEmpty {
                PanelHint(text: empty)
            } else {
                ScrollView {
                    if !model.hasFullAccess {
                        Text("Copying needs Allow Full Access for Hushkeys in Settings.")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.hkSecondary)
                            .padding(.top, 4)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 70, maximum: 100), spacing: 6)], spacing: 6) {
                        ForEach(stickers) { sticker in
                            StickerCell(sticker: sticker)
                                .onTapGesture { copy(sticker) }
                        }
                    }
                    .padding(6)
                }
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func load() async {
        let all = await Task.detached(priority: .userInitiated) { StickerStore.all() }.value
        stickers = animatedOnly ? all.filter { $0.animated } : all
    }

    private func copy(_ sticker: Sticker) {
        guard model.hasFullAccess else {
            show("Turn on Allow Full Access for Hushkeys in Settings to copy stickers.")
            return
        }
        model.keyDown(.text(""))
        Task {
            let data = await Task.detached(priority: .userInitiated) { StickerStore.pasteData(sticker) }.value
            guard let data else {
                show("Couldn't read that one.")
                return
            }
            // GIF data keeps the animation; everything else was saved as PNG by the app.
            let type = sticker.animated ? "com.compuserve.gif" : "public.png"
            UIPasteboard.general.setData(data, forPasteboardType: type)
            show("Copied, tap the text field and Paste.")
        }
    }

    private func show(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { message = text }
        messageClear?.cancel()
        messageClear = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { message = nil }
        }
    }
}

private struct StickerCell: View {
    var sticker: Sticker
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.hkKey.opacity(0.35))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(4)
            }
            if sticker.animated {
                Text("GIF")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.hkLabel)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Color.hkSpecial, in: Capsule())
                    .padding(4)
            }
        }
        .frame(height: 72)
        .contentShape(Rectangle())
        .task(id: sticker.id) { image = await StickerThumbs.image(for: sticker.url) }
        .accessibilityLabel(sticker.animated ? "GIF" : "Sticker")
        .accessibilityAddTraits(.isButton)
    }
}

/// GIF search would send your search words to an outside company, so it's off unless you turn it on in the
/// app, and this build has no search service anyway: nothing here touches the network. Your own GIFs work.
private struct GifPane: View {
    @ObservedObject var model: KeyboardModel

    var body: some View {
        VStack(spacing: 2) {
            Text(Prefs.gifSearchOn
                 ? "GIF search is switched on, but this build has no search service yet, so nothing is sent anywhere. Your own GIFs:"
                 : "GIF search is off, because it would send your search words to an outside company. Your own GIFs:")
                .font(.system(size: 11))
                .foregroundStyle(Color.hkSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .padding(.horizontal, 10)
                .padding(.top, 2)
            StickerGrid(model: model, animatedOnly: true,
                        empty: "Add GIFs in the Hushkeys app, under Stickers and GIFs.")
        }
    }
}
