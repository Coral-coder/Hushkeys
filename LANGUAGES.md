# Keyboard languages

Pick languages in the Hushkeys app under **Languages** (on/off and order). Nothing is saved until you do, so
the keyboard stays English-only by default. With two or more on, a language key appears left of the space bar
(its width comes out of the space bar): tap for the next language, hold to pick one. The space bar shows the
language's name for a moment after a switch. Saved in the App Group as `enabledLanguages` and
`currentLanguage`.

The keyboard's height never changes: every language fits three letter rows. Rows with more than ten keys get
narrower keys; extra letters go on long-press.

| Language | Layout | Typing |
|---|---|---|
| English | QWERTY | unchanged: autocorrect, swipe, predictions |
| German | QWERTZ like Apple's (ü ö ä on the right, z/y swapped, ß on long-press s, „ “ on long-press ") | spelling via UITextChecker de_DE; nouns never auto-capitalised |
| French | AZERTY | spelling (fr_FR) |
| Spanish, Italian, Portuguese, Dutch, Swedish, Norwegian, Danish, Finnish, Polish, Czech (QWERTZ), Slovak, Hungarian, Romanian, Croatian, Catalan, Estonian, Latvian, Lithuanian, Turkish (12-key rows, dotless ı / İ), Indonesian, Malay | national letters on the keys or long-press | spelling where iOS has a checker |
| Filipino, Swahili | QWERTY + long-press | layout only |
| Russian, Ukrainian | ЙЦУКЕН (12 keys in the first row) | spelling where iOS has a checker |
| Greek | Greek QWERTY, tonos on long-press | spelling where iOS has a checker |
| Hebrew, Arabic | Apple-style, no shift | spelling where iOS has a checker; the app sets text direction |
| Hindi | InScript, second layer on shift | spelling where iOS has a checker |
| Korean | 2-set (Dubeolsik), double consonants on shift | jamo compose into syllables as you type |
| Japanese | QWERTY romaji + ー | romaji → kana, kanji/kana candidates from the bundled dictionary |
| Chinese, Simplified | QWERTY pinyin + ', tones on long-press of a e i o u, and of v for ü | candidates from the bundled dictionary; a word with a tone mark stays pinyin as typed (nǐ hǎo) |
| Chinese, Traditional | QWERTY pinyin + ', tones on long-press as for Simplified | candidates from the bundled dictionary (converted with OpenCC); a word with a tone mark stays pinyin as typed |

"Spelling" means Apple's on-device checker (`UITextChecker`) for that language, used for autocorrect and
suggestions only when the phone has it. Swipe typing and the bundled word list stay English-only.

Not done: Zhuyin (bopomofo), Cangjie, Thai, Vietnamese (Telex), handwriting.

## Bundled dictionaries

All are built offline by `Design/languages/build_dicts.py` into `Keyboard/Resources/*.dat` (format "HKD1":
sorted keys with byte offsets, memory-mapped and binary-searched in place, so they cost almost no resident
memory). They load the first time Chinese or Japanese is used. Full licence texts are in
`Design/languages/licenses/` and bundled as `Keyboard/Resources/LanguageDataLicenses.txt`.

| File | Source | Licence | What was done |
|---|---|---|---|
| `zh_hans_pinyin.dat` (1.2 MB) | rime-pinyin-simp `pinyin_simp.dict.yaml`, https://github.com/rime/rime-pinyin-simp (derived from AOSP PinyinIME) | Apache 2.0 | grouped words by pinyin (syllables joined with '), sorted by weight |
| `zh_hant_pinyin.dat` (1.2 MB) | the same, converted with OpenCC `STPhrases.txt` + `STCharacters.txt`, https://github.com/BYVoid/OpenCC | Apache 2.0 | each word converted longest phrase first, then character by character |
| `ja_kana.dat` (7.2 MB) | Mozc `src/data/dictionary_oss`, https://github.com/google/mozc | IPAdic licence + Okinawa dictionary (public domain); Mozc BSD-3 | kept reading → word; dropped costs above 6500, readings over 10 kana, katakana-only copies of the reading; at most 10 words per reading |

Rebuild:

    python3 -I Design/languages/build_dicts.py pinyin pinyin_simp.dict.yaml STCharacters.txt STPhrases.txt Keyboard/Resources
    python3 -I Design/languages/build_dicts.py kana <mozc dictionary_oss dir> Keyboard/Resources

## Dictation

Dictation follows the keyboard's language, not the iPhone's (`Shared/DictationLanguage.swift`,
`Shared/DictationLocales.swift`). On the iPhone's own language it starts as it always has. On another
language the mic asks iOS for Apple's speech model in that language; when it isn't on the iPhone, the
iPhone's own language listens in its place and a notice above the keys says so. The app's Languages screen
shows, for each language on the keyboard, whether its dictation is on the iPhone and downloads Apple's model
where there is one (`App/DictationModels.swift`). Switching language during a take ends it, keeps its words
and starts a new take in the new language.
