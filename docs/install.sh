#!/bin/bash
# Installs RedOS without sudo:
#   curl -fsSL https://carassale.github.io/redos/install.sh | bash
#
# By default it builds RedOS from source on this Mac: it clones the latest release's tag from GitHub, builds it
# with the Command Line Tools, signs it locally and puts RedOS.app in /Applications (or ~/Applications). An app
# built on the Mac it runs on carries no quarantine attribute, so it opens without notarization. If any step
# fails it stops before installing anything. It never asks for a password, unless REDOS_CREATE_CERT=1 below.
#
# REDOS_INSTALL_FROM=release installs the notarized release zip instead, checking its SHA-256, signature and
# notarization (only for releases built with a Developer ID, see docs/RELEASE.md).
#
# Options, as environment variables:
#   REDOS_REF=main           build this branch or tag instead of the latest release
#   REDOS_CREATE_CERT=1      create a local signing certificate first ("RedOS Development", in the login
#                            keychain; macOS asks the login password once), so permissions survive updates
#   REDOS_SIGN_ID="name"     sign with this identity instead
set -euo pipefail

REPO="${REDOS_REPO:-Carassale/redos}"
REPO_URL="${REDOS_REPO_URL:-https://github.com/$REPO.git}"
API="https://api.github.com/repos/$REPO/releases/latest"
# The first release that builds from source with this script.
MIN_SOURCE_VERSION=0.27.0
LOCAL_IDENTITY="RedOS Development"

say() { printf '%s\n' "$*"; }
fail() { printf 'RedOS install: %s\n' "$*" >&2; exit 1; }

# MARK: - Checksums (release installs; scripts/checksums.sh uses the same functions)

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

# MARK: - Building from source

# Succeeds when version A (x.y or x.y.z) is at least B.
version_at_least() {
    local first
    first=$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n | head -1)
    [[ "$first" == "$2" ]]
}

# The Swift version in `swift --version` output ("Apple Swift version 6.2.1 (…)"); empty if none.
swift_version_of() {
    sed -nE 's/.*Swift version ([0-9]+\.[0-9]+(\.[0-9]+)?).*/\1/p' <<<"$1" | head -1
}

# What to build: REDOS_REF, else the latest release's tag when it builds from source, else main.
source_ref() {
    local json="$1" tag
    if [[ -n "${REDOS_REF:-}" ]]; then
        printf '%s\n' "$REDOS_REF"
        return
    fi
    if tag=$(plutil -extract tag_name raw -o - "$json" 2>/dev/null) && version_at_least "${tag#v}" "$MIN_SOURCE_VERSION"
    then
        printf '%s\n' "$tag"
    else
        printf 'main\n'
    fi
}

# The identity to sign with, from `security find-identity -p codesigning` output: REDOS_SIGN_ID, the local
# "RedOS Development" certificate when it exists, otherwise "-" (ad-hoc).
signing_identity() {
    if [[ -n "${REDOS_SIGN_ID:-}" ]]; then
        printf '%s\n' "$REDOS_SIGN_ID"
    elif grep -qF "\"$LOCAL_IDENTITY\"" <<<"$1"; then
        printf '%s\n' "$LOCAL_IDENTITY"
    else
        printf -- '-\n'
    fi
}

