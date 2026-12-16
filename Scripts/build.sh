#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
xcodebuild -project FRIDAY.xcodeproj -scheme FRIDAY -configuration Release -derivedDataPath build CODE_SIGN_IDENTITY=- build
printf '\nApp: %s/build/Build/Products/Release/FRIDAY.app\n' "$PWD"
