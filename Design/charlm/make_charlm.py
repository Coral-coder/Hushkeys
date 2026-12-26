"""Builds Keyboard/Resources/charlm_en.dat: a small pretrained letter model (how likely each next letter is,
given up to four letters before it in the word) for spotting typos as you type.

Trained ahead of time from SymSpell's English word counts (symspellpy, MIT licence; the counts are derived
from Google Books Ngram data, CC BY 3.0), the same source as bigrams_en.dat. Order 5 (four letters of
context), Witten-Bell smoothing, each word weighted by its count to the power 0.6 so common words lead
without drowning out the rest. Nothing from the phone is used.

    pip download --no-deps symspellpy && unzip symspellpy-*.whl
    python3 make_charlm.py symspellpy ../../Keyboard/Resources/words_en.txt ../../Keyboard/Resources/charlm_en.dat

Format, little-endian: "HKC1", UInt32 context count N, Float32 median word surprise (bits per letter,
over the words in words_en.txt of three letters or more), then N UInt32 context keys (sorted), then N x 28
UInt8 surprises in eighths of a bit (255 = 31.9 bits or more), one per next symbol: a to z, apostrophe, end
of word. A context key is length * 30^4 + the context's symbols in base 30 (start of word 1, a to z 2 to 27,
apostrophe 28), oldest first. Every context of up to four symbols that the training words hold is stored,
with its full smoothed distribution, so the phone looks up the longest stored context and reads one row.
"""
import math
import statistics
import struct
import sys
from collections import Counter, defaultdict

ORDER = 5
POWER = 0.6
SYMBOLS = "abcdefghijklmnopqrstuvwxyz'$"


def code(ch):
    return 1 if ch == "^" else (28 if ch == "'" else ord(ch) - 95)


def key(ctx):
    value = 0
    for ch in ctx:
        value = value * 30 + code(ch)
    return len(ctx) * 30 ** 4 + value


def main(symspell_dir, words_path, out_path, skip=lambda word: False):
    counts = [defaultdict(Counter) for _ in range(ORDER)]
    for line in open(f"{symspell_dir}/frequency_dictionary_en_82_765.txt", encoding="utf-8"):
        word, count = line.split()
        word = word.lower()
        if not word or not all("a" <= c <= "z" or c == "'" for c in word) or skip(word):
            continue
        weight = int(count) ** POWER
        padded = "^" * (ORDER - 1) + word + "$"
        for i in range(ORDER - 1, len(padded)):
            for n in range(ORDER):
                ctx = padded[i - n:i]
                # A context never needs more than one start-of-word mark.
                if ctx.count("^") > 1:
                    continue
                counts[n][ctx][padded[i]] += weight
    totals = [{c: sum(v.values()) for c, v in counts[n].items()} for n in range(ORDER)]
    kinds = [{c: len(v) for c, v in counts[n].items()} for n in range(ORDER)]

    def distribution(ctx):
        probs = [1 / len(SYMBOLS)] * len(SYMBOLS)
        for n in range(len(ctx) + 1):
            part = ctx[len(ctx) - n:] if n else ""
            if part not in counts[n]:
                continue
            seen, total, kind = counts[n][part], totals[n][part], kinds[n][part]
            probs = [(seen.get(s, 0) + kind * p) / (total + kind) for s, p in zip(SYMBOLS, probs)]
        return probs

    rows = {}
    for n in range(ORDER):
        for ctx in counts[n]:
            rows[key(ctx)] = (ctx, distribution(ctx))

    def surprises(word):
        padded = "^" * (ORDER - 1) + word + "$"
        out = []
        for i in range(ORDER - 1, len(padded)):
            ctx = padded[i - ORDER + 1:i]
            if ctx.startswith("^"):
                ctx = "^" + ctx.lstrip("^")
            while key(ctx) not in rows:
                ctx = ctx[1:]
            q = min(255, round(-math.log2(rows[key(ctx)][1][SYMBOLS.index(padded[i])]) * 8))
            out.append(q / 8)
        return out

    listed = [line.split("\t")[0].lower() for line in open(words_path, encoding="utf-8")]
    listed = [w for w in listed if len(w) >= 3 and all("a" <= c <= "z" or c == "'" for c in w)]
    median = statistics.median(sum(s) / len(s) for s in map(surprises, listed))

    ordered = sorted(rows)
    with open(out_path, "wb") as out:
        out.write(b"HKC1")
        out.write(struct.pack("<If", len(ordered), median))
        out.write(struct.pack(f"<{len(ordered)}I", *ordered))
        for k in ordered:
            out.write(bytes(min(255, round(-math.log2(p) * 8)) for p in rows[k][1]))
    print(f"{len(ordered)} contexts, median word surprise {median:.3f} bits per letter")


if __name__ == "__main__":
    main(*sys.argv[1:4])
