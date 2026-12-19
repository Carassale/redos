#!/bin/bash
# Packages build/RedOS.app (zip for Sparkle, dmg for first installs) and adds it to appcast.xml.
# Usage: scripts/release.sh VERSION BUILD [beta]
# With NOTARIZE=1 (the default of `make release`) the app is notarized and stapled before it is packaged, and the
# disk image is signed with SIGN_ID, notarized and stapled too (scripts/notarize.sh).
set -euo pipefail

version="$1"
build="$2"
channel="${3:-}"
repo="Carassale/redos"
out="build/release"
zip="RedOS-$version.zip"
dmg="RedOS-$version.dmg"
sparkle_bin=".build/artifacts/sparkle/Sparkle/bin"

plist_build=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" build/RedOS.app/Contents/Info.plist)
[[ "$plist_build" == "$build" ]] || { echo "error: app build $plist_build, expected $build"; exit 1; }
codesign --verify --deep --strict build/RedOS.app

notarize="${NOTARIZE:-0}"
if [[ "$notarize" == 1 ]]; then
    codesign --display --verbose=2 build/RedOS.app 2>&1 | grep -q "flags=.*runtime" || \
        { echo "error: the app has no hardened runtime: build it with 'make release'"; exit 1; }
    scripts/notarize.sh build/RedOS.app
else
    echo "warning: NOTARIZE=0, this build is not notarized: do not publish it"
fi

rm -rf "$out" && mkdir -p "$out/dmg"
ditto -c -k --sequesterRsrc --keepParent build/RedOS.app "$out/$zip"
cp -R build/RedOS.app "$out/dmg/"
ln -s /Applications "$out/dmg/Applications"
hdiutil create -quiet -volname "RedOS $version" -srcfolder "$out/dmg" -ov -format UDZO "$out/$dmg"
rm -rf "$out/dmg"
if [[ "$notarize" == 1 ]]; then
    codesign --force --timestamp --sign "${SIGN_ID:?SIGN_ID is needed to sign the disk image}" "$out/$dmg"
    scripts/notarize.sh "$out/$dmg"
fi
# SHA256SUMS next to the archives: docs/install.sh and the Homebrew cask check against it.
scripts/checksums.sh write "$out" "$zip" "$dmg"

# Prints: sparkle:edSignature="..." length="..."; CI passes the key as a file, locally it is in the Keychain.
if [[ -n "${SPARKLE_KEY_FILE:-}" ]]; then
    signature=$("$sparkle_bin/sign_update" --ed-key-file "$SPARKLE_KEY_FILE" "$out/$zip")
else
    signature=$("$sparkle_bin/sign_update" --account redos "$out/$zip")
fi

last_tag=$(git describe --tags --abbrev=0 2>/dev/null || true)
git log --no-merges --pretty='%s' ${last_tag:+"$last_tag"..}HEAD | grep -v '^release: ' > "$out/notes.md" || true

python3 scripts/appcast.py appcast.xml \
    --version "$version" --build "$build" --channel "$channel" \
    --url "https://github.com/$repo/releases/download/v$version/$zip" \
    --signature "$signature" --notes "$out/notes.md"

echo "Ready: $out/$zip, $out/$dmg, $out/SHA256SUMS, appcast.xml (channel: ${channel:-stable}). Next: make publish"
