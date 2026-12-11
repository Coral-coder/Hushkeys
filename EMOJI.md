# Emoji data

The keyboard's emoji section lists emoji from `Keyboard/Resources/emoji.txt`, a compact file made from
Unicode's `emoji-test.txt`.

- Source: https://unicode.org/Public/emoji/latest/emoji-test.txt (Unicode, Inc.)
- Licence: Unicode License v3, https://www.unicode.org/license.txt. Unicode's data files may be copied
  and changed as long as the copyright and licence notice go with them. When you make `emoji.txt`, save
  a copy of that licence text next to it as `Keyboard/Resources/emoji-LICENSE.txt`.
- What's kept: fully-qualified emoji only, in Unicode's order and groups (the Component group of bare
  skin tone and hair swatches is left out). Names are the comments in `emoji-test.txt`. Skin tone
  versions are stored with the emoji they belong to, so long-press can offer them.

## Making emoji.txt

```
cd Design/emoji
curl -O https://unicode.org/Public/emoji/latest/emoji-test.txt
python3 make_emoji.py emoji-test.txt ../../Keyboard/Resources/emoji.txt
```

The file's format is described at the top of `Design/emoji/make_emoji.py`. Files in `Keyboard/Resources`
are bundled into the keyboard by xcodegen, the same way as `words_en.txt`.

The first version of this feature was written somewhere unicode.org couldn't be reached, so
`emoji.txt` wasn't generated then. Until it's added, the keyboard builds a plainer list on the phone from
the Unicode data built into iOS: every single-character emoji with its Unicode name, skin tones where
iOS says an emoji takes them, and a flag for each country and region code. That list has no categories
(one "All emoji" page plus Flags) and no ZWJ sequences, such as family emoji, professions or the
transgender and rainbow flags. Nothing is downloaded by the keyboard or the app.

## Your own stickers and GIFs

Stickers and GIFs you add in the app (Stickers and GIFs screen) are your own pictures, kept in the App
Group's `stickers` folder on the phone. Nothing is bundled and nothing is sent anywhere.

## Where emoji.txt came from (Dec 8 2026)

unicode.org couldn't be reached from the build machine, so `Keyboard/Resources/emoji.txt` was made from the
npm package `unicode-emoji-json` 0.9.0 (MIT licence, `Keyboard/Resources/emoji-LICENSE.txt`), which is built
from Unicode's emoji data. Same format and groups as above. Skin tones are made by putting the tone after
the first character; multi-person emoji (holding hands, couples, kiss) get no tone choices yet.
