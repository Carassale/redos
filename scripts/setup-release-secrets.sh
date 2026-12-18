#!/bin/bash
# Stores the release signing and notarization material as GitHub Actions secrets for .github/workflows/release.yml.
# Run it yourself, on your Mac: it reads files you exported and asks for the .p12 password (docs/RELEASE.md).
# Usage: scripts/setup-release-secrets.sh DeveloperID.p12 AuthKey_KEYID.p8 ISSUER_ID [sparkle-private-key-file]
#   DeveloperID.p12: Keychain Access > login > My Certificates > "Developer ID Application: …" > Export.
#   AuthKey_KEYID.p8: App Store Connect > Users and Access > Integrations > App Store Connect API > Team Keys.
#   ISSUER_ID: shown on the same page, above the keys.
#   Without a Sparkle key file, the existing key is exported from the Keychain (account "redos") to a temporary file:
#   keep using the same one, or installed copies stop accepting updates.
set -euo pipefail

p12="${1:?usage: $0 DeveloperID.p12 AuthKey_KEYID.p8 ISSUER_ID [sparkle-key-file]}"
api_key="${2:?usage: $0 DeveloperID.p12 AuthKey_KEYID.p8 ISSUER_ID [sparkle-key-file]}"
issuer="${3:?usage: $0 DeveloperID.p12 AuthKey_KEYID.p8 ISSUER_ID [sparkle-key-file]}"
key_file="${4:-}"
repo="Carassale/redos"

[[ -f "$p12" ]] || { echo "error: $p12 not found"; exit 1; }
[[ -f "$api_key" ]] || { echo "error: $api_key not found"; exit 1; }
key_id=$(basename "$api_key" .p8)
key_id="${key_id#AuthKey_}"
[[ "$key_id" =~ ^[A-Z0-9]{10}$ ]] || read -r -p "API key ID (10 characters, from App Store Connect): " key_id
[[ "$issuer" =~ ^[0-9a-f-]{36}$ ]] || { echo "error: the issuer ID is a UUID (App Store Connect > Integrations)"; exit 1; }
grep -q "BEGIN PRIVATE KEY" "$api_key" || { echo "error: $api_key is not an App Store Connect API key"; exit 1; }

read -r -s -p "Password of $p12: " password
echo
# Early check of the password and content; some openssl builds cannot read newer PKCS#12 files, so only warn.
if ! openssl pkcs12 -in "$p12" -nokeys -passin "pass:$password" 2>/dev/null | grep -q "Developer ID Application"; then
    read -r -p "warning: could not verify $p12 (wrong password or no Developer ID Application?). Continue? [y/N] " answer
    [[ "$answer" == [yY] ]] || exit 1
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if [[ -z "$key_file" ]]; then
    key_file="$tmp/sparkle.key"
    .build/artifacts/sparkle/Sparkle/bin/generate_keys --account redos -x "$key_file" >/dev/null
fi

base64 -i "$p12" | gh secret set DEVELOPER_ID_P12 --repo "$repo"
printf '%s' "$password" | gh secret set DEVELOPER_ID_P12_PASSWORD --repo "$repo"
gh secret set NOTARY_API_KEY --repo "$repo" < "$api_key"
printf '%s' "$key_id" | gh secret set NOTARY_API_KEY_ID --repo "$repo"
printf '%s' "$issuer" | gh secret set NOTARY_API_ISSUER_ID --repo "$repo"
gh secret set SPARKLE_ED_KEY --repo "$repo" < "$key_file"
echo "Secrets set. The old self-signed ones are no longer used: gh secret delete REDOS_CERT_P12 --repo $repo"
echo "and gh secret delete REDOS_CERT_PASSWORD --repo $repo. Release: gh workflow run release.yml -f channel=beta"
