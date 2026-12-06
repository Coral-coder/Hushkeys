import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct HushkeysWidgets: WidgetBundle {
    var body: some Widget {
        StartListeningControl()
        ListeningLiveActivity()
    }
}

/// A button for Control Center, the Lock Screen and the Action Button that turns the mic on
/// without opening the app.
struct StartListeningControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.lightwave.hush.start-listening") {
            ControlWidgetButton(action: StartListeningIntent()) {
                Label("Hushkeys", systemImage: "mic.fill")
            }
        }
        .displayName("Start Hushkeys")
        .description("Turns on the Hushkeys mic so the keyboard can dictate without opening the app.")
    }
}

struct ListeningLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ListeningAttributes.self) { context in
            HStack(spacing: 12) {
                Image(systemName: "mic.fill")
                    .font(.title2)
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hushkeys mic is ready").font(.headline)
                    OffLine(endsAt: context.state.endsAt)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(intent: StopListeningIntent()) {
                    Text("Stop")
                }
                .tint(.red)
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "mic.fill").foregroundStyle(.red)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text("Hushkeys mic is ready")
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Button(intent: StopListeningIntent()) {
                        Image(systemName: "stop.fill")
                    }
                    .tint(.red)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    OffLine(endsAt: context.state.endsAt)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } compactLeading: {
                Image(systemName: "mic.fill").foregroundStyle(.red)
            } compactTrailing: {
                Text("Ready").font(.caption2)
            } minimal: {
                Image(systemName: "mic.fill").foregroundStyle(.red)
            }
        }
    }
}

/// "Turns off in 4:59" while a timeout runs, otherwise when the keyboard closes.
private struct OffLine: View {
    let endsAt: Date?

    var body: some View {
        if let endsAt, endsAt > .now {
            HStack(spacing: 4) {
                Text("Turns off in")
                Text(timerInterval: Date.now...endsAt, countsDown: true)
                    .monospacedDigit()
            }
        } else {
            Text("Turns off when the keyboard closes")
        }
    }
}
