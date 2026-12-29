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
            self.noteEmojiTyped(emoji)
            self.clearWordState()
            self.refresh()
        }
    }

    /// A tap on the emoji row: types it like the emoji section does, and it counts as recently used too.
    func typeRowEmoji(_ emoji: String) {
        insertEmoji(emoji)
        Prefs.recordEmojiRecent(emoji)
    }

    /// Counts an emoji you typed for the emoji row. The row is read again only when the keyboard opens, unless
    /// it had nothing in it yet.
    func noteEmojiTyped(_ emoji: String) {
        Prefs.countEmoji(emoji)
        if rowEmoji.isEmpty { readEmojiRow() }
    }

    /// The row's emoji: most typed first, ties going to the most recently used; recently used emoji fill in
    /// after them when fewer have been counted.
    func readEmojiRow() {
        guard emojiRowOn else {
            if !rowEmoji.isEmpty { rowEmoji = [] }
            return
        }
        let want = min(16, max(1, Prefs.emojiRowCount))
        let counts = Prefs.emojiCounts
        let recents = Prefs.emojiRecents
        func recency(_ emoji: String) -> Int { recents.firstIndex(of: emoji) ?? Int.max }
        var list = counts.keys.sorted { a, b in
            let countA = counts[a] ?? 0, countB = counts[b] ?? 0
            if countA != countB { return countA > countB }
            let recentA = recency(a), recentB = recency(b)
            if recentA != recentB { return recentA < recentB }
            return a < b
        }
        for emoji in recents where counts[emoji] == nil { list.append(emoji) }
        let shown = Array(list.prefix(want))
        if shown != rowEmoji { rowEmoji = shown }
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

    /// Moves `emoji` to the front of `emojiRecents` (used by both the emoji panel and suggestion bar).
    static func recordEmojiRecent(_ emoji: String) {
        guard !emoji.isEmpty else { return }
        var list = emojiRecents
        list.removeAll { $0 == emoji }
        list.insert(emoji, at: 0)
        emojiRecents = list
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
        // A line in the keyboard's health notes, so if opening emoji ever closes the keyboard, the app shows
        // how much memory it had.
        KeyboardHealth.appendNow("emoji opened, \(MicTrace.availableMB()) MB free")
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

    // MARK: Browsing, laid out like Apple's: one strip that scrolls sideways through every category

    /// Asks the strip to scroll to a category: the id, and a count that changes on every ask.
    @State private var jumpRequest: (id: String, count: Int) = ("", 0)

    private var browse: some View {
        VStack(spacing: 0) {
            header
                .frame(height: 28)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
                .frame(height: 34)
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            if pane == .emoji {
                Button { searching = true; query = "" } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13, weight: .medium))
                        Text("Search Emoji")
                            .font(.system(size: 14))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Color.hkSecondary)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(Color.hkKey.opacity(0.55), in: Capsule())
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(catalog == nil)
                .accessibilityLabel("Search emoji")
            } else {
                Spacer(minLength: 0)
            }
            ForEach(Pane.allCases) { item in
                Button { pane = item } label: {
                    paneLabel(item)
                        .foregroundStyle(pane == item ? Color.hkLabel : Color.hkSecondary)
                        .frame(width: 38, height: 24)
                        .background(pane == item ? Color.hkKey.opacity(0.7) : Color.clear, in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.rawValue)
            }
        }
        .padding(.horizontal, 6)
    }

    @ViewBuilder
    private func paneLabel(_ item: Pane) -> some View {
        switch item {
        case .emoji: Image(systemName: "face.smiling").font(.system(size: 15, weight: .medium))
        case .stickers: Image(systemName: "square.on.circle").font(.system(size: 14, weight: .medium))
        case .gifs: Text("GIF").font(.system(size: 12, weight: .bold))
        }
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
            EmojiStrip(sections: stripSections(catalog), tones: tones, category: category, jump: jumpRequest,
                       onScroll: { section in if category != section { category = section } },
                       onTap: { typeEmoji($0) },
                       onHold: { item in
                           guard !item.tones.isEmpty else { return }
                           model.keyDown(.text(""))
                           toneChoice = item
                       })
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Every category in order, Frequently used first when there is one.
    private func stripSections(_ catalog: EmojiCatalog.Loaded) -> [EmojiStrip.Section] {
        var sections: [EmojiStrip.Section] = []
        if !recentsShown.isEmpty {
            sections.append(.init(id: EmojiCatalog.recentsID, title: EmojiCatalog.title(EmojiCatalog.recentsID),
                                  items: recentsShown.map { EmojiItem(emoji: $0, name: "", tones: []) }))
        }
        sections += catalog.categories.map { .init(id: $0.id, title: EmojiCatalog.title($0.id), items: $0.items) }
        return sections
    }

    /// Scrolls the strip to a category's first emoji.
    private func jump(to section: String) {
        if section == EmojiCatalog.recentsID, recentsShown != recents { recentsShown = recents }
        category = section
        jumpRequest = (section, jumpRequest.count + 1)
    }

    /// One emoji: tap to type it (in the skin tone you last picked), hold for its skin tones.
    private func cell(_ item: EmojiItem, size: CGFloat) -> some View {
        let shown = shownEmoji(item)
        return Text(shown)
            .font(.system(size: size))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                    .frame(width: 48, height: 30)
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
                    .frame(width: 46, height: 30)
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
        return recents.isEmpty ? loaded : [EmojiCatalog.recentsID] + loaded
    }

    private var categoryBar: some View {
        HStack(spacing: 0) {
            ForEach(categoryIDs, id: \.self) { id in
                Button { jump(to: id) } label: {
                    Image(systemName: EmojiCatalog.icon(id))
                        .font(.system(size: 15, weight: category == id ? .semibold : .regular))
                        .foregroundStyle(category == id ? Color.hkLabel : Color.hkSecondary)
                        .frame(maxWidth: .infinity, minHeight: 30)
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
                            .frame(width: 44, height: 44)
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

/// Your own GIFs, and GIF search through Giphy when you've turned it on and given your Giphy key in the app.
/// Only the words you search for (and your key) go to Giphy, over an ephemeral connection with no cookies;
/// no user ID, language or location is sent. Nothing touches the network until you press Search.
private struct GifPane: View {
    @ObservedObject var model: KeyboardModel

    @State private var typing = false
    @State private var query = ""
    @State private var results: [GiphySearch.Gif]?
    @State private var status: String?
    @State private var busy = false

    private var searchReady: Bool { Prefs.gifSearchOn && !Prefs.giphyKey.isEmpty }

    var body: some View {
        if !searchReady {
            VStack(spacing: 2) {
                Text(Prefs.gifSearchOn
                     ? "Add your Giphy key in the Hushkeys app, under Stickers and GIFs, to search. Your own GIFs:"
                     : "GIF search is off, because it sends your search words to Giphy. Your own GIFs:")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.hkSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .padding(.horizontal, 10)
                    .padding(.top, 2)
                StickerGrid(model: model, animatedOnly: true,
                            empty: "Add GIFs in the Hushkeys app, under Stickers and GIFs.")
            }
        } else if typing {
            GeometryReader { geo in
                let top: CGFloat = 32
                let keyHeight = max(24, (geo.size.height - top - 2) / 4)
                VStack(spacing: 0) {
                    bar(searchButton: true).frame(height: top)
                    MiniKeys(keyHeight: keyHeight, width: geo.size.width) { key in typeKey(key) }
                }
            }
        } else {
            VStack(spacing: 0) {
                bar(searchButton: false).frame(height: 32)
                if let results {
                    GiphyGrid(model: model, gifs: results, status: $status)
                } else {
                    StickerGrid(model: model, animatedOnly: true,
                                empty: "Tap the search bar to find GIFs on Giphy.")
                }
            }
            .overlay(alignment: .bottom) {
                if let status {
                    Text(status)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(uiColor: Theme.actionLabel))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color(uiColor: Theme.action), in: Capsule())
                        .padding(.bottom, 6)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func bar(searchButton: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(Color.hkSecondary)
            Text(query.isEmpty ? "Search Giphy" : query)
                .font(.system(size: 15))
                .foregroundStyle(query.isEmpty ? Color.hkSecondary : Color.hkLabel)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 4)
            if busy { ProgressView().controlSize(.small) }
            if searchButton {
                Button("Search") { Task { await search() } }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.hkLabel)
                    .buttonStyle(.plain)
                    .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
            } else if results != nil {
                Button("Mine") { results = nil; query = "" }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.hkLabel)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .contentShape(Rectangle())
        .onTapGesture { if !typing { typing = true } }
    }

    private func typeKey(_ key: MiniKeys.Key) {
        model.keyDown(.text(""))
        switch key {
        case .letter(let letter): if query.count < 50 { query += letter }
        case .space: if !query.isEmpty && !query.hasSuffix(" ") && query.count < 50 { query += " " }
        case .delete: if !query.isEmpty { query.removeLast() }
        }
    }

    private func search() async {
        guard model.hasFullAccess else {
            typing = false
            flash("GIF search needs Allow Full Access for Hushkeys in Settings.")
            return
        }
        typing = false
        busy = true
        defer { busy = false }
        do {
            let found = try await GiphySearch.search(query, key: Prefs.giphyKey)
            results = found
            if found.isEmpty { flash("No GIFs found.") }
        } catch {
            flash("Giphy didn't answer. Check your key in the app.")
        }
    }

    private func flash(_ text: String) {
        status = text
        Task {
            try? await Task.sleep(for: .seconds(3))
            if status == text { status = nil }
        }
    }
}

/// Giphy's search results. A tap downloads that GIF and copies it for you to paste.
private struct GiphyGrid: View {
    @ObservedObject var model: KeyboardModel
    var gifs: [GiphySearch.Gif]
    @Binding var status: String?

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 90, maximum: 140), spacing: 6)], spacing: 6) {
                ForEach(gifs) { gif in
                    AsyncImage(url: gif.preview) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            Color.hkKey.opacity(0.35)
                        }
                    }
                    .frame(height: 80)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture { copy(gif) }
                    .accessibilityLabel(gif.title.isEmpty ? "GIF" : gif.title)
                    .accessibilityAddTraits(.isButton)
                }
            }
            .padding(6)
            Text("Powered by GIPHY")
                .font(.system(size: 10))
                .foregroundStyle(Color.hkSecondary)
                .padding(.bottom, 4)
        }
    }

    private func copy(_ gif: GiphySearch.Gif) {
        model.keyDown(.text(""))
        status = "Copying..."
        Task {
            if let data = await GiphySearch.download(gif.full) {
                UIPasteboard.general.setData(data, forPasteboardType: "com.compuserve.gif")
                status = "Copied, tap the text field and Paste."
            } else {
                status = "Couldn't get that one."
            }
            try? await Task.sleep(for: .seconds(3))
            status = nil
        }
    }
}

