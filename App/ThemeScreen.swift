import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Pick a keyboard theme, or make your own: colours, key shape, borderless keys, a photo background.
/// Everything stays on the phone, in the App Group the keyboard reads.
struct ThemeScreen: View {
    @Environment(\.colorScheme) private var scheme
    @State private var selected = Prefs.themeID
    @State private var custom = Prefs.customTheme ?? ThemeSpec.custom(from: .system)
    @State private var photoItem: PhotosPickerItem?
    @State private var hasPhoto = FileManager.default.fileExists(atPath: Prefs.themePhotoURL.path)
    @State private var photoCache = PhotoCache()
    @State private var photoError: String?
    @State private var animate = Prefs.themeAnimation
    @State private var rainPauses = Prefs.rainPausesWhileTyping
    @State private var glass = Prefs.glassKeys
    @State private var vfdBase = Prefs.vfdBase
    // Your own background picture, over any theme.
    @State private var backgroundOn = Prefs.backgroundOverride
    @State private var backgroundDim = Prefs.backgroundDim
    @State private var backgroundMedia: FrameSequence?
    @State private var backgroundItem: PhotosPickerItem?
    @State private var choosingFile = false
    @State private var preparing = false
    @State private var backgroundError: String?
    // Pool Light.
    @State private var look = Prefs.causticsLook

    /// Your picture shows in the preview when it's switched on, on every theme but Amber VFD.
    private var shownMedia: FrameSequence? {
        backgroundOn && current.vfd != true ? backgroundMedia : nil
    }

    private var current: ThemeSpec {
        if selected == ThemeSpec.customID { return custom }
        if selected == "vfd" { return .vfd(base: vfdBase) }
        return ThemeSpec.presets.first { $0.id == selected } ?? .system
    }

    var body: some View {
        Form {
            Section {
                ThemePreview(theme: current, photo: current.photo ? loadPhoto() : nil, media: shownMedia,
                             mediaDim: backgroundDim, look: look, animated: animate)
                    .listRowInsets(EdgeInsets())
            }

            Section("Themes") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 12) {
                    ForEach(ThemeSpec.presets) { theme in
                        swatch(theme.id == "vfd" ? .vfd(base: vfdBase) : theme, photo: nil)
                    }
                    swatch(custom, photo: custom.photo ? loadPhoto() : nil)
                }
                .padding(.vertical, 6)
            }

            if selected != "vfd" {
                Section {
                    Toggle(isOn: $glass) {
                        InfoLabel("Glass keys", "When on, keys use iOS's Liquid Glass and the theme's colour turns see-through. Off, keys are flat colours. On by default.")
                    }
                        .onChange(of: glass) { _, on in Prefs.glassKeys = on }
                } footer: {
                    Text("Keys use iOS's Liquid Glass, and the theme's colour turns see-through so it blends with the glass around the keyboard.")
                }
            }

            if current.vfd != true {
                Section {
                    OverlayToggles()
                } header: {
                    Text("Live overlays")
                } footer: {
                    Text("Shown on the keys in every theme, in that theme's colours.")
                }
                backgroundSection
            }

            if current.texture == ThemeTexture.caustics.rawValue && shownMedia == nil {
                poolSection
            }

            if (shownMedia?.count ?? 0) > 1 || (current.texture == ThemeTexture.caustics.rawValue && shownMedia == nil) {
                Section {
                    Toggle(isOn: $animate) {
                        InfoLabel("Moving background", "When on, your GIF or the pool ripples play behind the keys. Off, they hold still, which saves a little battery. One switch covers every moving background. Off by default.")
                    }
                        .onChange(of: animate) { _, on in Prefs.themeAnimation = on }
                } footer: {
                    Text("Your GIF or the pool ripples play behind the keys. They hold still in Low Power Mode and with Reduce Motion on.")
                }
            }

            if current.space == true {
                Section {
                    Toggle(isOn: $animate) {
                        InfoLabel("Twinkling stars", "When on, stars twinkle slowly behind the keys. Off, they hold still, which saves a little battery. One switch covers every moving background. Off by default.")
                    }
                        .onChange(of: animate) { _, on in Prefs.themeAnimation = on }
                } footer: {
                    Text("Stars twinkle slowly behind the keys. They hold still in Low Power Mode and with Reduce Motion on.")
                }
            }

