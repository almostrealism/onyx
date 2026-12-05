# Sparkle's tools and the update-signing key, for scripts/sparkle-keys.sh
# and release.sh. Sourced, not run.
# Auto-update (docs/auto-update.md). Sparkle's tools come with the package
# (`swift build` fetches them); the signing key is an Ed25519 private key in
# the login keychain of whoever releases, under this account name, and
# only its public half is in the repo (Sources/OnyxApp/Info.plist).
SPARKLE_BIN=".build/artifacts/sparkle/Sparkle/bin"
SPARKLE_KEY_ACCOUNT="ai.almostrealism.onyx"

sparkle_tools() {   # make sure generate_keys and sign_update are here
    [ -x "$SPARKLE_BIN/sign_update" ] || swift package resolve >/dev/null
    [ -x "$SPARKLE_BIN/sign_update" ]
}

# The public key the keychain's private key matches, or nothing.
sparkle_keychain_public_key() {
    "$SPARKLE_BIN/generate_keys" --account "$SPARKLE_KEY_ACCOUNT" -p 2>/dev/null | tail -1
}