/// Giphy's search endpoint (developers.giphy.com/docs/api/endpoint/search): api_key, q (50 characters at
/// most), limit and rating. Nothing else about you is sent. An ephemeral session keeps no cookies or cache.
enum GiphySearch {
    struct Gif: Identifiable {
        var id: String
        var title: String
        var preview: URL
        var full: URL
    }

    private struct Response: Decodable {
        struct Item: Decodable {
            struct Rendition: Decodable { var url: String? }
            struct Images: Decodable {
                var fixed_width_small: Rendition?
                var fixed_width: Rendition?
                var fixed_height: Rendition?
                var downsized: Rendition?
            }
            var id: String
            var title: String?
            var images: Images
        }
        var data: [Item]
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 12
        return URLSession(configuration: config)
    }()

    static func search(_ query: String, key: String) async throws -> [Gif] {
        var parts = URLComponents(string: "https://api.giphy.com/v1/gifs/search")!
        parts.queryItems = [
            URLQueryItem(name: "api_key", value: key),
            URLQueryItem(name: "q", value: String(query.trimmingCharacters(in: .whitespaces).prefix(50))),
            URLQueryItem(name: "limit", value: "24"),
            URLQueryItem(name: "rating", value: "pg-13"),
        ]
        guard let url = parts.url else { return [] }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        return decoded.data.compactMap { item in
            let previewString = item.images.fixed_width_small?.url ?? item.images.fixed_width?.url
            let fullString = item.images.fixed_height?.url ?? item.images.downsized?.url ?? item.images.fixed_width?.url
            guard let previewString, let fullString,
                  let preview = URL(string: previewString), let full = URL(string: fullString),
                  preview.scheme == "https", full.scheme == "https" else { return nil }
            return Gif(id: item.id, title: item.title ?? "", preview: preview, full: full)
        }
    }