            if current.rain == true {
                Section {
                    Toggle(isOn: $animate) {
                        InfoLabel("Digital rain", "When on, green characters fall behind the keys. Off, the rain stops, which saves a little battery. One switch covers every moving background. Off by default.")
                    }
                        .onChange(of: animate) { _, on in Prefs.themeAnimation = on }
                    Toggle(isOn: $rainPauses) {
                        InfoLabel("Pause rain while typing", "When on, the rain holds still while you type and starts again a second after you stop. It can only be changed while Digital rain is on. Off by default.")
                    }
                        .onChange(of: rainPauses) { _, on in Prefs.rainPausesWhileTyping = on }
                        .disabled(!animate)
                } footer: {
                    Text("Green characters fall behind the keys, also in Low Power Mode and with Reduce Motion on. Pause while typing holds the rain still as you type and starts it again a second after you stop, which is lighter on the glass keys.")
                }
            }

            if selected == "vfd" {
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 12)], spacing: 12) {
                        ForEach(VFD.bases, id: \.hex) { base in
                            Button { vfdBase = base.hex } label: {
                                Circle()
                                    .fill(Color(uiColor: UIColor(hex: base.hex)))
                                    .frame(width: 34, height: 34)
                                    .overlay(Circle().stroke(Color.primary, lineWidth: vfdBase == base.hex ? 3 : 0).padding(-4))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(base.name)
                            .accessibilityAddTraits(vfdBase == base.hex ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 6)
                    ColorPicker(selection: Binding(
                        get: { Color(uiColor: UIColor(hex: vfdBase)) },
                        set: { vfdBase = String(UIColor($0).hexString.prefix(7)) }
                    ), supportsOpacity: false) {
                        InfoLabel("Custom glow", "Pick any colour for the display, not just the ones above. Text and the dim dots follow it. Amber is the default.")
                    }
                } header: {
                    Text("Display colour")
                } footer: {
                    Text("Amber is the classic. Text and dim dots follow the colour you pick.")
                }
                .onChange(of: vfdBase) { _, value in Prefs.vfdBase = value }
            }

            if selected == ThemeSpec.customID {
                customEditor
            } else {
                Section {
                    Button("Make my own from this one") {
                        custom = ThemeSpec.custom(from: flattened(current))
                        choose(ThemeSpec.customID)
                    }
                }
            }
        }
        .navigationTitle("Theme")
        .onChange(of: custom) { _, value in Prefs.customTheme = value }
        .onChange(of: photoItem) { _, item in Task { await savePhoto(item) } }
        .onChange(of: backgroundItem) { _, item in Task { await importBackground(item) } }
        .onChange(of: backgroundOn) { _, on in Prefs.backgroundOverride = on }
        .onChange(of: backgroundDim) { _, value in Prefs.backgroundDim = value }
        .onChange(of: look) { _, value in Prefs.causticsLook = value }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.image]) { result in
            Task { await importBackground(file: result) }
        }
        .task {
            if backgroundMedia == nil { backgroundMedia = FrameSequence.load() }
        }
    }

    // MARK: Your background picture

    @ViewBuilder
    private var backgroundSection: some View {
        Section {
            Toggle(isOn: $backgroundOn) {
                InfoLabel("Use my picture", "When on, your own picture or GIF shows behind the keys in whichever theme you pick, and the keys keep the theme's colours. It turns on by itself when you choose a picture, and can't be changed until you have one. Off by default.")
            }
                .disabled(backgroundMedia == nil)
            let pickTitle = backgroundMedia == nil ? "Choose from Photos" : "Change from Photos"
            PhotosPicker(selection: $backgroundItem, matching: .images, preferredItemEncoding: .current) {
                Label(pickTitle, systemImage: "photo.on.rectangle")
            }
            .disabled(preparing)
            Button {
                choosingFile = true
            } label: {
                Label("Choose from Files", systemImage: "folder")
            }
            .disabled(preparing)
            if preparing {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Getting it ready").foregroundStyle(.secondary)
                }
            }
            if let backgroundError {
                Text(backgroundError).font(.footnote).foregroundStyle(.red)
            }
            if let media = backgroundMedia {
                VStack(alignment: .leading) {
                    InfoLabel("Darken or lighten picture", "Veils your picture so the letters stay readable: darker when the theme's letters are light, lighter when they're dark. Left is the least veil and right the most. Default is the middle.")
                    Slider(value: $backgroundDim, in: 0...0.8)
                }
                Text(media.count > 1 ? "Animated, \(media.count) frames." : "Still picture.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Remove background", role: .destructive) {
                    BackgroundMedia.remove()
                    backgroundMedia = nil
                    backgroundOn = false
                }
            }
        } header: {
            Text("Background picture")
        } footer: {
            Text("Works with every theme except Amber VFD, and the keys keep the theme's colours. A GIF plays at up to 20 frames a second. Hushkeys shrinks it to keyboard size and keeps only a copy on this phone.")
        }
    }

    private func importBackground(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        backgroundItem = nil
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                backgroundError = BackgroundImport.Failure.unreadable.localizedDescription
                return
            }
            await prepareBackground(data)
        } catch {
            backgroundError = "Couldn't read that picture: \(error.localizedDescription)"
        }
    }

    private func importBackground(file result: Result<URL, any Error>) async {
        switch result {
        case .failure(let error):
            backgroundError = "Couldn't open that file: \(error.localizedDescription)"
        case .success(let url):
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                backgroundError = "Couldn't open that file."
                return
            }
            await prepareBackground(data)
        }
    }

    /// Shrinks and saves it off the main thread, then shows it.
    private func prepareBackground(_ data: Data) async {
        backgroundError = nil
        preparing = true
        defer { preparing = false }
        do {
            _ = try await Task.detached(priority: .userInitiated) { try BackgroundImport.prepare(data) }.value
            backgroundMedia = FrameSequence.load()
            backgroundOn = backgroundMedia != nil
            Prefs.backgroundOverride = backgroundOn
        } catch {
            backgroundError = error.localizedDescription
        }
    }

    // MARK: Pool Light

    @ViewBuilder
    private var poolSection: some View {
        Section {
            ColorPicker(selection: Binding(
                get: { Color(uiColor: UIColor(hex: look.water)) },
                set: { look.water = String(UIColor($0).hexString.prefix(7)) }
            ), supportsOpacity: false) {
                InfoLabel("Water colour", "The colour of the pool floor under the rippling light.")
            }
            VStack(alignment: .leading) {
                InfoLabel("Water brightness", "How bright the pool floor is. Lower is darker and higher is brighter than the colour you picked.")
                Slider(value: $look.waterBrightness, in: 0.2...1.6)
            }
            ColorPicker(selection: Binding(
                get: { Color(uiColor: UIColor(hex: look.light)) },
                set: { look.light = String(UIColor($0).hexString.prefix(7)) }
            ), supportsOpacity: false) {
                InfoLabel("Light colour", "The colour of the rippling light on the pool floor.")
            }
            VStack(alignment: .leading) {
                InfoLabel("Light brightness", "How bright the rippling light is, from none at the left to full at the right.")
                Slider(value: $look.lightBrightness, in: 0...1)
            }
            Button("Back to the original look") { look = .standard }
        } header: {
            Text("Pool water")
        } footer: {
            Text("The ripples of light you see on the floor of a pool. Turn the water down and the light up to make them stand out more.")
        }
    }

    private func swatch(_ theme: ThemeSpec, photo: UIImage?) -> some View {
        Button { choose(theme.id) } label: {
            VStack(spacing: 6) {
                ThemePreview(theme: theme, photo: photo, look: look, compact: true)
                    .frame(height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(selected == theme.id ? Color.accentColor : Color.secondary.opacity(0.3),
                                lineWidth: selected == theme.id ? 3 : 1))
                Text(theme.name).font(.caption).foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected == theme.id ? .isSelected : [])
    }

    private func choose(_ id: String) {
        selected = id
        Prefs.themeID = id
        if id == ThemeSpec.customID { Prefs.customTheme = custom }
    }

    /// A theme with one palette for both modes, as it looks right now, so editing it is predictable.
    private func flattened(_ theme: ThemeSpec) -> ThemeSpec {
        var copy = theme
        copy.light = theme.palette(dark: scheme == .dark)
        copy.dark = nil
        return copy
    }

    // MARK: Custom theme

    private enum BackgroundKind: String, CaseIterable, Identifiable {
        case system = "System", color = "Colour", gradient = "Gradient", texture = "Texture", photo = "Photo"
        var id: String { rawValue }
    }

    private var backgroundKind: Binding<BackgroundKind> {
        Binding {
            if custom.photo { return .photo }
            if custom.texture != nil { return .texture }
            if custom.light.background == nil { return .system }
            return custom.light.backgroundEnd == nil ? .color : .gradient
        } set: { kind in
            custom.photo = kind == .photo
            if kind != .texture { custom.texture = nil }
            switch kind {
            case .system:
                custom.light.background = nil
                custom.light.backgroundEnd = nil
            case .color:
                custom.light.background = custom.light.background ?? "#2C2C2E"
                custom.light.backgroundEnd = nil
            case .gradient:
                custom.light.background = custom.light.background ?? "#2C2C2E"
                custom.light.backgroundEnd = custom.light.backgroundEnd ?? "#5E5CE6"
            case .texture:
                // A texture needs a colour underneath for while it's being drawn.
                custom.light.background = custom.light.background ?? "#1C1C1E"
                custom.texture = custom.texture ?? ThemeTexture.deck.rawValue
            case .photo:
                break
            }
        }
    }

    private func color(_ path: WritableKeyPath<ThemeSpec.Palette, String>) -> Binding<Color> {
        Binding {
            Color(uiColor: UIColor(hex: custom.light[keyPath: path]))
        } set: { value in
            custom.light[keyPath: path] = UIColor(value).hexString
            custom.dark = nil
        }
    }

    private func optionalColor(_ path: WritableKeyPath<ThemeSpec.Palette, String?>, fallback: String) -> Binding<Color> {
        Binding {
            Color(uiColor: UIColor(hex: custom.light[keyPath: path] ?? fallback))
        } set: { value in
            custom.light[keyPath: path] = UIColor(value).hexString
            custom.dark = nil
        }
    }

    @ViewBuilder
    private var customEditor: some View {
        Section("Background") {
            InfoLabel("Background", "What's behind the keys in your theme. System uses iOS's own keyboard backdrop, Colour is one colour, Gradient is two colours from top to bottom, Texture is a drawn pattern, and Photo is a picture you choose.")
            Picker("Background", selection: backgroundKind) {
                ForEach(BackgroundKind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            switch backgroundKind.wrappedValue {
            case .system:
                Text("Uses iOS's own keyboard backdrop.").font(.footnote).foregroundStyle(.secondary)
            case .color:
                ColorPicker(selection: optionalColor(\.background, fallback: "#2C2C2E"), supportsOpacity: false) {
                    InfoLabel("Colour", "The one colour behind the keys.")
                }
            case .gradient:
                ColorPicker(selection: optionalColor(\.background, fallback: "#2C2C2E"), supportsOpacity: false) {
                    InfoLabel("Top", "The colour at the top of the gradient behind the keys.")
                }
                ColorPicker(selection: optionalColor(\.backgroundEnd, fallback: "#5E5CE6"), supportsOpacity: false) {
                    InfoLabel("Bottom", "The colour at the bottom of the gradient behind the keys.")
                }
            case .texture:
                Picker(selection: Binding(
                    get: { custom.texture ?? ThemeTexture.deck.rawValue },
                    set: { custom.texture = $0 }
                )) {
                    ForEach(ThemeTexture.allCases) { Text($0.title).tag($0.rawValue) }
                } label: {
                    InfoLabel("Texture", "Which drawn pattern sits behind the keys. Ship deck is the first pick.")
                }
            case .photo:
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label(hasPhoto ? "Change photo" : "Choose a photo", systemImage: "photo")
                }
                if let photoError { Text(photoError).font(.footnote).foregroundStyle(.red) }
                VStack(alignment: .leading) {
                    InfoLabel("Darken photo", "How much your photo is darkened so the letters stay readable, from not at all at the left to the most at the right.")
                    Slider(value: $custom.photoDim, in: 0...0.8)
                }
                Text("Only you pick the photo, and it's copied into Hushkeys' own storage on this phone. Hushkeys never sees the rest of your library.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }

        Section("Keys") {
            ColorPicker(selection: color(\.key)) {
                InfoLabel("Letter keys", "The colour of the letter keys. It can be see-through.")
            }
            ColorPicker(selection: color(\.special)) {
                InfoLabel("Other keys", "The colour of the keys that aren't letters. It can be see-through.")
            }
            ColorPicker(selection: color(\.label), supportsOpacity: false) {
                InfoLabel("Letters", "The colour of the letters on the keys.")
            }
            ColorPicker(selection: color(\.secondary)) {
                InfoLabel("Hints and icons", "The colour of the smaller hints and icons on the keys. It can be see-through.")
            }
            ColorPicker(selection: color(\.action), supportsOpacity: false) {
                InfoLabel("Accent (Send, Go, picks)", "The colour of the Send and Go key and of picked items.")
            }
            ColorPicker(selection: color(\.actionLabel), supportsOpacity: false) {
                InfoLabel("Text on the accent", "The colour of the text on the accent colour, like the word on the Send key.")
            }
            ColorPicker(selection: color(\.trail)) {
                InfoLabel("Swipe trail", "The colour of the line drawn behind your finger when you swipe to type. It can be see-through.")
            }
            ColorPicker(selection: color(\.shadow)) {
                InfoLabel("Key shadow", "The colour of the shadow under each key. It can be see-through.")
            }
        }

        Section("Shape") {
            Toggle(isOn: $custom.keyBorders) {
                InfoLabel("Key outlines", "When on, each key is drawn as a shape. Off draws no key shapes, only the letters.")
            }
            VStack(alignment: .leading) {
                InfoLabel("Corner roundness", "How round the key corners are, from square at the left to the roundest at the right.")
                Slider(value: $custom.keyCorner, in: 0...16, step: 1)
            }
        }
    }

    // MARK: Photo

    /// The custom theme's photo, read from the App Group once and kept. Reading it in `body` meant a file
    /// read and a fresh full-size JPEG decode, twice, on every redraw, such as each step of a slider here.
    private final class PhotoCache {
        var image: UIImage?
        var loaded = false
    }

    private func loadPhoto() -> UIImage? {
        guard hasPhoto else { return nil }
        if !photoCache.loaded {
            photoCache.image = UIImage(contentsOfFile: Prefs.themePhotoURL.path)
            photoCache.loaded = true
        }
        return photoCache.image
    }

    /// Shrinks the photo to keyboard size so the keyboard, which has very little memory, can show it.
    private func savePhoto(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        photoError = nil
        do {
            guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                photoError = "Couldn't read that photo."
                return
            }
            let maxWidth: CGFloat = 1290
            let scale = min(1, maxWidth / max(image.size.width * image.scale, 1))
            let size = CGSize(width: image.size.width * image.scale * scale,
                              height: image.size.height * image.scale * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            guard let jpeg = small.jpegData(compressionQuality: 0.8) else {
                photoError = "Couldn't save that photo."
                return
            }
            try jpeg.write(to: Prefs.themePhotoURL, options: .atomic)
            // Read the new photo on the next redraw.
            photoCache.loaded = false
            hasPhoto = true
            custom.photo = true
            Prefs.customTheme = custom
        } catch {
            photoError = "Couldn't save that photo: \(error.localizedDescription)"
        }
    }
}

/// A small drawing of the keyboard in a theme.
struct ThemePreview: View {
    let theme: ThemeSpec
    var photo: UIImage?
    /// Your own background picture, shown over the theme's background.
    var media: FrameSequence? = nil
    var mediaDim: Double = 0.4
    var look: CausticsLook = .standard
    /// Play moving backgrounds (GIF, pool ripples). Small swatches always hold still.
    var animated = false
    var compact = false
    @Environment(\.colorScheme) private var scheme

    private var palette: ThemeSpec.Palette { theme.palette(dark: scheme == .dark) }
    private func c(_ hex: String) -> Color { Color(uiColor: UIColor(hex: hex)) }

    var body: some View {
        let rows: [[String]] = compact
            ? [["q", "w", "e", "r", "t"], ["a", "s", "d", "f"], ["⇧", "z", "x", "⏎"]]
            : [["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
               ["a", "s", "d", "f", "g", "h", "j", "k", "l"],
               ["⇧", "z", "x", "c", "v", "b", "n", "m", "⌫"],
               ["123", "space", "return"]]
        VStack(spacing: compact ? 3 : 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: compact ? 3 : 5) {
                    ForEach(row, id: \.self) { key in
                        if theme.vfd == true { vfdKey(key) } else { keyView(key) }
                    }
                }
            }
        }
        .padding(compact ? 5 : 8)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                if theme.vfd == true { VFDBackground() } else { background }
                if theme.rain == true && !compact {
                    DigitalRain(color: c(palette.label)).opacity(0.4)
                }
                if theme.space == true && photo == nil && media == nil {
                    Starfield(animated: !compact && animated)
                }
            }
        }
    }

    private var texture: ThemeTexture? { theme.texture.flatMap(ThemeTexture.init(rawValue:)) }

    @ViewBuilder
    private var background: some View {
        if let media {
            AnimatedBackground(source: .media(media), animated: animated && !compact)
                .overlay(Color(uiColor: BackgroundMedia.veilColor(forLabel: palette.label)).opacity(max(mediaDim, 0.15)))
        } else if let photo {
            Image(uiImage: photo).resizable().scaledToFill()
                .overlay(Color.black.opacity(theme.photoDim))
                .clipped()
        } else if texture == .caustics && !compact {
            AnimatedBackground(source: .caustics(look), animated: animated)
        } else if let texture, let image = ThemeTexture.image(texture, scale: compact ? 0.5 : 2, look: look) {
            Image(uiImage: image).resizable().scaledToFill().clipped()
        } else if let top = palette.background {
            if let bottom = palette.backgroundEnd {
                LinearGradient(colors: [c(top), c(bottom)], startPoint: .top, endPoint: .bottom)
            } else {
                c(top)
            }
        } else {
            Color(uiColor: scheme == .dark ? UIColor(white: 0.17, alpha: 1) : UIColor(red: 0.82, green: 0.84, blue: 0.86, alpha: 1))
        }
    }

    /// A key on the dot-matrix panel: outlined letters, highlight-coloured function keys, return lit.
    private func vfdKey(_ key: String) -> some View {
        let height: CGFloat = compact ? 14 : 38
        let isAction = key == "return" || key == "⏎"
        let color: UInt8 = ["⇧", "⌫", "⏎", "123", "return"].contains(key) ? VFDFrame.highlight
            : (key == "space" ? VFDFrame.dim : VFDFrame.text)
        return VFDKeyFace(label: key, color: color, maxSize: key.count > 1 ? 1 : 2, inverted: isAction,
                          colors: VFDColors(palette))
            .frame(minWidth: compact ? 12 : 26, maxWidth: key == "space" ? .infinity : 34, minHeight: height, maxHeight: height)
    }

    private func keyView(_ key: String) -> some View {
        let isSpecial = ["⇧", "⌫", "123"].contains(key)
        let isAction = key == "return" || key == "⏎"
        let fill: Color = isAction ? c(palette.action) : (theme.keyBorders ? c(isSpecial ? palette.special : palette.key) : .clear)
        let text: Color = isAction ? c(palette.actionLabel) : c(palette.label)
        let height: CGFloat = compact ? 14 : 38
        return Text(key)
            .font(.system(size: compact ? 8 : (key.count > 1 ? 13 : 18),
                          design: theme.monospace == true ? .monospaced : .default))
            .foregroundStyle(text)
            .frame(minWidth: compact ? 12 : 26, maxWidth: key == "space" ? .infinity : 34, minHeight: height, maxHeight: height)
            .background(fill, in: RoundedRectangle(cornerRadius: theme.keyCorner * (compact ? 0.4 : 1), style: .continuous))
            .shadow(color: theme.keyBorders ? c(palette.shadow) : .clear, radius: 0, x: 0, y: compact ? 0.5 : 1)
    }
}
