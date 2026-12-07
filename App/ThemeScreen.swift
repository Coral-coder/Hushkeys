import PhotosUI
import SwiftUI

/// Pick a keyboard theme, or make your own: colours, key shape, borderless keys, a photo background.
/// Everything stays on the phone, in the App Group the keyboard reads.
struct ThemeScreen: View {
    @Environment(\.colorScheme) private var scheme
    @State private var selected = Prefs.themeID
    @State private var custom = Prefs.customTheme ?? ThemeSpec.custom(from: .system)
    @State private var photoItem: PhotosPickerItem?
    @State private var hasPhoto = FileManager.default.fileExists(atPath: Prefs.themePhotoURL.path)
    @State private var photoError: String?
    @State private var animate = Prefs.themeAnimation
    @State private var glass = Prefs.glassKeys
    @State private var vfdBase = Prefs.vfdBase

    private var current: ThemeSpec {
        if selected == ThemeSpec.customID { return custom }
        if selected == "vfd" { return .vfd(base: vfdBase) }
        return ThemeSpec.presets.first { $0.id == selected } ?? .system
    }

    var body: some View {
        Form {
            Section {
                ThemePreview(theme: current, photo: current.photo ? loadPhoto() : nil)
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
                    Toggle("Glass keys", isOn: $glass)
                        .onChange(of: glass) { _, on in Prefs.glassKeys = on }
                } footer: {
                    Text("Keys use iOS's Liquid Glass, and the theme's colour turns see-through so it blends with the glass around the keyboard.")
                }
            }

            if current.space == true {
                Section {
                    Toggle("Twinkling stars", isOn: $animate)
                        .onChange(of: animate) { _, on in Prefs.themeAnimation = on }
                } footer: {
                    Text("Stars twinkle slowly behind the keys. They hold still in Low Power Mode and with Reduce Motion on.")
                }
            }

            if current.rain == true {
                Section {
                    Toggle("Digital rain", isOn: $animate)
                        .onChange(of: animate) { _, on in Prefs.themeAnimation = on }
                } footer: {
                    Text("Green characters fall behind the keys. It pauses in Low Power Mode and with Reduce Motion on.")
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
                    ColorPicker("Custom glow", selection: Binding(
                        get: { Color(uiColor: UIColor(hex: vfdBase)) },
                        set: { vfdBase = String(UIColor($0).hexString.prefix(7)) }
                    ), supportsOpacity: false)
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
    }

    private func swatch(_ theme: ThemeSpec, photo: UIImage?) -> some View {
        Button { choose(theme.id) } label: {
            VStack(spacing: 6) {
                ThemePreview(theme: theme, photo: photo, compact: true)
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
        case system = "System", color = "Colour", gradient = "Gradient", photo = "Photo"
        var id: String { rawValue }
    }

    private var backgroundKind: Binding<BackgroundKind> {
        Binding {
            if custom.photo { return .photo }
            if custom.light.background == nil { return .system }
            return custom.light.backgroundEnd == nil ? .color : .gradient
        } set: { kind in
            custom.photo = kind == .photo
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
            Picker("Background", selection: backgroundKind) {
                ForEach(BackgroundKind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            switch backgroundKind.wrappedValue {
            case .system:
                Text("Uses iOS's own keyboard backdrop.").font(.footnote).foregroundStyle(.secondary)
            case .color:
                ColorPicker("Colour", selection: optionalColor(\.background, fallback: "#2C2C2E"), supportsOpacity: false)
            case .gradient:
                ColorPicker("Top", selection: optionalColor(\.background, fallback: "#2C2C2E"), supportsOpacity: false)
                ColorPicker("Bottom", selection: optionalColor(\.backgroundEnd, fallback: "#5E5CE6"), supportsOpacity: false)
            case .photo:
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label(hasPhoto ? "Change photo" : "Choose a photo", systemImage: "photo")
                }
                if let photoError { Text(photoError).font(.footnote).foregroundStyle(.red) }
                VStack(alignment: .leading) {
                    Text("Darken photo")
                    Slider(value: $custom.photoDim, in: 0...0.8)
                }
                Text("Only you pick the photo, and it's copied into Hushkeys' own storage on this phone. Hushkeys never sees the rest of your library.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }

        Section("Keys") {
            ColorPicker("Letter keys", selection: color(\.key))
            ColorPicker("Other keys", selection: color(\.special))
            ColorPicker("Letters", selection: color(\.label), supportsOpacity: false)
            ColorPicker("Hints and icons", selection: color(\.secondary))
            ColorPicker("Accent (Send, Go, picks)", selection: color(\.action), supportsOpacity: false)
            ColorPicker("Text on the accent", selection: color(\.actionLabel), supportsOpacity: false)
            ColorPicker("Swipe trail", selection: color(\.trail))
            ColorPicker("Key shadow", selection: color(\.shadow))
        }

        Section("Shape") {
            Toggle("Key outlines", isOn: $custom.keyBorders)
            VStack(alignment: .leading) {
                Text("Corner roundness")
                Slider(value: $custom.keyCorner, in: 0...16, step: 1)
            }
        }
    }

    // MARK: Photo

    private func loadPhoto() -> UIImage? {
        hasPhoto ? UIImage(contentsOfFile: Prefs.themePhotoURL.path) : nil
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
                if theme.space == true && photo == nil {
                    Starfield(animated: !compact && Prefs.themeAnimation)
                }
            }
        }
    }

    @ViewBuilder
    private var background: some View {
        if let photo {
            Image(uiImage: photo).resizable().scaledToFill()
                .overlay(Color.black.opacity(theme.photoDim))
                .clipped()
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
