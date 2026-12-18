#!/bin/bash
# Installs the latest RedOS release, without sudo:
#   curl -fsSL https://carassale.github.io/redos/install.sh | bash
# Downloads the release zip and its SHA256SUMS from GitHub, checks the SHA-256, the code signature and Apple's
# notarization, then puts RedOS.app in /Applications (or ~/Applications) and opens it. If any check fails it
# stops before installing anything. It never removes the quarantine attribute and never asks for a password.
set -euo pipefail

REPO="${REDOS_REPO:-Carassale/redos}"
API="https://api.github.com/repos/$REPO/releases/latest"

say() { printf '%s\n' "$*"; }
fail() { printf 'RedOS install: %s\n' "$*" >&2; exit 1; }

# The SHA-256 of a file, lowercase hex.
sha256_of() {
    shasum -a 256 "$1" | awk '{print $1}'
}

# The hash SUMS lists for NAME ("<hash>  <name>" or "<hash> *<name>" lines, as shasum writes them); empty if none.
expected_sha256() {
    local sums="$1" name="$2"
    awk -v name="$name" '{ file = $2; sub(/^\*/, "", file); if (file == name) { print tolower($1); exit } }' "$sums"
}

# Succeeds only when FILE's SHA-256 is the one SUMS lists for NAME, a 64-character hex hash.
verify_checksum() {
    local file="$1" sums="$2" name="$3" expected actual
    expected=$(expected_sha256 "$sums" "$name")
    [[ "$expected" =~ ^[0-9a-f]{64}$ ]] || { say "No SHA-256 for $name in SHA256SUMS."; return 1; }
    actual=$(sha256_of "$file")
    [[ "$actual" == "$expected" ]] || { say "SHA-256 mismatch for $name: expected $expected, got $actual."; return 1; }
}

# The download URL of the asset called NAME in the release JSON, read with plutil (no jq on a stock Mac).
asset_url() {
    local json="$1" name="$2" index=0 asset
    while asset=$(plutil -extract "assets.$index.name" raw -o - "$json" 2>/dev/null); do
        if [[ "$asset" == "$name" ]]; then
            plutil -extract "assets.$index.browser_download_url" raw -o - "$json"
            return 0
        fi
        index=$((index + 1))
    done
    return 1
}

install_redos() {
    [[ "$(uname -s)" == Darwin ]] || fail "RedOS runs on macOS only."
    local major
    major=$(sw_vers -productVersion | cut -d. -f1)
    (( major >= 14 )) || fail "RedOS needs macOS 14 or later (this Mac has $(sw_vers -productVersion))."
    [[ "$(uname -m)" == arm64 ]] || fail "RedOS needs a Mac with Apple silicon."

    local work
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT

    say "Looking for the latest RedOS release…"
    curl -fsSL -H "Accept: application/vnd.github+json" "$API" -o "$work/release.json" \
        || fail "could not reach GitHub."
    local tag version zip_url sums_url
    tag=$(plutil -extract tag_name raw -o - "$work/release.json") || fail "no release found."
    version="${tag#v}"
    zip_url=$(asset_url "$work/release.json" "RedOS-$version.zip") || fail "RedOS-$version.zip is not in $tag."
    sums_url=$(asset_url "$work/release.json" "SHA256SUMS") \
        || fail "$tag has no SHA256SUMS: install it from the dmg on GitHub instead."

    say "Downloading RedOS $version…"
    curl -fsSL "$zip_url" -o "$work/RedOS-$version.zip" || fail "download failed."
    curl -fsSL "$sums_url" -o "$work/SHA256SUMS" || fail "download of SHA256SUMS failed."

    verify_checksum "$work/RedOS-$version.zip" "$work/SHA256SUMS" "RedOS-$version.zip" \
        || fail "the download does not match its checksum: nothing was installed."
    say "SHA-256 verified."

    ditto -x -k "$work/RedOS-$version.zip" "$work/unpacked" || fail "could not unpack the zip."
    local app="$work/unpacked/RedOS.app"
    [[ -d "$app" ]] || fail "the zip has no RedOS.app: nothing was installed."
    codesign --verify --deep --strict "$app" 2>/dev/null || fail "the code signature is not valid: nothing was installed."
    spctl --assess --type execute "$app" 2>/dev/null \
        || fail "macOS does not accept this build (not notarized?): nothing was installed."
    say "Signature and notarization verified."

    local destination=/Applications
    [[ -w "$destination" ]] || destination="$HOME/Applications"
    mkdir -p "$destination"
    if pgrep -x RedOS >/dev/null; then
        say "Quitting the running RedOS…"
        osascript -e 'tell application id "dev.redos.RedOS" to quit' >/dev/null 2>&1 || true
        sleep 2
    fi
    # The old copy is moved aside and removed only once the new one is in place.
    if [[ -e "$destination/RedOS.app" ]]; then
        mv "$destination/RedOS.app" "$work/RedOS-previous.app"
    fi
    if ! ditto "$app" "$destination/RedOS.app"; then
        [[ -e "$work/RedOS-previous.app" ]] && mv "$work/RedOS-previous.app" "$destination/RedOS.app"
        fail "could not copy RedOS to $destination."
    fi
    say "RedOS $version installed in $destination."
    open "$destination/RedOS.app"
}

# Sourced by the tests (REDOS_INSTALL_LIBRARY=1): only the functions above.
if [[ "${REDOS_INSTALL_LIBRARY:-0}" != 1 ]]; then
    install_redos
fi
