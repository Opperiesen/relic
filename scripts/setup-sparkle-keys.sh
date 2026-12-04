#!/usr/bin/env bash
# One-time setup of the Sparkle update signing key.
# - creates the EdDSA key pair in your login Keychain (or reuses the existing one)
# - writes the public key into project.yml (SPARKLE_PUBLIC_KEY)
# - stores the private key as the GitHub secret SPARKLE_ED_PRIVATE_KEY, used by release.yml
# Back up the Keychain item "Private key for signing Sparkle updates": losing it means users can't update.
set -euo pipefail
cd "$(dirname "$0")/.."
BIN="$(./scripts/sparkle-tools.sh)"

"$BIN/generate_keys" >/dev/null
PUBLIC="$("$BIN/generate_keys" -p)"
sed -i '' "s|SPARKLE_PUBLIC_KEY: .*|SPARKLE_PUBLIC_KEY: \"$PUBLIC\"|" project.yml

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
"$BIN/generate_keys" -x "$TMP/key"
gh secret set SPARKLE_ED_PRIVATE_KEY --repo Opperiesen/relic < "$TMP/key"

echo "Public key $PUBLIC written to project.yml; commit it."
