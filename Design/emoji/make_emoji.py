"""Builds Keyboard/Resources/emoji.txt, the emoji panel's list, from Unicode's emoji-test.txt.

    curl -O https://unicode.org/Public/emoji/latest/emoji-test.txt
    python3 make_emoji.py emoji-test.txt ../../Keyboard/Resources/emoji.txt

Only fully-qualified emoji are kept, in the order Unicode lists them. The "Component" group (bare skin tone
and hair swatches) is left out. Names are the comments in emoji-test.txt. Skin tone versions are not listed
as their own emoji: each one is attached to the emoji it is a version of, found by taking the five skin
tone modifiers (U+1F3FB to U+1F3FF) and U+FE0F out of both.

Format, UTF-8, one entry per line:

    # comment lines (source, version, licence)
    @smileys                                   a category starts
    <emoji> TAB <name>                          an emoji without skin tones
    <emoji> TAB <name> TAB <tone> <tone> ...    with its skin tone versions, space separated

See EMOJI.md at the repo root for the source and its licence.
"""
import re
import sys

GROUPS = {
    "Smileys & Emotion": "smileys",
    "People & Body": "people",
    "Animals & Nature": "animals",
    "Food & Drink": "food",
    "Travel & Places": "travel",
    "Activities": "activities",
    "Objects": "objects",
    "Symbols": "symbols",
    "Flags": "flags",
}
TONES = {0x1F3FB, 0x1F3FC, 0x1F3FD, 0x1F3FE, 0x1F3FF}
LINE = re.compile(r"^([0-9A-F ]+?)\s*;\s*([a-z-]+)\s*#\s*(\S+)\s+E\d+\.\d+\s+(.+)$")


def key(codes):
    return tuple(c for c in codes if c not in TONES and c != 0xFE0F)


def main(source, target):
    header = []
    order = []          # category ids in Unicode's order
    entries = {}        # category id -> list of [emoji, name, tones]
    by_key = {}         # (category, stripped key) -> entry
    group = None
    with open(source, encoding="utf-8") as f:
        for raw in f:
            line = raw.rstrip("\n")
            if line.startswith("# Version:") or line.startswith("# Date:"):
                header.append(line[2:].strip())
                continue
            if line.startswith("# group:"):
                name = line[len("# group:"):].strip()
                group = GROUPS.get(name)
                if group and group not in entries:
                    order.append(group)
                    entries[group] = []
                continue
            m = LINE.match(line)
            if not m or group is None or m.group(2) != "fully-qualified":
                continue
            codes = [int(c, 16) for c in m.group(1).split()]
            emoji = "".join(chr(c) for c in codes)
            name = m.group(4).strip().replace("\t", " ")
            k = (group, key(codes))
            has_tone = any(c in TONES for c in codes)
            if has_tone and k in by_key:
                by_key[k][2].append(emoji)
                continue
            # A toned emoji whose plain form isn't listed (some couples) stands for the rest of its tones.
            entry = [emoji, name, []]
            entries[group].append(entry)
            by_key[k] = entry

    total = 0
    with open(target, "w", encoding="utf-8", newline="\n") as out:
        out.write("# Hushkeys emoji list, made by Design/emoji/make_emoji.py from Unicode emoji-test.txt.\n")
        for h in header:
            out.write("# " + h + "\n")
        out.write("# Unicode License v3, see EMOJI.md. Fully-qualified emoji only.\n")
        for group in order:
            out.write("@" + group + "\n")
            for emoji, name, tones in entries[group]:
                total += 1 + len(tones)
                if tones:
                    out.write(f"{emoji}\t{name}\t{' '.join(tones)}\n")
                else:
                    out.write(f"{emoji}\t{name}\n")
    print(f"{total} fully-qualified emoji in {sum(len(v) for v in entries.values())} entries", file=sys.stderr)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: make_emoji.py emoji-test.txt emoji.txt")
    main(sys.argv[1], sys.argv[2])
