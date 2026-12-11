import AppIntents

/// Puts Start and Stop in Shortcuts and Siri, so they can also go on the Action Button or Back Tap.
struct HushkeysShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartListeningIntent(),
                    phrases: ["Start \(.applicationName)", "Start listening with \(.applicationName)"],
                    shortTitle: "Start Hushkeys",
                    systemImageName: "mic.fill")
        AppShortcut(intent: StopListeningIntent(),
                    phrases: ["Stop \(.applicationName)"],
                    shortTitle: "Stop Hushkeys",
                    systemImageName: "mic.slash.fill")
    }
}
