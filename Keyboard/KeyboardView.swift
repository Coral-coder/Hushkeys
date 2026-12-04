import SwiftUI

struct KeyboardView: View {
    @ObservedObject var model: KeyboardModel

    private let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map { $0.map(String.init) }

    var body: some View {
        VStack(spacing: 6) {
            if model.expanded { typingKeys }
            voiceStrip
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
    }

    /// Always visible: globe, bars handle, the mic, delete, return.
    private var voiceStrip: some View {
        HStack(spacing: 6) {
            if model.showsGlobe {
                key(systemImage: "globe", width: 40) { model.advance() }
            }
            Button { model.expanded.toggle() } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 36, height: 40)
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel(model.expanded ? "Hide keys" : "Show keys")

            micButton

            key(systemImage: "delete.left", width: 44) { model.delete() }
            key(systemImage: "return", width: 44) { model.newline() }
        }
        .frame(height: 40)
    }

    private var micButton: some View {
        Button { model.micTapped() } label: {
            HStack(spacing: 8) {
                Image(systemName: micIcon)
                Text(micLabel).lineLimit(1).minimumScaleFactor(0.7)
            }
            .font(.system(size: 16, weight: .semibold))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(micColor, in: RoundedRectangle(cornerRadius: 10))
            .foregroundStyle(.white)
        }
        .disabled(!model.hasFullAccess)
        .lineLimit(1)
        .accessibilityLabel(micLabel)
    }

    private var micIcon: String {
        switch model.mic {
        case .idle, .waitingForApp: return "mic.fill"
        case .listening: return "stop.fill"
        case .transcribing: return "ellipsis"
        }
    }

    private var micLabel: String {
        guard model.hasFullAccess else { return "Turn on Full Access" }
        switch model.mic {
        case .idle: return "Talk"
        case .waitingForApp: return "Swipe back, then tap"
        case .listening: return model.liveText.isEmpty ? "Done" : String(model.liveText.suffix(28))
        case .transcribing: return "Typing it…"
        }
    }

    private var micColor: Color {
        switch model.mic {
        case .listening: return .red
        case .transcribing: return .gray
        default: return .accentColor
        }
    }

    private var typingKeys: some View {
        VStack(spacing: 6) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(spacing: 4) {
                    if index == 2 {
                        key(systemImage: model.shifted ? "shift.fill" : "shift", width: 36) { model.shifted.toggle() }
                    }
                    ForEach(rows[index], id: \.self) { letter in
                        key(label: model.shifted ? letter.uppercased() : letter) { model.type(letter) }
                    }
                    if index == 2 {
                        key(label: ",", width: 28) { model.type(",") }
                        key(label: ".", width: 28) { model.type(".") }
                    }
                }
            }
            key(label: "space") { model.space() }
        }
    }

    private func key(label: String, width: CGFloat? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 17))
                .frame(maxWidth: width ?? .infinity, minHeight: 34)
                .frame(width: width)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(.primary)
        }
    }

    private func key(systemImage: String, width: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: width, height: 40)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(.primary)
        }
    }
}
