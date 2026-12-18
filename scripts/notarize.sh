#!/bin/bash
# Notarizes a signed app or disk image with an App Store Connect API key, waits for Apple's answer, staples the
# ticket and checks the result with Gatekeeper's own assessment.
# Usage: scripts/notarize.sh PATH            (PATH: RedOS.app or RedOS-x.y.z.dmg)
# Needs: NOTARY_KEY_FILE (the AuthKey_XXXXXXXXXX.p8 file), NOTARY_KEY_ID, NOTARY_ISSUER (docs/RELEASE.md).
set -euo pipefail

target="${1:?usage: $0 RedOS.app|RedOS.dmg}"
: "${NOTARY_KEY_FILE:?set NOTARY_KEY_FILE to the App Store Connect API key (.p8)}"
: "${NOTARY_KEY_ID:?set NOTARY_KEY_ID}"
: "${NOTARY_ISSUER:?set NOTARY_ISSUER}"
[[ -e "$target" ]] || { echo "error: $target not found"; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# notarytool takes zips, disk images and packages: an app is zipped first.
submission="$target"
if [[ "$target" == *.app ]]; then
    submission="$tmp/$(basename "$target" .app).zip"
    ditto -c -k --keepParent "$target" "$submission"
fi

auth=(--key "$NOTARY_KEY_FILE" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER")
echo "Notarizing $(basename "$target")…"
xcrun notarytool submit "$submission" "${auth[@]}" --wait --timeout 30m --output-format json > "$tmp/result.json"
status=$(plutil -extract status raw -o - "$tmp/result.json" 2>/dev/null || echo unknown)
id=$(plutil -extract id raw -o - "$tmp/result.json" 2>/dev/null || echo "")
if [[ "$status" != "Accepted" ]]; then
    echo "error: notarization of $(basename "$target") ended with status '$status'"
    [[ -n "$id" ]] && xcrun notarytool log "$id" "${auth[@]}" || true
    exit 1
fi

xcrun stapler staple "$target"
xcrun stapler validate "$target"
if [[ "$target" == *.app ]]; then
    spctl --assess --type execute --verbose=2 "$target"
else
    spctl --assess --type open --context context:primary-signature --verbose=2 "$target"
fi
echo "Notarized and stapled: $target"
