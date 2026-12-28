import SwiftUI

/// The walkthrough (Dec 27-28, her words: "a walkthrough of all of these features... give an explanation as to
/// how each of them work", "a tutorial for how to configure everything appropriately"; her pick: a guided tour).
/// One card at a time: what a feature does, the setting that suits fast, accurate typing, and a button that opens
/// that setting's screen. It opens once after the update and any time from Walkthrough on the front page.
struct WalkthroughView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    enum Screen { case typing, keys, feel, theme, dictation, touch }

    struct Card: Identifiable {
        let id = UUID()
        let group: String
        let title: String
        let what: String
        let suggested: String
        let screen: Screen
    }

    static let cards: [Card] = [
        Card(group: "Welcome", title: "Setting up Hushkeys",
             what: "This tour goes through every feature, one card at a time: what it does and the setting that suits fast, accurate typing. Every setting also has an (i) beside it that explains it.",
             suggested: "Swipe through, or open a setting from its card and come back.", screen: .typing),
        Card(group: "Typing", title: "Tune itself as I type",
             what: "Every 300 letters, Hushkeys looks at your fixes and backspaces and moves one setting a small step to suit you. Each change shows on the Typing screen.",
             suggested: "On.", screen: .typing),
        Card(group: "Typing", title: "Reset my typing profile",
             what: "Starts over from a plain keyboard: forgets where you hit each key, grown keys, learned words and recent typing. It asks before putting settings back too.",
             suggested: "Only when typing feels wrong after a big change.", screen: .typing),
        Card(group: "Typing", title: "Swipe typing",
             what: "Slide across the letters to type a whole word. Sensitivity sets how long a slide must be to count, so taps that slip stay taps.",
             suggested: "On, with sensitivity a little toward Firm.", screen: .typing),
        Card(group: "Typing", title: "Autocorrect",
             what: "Off leaves every word as typed. Light fixes only words that aren't words. Strong also swaps short rare words and joined words. Anything with a number stays as typed.",
             suggested: "Strong.", screen: .typing),
        Card(group: "Typing", title: "Touch correction",
             what: "Reads each tap toward where you usually aim. Strong also lets the likeliest next letter reach past its edge and fixes words from where your fingers landed.",
             suggested: "Strong.", screen: .typing),
        Card(group: "Typing", title: "Fix while typing",
             what: "When you pause, the word you're on gets the fix it would get at the space. Backspace right after puts it back.",
             suggested: "After 1 s.", screen: .typing),
        Card(group: "Typing", title: "Real words, square hits and your usual spot",
             what: "A real word only changes when the next word makes the fix far likelier. A dead-centre tap is trusted as meant, and every tap is measured from the spot you usually hit on that key.",
             suggested: "100 times likelier, count strongly, counts heavily.", screen: .typing),
        Card(group: "Typing", title: "New words and numbers in words",
             what: "A word the dictionary doesn't know is left alone once you've typed it a few times. A digit typed between letters becomes the letter under it, so b3cause becomes because.",
             suggested: "3 uses, and fix numbers in words on.", screen: .typing),
        Card(group: "Typing", title: "Typo model and recent typing",
             what: "The typo model decides how unusual a word must be to be checked again once the next word is in. Recent typing steers fixes toward what you're writing about, kept locked on the phone.",
             suggested: "Flags more words, and 24 h.", screen: .typing),
        Card(group: "Touch areas", title: "Touch areas warp to how you type",
             what: "Unseen, the touch areas of the letters likely to come next grow from their middles and unlikely ones shrink. The likeliest key also moves toward the spot you usually hit it.",
             suggested: "On, grow up to 30%, shrink up to 25%, move 30% and at most 25%.", screen: .typing),
        Card(group: "Touch areas", title: "Keys swelling into blobs",
             what: "Likely next letter swells makes the keys you see swell and move with their touch areas. Melt together and Get rounder shape them into blobs. Shadows show each touch area.",
             suggested: "Off, unless you want to see it.", screen: .typing),
        Card(group: "Touch areas", title: "Learning from fixes",
             what: "When a key that grew because it was predicted catches your tap and you fix it, nothing grows: the key you meant becomes likelier after those letters. Keys you miss grow can make a key you keep missing bigger for good.",
             suggested: "Teach context on, every key touching it, keys you miss grow off.", screen: .typing),
        Card(group: "Typing", title: "Predictions and punctuation",
             what: "Smart predictions suggest next words with Apple Intelligence on this iPhone. Auto-capitalization starts sentences with a capital. Two spaces type a full stop.",
             suggested: "All on.", screen: .typing),
        Card(group: "Keys and layout", title: "Key size and layout",
             what: "Smaller, Standard and Bigger change the row height and the gaps between keys. This screen also has one-handed mode, the edge-to-edge look, and helpers like the clipboard tray, suggested replies and shake to undo.",
             suggested: "Standard.", screen: .keys),
        Card(group: "Feel and sounds", title: "Haptics and key sounds",
             what: "A tap you can feel and a click you can hear on each key, with their strength, pitch and volume.",
             suggested: "Whatever feels right to you.", screen: .feel),
        Card(group: "Theme", title: "Theme",
             what: "Colours, glass keys, your own picture and moving backgrounds. Moving backgrounds use a little more battery.",
             suggested: "Moving background off unless you like it.", screen: .theme),
        Card(group: "Dictation", title: "Dictation",
             what: "Whether the keyboard starts listening when it opens, which mic it uses, and how this app stays ready to dictate from the Action Button or Control Center.",
             suggested: "Microphone: as I left it.", screen: .dictation),
        Card(group: "Touch log and learning", title: "Touch log and learning",
             what: "The touch log writes down every press so a missed key can be traced. Here too: the heat map, calibration and clearing learned words.",
             suggested: "Keep the touch log on while Hushkeys is being tuned.", screen: .touch),
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TabView(selection: $page) {
                    ForEach(Array(Self.cards.enumerated()), id: \.element.id) { index, card in
                        cardView(card).tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .indexViewStyle(.page(backgroundDisplayMode: .always))
                HStack {
                    Button("Back") { withAnimation { page = max(0, page - 1) } }
                        .disabled(page == 0)
                    Spacer()
                    Text("\(page + 1) of \(Self.cards.count)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if page == Self.cards.count - 1 {
                        Button("Done") { dismiss() }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button("Next") { withAnimation { page = min(Self.cards.count - 1, page + 1) } }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .padding()
            }
            .navigationTitle("Walkthrough")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }

    private func cardView(_ card: Card) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(card.group.uppercased())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(card.title)
                    .font(.title2.weight(.semibold))
                Text(card.what)
                    .font(.body)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Suggested")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(card.suggested)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
                NavigationLink {
                    destination(card.screen)
                } label: {
                    Label("Open this setting", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.bordered)
            }
            .padding()
            .padding(.bottom, 40)
        }
    }

    @ViewBuilder
    private func destination(_ screen: Screen) -> some View {
        switch screen {
        case .typing: TypingSettingsScreen()
        case .keys: KeyboardExtrasScreen()
        case .feel: FeelScreen()
        case .theme: ThemeScreen()
        case .dictation: DictationSettingsScreen()
        case .touch: TouchSettingsScreen()
        }
    }
}