    /// The GIF's bytes, kept under 8 MB so the keyboard stays inside its memory.
    static func download(_ url: URL) async -> Data? {
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count < 8_000_000 else { return nil }
        return data
    }
}

// MARK: - The sideways strip

/// The emoji strip, drawn in UIKit like Apple's: columns read top to bottom, swiped sideways through every
/// category, with the current category's name pinned at the top left. Only the emoji on screen exist, which
/// keeps the keyboard's memory low however long the list is.
struct EmojiStrip: UIViewRepresentable {
    struct Section: Equatable {
        let id: String
        let title: String
        let items: [EmojiItem]
    }

    let sections: [Section]
    let tones: [String: String]
    let category: String
    let jump: (id: String, count: Int)
    let onScroll: (String) -> Void
    let onTap: (String) -> Void
    let onHold: (EmojiItem) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> StripView {
        let view = StripView(coordinator: context.coordinator)
        return view
    }

    func updateUIView(_ view: StripView, context: Context) {
        let c = context.coordinator
        c.onScroll = onScroll
        c.onTap = onTap
        c.onHold = onHold
        view.update(sections: sections, tones: tones, start: category, jump: jump)
    }

    final class StripView: UIView {
        private let coordinator: Coordinator
        private let title = UILabel()
        private let layout = UICollectionViewFlowLayout()
        private let collection: UICollectionView
        static let titleHeight: CGFloat = 15

