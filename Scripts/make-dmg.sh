#!/bin/zsh
# Builds Crow for Apple silicon and Intel and packs it into build/Crow.dmg.
# shortcut: signed for nobody, so macOS warns the first time it opens. Use a Developer ID and notarytool once there's a paid account.
set -euo pipefail
cd "${0:A:h}/.."
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
xcodebuild -project Crow.xcodeproj -scheme Crow -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$work/dd" \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build -quiet
# building registers this copy with macOS, and Safari would list its ad blocker next to the real one
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$work/dd/Build/Products/Release/Crow.app" || true
mkdir -p "$work/Crow/Licenses"
ditto "$work/dd/Build/Products/Release/Crow.app" "$work/Crow/Crow.app"
cp LICENSE "$work/Crow/Licenses/Crow (GPL-3.0).txt"
cp Vendor/CYara/COPYING "$work/Crow/Licenses/YARA (BSD-3-Clause).txt"
cp Vendor/uBOLite/LICENSE.txt "$work/Crow/Licenses/uBlock Origin Lite (GPL-3.0).txt"
cp Vendor/uBOLite.txt "$work/Crow/Licenses/uBlock Origin Lite (where the source is).txt"
cp Crow/Rules/elastic-LICENSE.txt "$work/Crow/Licenses/Elastic rules (Elastic License 2.0).txt"
ln -s /Applications "$work/Crow/Applications"
app="$work/Crow/Crow.app"; blocker="$app/Contents/PlugIns/CrowBlocker.appex"
# debug symbols carry the folder names of whoever built it
strip -S -x "$blocker/Contents/MacOS/CrowBlocker" "$app/Contents/MacOS/Crow" 2>/dev/null
for bundle in "$blocker" "$app"; do   # the inner one first, because the app's signature covers it
  codesign --force --sign - --preserve-metadata=identifier,entitlements,flags "$bundle"
  # with this one, any program could take over Crow and its Full Disk Access
  if codesign -d --entitlements - "$bundle" 2>/dev/null | grep -q get-task-allow; then print -u2 "$bundle still allows debugging, so it wasn't packed."; exit 1; fi
done
codesign --verify --deep --strict "$app"
if ! codesign -d --entitlements - "$blocker" 2>/dev/null | grep -q app-sandbox; then print -u2 "Safari only takes extensions with a sandbox, so it wasn't packed."; exit 1; fi
diff -r Vendor/uBOLite "$blocker/Contents/Resources"
if grep -rqaF "$HOME" "$work/Crow"; then print -u2 "The app still contains $HOME, so it wasn't packed."; exit 1; fi
mkdir -p build
hdiutil create -quiet -ov -volname Crow -fs HFS+ -format ULFO -srcfolder "$work/Crow" build/Crow.dmg
hdiutil verify -quiet build/Crow.dmg
shasum -a 256 build/Crow.dmg
