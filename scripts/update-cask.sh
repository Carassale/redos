#!/bin/bash
# Sets version and sha256 in the Homebrew cask (packaging/homebrew/Casks/redos.rb or the tap's copy).
# Usage: scripts/update-cask.sh VERSION SHA256 [CASK_FILE]
set -euo pipefail

version="${1:?usage: $0 VERSION SHA256 [CASK_FILE]}"
sha="${2:?usage: $0 VERSION SHA256 [CASK_FILE]}"
cask="${3:-packaging/homebrew/Casks/redos.rb}"

[[ "$version" =~ ^[0-9]+(\.[0-9]+)*$ ]] || { echo "error: '$version' is not a version"; exit 1; }
[[ "$sha" =~ ^[0-9a-f]{64}$ ]] || { echo "error: '$sha' is not a SHA-256"; exit 1; }
[[ -f "$cask" ]] || { echo "error: $cask not found"; exit 1; }

sed -E -i.bak \
    -e "s/^  version \"[^\"]*\"$/  version \"$version\"/" \
    -e "s/^  sha256 (:no_check|\"[0-9a-f]{64}\")$/  sha256 \"$sha\"/" \
    "$cask"
rm -f "$cask.bak"
grep -q "^  version \"$version\"$" "$cask" && grep -q "^  sha256 \"$sha\"$" "$cask" \
    || { echo "error: could not update $cask"; exit 1; }
echo "$cask: version $version, sha256 $sha"