        init(coordinator: Coordinator) {
            self.coordinator = coordinator
            layout.scrollDirection = .horizontal
            layout.minimumLineSpacing = 0
            layout.minimumInteritemSpacing = 0
            layout.sectionInset = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 10)
            collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
            super.init(frame: .zero)
            backgroundColor = .clear
            clipsToBounds = true
            title.font = .systemFont(ofSize: 10, weight: .semibold)
            title.textColor = Theme.secondaryLabel
            addSubview(title)
            collection.backgroundColor = .clear
            collection.showsHorizontalScrollIndicator = false
            collection.alwaysBounceHorizontal = true
            collection.contentInset = UIEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
            collection.register(Cell.self, forCellWithReuseIdentifier: Cell.id)
            collection.dataSource = coordinator
            collection.delegate = coordinator
            let hold = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.held(_:)))
            hold.minimumPressDuration = 0.35
            collection.addGestureRecognizer(hold)
            addSubview(collection)
            coordinator.collection = collection
            coordinator.title = title
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            title.frame = CGRect(x: 8, y: 0, width: bounds.width - 16, height: Self.titleHeight)
            let frame = CGRect(x: 0, y: Self.titleHeight, width: bounds.width,
                               height: max(0, bounds.height - Self.titleHeight))
            guard collection.frame != frame else { return }
            collection.frame = frame
            // As many rows as fit at a comfortable size: 3 to 5, like Apple's.
            let height = frame.height
            guard height.isFinite, height >= 60 else { return }
            let rows = min(5, max(3, Int(height / 29)))
            let side = floor(height / CGFloat(rows))
            layout.itemSize = CGSize(width: max(side + 8, 40), height: side)
            coordinator.fontSize = max(20, side * 0.74)
            layout.invalidateLayout()
            collection.reloadData()
            coordinator.afterLayout()
        }

        func update(sections: [Section], tones: [String: String], start: String, jump: (id: String, count: Int)) {
            let c = coordinator
            if c.sections != sections {
                c.sections = sections
                collection.reloadData()
                if c.pendingStart == nil && !c.started { c.pendingStart = start }
                c.afterLayout()
            }
            if c.tones != tones {
                c.tones = tones
                for case let cell as Cell in collection.visibleCells {
                    if let path = collection.indexPath(for: cell) { c.configure(cell, at: path) }
                }
            }
            if jump.count != c.jumpCount {
                c.jumpCount = jump.count
                c.scroll(to: jump.id, animated: true)
            }
        }
    }

    final class Cell: UICollectionViewCell {
        static let id = "emoji"
        let label = UILabel()

        override init(frame: CGRect) {
            super.init(frame: frame)
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.6
            contentView.addSubview(label)
            isAccessibilityElement = true
            accessibilityTraits = .button
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            label.frame = contentView.bounds
        }

        override var isHighlighted: Bool {
            didSet { contentView.alpha = isHighlighted ? 0.5 : 1 }
        }
    }

    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate {
        weak var collection: UICollectionView?
        weak var title: UILabel?
        var sections: [Section] = []
        var tones: [String: String] = [:]
        var fontSize: CGFloat = 26
        var jumpCount = 0
        var pendingStart: String?
        var started = false
        var shownSection = ""
        /// While the strip glides to a category you tapped, the bar keeps showing that category.
        var jumping = false
        var onScroll: (String) -> Void = { _ in }
        var onTap: (String) -> Void = { _ in }
        var onHold: (EmojiItem) -> Void = { _ in }

        func shown(_ item: EmojiItem) -> String {
            guard !item.tones.isEmpty, let chosen = tones[item.emoji] else { return item.emoji }
            return chosen
        }

        func item(at path: IndexPath) -> EmojiItem? {
            guard sections.indices.contains(path.section),
                  sections[path.section].items.indices.contains(path.item) else { return nil }
            return sections[path.section].items[path.item]
        }

        func configure(_ cell: Cell, at path: IndexPath) {
            guard let item = item(at: path) else { cell.label.text = nil; return }
            let text = shown(item)
            cell.label.font = .systemFont(ofSize: fontSize)
            cell.label.text = text
            cell.accessibilityLabel = item.name.isEmpty ? text : item.name
        }

        /// Once the strip has a size: go to where the panel opened, then keep the pinned name right.
        func afterLayout() {
            guard let collection, collection.bounds.height >= 60, !sections.isEmpty else { return }
            collection.layoutIfNeeded()
            if let start = pendingStart {
                pendingStart = nil
                started = true
                scroll(to: start, animated: false)
                KeyboardHealth.appendNow("emoji strip ready, \(MicTrace.availableMB()) MB free")
            }
            updateTitle()
        }

        func scroll(to id: String, animated: Bool) {
            guard let collection, let index = sections.firstIndex(where: { $0.id == id }),
                  !sections[index].items.isEmpty,
                  let frame = collection.layoutAttributesForItem(at: IndexPath(item: 0, section: index))?.frame
            else { return }
            let inset = collection.contentInset
            let most = max(-inset.left, collection.contentSize.width + inset.right - collection.bounds.width)
            let x = min(max(frame.minX - inset.left, -inset.left), most)
            shownSection = id
            jumping = animated && abs(collection.contentOffset.x - x) > 1
            collection.setContentOffset(CGPoint(x: x, y: 0), animated: animated)
            if !jumping { updateTitle() }
        }

        /// The category at the strip's left edge: its name stays pinned, and the category bar follows it.
        func updateTitle() {
            guard let collection, !sections.isEmpty else { return }
            let edge = collection.contentOffset.x + collection.contentInset.left + 1
            var current = 0
            for index in sections.indices where !sections[index].items.isEmpty {
                guard let frame = collection.layoutAttributesForItem(at: IndexPath(item: 0, section: index))?.frame
                else { continue }
                if frame.minX <= edge { current = index } else { break }
            }
            let section = sections[current]
            title?.text = section.title.uppercased()
            if !jumping, section.id != shownSection {
                shownSection = section.id
                let report = onScroll
                DispatchQueue.main.async { report(section.id) }
            }
        }

        func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }

        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            sections.indices.contains(section) ? sections[section].items.count : 0
        }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: Cell.id, for: path)
            if let cell = cell as? Cell { configure(cell, at: path) }
            return cell
        }

        func collectionView(_ collectionView: UICollectionView, didSelectItemAt path: IndexPath) {
            collectionView.deselectItem(at: path, animated: false)
            guard let item = item(at: path) else { return }
            onTap(shown(item))
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) { updateTitle() }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { jumping = false }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { jumping = false }

        @objc func held(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let collection,
                  let path = collection.indexPathForItem(at: gesture.location(in: collection)),
                  let item = item(at: path) else { return }
            onHold(item)
        }
    }
}
