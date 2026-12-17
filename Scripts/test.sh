#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
swift test -c release
mkdir -p build
swiftc -D SESSION_CHECK -swift-version 6 -parse-as-library Sources/Core/*.swift Sources/App/{Voice,AssistantModel,Storage,LocalActions}.swift Scripts/session-check.swift -o build/session-check
build/session-check
Scripts/check-orb.sh
