import SwiftUI

@main
struct HushkeysApp: App {
    @StateObject private var session = DictationSession.shared
    @StateObject private var setup = KeyboardSetup()

    init() {
        // Watches for the app the keyboard hops from, which UIKit only shows briefly (iOS 26.4 and later).
        HostAppObserver.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(session)
                .environmentObject(setup)
                .task {
                    await setup.prepare()
                    await session.prepareModel()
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
