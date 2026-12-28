"""Builds Keyboard/Resources/words_en.txt: the 50,000 most common English words with how common each is.

Frequencies come from wordfreq (https://github.com/rspeer/wordfreq, data CC BY-SA 4.0). Each word is kept
only if SCOWL's American English dictionary (Debian package wamerican-large) has it, so common misspellings
("teh", "recieve") never become swipe or autocorrect results. Proper nouns and short acronyms take SCOWL's
capitals ("Florida", "NASA"). A few everyday chat words are allowed in by hand.

    pip install wordfreq
    apt-get install wamerican-large
    python3 make_wordlist.py ../../Keyboard/Resources/words_en.txt

Format: one word per line, a tab, then its Zipf frequency times 100, most common first.
"""
import re
import sys

import wordfreq

DICT = "/usr/share/dict/american-english-large"
CHAT = {"lol", "haha", "lmao", "idk", "tbh", "omg", "btw", "ok", "okay", "yeah", "gonna", "wanna", "gotta",
        "hmm", "ugh", "yay", "iphone", "youtube", "wifi", "email", "emails", "app", "apps", "online",
        "website", "selfie", "texting", "autocorrect", "autocorrection", "autocorrected", "autocorrecting",
        "autocomplete", "autofill", "autoplay", "backspace", "backspaced", "backspacing", "facetime",
        "imessage", "airpods", "testflight", "homescreen", "lockscreen", "livestream", "livestreaming",
        "livestreams", "unmute", "unmuted", "unfollow", "groupchat", "reinstalling", "onboarding",
        "workarounds", "keystroke", "haptics", "cybersecurity", "dropdown", "trackpad", "screenshare",
        "darkmode", "keycaps", "trackball", "logout", "signup", "upvoted", "downvoted", "subreddit",
        "vlogging", "cyberattack"}
FORMS = {"i": "I", "ok": "OK", "iphone": "iPhone", "youtube": "YouTube", "facetime": "FaceTime",
         "imessage": "iMessage", "airpods": "AirPods", "testflight": "TestFlight"}
BAD = {"I's", "I'l", "I'ma", "I'mma"}


def main(out_path, count=50_000):
    lower, proper = set(), set()
    for line in open(DICT, encoding="utf-8", errors="ignore"):
        word = line.strip()
        if word:
            (lower if word.lower() == word else proper).add(word)
    shape = re.compile(r"^[a-z]+('[a-z]+)?$")
    out, seen = [], set()
    for w in wordfreq.top_n_list("en", 200_000):
        if not shape.match(w) or w in seen or (len(w) == 1 and w not in ("a", "i")):
            continue
        form = None
        if w in FORMS:
            form = FORMS[w]
        elif w.startswith("i'"):
            form = "I" + w[1:]
        elif w in lower or w in CHAT:
            form = w
        elif w.upper() in proper and len(w) <= 5:
            form = w.upper()
        elif w[0].upper() + w[1:] in proper:
            form = w[0].upper() + w[1:]
        if form is None or form in BAD:
            continue
        seen.add(w)
        out.append((form, round(wordfreq.zipf_frequency(w, "en") * 100)))
        if len(out) >= count:
            break
    with open(out_path, "w") as f:
        f.write("\n".join(f"{w}\t{z}" for w, z in out) + "\n")


if __name__ == "__main__":
    main(sys.argv[1])
