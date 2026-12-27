import SwiftUI

@main
struct HushkeysApp: App {
    @StateObject private var session = DictationSession.shared
    @StateObject private var setup = KeyboardSetup()

    init() {
        // Dec 27: every setting goes back to its default once (languages kept), on whichever opens first.
        TypingProfile.resetSettingsOnce()
        // Watches for the app the keyboard hops from, which UIKit only shows briefly (iOS 26.4 and later).
        HostAppObserver.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                // The Duo only: no status bar there. Every other iPhone keeps its status bar as before.
                .statusBarHidden(DuoScreen.isDuo)
                .environmentObject(session)
                .environmentObject(setup)
                .task {
                    await setup.prepare()
                    await session.prepareModel()
                    // Your personal speech model, rebuilt on the phone from your typing about once a day.
                    await PersonalSpeechBuilder.buildIfDue()
                }
                .onOpenURL { url in
                    // hushkeys://start comes from the keyboard's mic button when no session is alive.
                    guard url.scheme == Bridge.urlScheme, url.host == "start" else { return }
                    let host = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                        .queryItems?.first { $0.name == "host" }?.value
                    Task { await session.startFromKeyboard(host: host) }
                }
        }
    }
}
