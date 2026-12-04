# Hushkeys

A voice-first iPhone keyboard. It sits as a thin strip with one big **Talk** button. Tap the small
bars handle (≡) to pop open a compact typing keyboard, and tap it again to fold it away.

Speech to text runs on the phone with NVIDIA **Parakeet TDT 0.6B v3** (Core ML, through
[FluidAudio](https://github.com/FluidInference/FluidAudio)). It's multilingual, so English and
German both work, and nothing leaves the phone.

## How dictation works

Apple's keyboard guide says custom keyboards have no microphone, and a keyboard extension is far too
small to hold a speech model. So Hushkeys works like the other Whisper-style keyboards:

1. First tap on **Talk**: the keyboard opens the Hushkeys app (Apple DTS's suggested way), which opens
   the mic and starts listening. Swipe back to the app you were typing in.
2. Tap **Done** on the keyboard. The app transcribes and the text is typed in.
3. While the session is alive (5 minutes after your last dictation), **Talk** works straight from the
   keyboard with no app switch. The orange mic dot stays on during that time.

The app and keyboard talk through Darwin notifications and the App Group
`group.com.coralcoder.hushkeys`.

## Layout

| Path | What's in it |
| --- | --- |
| `project.yml` | XcodeGen spec: app `Hushkeys`, keyboard extension `HushkeysKeyboard` |
| `App/` | App: mic session (`DictationSession`), Parakeet (`Transcriber`), setup screen |
| `Keyboard/` | Keyboard extension: strip, bars handle, mini QWERTY |
| `Shared/Bridge.swift` | App Group storage and Darwin notification signals |

## Build

```
brew install xcodegen
xcodegen
open Hushkeys.xcodeproj
```

Bundle IDs are `com.coralcoder.hushkeys` and `com.coralcoder.hushkeys.keyboard`; change them in
`project.yml` if you use a different prefix. The App Group must be registered for both IDs.

Pushes to `main` build with the TestFlight workflow from Dev_deploy_setup once **Set up app repo**
has run for this repo. Secrets stay in GitHub Actions secrets, never in this repo.

## On the phone

1. Open Hushkeys once so the speech model downloads and you grant the microphone.
2. Settings > General > Keyboard > Keyboards > Add New Keyboard > Hushkeys.
3. Tap Hushkeys and turn on **Allow Full Access** (needed to open the app and share the App Group).

## Not done yet

- Not yet built in Xcode: written on Linux, so expect a compile pass.
- Streaming text while you talk (FluidAudio's `SlidingWindowAsrManager`).
- Recording inside the keyboard itself, which Wispr Flow says it does but Apple doesn't document.
