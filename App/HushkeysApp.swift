import SwiftUI

@main
struct HushkeysApp: App {
    @StateObject private var session = DictationSession.shared
    @StateObject private var setup = KeyboardSetup()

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
                    Task { await session.startFromKeyboard() }
                }
        }
    }
}
