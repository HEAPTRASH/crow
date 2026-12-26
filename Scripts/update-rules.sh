#!/bin/zsh
# Rebuilds the signed bug list from Elastic's public Mac rules, BugList/behaviour.yar and BugList/reported.txt.
# Usage: Scripts/update-rules.sh [Elastic commit] [folders that must come out clean…]
set -euo pipefail
cd "${0:A:h}/.."
commit=${1:-$(curl -fsSL https://api.github.com/repos/elastic/protections-artifacts/commits/HEAD -H 'Accept: application/vnd.github.sha')}
(( $# )) && shift
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
curl -fsSL "https://codeload.github.com/elastic/protections-artifacts/tar.gz/$commit" | tar xz -C "$work" --strip-components 1
{ print "// Elastic protections-artifacts $commit, Elastic License 2.0"; cat "$work"/yara/rules/(MacOS|Macos|Multi)_*.yar } > "$work/files.yar"
swift build -c release --product crow-feed
"$(swift build -c release --show-bin-path)/crow-feed" make "$work/files.yar" BugList/behaviour.yar BugList/reported.txt Crow/Rules/bugs.crow "$@"
cp "$work/LICENSE.txt" Crow/Rules/elastic-LICENSE.txt
print "$(grep -c '^rule ' "$work/files.yar") file rules and $(grep -c '^rule ' BugList/behaviour.yar) behaviour rules, $(grep -cE '^(bad|fine) ' BugList/reported.txt || true) reported files, from $commit"
