import SwiftUI
import UIKit

/// The touch log the keyboard writes (Keep a touch log, or touch diagnostics): read it, copy it, share it or clear it.
struct TouchLogScreen: View {
    @State private var text = ""
    @State private var missesOnly = false
    @State private var copied = false

    private var shown: String {
        guard missesOnly else { return text }
        return text.split(separator: "\n")
            .filter { $0.contains("MISS?") || $0.contains("---") }
            .joined(separator: "\n")
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                Text(shown.isEmpty ? "Nothing yet. Keep a touch log is on unless you turned it off: open the keyboard and type." : shown)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                Color.clear.frame(height: 1).id("end")
            }
            .onAppear {
                text = TouchLog.read()
                DispatchQueue.main.async { reader.scrollTo("end", anchor: .bottom) }
            }
        }
        .navigationTitle("Touch log")
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                Toggle("Misses only", isOn: $missesOnly).toggleStyle(.button)
                Spacer()
                Button(copied ? "Copied" : "Copy") {
                    UIPasteboard.general.string = shown
                    copied = true
                }
                ShareLink(item: shown) { Image(systemName: "square.and.arrow.up") }
                Button("Clear", role: .destructive) {
                    TouchLog.queue.async {
                        TouchLog.clear()
                        DispatchQueue.main.async { text = "" }
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { text = TouchLog.read() } label: { Image(systemName: "arrow.clockwise") }
            }
        }
    }
}
