import SwiftUI
import Translation

/// The pull-up panel: drag the chevron at the top left up (or tap it) and the keys give way to things to
/// say, your clipboard, the tone check, quick translate and a few tools. Everything here runs on the phone.
struct AssistPanel: View {
    @ObservedObject var model: KeyboardModel

    enum Tab: String, CaseIterable, Identifiable {
        case say = "Say", clipboard = "Clipboard", tone = "Tone", translate = "Translate", tools = "Tools"
        case settings = "Settings"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .say: return "text.bubble"
            case .clipboard: return "doc.on.clipboard"
            case .tone: return "face.smiling"
            case .translate: return "character.bubble"
            case .tools: return "slider.horizontal.3"
            case .settings: return "gearshape"
            }
        }
    }

    @State private var tab: Tab = .say

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(Tab.allCases) { item in
                    Button { tab = item } label: {
                        VStack(spacing: 2) {
                            Image(systemName: item.icon).font(.system(size: 15, weight: .medium))
                            Text(item.rawValue).font(.system(size: 10, weight: .medium)).lineLimit(1)
                        }
                        .foregroundStyle(tab == item ? Color.hkLabel : Color.hkSecondary)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(tab == item ? Color.hkKey.opacity(0.6) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6)

            Group {
                switch tab {
                case .say: SayTab(model: model)
                case .clipboard: ClipboardTab(model: model)
                case .tone: ToneTab(model: model)
                case .translate: TranslateTab(model: model)
                case .tools: ToolsTab(model: model)
                case .settings: SettingsTab(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // Every tab's list keeps a little room under its last row, and a short one doesn't bounce.
            .contentMargins(.bottom, 8, for: .scrollContent)
            .scrollBounceBehavior(.basedOnSize)
            .clipped()
        }
        .padding(.top, 4)
        .onAppear { if model.toneFlag != nil { tab = .tone } }
    }
}

/// A row you tap to put its text in the field.
private struct PanelRow: View {
    var text: String
    var trailing: AnyView? = nil
    var action: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: action) {
                Text(text)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.hkLabel)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let trailing { trailing }
        }
        .background(Color.hkKey.opacity(0.55), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

private struct PanelNote: View {
    var text: String
    var body: some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(Color.hkSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .padding(.horizontal, 12)
    }
}

// MARK: Say

private struct SayTab: View {
    @ObservedObject var model: KeyboardModel
    @State private var ideas: [String] = []
    @State private var loading = false
    @State private var asked = false
    private let suggester = ReplySuggester()

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                if !Prefs.replySuggestions {
                    PanelNote(text: "Suggested replies are off. Turn them on in the Hushkeys app.")
                } else if !ReplySuggester.available {
                    PanelNote(text: "Suggested replies need Apple Intelligence turned on for this iPhone.")
                } else if loading {
                    ProgressView().padding(.top, 20)
                } else if ideas.isEmpty && asked {
                    PanelNote(text: "Nothing to suggest yet. Type a few words or copy the message you're answering.")
                } else {
                    ForEach(ideas, id: \.self) { idea in
                        PanelRow(text: idea) { model.insertFromPanel(idea) }
                    }
                }
            }
            .padding(.horizontal, 8)
        }
        .task { await load() }
    }

    private func load() async {
        guard Prefs.replySuggestions, ReplySuggester.available, !loading, ideas.isEmpty else { return }
        loading = true
        // The message you're answering, when you copied it; only what's already in the tray, so this
        // never reads the clipboard by itself.
        let copied = Prefs.clipboardTray ? ClipboardTray.shared.items.first?.text : nil
        ideas = await suggester.suggest(context: model.fieldText, copied: copied)
        loading = false
        asked = true
    }
}

// MARK: Clipboard

private struct ClipboardTab: View {
    @ObservedObject var model: KeyboardModel
    @State private var items: [ClipboardTray.Item] = []

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                if !Prefs.clipboardTray {
                    PanelNote(text: "The clipboard tray is off. Turn it on in the Hushkeys app.")
                } else if !model.hasFullAccess {
                    PanelNote(text: "The clipboard tray needs Allow Full Access for Hushkeys in Settings.")
                } else if items.isEmpty {
                    PanelNote(text: "Copy something and it shows up here. Kept on this iPhone only.")
                } else {
                    ForEach(items) { item in
                        PanelRow(text: item.text, trailing: AnyView(buttons(for: item))) {
                            model.insertFromPanel(item.text)
                        }
                    }
                    Button("Clear unpinned") {
                        ClipboardTray.shared.clearUnpinned()
                        items = ClipboardTray.shared.items
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(Color.hkSecondary)
                    .padding(.top, 4)
                }
            }
            .padding(.horizontal, 8)
        }
        .onAppear {
            guard Prefs.clipboardTray, model.hasFullAccess else { return }
            ClipboardTray.shared.capture()
            items = ClipboardTray.shared.items
        }
    }

    private func buttons(for item: ClipboardTray.Item) -> some View {
        HStack(spacing: 0) {
            Button {
                ClipboardTray.shared.togglePin(item.id)
                items = ClipboardTray.shared.items
            } label: {
                Image(systemName: item.pinned ? "pin.fill" : "pin")
                    .frame(width: 34, height: 34)
            }
            Button {
                ClipboardTray.shared.remove(item.id)
                items = ClipboardTray.shared.items
            } label: {
                Image(systemName: "xmark").frame(width: 34, height: 34)
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 13))
        .foregroundStyle(Color.hkSecondary)
    }
}

