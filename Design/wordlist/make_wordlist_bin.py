"""Compiles Keyboard/Resources/words_en.txt into Keyboard/Resources/words_en.dat (format HKW1).

The binary format is memory-mapped read-only by Keyboard/Lexicon.swift so the 50,000-word English
dictionary, sorted lookup table, swipe start/end buckets, length-grouped bare ASCII words, and
precomputed linear weights live in clean mmap pages instead of ~15-20 MB of dirty Swift heap.

    python3 Design/wordlist/make_wordlist_bin.py \
        Keyboard/Resources/words_en.txt Keyboard/Resources/words_en.dat
"""
import math
import struct
import sys


def align4(buf: bytearray) -> int:
    pad = (-len(buf)) % 4
    if pad:
        buf.extend(b"\x00" * pad)
    return len(buf)


def build(txt_path: str, out_path: str) -> None:
    words: list[str] = []
    zipf100: list[int] = []
    with open(txt_path, "r", encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\r\n")
            if not line:
                continue
            parts = line.split("\t")
            if len(parts) != 2:
                continue
            words.append(parts[0])
            zipf100.append(int(round(float(parts[1]))))

    count = len(words)
    lowers = [w.lower() for w in words]

    # Contiguous display strings + metadata (offset: u32, len: u16, zipf100: u16).
    strings_blob = bytearray()
    meta_entries: list[tuple[int, int, int]] = []
    for w, z in zip(words, zipf100):
        raw = w.encode("utf-8")
        meta_entries.append((len(strings_blob), len(raw), z))
        strings_blob.extend(raw)

    # Sorted word indices by lowercase UTF-8 bytes (stable: smaller index = more common first).
    sorted_indices = sorted(range(count), key=lambda i: (lowers[i].encode("utf-8"), i))

    # Contraction lookup: bare lowercase (apostrophes stripped) -> first word index.
    bare_seen: dict[bytes, int] = {}
    for i, low in enumerate(lowers):
        if "'" in low:
            bare = low.replace("'", "").encode("utf-8")
            if bare not in bare_seen:
                bare_seen[bare] = i
    bare_items = sorted(bare_seen.items(), key=lambda kv: kv[0])
    bare_keys_blob = bytearray()
    bare_entries: list[tuple[int, int, int]] = []  # (offset, len, wordIndex)
    for kbytes, idx in bare_items:
        bare_entries.append((len(bare_keys_blob), len(kbytes), idx))
        bare_keys_blob.extend(kbytes)

    # First/last letter buckets for swipe decoding (26 * 26 = 676).
    ends_buckets: list[list[int]] = [[] for _ in range(26 * 26)]
    first_sum = [0.0] * 26
    weights = [0.0] * count
    by_len_buckets: list[list[bytes]] = [[] for _ in range(17)]

    for i, low in enumerate(lowers):
        w_lin = math.pow(10.0, zipf100[i] / 100.0)
        weights[i] = w_lin
        raw_low = low.encode("utf-8")
        if raw_low and 97 <= raw_low[0] <= 122:
            first_sum[raw_low[0] - 97] += w_lin
        ascii_letters = [b for b in raw_low if 97 <= b <= 122]
        if len(ascii_letters) >= 2:
            bucket = (ascii_letters[0] - 97) * 26 + (ascii_letters[-1] - 97)
            ends_buckets[bucket].append(i)
        bare_ascii = bytes(b for b in raw_low if b != 39)
        if 2 <= len(bare_ascii) <= 16 and all(97 <= b <= 122 for b in bare_ascii):
            by_len_buckets[len(bare_ascii)].append(bare_ascii)

    first_odds = [math.log10(max(s, 1.0)) for s in first_sum]

    # Flatten ends buckets.
    ends_table: list[tuple[int, int]] = []
    ends_data: list[int] = []
    for bucket in ends_buckets:
        ends_table.append((len(ends_data), len(bucket)))
        ends_data.extend(bucket)

    # Flatten by-length bare ASCII words.
    len_table: list[tuple[int, int]] = []
    len_blob = bytearray()
    for n in range(17):
        items = by_len_buckets[n]
        len_table.append((len(len_blob), len(items)))
        for item in items:
            assert len(item) == n
            len_blob.extend(item)

    # Assemble binary buffer with 64-byte header (16 x uint32).
    out = bytearray(64)

    strings_off = align4(out)
    out.extend(strings_blob)

    meta_off = align4(out)
    for boff, blen, z in meta_entries:
        out.extend(struct.pack("<IHH", boff, blen, z))

    sorted_off = align4(out)
    out.extend(struct.pack(f"<{count}I", *sorted_indices))

    bare_keys_off = align4(out)
    out.extend(bare_keys_blob)

    bare_meta_off = align4(out)
    for boff, blen, idx in bare_entries:
        out.extend(struct.pack("<II", (boff << 8) | (blen & 0xFF), idx))

    ends_table_off = align4(out)
    for start, cnt in ends_table:
        out.extend(struct.pack("<II", start, cnt))

    ends_data_off = align4(out)
    out.extend(struct.pack(f"<{len(ends_data)}i", *ends_data))

    len_blob_off = align4(out)
    out.extend(len_blob)

    len_table_off = align4(out)
    for start_byte, cnt in len_table:
        out.extend(struct.pack("<II", start_byte, cnt))

    first_odds_off = align4(out)
    out.extend(struct.pack("<26f", *first_odds))

    weights_off = align4(out)
    out.extend(struct.pack(f"<{count}f", *weights))

    header = struct.pack(
        "<4s15I",
        b"HKW1",
        count,
        strings_off,
        len(strings_blob),
        meta_off,
        sorted_off,
        bare_keys_off,
        bare_meta_off,
        len(bare_entries),
        ends_table_off,
        ends_data_off,
        len(ends_data),
        len_blob_off,
        len_table_off,
        first_odds_off,
        weights_off,
    )
    assert len(header) == 64
    out[0:64] = header

    with open(out_path, "wb") as f:
        f.write(out)
    print(
        f"Wrote {out_path}: {len(out):,} bytes "
        f"({count} words, {len(bare_entries)} contractions, {len(ends_data)} ends entries)"
    )


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("Usage: make_wordlist_bin.py <words_en.txt> <words_en.dat>")
    build(sys.argv[1], sys.argv[2])
