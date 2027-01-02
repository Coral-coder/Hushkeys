import SwiftUI

struct KeyboardView: View {
    @ObservedObject var model: KeyboardModel

    var body: some View {
        VStack(spacing: 0) {
            if model.showsKeys {
                toolbar
                    .frame(height: model.toolbarHeight)
                if model.showsEmojiRow {
                    emojiRow
                        .frame(height: model.emojiRowHeight)
                }
                ZStack(alignment: .top) {
                    // The keys stay put while emoji or the panel is up, moved out of sight rather than removed.
                    // Removed and added back, every key's glass was made again and faded in, and on iOS 26.1
                    // and later glass that's faded in from nothing can stay invisible (Apple forum thread
                    // 808410): the keys' glass flickered away. Never faded, never removed.
                    Group {
                        if model.oneHanded != .off && !model.isLandscape && !model.wideScreen {
                            oneHandedKeys
                        } else {
                            KeyGrid(model: model)
                                .overlay(alignment: .top) {
                                    if model.showsMiddleTools { MiddleTools(model: model) }
                                }
                        }
                    }
                    .offset(y: keysCovered ? 3000 : 0)
                    .allowsHitTesting(!keysCovered)
                    .accessibilityHidden(keysCovered)
                    .transaction { $0.animation = nil }
                    if model.emojiOpen && !model.isNumeric {
                        EmojiPanel(model: model)
                            .frame(height: model.gridHeight)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else if model.panelOpen {
                        AssistPanel(model: model)
                            .frame(height: model.gridHeight)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .frame(height: model.gridHeight, alignment: .top)
                // The keys moved out of sight under emoji or the panel are cut off here, so they cost nothing to draw.
                .clipped()
            } else {
                voiceStrip
            }
        }
        .background {
            if Theme.hasBackground {
                // Its own view with only the few values it uses, so the theme, the rain and the masks are left
                // alone while you type. Inline here they were all worked out again on every keystroke.
                KeyboardBackground(rainHeld: model.rainHeld, blendEdges: model.blendEdges,
                                   vignette: model.vignette ? model.vignetteStrength : nil,
                                   themeVersion: model.themeVersion)
                    .equatable()
            }
        }
        .id(model.themeVersion)
    }

    /// Dec 29 (her pick, build 88): your most-used emoji in a row above the letters. A tap types one.
    private var emojiRow: some View {
        HStack(spacing: 0) {
            ForEach(model.rowEmoji, id: \.self) { emoji in
                Button {
                    model.typeRowEmoji(emoji)
                } label: {
                    Text(emoji)
                        .font(.system(size: model.isLandscape ? 22 : 26))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(emoji)
            }
        }
        .padding(.horizontal, 4)
    }

    /// Emoji or the panel is showing where the keys go.
    private var keysCovered: Bool { (model.emojiOpen && !model.isNumeric) || model.panelOpen }

    // MARK: Keyboard mode

    /// Above the keys: switch to the voice strip, three suggestions, and the mic.
    private var toolbar: some View {
        HStack(spacing: 0) {
            panelHandle
                .opacity(model.isNumeric ? 0 : 1)
                .disabled(model.isNumeric)
            emojiButton
                .opacity(model.isNumeric ? 0 : 1)
                .disabled(model.isNumeric)

            Group {
                if (model.mic == .listening || model.mic == .transcribing)
                    && !(model.micNoticeWhileListening && model.micNotice != nil) {
                    listeningBanner
                } else if let notice = model.micNotice {
                    Text(notice)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.hkSecondary)
                        .lineLimit(3)
                        .minimumScaleFactor(0.8)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 6)
                } else if model.diagnosticsOn {
                    DiagnosticsStrip(diag: model.touchDiag) { model.resetDiagnostics() }
                } else if let flag = model.toneFlag, !model.panelOpen {
                    toneBar(flag)
                } else {
                    suggestionBar
                }
            }
            .frame(maxWidth: .infinity)

            smallMic
                .frame(width: 48, height: model.toolbarHeight)
        }
    }

    /// Top left: tap, or drag up, for the panel with replies, clipboard, tone, translate and tools.
    private var panelHandle: some View {
        Image(systemName: model.panelOpen ? "chevron.down" : "chevron.up")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(model.toneFlag != nil ? Color(uiColor: Theme.action) : Color.hkSecondary)
            .frame(width: 44, height: model.toolbarHeight)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { drag in
                        let up = drag.translation.height < -8
                        let down = drag.translation.height > 8
                        withAnimation(.easeOut(duration: 0.18)) {
                            if up { model.panelOpen = true } else if down { model.panelOpen = false } else { model.panelOpen.toggle() }
                            if model.panelOpen { model.emojiOpen = false }
                        }
                    }
            )
            .accessibilityLabel(model.panelOpen ? "Back to keys" : "More: replies, clipboard, tone, translate")
            .accessibilityAddTraits(.isButton)
    }

    /// Next to the panel arrow: emoji, stickers and GIFs in place of the keys, at the same height.
    private var emojiButton: some View {
        Button {
            withAnimation(.easeOut(duration: 0.18)) {
                model.panelOpen = false
                model.emojiOpen.toggle()
            }
        } label: {
            Image(systemName: model.emojiOpen ? "keyboard" : "face.smiling")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(model.emojiOpen ? Color.hkLabel : Color.hkSecondary)
                .frame(width: 38, height: model.toolbarHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.emojiOpen ? "Back to keys" : "Emoji, stickers and GIFs")
    }

    /// The tone check found something: what it found, and a tap to use the softer version.
    private func toneBar(_ flag: ToneResult) -> some View {
        HStack(spacing: 8) {
            Circle().fill(Color(uiColor: Theme.action)).frame(width: 7, height: 7)
            Text(flag.label)
                .font(.system(size: 14))
                .foregroundStyle(Color.hkSecondary)
                .lineLimit(1)
            Button("Soften") { model.useSofter() }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.hkLabel)
                .buttonStyle(.plain)
            Button { model.toneFlag = nil } label: {
                Image(systemName: "xmark").font(.system(size: 12)).foregroundStyle(Color.hkSecondary)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Keep it as is")
        }
        .padding(.horizontal, 6)
    }

    /// The keys at 84% width, on the side of your thumb, with a small column to move or widen them.
    private var oneHandedKeys: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                if model.oneHanded == .right { OneHandedColumn(model: model) }
                KeyGrid(model: model)
                    .frame(width: (geo.size.width * 0.84).rounded())
                if model.oneHanded == .left { OneHandedColumn(model: model) }
            }
        }
        .frame(height: model.gridHeight)
    }

    @ViewBuilder private var suggestionBar: some View {
        if model.suggestions.first?.kind == .candidate {
            CandidateBar(model: model)
        } else {
        HStack(spacing: 0) {
            let compactEmoji = model.suggestions.count > 3 && model.suggestions.contains(where: { $0.kind != .emoji })
            ForEach(Array(model.suggestions.enumerated()), id: \.offset) { index, suggestion in
                if index > 0 {
                    Rectangle().fill(Color.hkSecondary.opacity(0.35)).frame(width: 1, height: 22)
                }
                Button { model.pick(suggestion) } label: {
                    Group {
                        if suggestion.kind == .emoji {
                            Text(suggestion.text)
                                .font(.system(size: 21))
                                .frame(minWidth: compactEmoji ? 44 : nil,
                                       maxWidth: compactEmoji ? 44 : .infinity,
                                       maxHeight: .infinity)
                        } else if Theme.vfd {
                            // The likeliest word lights in the highlight colour, like the preview.
                            VFDText(suggestion.text, color: suggestion.isDefault ? Color(uiColor: Theme.action) : .hkLabel)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .clipped()
                        } else {
                            Text(suggestion.text)
                                .font(.system(size: 17, weight: suggestion.isDefault ? .semibold : .regular))
                                .foregroundStyle(Color.hkLabel)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(suggestion.isDefault ? Color.hkKey.opacity(0.55) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                    .padding(.vertical, 5)
                    .padding(.horizontal, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        }
    }

    private var listeningBanner: some View {
        HStack(spacing: 8) {
            LevelBars(level: model.mic == .listening ? model.level : 0, color: .hkListening)
                .frame(width: 34, height: 18)
            if Theme.vfd {
                VFDText(model.mic == .listening ? "Listening" : "Finishing", color: .hkLabel)
            } else {
                Text(model.mic == .listening ? "Listening" : "Finishing…")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.hkSecondary)
            }
        }
    }

    private var smallMic: some View {
        Button { model.micTapped() } label: {
            ZStack {
                Circle()
                    .fill(model.mic == .listening ? Color.hkListening : Color.hkSpecial)
                    .frame(width: 34, height: 34)
                    .scaleEffect(model.mic == .listening ? 1 + CGFloat(model.level) * 0.18 : 1)
                    .animation(.easeOut(duration: 0.08), value: model.level)
                Image(systemName: micIcon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(model.mic == .listening ? Color.white : Color.hkLabel)
            }
            // The whole 48-point spot beside the suggestions takes the tap, not just the 34-point circle in it
            // (taps around the circle used to do nothing). The circle looks and sits the same.
            .frame(width: 48, height: model.toolbarHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!model.hasFullAccess)
        .opacity(model.hasFullAccess ? 1 : 0.4)
        .accessibilityLabel(micLabel)
    }

    // MARK: Dictation mode

    /// Just the voice controls: globe, show keys, the big mic, delete, return.
    private var voiceStrip: some View {
        HStack(spacing: 6) {
            if model.showsGlobe {
                stripKey(systemImage: "globe") { model.advance() }
            }
            stripKey(systemImage: "keyboard") { model.toggleExpanded() }
                .accessibilityLabel("Show keys")

            Button { model.micTapped() } label: {
                HStack(spacing: 10) {
                    if model.mic == .listening {
                        LevelBars(level: model.level, color: .white).frame(width: 30, height: 18)
                    } else {
                        Image(systemName: micIcon)
                    }
                    if Theme.vfd {
                        VFDText(micLabel, color: model.mic == .listening ? .white : .hkLabel)
                    } else {
                        Text(micLabel).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(model.mic == .listening ? Color.white : Color.hkLabel)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(micFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .hkShadow, radius: 0, x: 0, y: 1)
            }
            .buttonStyle(.plain)
            .disabled(!model.hasFullAccess)
            .accessibilityLabel(micLabel)

            RepeatingDeleteKey(delete: { model.deleteBackward(word: $0) }, onDown: { model.keyDown(.delete) })
            stripKey(systemImage: "return") { model.typeReturn() }
        }
        .frame(height: 46)
        .padding(.horizontal, 4)
        .padding(.top, 6)
    }

    private func stripKey(systemImage: String, action: @escaping () -> Void) -> some View {
        Button {
            model.keyDown(.globe)
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 18))
                .foregroundStyle(Color.hkLabel)
                .frame(width: 46, height: 46)
                .background(Color.hkSpecial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: .hkShadow, radius: 0, x: 0, y: 1)
        }
        .buttonStyle(.plain)
    }

    private var micFill: Color {
        switch model.mic {
        case .listening: return .hkListening
        case .transcribing: return Color.hkSpecial.opacity(0.7)
        default: return .hkKey
        }
    }

    private var micIcon: String {
        switch model.mic {
        case .idle, .waitingForApp: return "mic.fill"
        case .listening: return "waveform"
        case .transcribing: return "ellipsis"
        }
    }

    private var micLabel: String {
        guard model.hasFullAccess else { return "Turn on Full Access" }
        switch model.mic {
        case .idle: return model.micNotice ?? "Talk"
        case .waitingForApp: return "Swipe back to your app"
        case .listening: return "Listening · tap to stop"
        case .transcribing: return "Typing it…"
        }
    }
}

/// The theme behind the keys: its colour, picture or texture, the Matrix rain, and the faded edges.
struct KeyboardBackground: View, Equatable {
    var rainHeld: Bool
    var blendEdges: Bool
    var vignette: Double?
    var themeVersion: Int

    var body: some View {
        ZStack {
            // Nothing is drawn under the faded edges, so they melt into the glass panel iOS draws around
            // the keyboard, whatever colour the app tints it. (Build 31 and earlier painted a fixed dark
            // grey there in dark mode, which framed the keys in a dark box inside iOS's tinted panel.)
            // With glass keys the theme's colour is see-through, so it blends with the glass iOS draws
            // around the keyboard (the strip on top and the globe area below are Apple's, not ours).
            ZStack {
                ThemeBackground()
                    .opacity(Theme.glass && Theme.photo == nil ? 0.5 : 1)
                // Matrix rain sits above the dimmed colour at its own strength. Halved with the
                // background (as before build 28) it was a fifth as bright and lost under the glass keys.
                if Theme.rain {
                    DigitalRain(color: Color(uiColor: Theme.label), paused: rainHeld)
                        .opacity(0.6)
                }
            }
            .mask {
                EdgeMask(fade: blendEdges, vignette: vignette)
            }
        }
        // Top corners follow the curve of iOS's strip above the keys instead of sticking out past it.
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: EdgeMask.topCorner,
                                          topTrailingRadius: EdgeMask.topCorner, style: .continuous))
    }
}

/// The UIKit key grid inside SwiftUI.
struct KeyGrid: UIViewRepresentable {
    @ObservedObject var model: KeyboardModel

    func makeUIView(context: Context) -> KeyGridView {
        let view = KeyGridView(frame: .zero)
        view.host = model
        return view
    }

    func updateUIView(_ view: KeyGridView, context: Context) {
        view.host = model
        view.apply(model.gridConfig)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: KeyGridView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? (model.keyboardWidth > 0 ? model.keyboardWidth : 320), height: model.gridHeight)
    }
}

/// Five bars that rise with the mic level.
struct LevelBars: View {
    var level: Float
    var color: Color
    private let shape: [CGFloat] = [0.45, 0.75, 1, 0.75, 0.45]

    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<5, id: \.self) { i in
                    Capsule()
                        .fill(color)
                        .frame(height: max(3, geo.size.height * shape[i] * CGFloat(max(0.12, level))))
                }
            }
            .frame(maxHeight: .infinity)
            .animation(.easeOut(duration: 0.08), value: level)
        }
    }
}