// MARK: Tone

private struct ToneTab: View {
    @ObservedObject var model: KeyboardModel
    @State private var checking = false
    @State private var checkedFine = false

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                if !Prefs.toneCheck {
                    PanelNote(text: "Tone check is off. Turn it on in the Hushkeys app.")
                } else if !ToneChecker.available {
                    PanelNote(text: "Tone check needs Apple Intelligence turned on for this iPhone.")
                } else if let flag = model.toneFlag {
                    Text(flag.label)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color(uiColor: Theme.action))
                    PanelRow(text: flag.softer) { model.useSofter(); model.panelOpen = false }
                    Text("Tap the softer version to use it instead.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.hkSecondary)
                } else if checking {
                    ProgressView().padding(.top, 20)
                } else {
                    PanelNote(text: checkedFine ? "Reads fine as it is." : "Checks whether your message reads sharper than you mean.")
                    Button("Check my message") { Task { await check() } }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.hkLabel)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Color.hkKey, in: Capsule())
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
        }
    }

    private func check() async {
        let text = model.fieldText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { checkedFine = false; return }
        checking = true
        let result = await model.tone.check(text)
        checking = false
        model.toneFlag = result
        checkedFine = result == nil
    }
}

// MARK: Translate

private struct TranslateTab: View {
    @ObservedObject var model: KeyboardModel
    @State private var target = Prefs.translateTarget
    @State private var result: String?
    @State private var problem: String?
    @State private var working = false
    private let translator = QuickTranslator()

    private var targetName: String {
        QuickTranslator.languages.first(where: { $0.code == target })?.name ?? target
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                HStack {
                    Menu {
                        ForEach(QuickTranslator.languages, id: \.code) { language in
                            Button(language.name) {
                                target = language.code
                                Prefs.translateTarget = language.code
                                result = nil
                                problem = nil
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("To \(targetName)").lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 11))
                        }
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.hkLabel)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.hkKey.opacity(0.6), in: Capsule())
                    }
                    Spacer()
                    Button("Translate") { Task { await run() } }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color(uiColor: Theme.actionLabel))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color(uiColor: Theme.action), in: Capsule())
                        .buttonStyle(.plain)
                        .disabled(working)
                }
                if working {
                    ProgressView().padding(.top, 10)
                } else if let problem {
                    PanelNote(text: problem)
                } else if let result {
                    PanelRow(text: result) { model.insertFromPanel(result, replacingAll: true) }
                    Text("Tap to replace your message with it.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.hkSecondary)
                } else {
                    PanelNote(text: "Translates what you've typed, on this iPhone.")
                }
            }
            .padding(.horizontal, 8)
        }
    }

    private func run() async {
        let text = model.fieldText
        working = true
        problem = nil
        result = nil
        switch await translator.translate(text, to: Locale.Language(identifier: target)) {
        case .success(let translated): result = translated
        case .failure(let error): problem = error.message
        }
        working = false
    }
}

// MARK: Tools

private struct ToolsTab: View {
    @ObservedObject var model: KeyboardModel

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    tool("Undo", "arrow.uturn.backward", enabled: model.canUndo) { model.undoLast() }
                    tool("Voice only", "waveform") { model.panelOpen = false; model.toggleExpanded() }
                    tool(model.size == .full ? "Slim here" : "Full here",
                         model.size == .full ? "rectangle.compress.vertical" : "rectangle.expand.vertical") {
                        model.setSize(model.size == .full ? .slim : .full)
                    }
                }
                HStack(spacing: 6) {
                    tool("Left hand", "keyboard.onehanded.left", on: model.oneHanded == .left) {
                        model.setOneHanded(model.oneHanded == .left ? .off : .left); model.panelOpen = false
                    }
                    tool("Right hand", "keyboard.onehanded.right", on: model.oneHanded == .right) {
                        model.setOneHanded(model.oneHanded == .right ? .off : .right); model.panelOpen = false
                    }
                    tool("Write", "pencil.and.scribble", on: model.writingOn) {
                        model.setWriting(!model.writingOn); model.panelOpen = false
                    }
                    if DuoScreen.isDuo && (model.wideScreen || model.isLandscape) {
                        tool("Split", "rectangle.split.2x1", on: model.splitLandscape) {
                            model.setSplit(!model.splitLandscape); model.panelOpen = false
                        }
                    }
                }
                Text((model.size == .full ? "Slim hides the number row \(model.sizePlace)." : "Slim \(model.sizePlace).")
                     + " Hold the space bar and slide to move the cursor.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.hkSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 6)
        }
    }

    private func tool(_ title: String, _ icon: String, on: Bool = false, enabled: Bool = true,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 16))
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(on ? Color(uiColor: Theme.actionLabel) : Color.hkLabel)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(on ? Color(uiColor: Theme.action) : Color.hkKey.opacity(0.6),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}