# The newest macOS SDK the build can use, as major.minor: the Command Line Tools' SDKs or Xcode's default one.
newest_sdk() {
    local developer="$1" sdk best=""
    for sdk in "$developer"/SDKs/MacOSX[0-9]*.sdk; do
        [[ -d "$sdk" ]] || continue
        sdk=$(basename "$sdk" .sdk)
        sdk=${sdk#MacOSX}
        if [[ -z "$best" ]] || version_at_least "$sdk" "$best"; then best=$sdk; fi
    done
    [[ -n "$best" ]] || best=$(xcrun --sdk macosx --show-sdk-version 2>/dev/null || true)
    printf '%s\n' "$best"
}

# Command Line Tools (or Xcode) with Swift 6.2 and the macOS 26 SDK: RedOS uses macOS 26 APIs where available.
check_build_tools() {
    local developer swift sdk
    developer=$(xcode-select -p 2>/dev/null) \
        || fail "the Command Line Tools are missing: run 'xcode-select --install', then this command again."
    swift=$(swift_version_of "$(swift --version 2>&1 || true)")
    [[ -n "$swift" ]] && version_at_least "$swift" 6.2 \
        || fail "RedOS needs Swift 6.2 or later (found '${swift:-none}'): update the Command Line Tools in System Settings → General → Software Update."
    sdk=$(newest_sdk "$developer")
    [[ -n "$sdk" ]] && version_at_least "$sdk" 26 \
        || fail "RedOS needs the macOS 26 SDK (found '${sdk:-none}'): install Command Line Tools 26 (macOS 15.6 or later) from Software Update."
    command -v git >/dev/null || fail "git is missing: run 'xcode-select --install'."
}

# MARK: - Installing

# Puts APP in /Applications (or ~/Applications), keeping the old copy until the new one is in place.
place_app() {
    local app="$1" version="$2" work="$3" destination="${REDOS_DESTINATION:-/Applications}"
    [[ -w "$destination" ]] || destination="$HOME/Applications"
    mkdir -p "$destination"
    if [[ -z "${REDOS_DESTINATION:-}" ]] && pgrep -x RedOS >/dev/null; then
        say "Quitting the running RedOS…"
        osascript -e 'tell application id "dev.redos.RedOS" to quit' >/dev/null 2>&1 || true
        sleep 2
    fi
    if [[ -e "$destination/RedOS.app" ]]; then
        mv "$destination/RedOS.app" "$work/RedOS-previous.app"
    fi
    if ! ditto "$app" "$destination/RedOS.app"; then
        [[ -e "$work/RedOS-previous.app" ]] && mv "$work/RedOS-previous.app" "$destination/RedOS.app"
        fail "could not copy RedOS to $destination."
    fi
    say "RedOS $version installed in $destination."
    [[ "${REDOS_NO_OPEN:-0}" == 1 ]] || open "$destination/RedOS.app"
}

check_mac() {
    [[ "$(uname -s)" == Darwin ]] || fail "RedOS runs on macOS only."
    local major
    major=$(sw_vers -productVersion | cut -d. -f1)
    (( major >= 14 )) || fail "RedOS needs macOS 14 or later (this Mac has $(sw_vers -productVersion))."
    [[ "$(uname -m)" == arm64 ]] || fail "RedOS needs a Mac with Apple silicon."
}

install_from_source() {
    check_mac
    check_build_tools
    local work
    work=$(mktemp -d)
    # Expanded now: $work is local and gone by the time the script exits.
    trap "rm -rf '$work'" EXIT

    curl -fsSL -H "Accept: application/vnd.github+json" "$API" -o "$work/release.json" 2>/dev/null \
        || echo '{}' > "$work/release.json"
    local ref
    ref=$(source_ref "$work/release.json")
    say "Downloading the RedOS source ($ref)…"
    git clone -q --filter=blob:none --branch "$ref" "$REPO_URL" "$work/redos" \
        || fail "could not download the source of '$ref' from $REPO_URL."
    local commit
    commit=$(git -C "$work/redos" rev-parse --short HEAD)

    local identity
    identity=$(signing_identity "$(security find-identity -p codesigning 2>/dev/null || true)")
    if [[ "$identity" == "-" && "${REDOS_CREATE_CERT:-0}" == 1 ]]; then
        say "Creating the local signing certificate '$LOCAL_IDENTITY' (macOS asks your login password)…"
        "$work/redos/scripts/create-dev-cert.sh" "$LOCAL_IDENTITY" || fail "could not create the certificate."
        identity="$LOCAL_IDENTITY"
    fi

    say "Building RedOS $ref ($commit): this takes a few minutes…"
    if ! (cd "$work/redos" && make app SIGN_ID="$identity") >"$work/build.log" 2>&1; then
        tail -25 "$work/build.log" >&2
        fail "the build failed: nothing was installed."
    fi
    local app="$work/redos/build/RedOS.app"
    codesign --verify --deep --strict "$app" 2>/dev/null || fail "the built app's signature is not valid: nothing was installed."
    "$app/Contents/MacOS/RedOS" --self-check >/dev/null 2>&1 || fail "the built app does not start: nothing was installed."
    local version
    version=$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")

    place_app "$app" "$version ($commit)" "$work"
    if [[ "$identity" == "-" ]]; then
        say "Signed ad-hoc: after each update macOS asks for RedOS's permissions again. To keep them, update with"
        say "REDOS_CREATE_CERT=1 once (a local signing certificate; macOS asks your login password)."
    fi
    say "To update RedOS, run the same command again."
}

install_from_release() {
    check_mac
    local work
    work=$(mktemp -d)
    # Expanded now: $work is local and gone by the time the script exits.
    trap "rm -rf '$work'" EXIT

    say "Looking for the latest RedOS release…"
    curl -fsSL -H "Accept: application/vnd.github+json" "$API" -o "$work/release.json" \
        || fail "could not reach GitHub."
    local tag version zip_url sums_url
    tag=$(plutil -extract tag_name raw -o - "$work/release.json") || fail "no release found."
    version="${tag#v}"
    zip_url=$(asset_url "$work/release.json" "RedOS-$version.zip") \
        || fail "$tag has no notarized zip: install from source (the default) instead."
    sums_url=$(asset_url "$work/release.json" "SHA256SUMS") \
        || fail "$tag has no SHA256SUMS: install from source (the default) instead."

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
    # Downloads are quarantined: only a notarized build opens, and the quarantine attribute is never removed.
    spctl --assess --type execute "$app" 2>/dev/null \
        || fail "macOS does not accept this build (not notarized?): nothing was installed."
    say "Signature and notarization verified."
    place_app "$app" "$version" "$work"
}

# Sourced by the tests (REDOS_INSTALL_LIBRARY=1): only the functions above.
if [[ "${REDOS_INSTALL_LIBRARY:-0}" != 1 ]]; then
    case "${REDOS_INSTALL_FROM:-source}" in
        source) install_from_source ;;
        release) install_from_release ;;
        *) fail "REDOS_INSTALL_FROM must be 'source' or 'release'." ;;
    esac
fi
