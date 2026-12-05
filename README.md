# Hushkeys

A voice-first iPhone keyboard. It opens as a strip with one big **Talk** button, or as a full typing
keyboard, whichever you used last. The keyboard button switches between them.

Speech to text runs on the phone. Nothing leaves it.

## How dictation works

**In the keyboard (probably blocked).** The keyboard tries to record and transcribe by itself first. Apple's
docs give custom keyboards no microphone ("Configuring open access for a custom keyboard" lists none, even
with Full Access), developers report "not allowed to start recording because it is an extension", and Wispr
Flow's help says iOS makes it open its app to turn the mic on. So expect this path to fail on a phone; the
code is kept in case a future iOS allows it.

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
back through the App Group `group.com.lightwave.hush`. The mic stays on while the keyboard is open, so
later dictations skip the app switch, and turns off about 10 seconds after the keyboard closes (Apple:
recording must begin in the foreground, so the next one needs the app or the Control Center button
again). The Parakeet model stays loaded while iOS keeps the app in memory; a cold load takes about 3.4 s
on an iPhone 16 Pro Max and 4.4 s on an iPhone 13 (FluidAudio's benchmarks).

**Starting the mic without the app (untested on a phone).** A **Start Hushkeys** control for Control
Center, the Lock Screen and the Action Button, plus Start/Stop shortcuts for Siri, Shortcuts and Back Tap.
The intent is an `AudioRecordingIntent` and a `LiveActivityIntent`, so iOS runs it in the app's process in
the background, and it shows a Live Activity (with a Stop button) while the mic is ready, which iOS
requires for recording. Other developers report iOS refusing the Live Activity or the audio session from
the background (Apple forum threads 815725 and 836958), so the app hop stays as the fallback.

**Why it can't jump you back.** Since iOS 26.4 a keyboard can't learn which app it's typing in, and
there is no public API to switch back to it (Apple DTS confirmed this on the developer forums, thread
826851; Wispr Flow and superwhisper document the same limit). Tools that still do it use private APIs,
which risks App Store rejection. Hushkeys doesn't: you swipe right along the bottom edge, or tap the
app's name at the top left, and the app shows that hint while it listens.

## Typing

- Remembers the last mode (strip or keyboard) and whether the mic was on, and reopens that way.
  "When the keyboard opens" in the app can also be set to always listen or never listen.
- Number row on top, long-press for accents and symbols, space-bar drag to move the cursor, hold delete
  to delete words.
- Swipe typing: a shape decoder over a 50,000-word English list with real usage frequencies.
- Suggestions, autocorrect (tap delete right after a fix to undo it), next-word predictions from what
  you've typed, your text replacements and contact names (needs Full Access).
- Auto-capitals, double-space period, haptics and key clicks, each switchable in the app.
- Themes: System, Borderless (Gboard-style, no key outlines), Midnight, Ocean, Sakura, Forest, Paper,
  Terminal, High contrast, or your own colours, corner roundness, outlines and a photo background.

Word list: [wordfreq](https://github.com/rspeer/wordfreq) frequencies (data CC BY-SA 4.0) filtered by
[SCOWL](http://wordlist.aspell.net/) spellings. `Design/wordlist/make_wordlist.py` rebuilds it.

## Privacy

- No analytics, tracking, ads or crash-reporting SDKs. The only package is FluidAudio, for Parakeet.
- What you type and say stays on the phone. Typing, swipe, autocorrect, learned words and themes never
  touch the network.
- The network is used only to download speech models once: Parakeet (about 480 MB, through FluidAudio)
  and Apple's speech model for your language (through iOS). After that, dictation works offline.
- The mic is on only while the keyboard is open after you start it, and turns off about 10 seconds after
  the keyboard closes. Between dictations the audio is thrown away, not saved.
- A theme photo is one picture you pick; Hushkeys gets no access to the rest of your library.

Android: see `Design/PORTING.md` for what can be reused.

## Layout

| Path | What's in it |
| --- | --- |
| `project.yml` | XcodeGen spec: app `Hushkeys`, keyboard extension `HushkeysKeyboard` |
| `App/` | App: mic and speech model setup (`KeyboardSetup`), fallback session with Parakeet, setup screen |
| `Keyboard/` | Keyboard extension: strip, key grid (`KeyGridView`), swipe decoder, word list and corrector, in-keyboard dictation |
| `Shared/Bridge.swift` | App Group storage and Darwin notification signals |
| `Shared/Prefs.swift` | Settings and remembered state shared by app and keyboard |
| `Intents/` | Start/Stop listening intents and the Live Activity's data, shared by app and widgets |
| `Widgets/` | Widget extension: Control Center / Action Button control and the Live Activity |

## Build

```
brew install xcodegen
xcodegen
open Hushkeys.xcodeproj
```

Bundle IDs are `com.lightwave.hush` and `com.lightwave.hush.keyboard`; change them in
`project.yml` if you use a different prefix. The App Group must be registered for both IDs.

Pushes to `main` build with the TestFlight workflow from Dev_deploy_setup once **Set up app repo**
has run for this repo. Secrets stay in GitHub Actions secrets, never in this repo.

## On the phone

1. Open Hushkeys once: allow the microphone and let the speech models download.
2. Settings > General > Keyboard > Keyboards > Add New Keyboard > Hushkeys.
3. Tap Hushkeys and turn on **Allow Full Access** (needed to open the app and share the App Group).

## Not done yet

- Typing feel, swipe accuracy, haptics and sounds are untested on a real phone. Swipe was tuned on
  simulated swipes only.
- Streaming text while you talk (FluidAudio's `SlidingWindowAsrManager`).
- Confirm SpeechTranscriber and the mic work inside the keyboard on a real phone. Apple doesn't
  document either for keyboards; Wispr Flow's docs say its keyboard records by itself.
- Needs iOS 26 (SpeechTranscriber).
