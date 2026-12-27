#!/bin/zsh
# Puts a release of uBlock Origin Lite into Vendor/uBOLite under Crow's name, for the Safari extension.
# Usage: Scripts/update-adblock.sh [release tag]
set -euo pipefail
cd "${0:A:h}/.."
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail() { print -u2 "$1"; exit 1 }
curl -fsSL "https://api.github.com/repos/uBlockOrigin/uBOL-home/releases/${1:+tags/}${1:-latest}" -o "$work/release.json"
read -r tag url sum < <(jq -r '.tag_name as $t | .assets[] | select(.name == "uBOLite_\($t).safari.zip") | "\($t) \(.browser_download_url) \(.digest | ltrimstr("sha256:"))"' "$work/release.json")
curl -fsSL "$url" -o "$work/ubol.zip"
print "$sum  $work/ubol.zip" | shasum -a 256 -c -
unzip -q "$work/ubol.zip" -d "$work/ubol"
source=$(curl -fsSL "https://api.github.com/repos/uBlockOrigin/uBOL-home/contents/uBlock?ref=$tag" | jq -r .sha)
root=$PWD; cd "$work/ubol"
# a release that asks for more than this needs a person to look at it
[[ $(jq -r '[.permissions[], .host_permissions[]] | sort | join(" ")' manifest.json) == "<all_urls> activeTab alarms declarativeNetRequest declarativeNetRequestWithHostAccess scripting storage unlimitedStorage" ]] || fail "This release asks for other permissions."
# only the name people see. The code's own names, the block lists and the version stay as they are, because the engine relies on them
sed -i '' -E 's/uBlock Origin Lite/Crow Ad Blocker/g; s/uB[Oo] Lite/Crow Ad Blocker/g' _locales/*/messages.json *.html
jq '.short_name = "Crow Ad Blocker"' manifest.json > "$work/manifest.json" && mv "$work/manifest.json" manifest.json
# GPL-3.0 asks to say that it was changed, when, and from what
sed -i '' "s|<div id=\"aboutNameVer\" class=\"li\"></div>|&<div class=\"li\">Based on <a href=\"https://github.com/uBlockOrigin/uBOL-home/releases/tag/$tag\">uBlock Origin Lite $tag</a> by Raymond Hill, changed for Crow on $(date -u +%F). GPL-3.0, no warranty. <a href=\"https://github.com/HEAPTRASH/crow\">Source</a></div>|" dashboard.html
grep -q 'Based on <a' dashboard.html || fail "The about page has changed."
# problems with Crow's copy go to Crow, not to uBlock's volunteers
sed -i '' "s|https://github.com/uBlockOrigin/uAssets/issues/new?template=specific_report_from_ubol.yml|https://github.com/HEAPTRASH/crow/issues/new?template=ads.yml|; s|new URL('https://github.com/uBlockOrigin/uAssets/issues')|new URL('https://github.com/HEAPTRASH/crow/issues')|" js/report.js
[[ $(grep -c 'HEAPTRASH/crow/issues' js/report.js) == 2 ]] && ! grep -q uAssets js/report.js || fail "The report page has changed."
sed -i '' 's|https://github.com/uBlockOrigin/uAssets/issues?q=is%3Aissue|https://github.com/HEAPTRASH/crow/issues?q=is%3Aissue|g; s|uBlockOrigin/uAssets</code|HEAPTRASH/crow</code|g' _locales/*/messages.json
if grep -rlE 'uBlock Origin Lite|uB[Oo] Lite|uAssets' _locales *.html manifest.json | grep -v '^dashboard.html$'; then fail "Upstream's name is still in these files."; fi
jq empty _locales/*/messages.json manifest.json
# Crow's look: pictures, one stylesheet that every page loads last, and no dark version, because the scenes are painted in daylight
cp "$root"/Vendor/uBOLite-crow/img/* img/ && cp "$root"/Vendor/uBOLite-crow/css/crow.css css/
sed -i '' 's|</head>|<link rel="stylesheet" href="/css/crow.css">\
&|' *.html
sed -i '' 's|const theme = mql instanceof Object && mql.matches === true$|const theme = false|' js/theme.js
grep -L '/css/crow.css' *.html | grep . && fail "Crow's look is missing from these pages."
grep -q 'const theme = false$' js/theme.js || fail "The theme code has changed."
for name in 'id="hostname"' 'class="filteringModeSlider' 'id="filteringModeText"' 'class="toolRibbon'; do grep -q "$name" popup.html || fail "The button menu has changed: $name is gone, so look at it before using this release."; done
grep -q 'class="filteringModeCard"' dashboard.html || fail "The settings page has changed, so look at it before using this release."
cd "$root"
rm -rf Vendor/uBOLite && ditto "$work/ubol" Vendor/uBOLite
print "tag $tag\nsha256 $sum\nzip $url\nsource https://github.com/gorhill/uBlock/tree/$source" > Vendor/uBOLite.txt
cat Vendor/uBOLite.txt