/// Delete on the voice strip: tap deletes a character, holding repeats and then takes whole words.
struct RepeatingDeleteKey: View {
    var delete: (Bool) -> Void
    var onDown: () -> Void
    @State private var timer: Timer?
    @State private var count = 0
    @State private var pressed = false
    /// True while a finger is down. SwiftUI puts it back when the touch ends or is cancelled (the keyboard
    /// closing, the strip switching to keys); a cancelled drag never calls onEnded, so the repeat stops here too.
    @GestureState private var touching = false

    var body: some View {
        Image(systemName: "delete.left")
            .font(.system(size: 18))
            .foregroundStyle(Color.hkLabel)
            .frame(width: 46, height: 46)
            .background(pressed ? Color.hkKey : Color.hkSpecial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .shadow(color: .hkShadow, radius: 0, x: 0, y: 1)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($touching) { _, state, _ in state = true }
                    .onChanged { _ in
                        guard !pressed else { return }
                        pressed = true
                        onDown()
                        delete(false)
                        count = 0
                        let step = delete
                        let counter = $count
                        timer = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { _ in
                            MainActor.assumeIsolated {
                                counter.wrappedValue += 1
                                let n = counter.wrappedValue
                                guard n > 5 else { return }
                                if n > 17 { if n % 3 == 0 { step(true) } } else { step(false) }
                            }
                        }
                    }
                    .onEnded { _ in stopRepeating() }
            )
            .onChange(of: touching) { _, down in if !down { stopRepeating() } }
            .onDisappear { stopRepeating() }
            .accessibilityLabel("Delete")
            .accessibilityAddTraits(.isButton)
    }

