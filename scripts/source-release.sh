#!/bin/bash
# Publishes a source release, for when there is no Developer ID (docs/RELEASE.md): the tag vVERSION on the current
# commit and its release notes, no binaries. docs/install.sh builds that tag on the user's Mac, and Sparkle offers
# nothing (the appcast is unchanged).
# Usage: scripts/source-release.sh VERSION [beta]
set -euo pipefail

version="$1"
channel="${2:-}"
out="build/release"
mkdir -p "$out"

last_tag=$(git describe --tags --abbrev=0 2>/dev/null || true)
{
    echo "Install or update (builds this version on your Mac, no notarization needed):"
    echo
    echo '```bash'
    echo "curl -fsSL https://carassale.github.io/redos/install.sh | bash"
    echo '```'
    echo
    echo "## Changes"
    echo
    git log --no-merges --pretty='- %s' ${last_tag:+"$last_tag"..}HEAD | grep -v '^- release: ' || true
} > "$out/notes.md"

flags=()
[[ "$channel" == "beta" ]] && flags+=(--prerelease)
gh release create "v$version" --target "$(git rev-parse HEAD)" --title "RedOS $version" \
    --notes-file "$out/notes.md" ${flags[@]+"${flags[@]}"}
echo "Published source release v$version"
