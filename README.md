# Hushkeys

An offline, voice-first iPhone keyboard (iOS 26+). It opens as a strip with one big **Talk** button or as a full typing keyboard, whichever you used last. Speech recognition, autocorrect, swipe decoding, languages, and themes all run locally on the phone.

## How dictation works

- **In the keyboard (primary):** The keyboard records audio inside its own extension through a tiny hidden `WKWebView` (`WebMicCapture`) streaming compact 16 kHz Int16 PCM, then transcribes locally using Apple's on-device speech models (`BlendedRecognizer` / `KeyboardRecognizer`). Audio stops immediately when you stop talking; the idle web view stays warm briefly for quick follow-up takes and tears down when the keyboard closes.
- **Through the app (fallback & Control Center / Action Button):** When started from Control Center, the Lock Screen, Action Button, Siri/Shortcuts, or if in-keyboard capture isn't available, the companion app listens locally with NVIDIA **Parakeet TDT 0.6B v3** (via [FluidAudio](https://github.com/FluidInference/FluidAudio)), **Whisper** models (via [WhisperKit](https://github.com/argmaxinc/argmax-oss-swift)), or Apple Speech, and streams transcripts back through the App Group `group.com.lightwave.hush` and Darwin notifications.
- **Personal TestFlight helpers:** The companion app includes optional **Stay ready in the background** (zero-height PiP keep-alive in `App/PiPKeeper.swift`) and **Jump back to my app** (`App/HostReturn.swift`) switches for private TestFlight builds. Both can be turned off in **Dictation** settings (and would need to be removed for public App Store submission).

## Typing & customization

- **Adaptive touch & autocorrect:** Memory-mapped 50k+ English dictionary (`words_en.dat`, HKW1 format), 115k bigrams (`bigrams_en.dat`), pretrained character LM (`charlm_en.dat`), per-key touch calibration, adaptive/goo touch areas (`KeyWarp`), off-centre real-word follow-on fixes, pause-to-fix, and **Tune itself as I type** (`AutoTune`) with 1-tap undo.
- **Input modes:** Number row, long-press accents, space-bar cursor drag, hold-delete by word, swipe typing (`SwipeDecoder`), T9 keypad, single-stroke writing, one-handed mode, slim/full per-app sizing, and iPhone Duo wide/split layout.
- **Up-arrow Assist panel:** On-device Apple Intelligence **Say** (quick replies) & **Tone** check, **Clipboard** tray, **Translate**, **Tools**, and quick **Settings** directly inside the keyboard.
- **30+ languages:** Latin, Cyrillic, Greek, Hebrew, Arabic, Hindi, Korean (2-set Hangul composer), Japanese (romaji → kana/kanji), and Simplified/Traditional Chinese (pinyin). See [LANGUAGES.md](LANGUAGES.md).
- **Emoji, stickers & themes:** Categorized emoji picker ([EMOJI.md](EMOJI.md)), local stickers/GIFs, procedural Core Graphics & animated themes ([TEXTURES.md](TEXTURES.md)), Liquid Glass keys, custom photo backgrounds, and the pixel-matrix **Amber VFD** theme.
- **Guided walkthrough:** Built-in card-by-card setup tour in the app (`WalkthroughView`) plus `(i)` help popovers beside every setting.

Word list: [wordfreq](https://github.com/rspeer/wordfreq) frequencies (CC BY-SA 4.0) filtered by [SCOWL](http://wordlist.aspell.net/) spellings plus everyday modern terms. Rebuilt by `Design/wordlist/make_wordlist.py` and compiled to `Keyboard/Resources/words_en.dat` by `Design/wordlist/make_wordlist_bin.py`.

## Privacy

- No analytics, tracking, ads, or crash-reporting SDKs. The only Swift packages are **FluidAudio** and **WhisperKit** (app target only).
- Typing, swipe, autocorrect, learned words, touch logs, and themes stay strictly on the device (recent typing context uses iOS complete file protection and excludes passwords, URLs, and emails).
- Network access is only used to download speech models on demand (or optional Giphy search if you supply your own key).

Android porting notes: see [Design/PORTING.md](Design/PORTING.md).

## Layout

| Path | What's in it |
| --- | --- |
| `project.yml` | XcodeGen spec: `Hushkeys` app, `HushkeysKeyboard` extension, `HushkeysWidgets` extension |
| `App/` | Companion app: setup, settings menus, walkthrough, theme/sound/language/model screens, fallback dictation |
| `Keyboard/` | Keyboard extension: `KeyGridView`, `Typing`, `KeyboardDictation`, `WebMicCapture`, `Corrector`, `Lexicon` (HKW1 mmap), `SwipeDecoder`, `KeyWarp`, `AutoTune`, `AssistPanel`, `EmojiPanel`, `Languages/` |
| `Shared/` | App Group `Bridge`, `Prefs`, `KeyboardPrefs`, `TypingProfile`, `TouchCalibration`, `TypingStats`, `KeyboardHealth`, theme renderers & VFD |
| `Intents/` | App Intents (`Start`/`Stop`) and Live Activity attributes |
| `Widgets/` | Control Center / Lock Screen / Action Button control and Live Activity |
| `Tests/` | Host checks (`LiveWords`, `Unit`) and Simulator typing-log regression samples (`Corrector`) |
| `Design/` | Offline builders for wordlist (`HKW1`), bigrams (`HKB1`), char LM (`HKC1`), CJK dicts (`HKD1`), emoji, icons, and VFD font |

## Build

```bash
brew install xcodegen
xcodegen generate
open Hushkeys.xcodeproj
```

Bundle IDs are `com.lightwave.hush`, `com.lightwave.hush.keyboard`, and `com.lightwave.hush.widgets` with App Group `group.com.lightwave.hush`.

CI workflows:
- `.github/workflows/build.yml`: Runs pure-Swift host unit tests (`Tests/LiveWords`, `Tests/Unit`) and compiles all targets for the iOS Simulator on PRs and pushes to `main`.
- `.github/workflows/ios-testflight.yml`: Archives and optionally uploads to TestFlight on `main` pushes with `*b` / `*u` markers (or manual `workflow_dispatch`), running `.github/scripts/pre-build.sh` first.

## On the phone

1. Open Hushkeys once: allow the microphone and speech recognition, and let the speech models download.
2. **Settings → General → Keyboard → Keyboards → Add New Keyboard → Hushkeys**.
3. Tap **Hushkeys** and turn on **Allow Full Access** (required for App Group settings, clipboard tray, and dictation).
