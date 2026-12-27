#!/bin/bash
# Runs on the Mac before the project is generated (see ios-testflight.yml). Stops the build if a check fails.
set -euo pipefail
cd "$(dirname "$0")/../.."
echo "iOS SDK $(xcrun --sdk iphoneos --show-sdk-version) ($(xcodebuild -version | head -1)); the iPhone Duo uses its full screen from SDK 27.1"
echo "Dictation checks: typed words are never deleted, and a pause keeps earlier text"
out="$(mktemp -d)"
xcrun swiftc -O Shared/LiveWords.swift Shared/SpeechSegments.swift Tests/LiveWords/main.swift -o "$out/livewords"
"$out/livewords"
echo "Autocorrect samples (her typing through the corrector on a simulator; reports only, never stops the build)"
if ! bash .github/scripts/corrector-samples.sh; then echo "Autocorrect samples could not run on this Mac"; fi
