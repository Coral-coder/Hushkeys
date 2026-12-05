# Hushkeys

A voice-first iPhone keyboard. It opens as a strip with one big **Talk** button, or as a full typing
keyboard, whichever you used last. The keyboard button switches between them.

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
back through the App Group `group.com.lightwave.hush`. That session stays open for 30 minutes by
default (5, 15, 30 or 60 in the app), so later dictations skip the app switch. The app shows why the
keyboard had to fall back, so the cause can be fixed and the keyboard listens by itself next time.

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
- System light and dark look.

Word list: [wordfreq](https://github.com/rspeer/wordfreq) frequencies (data CC BY-SA 4.0) filtered by
[SCOWL](http://wordlist.aspell.net/) spellings. `Design/wordlist/make_wordlist.py` rebuilds it.

## Layout

| Path | What's in it |
| --- | --- |
| `project.yml` | XcodeGen spec: app `Hushkeys`, keyboard extension `HushkeysKeyboard` |
| `App/` | App: mic and speech model setup (`KeyboardSetup`), fallback session with Parakeet, setup screen |
| `Keyboard/` | Keyboard extension: strip, key grid (`KeyGridView`), swipe decoder, word list and corrector, in-keyboard dictation |
| `Shared/Bridge.swift` | App Group storage and Darwin notification signals |
| `Shared/Prefs.swift` | Settings and remembered state shared by app and keyboard |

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
