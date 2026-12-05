#!/bin/bash
#
# One-time setup for auto-update: make the update-signing key and put its
# public half in Sources/OnyxApp/Info.plist (docs/auto-update.md).
#
#   scripts/sparkle-keys.sh            → create the key if there isn't one,
#                                        and write the public key
#   scripts/sparkle-keys.sh --export F → back the private key up to F
#   scripts/sparkle-keys.sh --import F → restore it on another Mac
#
# Run it as the user who runs release.sh: the private key lives in THAT
# user's login keychain and never in this repo. Lose it and every
# installed copy of Onyx can only be updated by hand, so back it up
# (--export) somewhere you'd keep a password, then delete the file.
#
set -e
cd "$(dirname "$0")/.."
. scripts/lib/packaging.sh
. scripts/lib/sparkle.sh

sparkle_tools || { echo "Sparkle's tools aren't in $SPARKLE_BIN; run swift build first." >&2; exit 1; }
ensure_keychain_unlocked "the signing key is stored there"
trap restore_keychain EXIT

case "${1:-}" in
    --export)
        [ -n "${2:-}" ] || { echo "usage: $0 --export FILE" >&2; exit 2; }
        [ ! -e "$2" ] || { echo "$2 exists; not overwriting it." >&2; exit 1; }
        (umask 077; "$SPARKLE_BIN/generate_keys" --account "$SPARKLE_KEY_ACCOUNT" -x "$2")
        echo "  Private key written to $2 (mode 600). Store it, then delete it."
        exit 0 ;;
    --import)
        [ -f "${2:-}" ] || { echo "usage: $0 --import FILE" >&2; exit 2; }
        "$SPARKLE_BIN/generate_keys" --account "$SPARKLE_KEY_ACCOUNT" -f "$2"
        ;;
    "") ;;
    *) sed -n '2,15p' "$0"; exit 2 ;;
esac

# With no flags generate_keys makes a key only if the account has none,
# and never replaces one.
"$SPARKLE_BIN/generate_keys" --account "$SPARKLE_KEY_ACCOUNT" >/dev/null
KEY="$(sparkle_keychain_public_key)"
[ -n "$KEY" ] || { echo "Couldn't read the public key back from the keychain." >&2; exit 1; }

PLIST="Sources/OnyxApp/Info.plist"
CURRENT="$(/usr/libexec/PlistBuddy -c "Print :SUPublicEDKey" "$PLIST" 2>/dev/null || true)"
if [ "$CURRENT" = "$KEY" ]; then
    echo "  $PLIST already has this key: $KEY"
    exit 0
fi
if [ -n "$CURRENT" ]; then
    echo "  $PLIST has a DIFFERENT key: $CURRENT"
    echo "  This keychain's key is:      $KEY"
    echo "  Every installed copy trusts the one in the plist. Replacing it means"
    echo "  those copies refuse every update from now on. Import the original"
    echo "  key instead (--import FILE). Not changing anything."
    exit 1
fi
/usr/libexec/PlistBuddy -c "Set :SUPublicEDKey $KEY" "$PLIST"
echo "  Wrote SUPublicEDKey to $PLIST:"
echo "    $KEY"
echo "  Commit that, and back the private key up:"
echo "    scripts/sparkle-keys.sh --export ~/onyx-sparkle-key.txt"
