#!/bin/zsh
# Adds every open report labelled "confirmed" to BugList/reported.txt, and prints what to answer to each. The bug list job runs this.
# Only people who can write to the repository can set that label.
set -euo pipefail
cd "${0:A:h}/.."
swift build -c release --product crow-feed >&2
gh api graphql -F owner='{owner}' -F name='{repo}' -f query='query($owner: String!, $name: String!) {
  repository(owner: $owner, name: $name) { issues(first: 50, states: OPEN, labels: ["confirmed"]) { nodes { number body lastEditedAt } } }
}' | "$(swift build -c release --show-bin-path)/crow-feed" take BugList/reported.txt
