#!/bin/zsh
# Builds Crow for Apple silicon and Intel and packs it into build/Crow.dmg.
# shortcut: signed for nobody, so macOS warns the first time it opens. Use a Developer ID and notarytool once there's a paid account.
set -euo pipefail
cd "${0:A:h}/.."
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
xcodebuild -project Crow.xcodeproj -scheme Crow -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$work/dd" \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build -quiet
mkdir -p "$work/Crow/Licenses"
ditto "$work/dd/Build/Products/Release/Crow.app" "$work/Crow/Crow.app"
cp LICENSE "$work/Crow/Licenses/Crow (GPL-3.0).txt"
cp Vendor/CYara/COPYING "$work/Crow/Licenses/YARA (BSD-3-Clause).txt"
cp Crow/Rules/elastic-LICENSE.txt "$work/Crow/Licenses/Elastic rules (Elastic License 2.0).txt"
ln -s /Applications "$work/Crow/Applications"
# debug symbols carry the folder names of whoever built it
strip -S -x "$work/Crow/Crow.app/Contents/MacOS/Crow" 2>/dev/null
codesign --force --sign - --preserve-metadata=identifier,entitlements,flags "$work/Crow/Crow.app"
codesign --verify --deep --strict "$work/Crow/Crow.app"
# with this one, any program could take over Crow and its Full Disk Access
if codesign -d --entitlements - "$work/Crow/Crow.app" 2>/dev/null | grep -q get-task-allow; then print -u2 "The app still allows debugging, so it wasn't packed."; exit 1; fi
if grep -rqaF "$HOME" "$work/Crow"; then print -u2 "The app still contains $HOME, so it wasn't packed."; exit 1; fi
mkdir -p build
hdiutil create -quiet -ov -volname Crow -fs HFS+ -format ULFO -srcfolder "$work/Crow" build/Crow.dmg
hdiutil verify -quiet build/Crow.dmg
shasum -a 256 build/Crow.dmg
