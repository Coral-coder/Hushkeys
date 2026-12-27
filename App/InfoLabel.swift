import SwiftUI

/// A setting's name with a small (i) beside it (Dec 27, her pick: "An (i) on every setting"). Tapping the (i)
/// shows how that setting works, in a small bubble by it; tapping the setting itself still changes it.
struct InfoLabel: View {
    let title: String
    let info: String
    @State private var showing = false

    init(_ title: String, _ info: String) {
        self.title = title
        self.info = info
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            Button {
                showing = true
            } label: {
                Image(systemName: "info.circle")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("How \(title) works")
            .popover(isPresented: $showing) {
                Text(info)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding()
                    .frame(idealWidth: 320)
                    .presentationCompactAdaptation(.popover)
            }
        }
    }
}
