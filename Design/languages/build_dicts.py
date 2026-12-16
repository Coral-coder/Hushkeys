"""Builds the candidate dictionaries the keyboard uses for Chinese and Japanese.

    python3 -I build_dicts.py pinyin <pinyin_simp.dict.yaml> <STCharacters.txt> <STPhrases.txt> <out_dir>
    python3 -I build_dicts.py kana <mozc dictionary_oss dir> <out_dir>

Inputs (see LANGUAGES.md at the repo root for sources and licences):
  - rime/rime-pinyin-simp pinyin_simp.dict.yaml (Apache 2.0, from Android's PinyinIME): word, pinyin, weight.
  - OpenCC STCharacters.txt and STPhrases.txt (Apache 2.0): simplified to traditional.
  - google/mozc src/data/dictionary_oss/dictionary00-09.txt (BSD-3 / IPAdic licence / Okinawa public domain):
    reading, left id, right id, cost, surface.

Outputs, all in Keyboard/Resources:
  zh_hans_pinyin.dat  pinyin -> simplified words
  zh_hant_pinyin.dat  pinyin -> traditional words (each simplified word run through OpenCC, longest phrase first)
  ja_kana.dat         hiragana reading -> words

File format ("HKD1"), little-endian:
  "HKD1", UInt32 N (number of keys), then N+1 UInt32 offsets into the record area (relative to its start),
  then the records. Record i is the UTF-8 bytes from offsets[i] to offsets[i+1]:
      key \t word \x1f score \t word \x1f score ...
  Keys are sorted by their UTF-8 bytes, so the keyboard can binary search the file in place (memory mapped).
  Words are best first. Scores are "bigger is better": pinyin weights as given (capped to 2^31),
  Japanese 20000 - mozc cost.
  Pinyin keys are syllables joined with ' (for example ni'hao).
"""
import os
import struct
import sys
from collections import defaultdict

SEP_WORD = "\t"
SEP_SCORE = "\x1f"


def write_dict(path, table):
    """table: key -> list of (word, score), any order."""
    keys = sorted(table.keys(), key=lambda k: k.encode("utf-8"))
    blob = bytearray()
    offsets = []
    for key in keys:
        entries = sorted(table[key], key=lambda e: -e[1])
        seen = set()
        parts = [key]
        for word, score in entries:
            if word in seen:
                continue
            seen.add(word)
            parts.append(word + SEP_SCORE + str(int(score)))
        offsets.append(len(blob))
        blob += SEP_WORD.join(parts).encode("utf-8")
    offsets.append(len(blob))
    with open(path, "wb") as out:
        out.write(b"HKD1")
        out.write(struct.pack("<I", len(keys)))
        out.write(struct.pack("<%dI" % len(offsets), *offsets))
        out.write(blob)
    print(path, len(keys), "keys", os.path.getsize(path), "bytes")


def clean(word):
    return word and not any(c in word for c in "\t\x1f\n\r")


def load_opencc(chars_path, phrases_path):
    chars = {}
    for line in open(chars_path, encoding="utf-8"):
        if line.startswith("#") or "\t" not in line:
            continue
        key, values = line.rstrip("\n").split("\t", 1)
        chars[key] = values.split(" ")[0]
    phrases = {}
    for line in open(phrases_path, encoding="utf-8"):
        if line.startswith("#") or "\t" not in line:
            continue
        key, values = line.rstrip("\n").split("\t", 1)
        phrases[key] = values.split(" ")[0]
    longest = max(len(k) for k in phrases) if phrases else 1
    return chars, phrases, longest


def to_traditional(text, chars, phrases, longest):
    out = []
    i = 0
    while i < len(text):
        for n in range(min(longest, len(text) - i), 1, -1):
            piece = text[i:i + n]
            if piece in phrases:
                out.append(phrases[piece])
                i += n
                break
        else:
            out.append(chars.get(text[i], text[i]))
            i += 1
    return "".join(out)


def build_pinyin(yaml_path, chars_path, phrases_path, out_dir):
    simp = defaultdict(dict)
    body = False
    for line in open(yaml_path, encoding="utf-8"):
        line = line.rstrip("\n")
        if line == "...":
            body = True
            continue
        if not body or not line or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) < 2:
            continue
        word, pinyin = parts[0], parts[1]
        weight = int(parts[2]) if len(parts) > 2 and parts[2].isdigit() else 0
        syllables = pinyin.split(" ")
        if not clean(word) or not all(s.isalpha() and s.isascii() for s in syllables):
            continue
        key = "'".join(s.lower() for s in syllables)
        weight = min(weight + 1, 2**31 - 1)
        simp[key][word] = max(simp[key].get(word, 0), weight)
    chars, phrases, longest = load_opencc(chars_path, phrases_path)
    trad = defaultdict(dict)
    for key, words in simp.items():
        for word, weight in words.items():
            t = to_traditional(word, chars, phrases, longest)
            trad[key][t] = max(trad[key].get(t, 0), weight)
    write_dict(os.path.join(out_dir, "zh_hans_pinyin.dat"), {k: list(v.items()) for k, v in simp.items()})
    write_dict(os.path.join(out_dir, "zh_hant_pinyin.dat"), {k: list(v.items()) for k, v in trad.items()})


def katakana(text):
    return "".join(chr(ord(c) + 0x60) if 0x3041 <= ord(c) <= 0x3096 else c for c in text)


def is_kana_reading(text):
    return all(0x3041 <= ord(c) <= 0x3096 or c in "ーゔ" for c in text)


KANA_KEEP = 4000
PER_READING = 10
MAX_COST = 6500


def build_kana(mozc_dir, out_dir):
    best = defaultdict(dict)
    for i in range(10):
        path = os.path.join(mozc_dir, "dictionary%02d.txt" % i)
        for line in open(path, encoding="utf-8"):
            parts = line.rstrip("\n").split("\t")
            if len(parts) != 5:
                continue
            reading, _, _, cost, surface = parts
            if not reading or not is_kana_reading(reading) or not clean(surface) or len(reading) > 10:
                continue
            try:
                cost = int(cost)
            except ValueError:
                continue
            if cost > MAX_COST:
                continue
            # The keyboard always offers the reading itself in hiragana and katakana, so those are only kept
            # for cheap function words (particles, endings) that help the whole-sentence guess.
            if surface == katakana(reading) or (surface == reading and cost > KANA_KEEP):
                continue
            words = best[reading]
            if surface not in words or cost < words[surface]:
                words[surface] = cost
    table = {}
    for reading, words in best.items():
        ranked = sorted(words.items(), key=lambda e: e[1])[:PER_READING]
        table[reading] = [(w, max(1, 20000 - c)) for w, c in ranked]
    write_dict(os.path.join(out_dir, "ja_kana.dat"), table)


if __name__ == "__main__":
    if len(sys.argv) >= 2 and sys.argv[1] == "pinyin" and len(sys.argv) == 6:
        build_pinyin(*sys.argv[2:6])
    elif len(sys.argv) >= 2 and sys.argv[1] == "kana" and len(sys.argv) == 4:
        build_kana(*sys.argv[2:4])
    else:
        print(__doc__)
        sys.exit(1)