/// Settings in the keyboard itself (Dec 27, her words: "I want the little up arrow to include the settings"):
/// the typing settings you'd change most, changed here at once and saved, the same as on the app's Typing
/// screen. Everything else stays in the app.
private struct SettingsTab: View {
    @ObservedObject var model: KeyboardModel
    @State private var autocorrect = Prefs.autocorrectStrength
    @State private var touch = Prefs.touchCorrection
    @State private var swipe = Prefs.swipeTyping
    @State private var blobs = Prefs.gooNextLetter && (Prefs.gooMelt || Prefs.gooRound)
    @State private var tune = Prefs.autoTune
    @State private var size = Prefs.keySize

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                choice("Autocorrect", ["Off", "Light", "Strong"], autocorrect) { level in
                    autocorrect = level
                    Prefs.autocorrectStrength = level
                    model.autocorrectLevel = level
                    model.autocorrectPref = level > 0
                }
                choice("Touch correction", ["Off", "Light", "Strong"], touch) { level in
                    touch = level
                    Prefs.touchCorrection = level
                    model.touchCorrection = level
                    model.likelyKeys = level >= 2
                    model.refreshGooKeys()
                }
                choice("Key size", ["Smaller", "Standard", "Bigger"], size) { level in
                    size = level
                    Prefs.keySize = level
                    model.keySize = level
                }
                switchRow("Swipe typing", swipe) { on in
                    swipe = on
                    Prefs.swipeTyping = on
                    model.swipeEnabled = on
                }
                switchRow("Keys swell into blobs", blobs) { on in
                    blobs = on
                    Prefs.gooNextLetter = on
                    Prefs.gooMelt = on
                    Prefs.gooRound = on
                    model.gooNextLetter = on
                    model.gooMelt = on
                    model.gooRound = on
                    model.refreshGooKeys()
                    model.objectWillChange.send()
                }
                switchRow("Tune itself as I type", tune) { on in
                    tune = on
                    Prefs.autoTune = on
                    model.autoTuneOn = on
                }
                Text("Every other setting is in the Hushkeys app.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.hkSecondary)
            }
            .padding(.horizontal, 6)
        }
        .onAppear { sync() }
    }

    private func sync() {
        autocorrect = model.autocorrectLevel
        touch = model.touchCorrection
        swipe = model.swipeEnabled
        blobs = model.gooNextLetter && (model.gooMelt || model.gooRound)
        tune = model.autoTuneOn
        size = model.keySize
    }

    private func choice(_ title: String, _ names: [String], _ current: Int,
                        set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.hkLabel)
                .frame(width: 112, alignment: .leading)
            ForEach(names.indices, id: \.self) { i in
                Button { set(i) } label: {
                    Text(names[i])
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(i == current ? Color(uiColor: Theme.actionLabel) : Color.hkLabel)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(i == current ? Color(uiColor: Theme.action) : Color.hkKey.opacity(0.6),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func switchRow(_ title: String, _ on: Bool, set: @escaping (Bool) -> Void) -> some View {
        Button { set(!on) } label: {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.hkLabel)
                Spacer()
                Text(on ? "On" : "Off")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(on ? Color(uiColor: Theme.actionLabel) : Color.hkLabel)
                    .frame(width: 56, height: 30)
                    .background(on ? Color(uiColor: Theme.action) : Color.hkKey.opacity(0.6),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The side column next to the one-handed keyboard: move it to the other side, or go back to full width.
struct OneHandedColumn: View {
    @ObservedObject var model: KeyboardModel

    var body: some View {
        VStack(spacing: 14) {
            Button {
                model.setOneHanded(model.oneHanded == .left ? .right : .left)
            } label: {
                Image(systemName: model.oneHanded == .left ? "chevron.right" : "chevron.left")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Move to the other side")
            Button { model.setOneHanded(.off) } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Full width")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.hkSecondary)
        .frame(maxHeight: .infinity)
    }
}
