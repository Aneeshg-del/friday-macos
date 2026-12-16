#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/build.sh
app=build/Build/Products/Release/FRIDAY.app
version=$(plutil -extract BetaVersion raw "$app/Contents/Info.plist")
base="FRIDAY-$version"
codesign --verify --deep --strict "$app"
mkdir -p dist
ditto -c -k --keepParent "$app" "dist/$base.zip"
artifacts=("$base.zip")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
ditto "$app" "$tmp/FRIDAY.app"
ln -s /Applications "$tmp/Applications"
if hdiutil create -quiet -ov -volname FRIDAY -srcfolder "$tmp" -format UDZO "dist/$base.dmg"; then
    artifacts+=("$base.dmg")
else
    echo "DMG creation unavailable. Packaging ZIP only." >&2
fi
cd dist
shasum -a 256 "${artifacts[@]}" > SHA256SUMS
shasum -a 256 -c SHA256SUMS
