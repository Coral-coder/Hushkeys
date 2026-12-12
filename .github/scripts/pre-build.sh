#!/bin/bash
# Runs on the Mac before the project is generated (see ios-testflight.yml). Stops the build if a check fails.
set -euo pipefail
cd "$(dirname "$0")/../.."
echo "Dictation checks: typed words are never deleted, and a pause keeps earlier text"
out="$(mktemp -d)"
xcrun swiftc -O Shared/LiveWords.swift Shared/SpeechSegments.swift Tests/LiveWords/main.swift -o "$out/livewords"
"$out/livewords"