    private func stopRepeating() {
        pressed = false
        timer?.invalidate()
        timer = nil
    }
}

/// Where the theme shows: soft fades at the top and bottom edges, and an optional oval vignette.
struct EdgeMask: View {
    var fade: Bool
    /// Vignette strength 0...1, or nil for none.
    var vignette: Double?

    /// The curve of iOS's strip above the keys, measured from a screenshot on the phone (about 18 points).
    static let topCorner: CGFloat = 18
    private static let topFade: CGFloat = 16
    /// Longer at the bottom so the space row's backdrop melts into iOS's strip under the keys.
    private static let bottomFade: CGFloat = 26

    var body: some View {
        GeometryReader { geo in
            let h = max(geo.size.height, 1)
            Group {
                if fade {
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: min(Self.topFade / h, 0.4)),
                        .init(color: .black, location: max(1 - Self.bottomFade / h, 0.6)),
                        .init(color: .clear, location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                } else {
                    Color.black
                }
            }
            .mask {
                if let s = vignette {
                    // 0.5 reaches the middle of each edge; the corners sit at about 0.71.
                    let end = 0.78 - 0.2 * s
                    let start = max(0.05, end - (0.18 + 0.3 * s))
                    EllipticalGradient(stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: start / end),
                        .init(color: .clear, location: 1),
                    ], center: .center, startRadiusFraction: 0, endRadiusFraction: end)
                } else {
                    Color.black
                }
            }
        }
    }
}

