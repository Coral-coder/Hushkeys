"""Builds Keyboard/Resources/bigrams_en.dat: which words tend to follow which, for next-word predictions
and for weighing autocorrect and completions by the word before.

Counts come from SymSpell's English bigram and word lists (symspellpy, MIT licence; the counts are derived
from Google Books Ngram data, CC BY 3.0). Only pairs where both words are in words_en.txt are kept, up to
32 followers per word.

    pip download --no-deps symspellpy && unzip symspellpy-*.whl
    python3 make_bigrams.py ../../Keyboard/Resources/words_en.txt symspellpy ../../Keyboard/Resources/bigrams_en.dat

Format, little-endian: "HKB1", UInt32 entry count N, then N Int32 first-word indices (sorted), N Int32
follower indices, and N Int16 scores: log10 P(follower | first) times 1000. Indices are line numbers in
words_en.txt (0-based).
"""
import math
import struct
import sys
from collections import defaultdict

PER_WORD = 32
# Bigram counts run about this many times the word counts when a word's followers are all listed.
SCALE = 55.0


def main(words_path, symspell_dir, out_path):
    index = {}
    for i, line in enumerate(open(words_path, encoding="utf-8")):
        word = line.split("\t")[0].lower()
        index.setdefault(word, i)
    uni = {}
    for line in open(f"{symspell_dir}/frequency_dictionary_en_82_765.txt", encoding="utf-8"):
        w, c = line.split()
        uni[w] = int(c)
    followers = defaultdict(list)
    total = defaultdict(int)
    for line in open(f"{symspell_dir}/frequency_bigramdictionary_en_243_342.txt", encoding="utf-8"):
        a, b, c = line.split()
        c = int(c)
        total[a] += c
        if a in index and b in index:
            followers[a].append((c, b))
    rows = []
    for a, items in followers.items():
        # How much of what follows this word the list covers, so rarer pairs aren't overrated.
        coverage = min(0.9, max(0.3, total[a] / (SCALE * uni[a]))) if a in uni else 0.5
        for c, b in sorted(items, reverse=True)[:PER_WORD]:
            p = coverage * c / total[a]
            rows.append((index[a], index[b], max(-9000, round(math.log10(p) * 1000))))
    rows.sort(key=lambda r: (r[0], -r[2]))
    with open(out_path, "wb") as out:
        out.write(b"HKB1")
        out.write(struct.pack("<I", len(rows)))
        out.write(struct.pack(f"<{len(rows)}i", *(r[0] for r in rows)))
        out.write(struct.pack(f"<{len(rows)}i", *(r[1] for r in rows)))
        out.write(struct.pack(f"<{len(rows)}h", *(r[2] for r in rows)))
    print(f"{len(rows)} pairs from {len(followers)} words -> {out_path}")


if __name__ == "__main__":
    main(*sys.argv[1:4])
