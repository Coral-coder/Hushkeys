# Hushkeys

A voice-first iPhone keyboard. It sits as a thin strip with one big **Talk** button. Tap the small
bars handle (≡) to pop open a compact typing keyboard, and tap it again to fold it away.

Speech to text runs on the phone. Nothing leaves it.

## How dictation works

**In the keyboard (normal path).** Tap **Talk** and the keyboard records and transcribes by itself, the
way Wispr Flow's keyboard does, so you never leave the app you're typing in. Words show on the button
as you speak. Tap **Done** and the text is typed in.

- A keyboard extension gets only a few tens of MB of memory (about 30 to 60 MB in reports; Apple
  doesn't publish a number), so Parakeet can't run inside it: even Parakeet 110M peaks around 0.3 GB.
- So the keyboard uses Apple's **SpeechTranscriber** (iOS 26). Per WWDC25 its model lives in system
  storage and runs outside the app's memory space, so it fits.
- It needs **Allow Full Access** and the mic permission, which the Hushkeys app asks for (a keyboard
  can't show the prompt). The app also downloads the speech model for your language.

**Through the app (fallback).** If Full Access or the mic is off, the model isn't downloaded yet, or iOS
refuses the mic inside the keyboard, **Talk** opens the Hushkeys app instead (Apple DTS's suggested way).
The app listens with NVIDIA **Parakeet TDT 0.6B v3** through
[FluidAudio](https://github.com/FluidInference/FluidAudio). Swipe back, tap **Done**, and the text comes
back through the App Group `group.com.lightwave.hush`. That session stays open for 5 minutes, so
later dictations skip the app switch.

## Layout

| Path | What's in it |
| --- | --- |
| `project.yml` | XcodeGen spec: app `Hushkeys`, keyboard extension `HushkeysKeyboard` |
| `App/` | App: mic and speech model setup (`KeyboardSetup`), fallback session with Parakeet, setup screen |
| `Keyboard/` | Keyboard extension: strip, bars handle, mini QWERTY, in-keyboard dictation |
| `Shared/Bridge.swift` | App Group storage and Darwin notification signals |

## Build

```
brew install xcodegen
xcodegen
open Hushkeys.xcodeproj
```

Bundle IDs are `com.lightwave.hush` and `com.lightwave.hush.keyboard`; change them in
`project.yml` if you use a different prefix. The App Group is switched off in `project.yml` for now:
register `group.com.lightwave.hush` in the Apple Developer portal, assign it to both IDs, then
restore the two `entitlements` blocks noted there. Until then the app fallback can't hand text back.

Pushes to `main` build with the TestFlight workflow from Dev_deploy_setup once **Set up app repo**
has run for this repo. Secrets stay in GitHub Actions secrets, never in this repo.

## On the phone

1. Open Hushkeys once: allow the microphone and let the speech models download.
2. Settings > General > Keyboard > Keyboards > Add New Keyboard > Hushkeys.
3. Tap Hushkeys and turn on **Allow Full Access** (needed to open the app and share the App Group).

## Not done yet

- Not yet built in Xcode: written on Linux, so expect a compile pass.
- Streaming text while you talk (FluidAudio's `SlidingWindowAsrManager`).
- Confirm SpeechTranscriber and the mic work inside the keyboard on a real phone. Apple doesn't
  document either for keyboards; Wispr Flow's docs say its keyboard records by itself.
- Needs iOS 26 (SpeechTranscriber).
