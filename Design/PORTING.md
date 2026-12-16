# Reusing Hushkeys on Android

Nothing here is Android code yet. These are the parts written so another platform can reuse them as is.

## Shared as data

| Part | File | Format |
| --- | --- | --- |
| Word list | `Keyboard/Resources/words_en.txt` | UTF-8, one `word<TAB>frequency` per line; frequency is wordfreq's Zipf value × 100. Rebuilt by `Design/wordlist/make_wordlist.py`. |
| Themes | `Shared/ThemeSpec.swift` | `ThemeSpec` is plain JSON: hex colours (`#RRGGBB` or `#RRGGBBAA`) for light and optional dark, key corner radius, key outlines on/off, photo background and dim. The custom theme is saved in that JSON. |
| Learned words | App Group `learned-words.json` | Counts, spellings and word pairs as JSON. |

## Shared as an algorithm

**Swipe decoder** (`Keyboard/SwipeDecoder.swift`, tuning script `Design/swipe/simulate.py`):

1. Resample the finger path and each candidate word's key-centre path to 40 evenly spaced points.
2. Measure in key widths. Cost = (mean squared point distance + 0.6 × (start gap² + end gap²)) / (2 × 0.32²) − 0.55 × Zipf frequency, plus learned-word boosts.
3. Only score words whose first and last letters are among the keys nearest the start and end of the swipe, whose letters the path passes near, and whose path length is close to the swipe's.
4. Lowest cost wins; the next three are suggestions.

Tuned on simulated swipes on a 390-point-wide iPhone layout: 353 of 360 right first time. Real thumbs will need retuning on each platform.

**Autocorrect** (`Keyboard/Corrector.swift`): edits of one letter, scored by keyboard neighbours (a neighbouring-key swap costs less), word frequency and learned words, with a confidence threshold before it replaces anything. Apple's spell checker and text replacements are iOS-only extras.

**Layouts** (`Keyboard/Layouts.swift`): rows, key widths in key units, number row, symbol pages and long-press alternates, all as plain tables.

## Platform-specific

- Key drawing, touch handling, haptics and sounds.
- Speech to text. iOS uses Parakeet through FluidAudio in the app and Apple's SpeechTranscriber in the keyboard. Android needs its own engine; check what an Android keyboard may record before designing it, since iOS keyboards get no microphone.
