#!/bin/bash
# Runs Tests/Corrector (her typing samples through the real corrector and Apple's spell checker) on an iPhone
# simulator. Called from pre-build.sh, which never lets this stop the build.
set -uo pipefail
cd "$(dirname "$0")/../.."
out="$(mktemp -d)"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -swift-version 5 -O -target arm64-apple-ios17.0-simulator -sdk "$sdk" \
  Keyboard/Corrector.swift Keyboard/Lexicon.swift Keyboard/Bigrams.swift Keyboard/CharModel.swift \
  Tests/Corrector/Stubs.swift Tests/Corrector/main.swift -o "$out/samples" || exit 1
cp Keyboard/Resources/words_en.dat Keyboard/Resources/words_en.txt Keyboard/Resources/bigrams_en.dat Keyboard/Resources/charlm_en.dat "$out/"
udid="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
for runtime, devices in json.load(sys.stdin)["devices"].items():
    if "iOS" in runtime:
        for d in devices:
            if d["name"].startswith("iPhone"):
                print(d["udid"]); sys.exit()
')"
[ -n "$udid" ] || { echo "No iPhone simulator on this Mac"; exit 1; }
xcrun simctl boot "$udid" 2>/dev/null || true
perl -e 'alarm shift; exec @ARGV' 240 xcrun simctl bootstatus "$udid" -b >/dev/null || { echo "Simulator didn't start"; exit 1; }
perl -e 'alarm shift; exec @ARGV' 180 xcrun simctl spawn "$udid" "$out/samples"
status=$?
xcrun simctl shutdown "$udid" 2>/dev/null || true
exit $status