/// The iPhone Duo open: the mic, emoji, the panel, undo and join in the gap between the split halves.
/// It stops above the space bar, and keeps a margin on each side so a slip off a key still types that key.
struct MiddleTools: View {
    @ObservedObject var model: KeyboardModel

    var body: some View {
        // Same gap as the key grid's split (26% of the width), less the margins the keys keep. Only the tools
        // themselves take touches; everything around them is the keys underneath.
        let gap = (model.keyboardWidth * 0.26).rounded()
        let width = max(60, gap - 28)
        let height = max(60, model.gridHeight - model.rowHeight - 6)
        VStack(spacing: 6) {
            Button { model.micTapped() } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(model.mic == .listening ? Color.hkListening : Color.hkSpecial)
                    if model.mic == .listening {
                        LevelBars(level: model.level, color: .white).frame(width: 34, height: 20)
                    } else {
                        Image(systemName: model.mic == .transcribing ? "ellipsis" : "mic.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(Color.hkLabel)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!model.hasFullAccess)
            .opacity(model.hasFullAccess ? 1 : 0.4)
            .accessibilityLabel(model.mic == .listening ? "Stop dictation" : "Dictate")

            HStack(spacing: 6) {
                tool("face.smiling", "Emoji, stickers and GIFs") {
                    withAnimation(.easeOut(duration: 0.18)) { model.panelOpen = false; model.emojiOpen = true }
                }
                tool("chevron.up", "More: replies, clipboard, tone, translate") {
                    withAnimation(.easeOut(duration: 0.18)) { model.emojiOpen = false; model.panelOpen = true }
                }
            }
            HStack(spacing: 6) {
                tool("arrow.uturn.backward", "Undo") { model.undoLast() }
                    .opacity(model.canUndo ? 1 : 0.4)
                    .disabled(!model.canUndo)
                tool("rectangle.compress.horizontal", "Join the keys") { model.setSplit(false) }
            }
        }
        .frame(width: width, height: height)
        .padding(.top, 4)
    }

    private func tool(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.hkLabel)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.hkSpecial.opacity(0.7), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
