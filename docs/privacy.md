# Hushkeys Privacy Policy

_Last updated: December 29, 2026_

Hushkeys is built by Lightwave Studios with a strict on-device-first architecture.
We do not collect, store, sell, or share your keystrokes, voice recordings,
learned typing profile, clipboard items, or personal information.

## What Stays Strictly on Your Device

- **On-Device Learning (KeyWarp, AutoTune & Touch Calibration):** Touch offsets,
  adaptive key weights, learned words, and typing statistics are stored locally
  on your iPhone using iOS Complete File Protection. Password fields, URLs, and
  email fields are automatically excluded from learning and typing context.
- **Personal Voice Model & Dictation:** Speech-to-text runs locally on your iPhone
  using Apple Speech, NVIDIA Parakeet (via FluidAudio), or Whisper (via WhisperKit).
  Your personal speech model is built locally from your typing vocabulary and
  never leaves your device.
- **On-Device AI Assist:** Smart Predictions, Tone Check, Smart Replies, and
  Instant Translate run locally using Apple's on-device Foundation Models and
  Translation frameworks.
- **Clipboard Tray & Themes:** Saved clipboard snippets, stickers, and custom
  themes stay inside your private on-device App Group container and are removed
  if you uninstall the app.

## Why Hushkeys Requests "Allow Full Access"

iOS requires "Allow Full Access" for a custom keyboard to share on-device learning
profiles, settings, themes, and clipboard entries with its companion app via App
Groups, play custom key sounds, and run local dictation workflows. Hushkeys never
uses Full Access to transmit your keystrokes or audio off your device.

## Network Activity

Hushkeys contains no analytics, advertising, or crash-reporting SDKs. Network
connections occur only when you explicitly choose to:

1. Download an optional offline speech recognition model (such as Parakeet or
   Whisper) from Hugging Face to run locally on your iPhone.
2. Perform an optional GIF search if you configure your own Giphy API key.

## Children's Privacy

Hushkeys is not directed at children under 13 and does not collect personal
information from anyone.

## Changes

If this privacy policy changes, the updated version will be published on this
page with a new effective date.

## Contact

Questions or privacy inquiries? Open an issue or contact Lightwave Studios via
https://github.com/Coral-coder/Hushkeys/issues.
