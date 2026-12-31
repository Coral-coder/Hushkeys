import SwiftUI

/// Chinese and Japanese candidates: a row you can scroll sideways, best first, in place of the three
/// suggestion slots. Tapping one types it (see LanguageInput.swift).
struct CandidateBar: View {
    @ObservedObject var model: KeyboardModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 2) {
                ForEach(Array(model.suggestions.enumerated()), id: \.offset) { _, suggestion in
                    Button { model.pick(suggestion) } label: {
                        Text(suggestion.text)
                            .font(.system(size: 19, weight: suggestion.isDefault ? .semibold : .regular))
                            .foregroundStyle(Color.hkLabel)
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .frame(minWidth: 40, maxHeight: .infinity)
                            .background(suggestion.isDefault ? Color.hkKey.opacity(0.55) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)
        }
        // Since iOS 26 a scroll view blurs its content at its edges by default (the scroll edge effect, made for
        // lists under toolbars). This row is the only scroll view in the bar, and its candidates came out
        // blurred where the three plain suggestions never did, so the effect is off here on every edge.
        .scrollEdgeEffectHidden(true, for: .all)
        // New candidates start from the left again.
        .id(model.suggestions.prefix(3).map(\.text).joined(separator: "\u{1F}") + "\(model.suggestions.count)")
    }
}
