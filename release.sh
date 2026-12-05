#!/bin/bash
#
# Publish an Onyx release to GitHub: tag, notes, and the DMG people
# actually download.
#
#   ./release.sh              → the version of the most recent tag
#   ./release.sh 0.15         → that version
#   ./release.sh 0.15 --draft → create it as a draft first
#
# The contract, same as package.sh: this finishes with a published
# release whose DMG URL resolves, or it keeps asking you for what it
# needs. It never stops to tell you to go run something yourself, and it
# never leaves a half-made release behind without saying so.
#
# What it will ask for, only when it can't work it out:
#   - the tag, if the version isn't tagged or the tag isn't pushed
#   - the DMG, if dist/ doesn't have one (offers to build it)
#   - a GitHub token, if `gh` isn't logged in. A token is used for this
#     run only and never written to disk. Create one at
#     https://github.com/settings/tokens with the `repo` scope.
#
# The download URL on the marketing site is built from the version and
# the asset name (onyx-web/src/config/site.ts), so the asset MUST be
# named Onyx-<version>.dmg. The last thing this script does is fetch
# that exact URL and tell you what it returned.
#
set -e

DIST_DIR="dist"
DRAFT=0
VERSION=""

for arg in "$@"; do
    case "$arg" in
        --draft)   DRAFT=1 ;;
        -h|--help) sed -n '2,27p' "$0"; exit 0 ;;
        -*)        echo "unknown option: $arg" >&2; exit 2 ;;
        *)         VERSION="$arg" ;;
    esac
done

# Read an answer from the user. Prefers the controlling terminal so a
# prompt still works when stdin is redirected, but falls back to stdin
# when there ISN'T a terminal instead of looping on empty answers.
ask() {   # ask VAR "prompt" [--secret]
    __var="$1"; __prompt="$2"; __secret="${3:-}"
    if [ -r /dev/tty ]; then __src=/dev/tty; else __src=/dev/stdin; fi
    if [ "$__secret" = "--secret" ]; then
        read -r -s -p "$__prompt" __answer <"$__src" || __answer=""
        echo ""
    else
        read -r -p "$__prompt" __answer <"$__src" || __answer=""
    fi
    eval "$__var=\$__answer"
}

confirm() {   # confirm "question" [default_yes]
    if [ "${2:-}" = "yes" ]; then __hint="[Y/n]"; else __hint="[y/N]"; fi
    ask __reply "$1 $__hint "
    case "$__reply" in
        [Yy]*) return 0 ;;
        "")    [ "${2:-}" = "yes" ] && return 0 || return 1 ;;
        *)     return 1 ;;
    esac
}

# ---------------------------------------------------------------------
# 1. Which version
# ---------------------------------------------------------------------
echo "==> Version"

# The source of truth is the constant the app and the MCP bridge both
# compile in. Offering anything else as the default is how a release gets
# tagged 0.16 while the bridge inside it says 0.17, which is precisely the
# mess this is here to prevent.
SOURCE_VERSION="$(sed -n 's/.*public static let current = "\(.*\)".*/\1/p' \
    "Sources/OnyxVersion/OnyxVersion.swift" | head -1)"

if [ -z "$VERSION" ]; then
    if [ -n "$SOURCE_VERSION" ]; then
        ask REPLY_V "  Version to release [$SOURCE_VERSION]: "
        VERSION="${REPLY_V:-$SOURCE_VERSION}"
    else
        while [ -z "$VERSION" ]; do ask VERSION "  Version to release (e.g. 0.15): "; done
    fi
fi
VERSION="${VERSION#v}"

# Releasing something other than what the tree says it is means the app
# bundle, the bridge's --version and every host's "update available"
# check would all disagree with the tag. Stop rather than explain it in
# the release notes.
if [ -n "$SOURCE_VERSION" ] && [ "$VERSION" != "$SOURCE_VERSION" ]; then
    echo "  ERROR: Sources/OnyxVersion/OnyxVersion.swift says $SOURCE_VERSION,"
    echo "         but you asked to release $VERSION."
    echo "         Edit that constant (one line) and commit, then run this again."
    exit 1
fi
echo "  Releasing $VERSION"

DMG="$DIST_DIR/Onyx-$VERSION.dmg"
NOTES="docs/release-notes-$VERSION.md"

# ---------------------------------------------------------------------
# 2. The repository and the credentials to write to it
# ---------------------------------------------------------------------
echo ""
echo "==> GitHub"

# Derive owner/name from origin. Works for both SSH and HTTPS remotes,
# and doesn't depend on gh's repo auto-detection (which needs the cwd to
# be inside the checkout with a recognised remote).
ORIGIN="$(git remote get-url origin 2>/dev/null || true)"
REPO="$(printf '%s' "$ORIGIN" | sed -E 's#^git@[^:]+:##; s#^https?://[^/]+/##; s#\.git$##')"
if [ -z "$REPO" ] || [ "$REPO" = "$ORIGIN" ]; then
    while [ -z "$REPO" ]; do ask REPO "  Repository (owner/name): "; done
fi
echo "  Repository: $REPO"

GH_OK=0
TOKEN=""

if command -v gh >/dev/null 2>&1; then
    if gh auth status >/dev/null 2>&1; then
        GH_OK=1
        echo "  gh: authenticated"
    fi
fi

# Not logged in (or no gh at all) → get a token. `gh auth login --web`
# is deliberately not offered: this is routinely run over SSH, where a
# browser flow has nowhere to open.
if [ "$GH_OK" = "0" ]; then
    TOKEN="${ONYX_GH_TOKEN:-${GH_TOKEN:-${GITHUB_TOKEN:-}}}"
    if [ -n "$TOKEN" ]; then
        echo "  Using token from the environment."
    else
        echo "  Not logged in to GitHub."
        echo "  A personal access token with the 'repo' scope will do:"
        echo "    https://github.com/settings/tokens"
        while [ -z "$TOKEN" ]; do ask TOKEN "  GitHub token: " --secret; done
    fi

    if command -v gh >/dev/null 2>&1; then
        if printf '%s' "$TOKEN" | gh auth login --hostname github.com --with-token 2>/dev/null; then
            GH_OK=1
            echo "  gh: logged in with the token."
        else
            echo "  gh rejected the token; using the REST API directly."
        fi
    fi
    export GH_TOKEN="$TOKEN"
fi

# Everything below goes through these two, so the gh-present and
# gh-absent paths can't drift apart.
api() {   # api METHOD PATH [json-body]
    if [ "$GH_OK" = "1" ]; then
        if [ -n "${3:-}" ]; then
            printf '%s' "$3" | gh api --method "$1" "$2" --input - 2>&1
        else
            gh api --method "$1" "$2" 2>&1
        fi
    else
        if [ -n "${3:-}" ]; then
            curl -sS -X "$1" -H "Authorization: Bearer $TOKEN" \
                 -H "Accept: application/vnd.github+json" \
                 -d "$3" "https://api.github.com/$2"
        else
            curl -sS -X "$1" -H "Authorization: Bearer $TOKEN" \
                 -H "Accept: application/vnd.github+json" \
                 "https://api.github.com/$2"
        fi
    fi
}

json_field() {   # json_field FIELD  (reads JSON on stdin)
    python3 -c "import json,sys
try: d = json.load(sys.stdin)
except Exception: sys.exit(0)
v = d.get('$1', '') if isinstance(d, dict) else ''
print(v if v is not None else '')"
}

# ---------------------------------------------------------------------
# 3. The tag — it must exist locally AND on the remote
# ---------------------------------------------------------------------
echo ""
echo "==> Tag"

if ! git rev-parse -q --verify "refs/tags/$VERSION" >/dev/null; then
    echo "  No local tag '$VERSION'."
    if confirm "  Create it at HEAD ($(git rev-parse --short HEAD))?" yes; then
        git tag "$VERSION"
        echo "  Tagged."
    else
        echo "  A release needs a tag. Nothing else can proceed." >&2
        exit 1
    fi
fi

LOCAL_SHA="$(git rev-parse "refs/tags/$VERSION^{commit}")"
REMOTE_LINE="$(git ls-remote --tags origin "refs/tags/$VERSION" 2>/dev/null || true)"

if [ -z "$REMOTE_LINE" ]; then
    echo "  Tag '$VERSION' is not on origin."
    if confirm "  Push it?" yes; then
        git push origin "refs/tags/$VERSION"
        echo "  Pushed."
    else
        # GitHub would create the tag itself from target_commitish, which
        # is a silent way to end up with a release pointing somewhere the
        # local tag doesn't. Better to stop.
        echo "  GitHub can't attach a release to a tag it can't see." >&2
        exit 1
    fi
else
    # ls-remote reports the tag OBJECT for annotated tags; ^{} is the
    # commit it points at. Compare against whichever we got.
    REMOTE_SHA="$(git ls-remote --tags origin "refs/tags/$VERSION^{}" 2>/dev/null | awk '{print $1}')"
    [ -z "$REMOTE_SHA" ] && REMOTE_SHA="$(printf '%s' "$REMOTE_LINE" | awk '{print $1}')"
    if [ "$REMOTE_SHA" != "$LOCAL_SHA" ]; then
        echo "  WARNING: local tag is $LOCAL_SHA but origin has $REMOTE_SHA."
        echo "  The release will describe whatever origin has."
        confirm "  Continue anyway?" || exit 1
    else
        echo "  Tag $VERSION → $LOCAL_SHA (matches origin)"
    fi
fi

# ---------------------------------------------------------------------
# 4. The DMG
# ---------------------------------------------------------------------
echo ""
echo "==> Disk image"

# There is deliberately no "found another .dmg, use it?" here any more.
# `ls -t dist/*.dmg` finds the PREVIOUS RELEASE, and copying it to
# Onyx-$VERSION.dmg ships the old app under the new version's name — a
# mistake nothing downstream can catch, because from that point on every
# name, URL and checksum looks exactly right. The image for a release is
# built for that release.
# What is actually INSIDE the image. The file name is chosen by whoever
# built or copied it and proves nothing; the app's own Info.plist is what
# every user will see in About and what the per-host update check
# compares against.
dmg_plist() {   # dmg_plist FILE KEY → that key from the app's Info.plist
    __mnt="$(mktemp -d)"
    __v=""
    if hdiutil attach "$1" -mountpoint "$__mnt" -nobrowse -readonly -quiet >/dev/null 2>&1; then
        for __app in "$__mnt"/*.app; do
            [ -d "$__app" ] || continue
            __v="$(/usr/libexec/PlistBuddy -c "Print :$2" \
                   "$__app/Contents/Info.plist" 2>/dev/null || true)"
            break
        done
        hdiutil detach "$__mnt" -quiet >/dev/null 2>&1 \
            || hdiutil detach "$__mnt" -force -quiet >/dev/null 2>&1 || true
    fi
    rmdir "$__mnt" 2>/dev/null || true
    printf '%s' "$__v"
}
dmg_app_version() { dmg_plist "$1" CFBundleShortVersionString; }

# An image built from some other commit is the same mistake as an image
# of some other version, one level down: a test build made before the last
# fix says the right version number and is missing the fix. package.sh
# stamps the commit it built (with -dirty for uncommitted changes), so
# compare that against the tag rather than trusting the file's name.
TAG_COMMIT="$(git rev-parse "refs/tags/$VERSION^{commit}")"

# Paths that never reach the app bundle. The website's release entry and
# the release notes are routinely committed AFTER the candidate is built
# and tested — that's the order things happen in — and rebuilding,
# re-notarizing and re-testing an identical app for a website edit would
# make the image you tested NOT the one you ship.
outside_app() {   # outside_app PATH → true if the path can't affect the bundle
    case "$1" in
        onyx-web/*|docs/*) return 0 ;;
        *) return 1 ;;
    esac
}

# True when the image's commit is an ancestor of the tag and everything
# changed between them is outside the app. Prints what changed.
same_app_as_tag() {   # same_app_as_tag BUILT_COMMIT
    git merge-base --is-ancestor "$1" "$TAG_COMMIT" 2>/dev/null || return 1
    __changed="$(git diff --name-only "$1" "$TAG_COMMIT")"
    [ -n "$__changed" ] || return 0
    for __f in $__changed; do
        outside_app "$__f" || return 1
    done
    echo "  Changed since it was built, none of it in the app:"
    printf '%s\n' "$__changed" | sed 's/^/    /'
    return 0
}

if [ -f "$DMG" ]; then
    BUILT="$(dmg_plist "$DMG" OnyxBuildCommit)"
    BUILT_FULL="$(git rev-parse -q --verify "${BUILT%-dirty}^{commit}" 2>/dev/null || true)"
    if [ -n "$BUILT" ] && [ "$BUILT_FULL" = "$TAG_COMMIT" ] && [ "${BUILT%-dirty}" = "$BUILT" ]; then
        echo "  $DMG was built from the tag ($BUILT) ✓"
    elif [ -n "$BUILT_FULL" ] && [ "${BUILT%-dirty}" = "$BUILT" ] && same_app_as_tag "$BUILT_FULL"; then
        echo "  $DMG was built from $BUILT; the app is identical at the tag ✓"
    else
        if [ -z "$BUILT" ]; then
            echo "  $DMG doesn't say which commit it was built from."
        else
            echo "  $DMG was built from $BUILT, but $VERSION is $(git rev-parse --short "$TAG_COMMIT")."
        fi
        echo "  Publishing it would ship that build under the $VERSION name."
        if confirm "  Delete it and build $VERSION fresh?" yes; then
            rm -f "$DMG"
        else
            confirm "  Publish the existing image anyway?" || exit 1
        fi
    fi
fi

# package.sh builds the working tree, so a fresh image is only the tag's
# if the working tree IS the tag.
if [ ! -f "$DMG" ] && [ "$(git rev-parse HEAD)" != "$TAG_COMMIT" ]; then
    echo "  HEAD is $(git rev-parse --short HEAD), not the $VERSION tag."
    echo "  Building now would package HEAD. Check out the tag first:"
    echo "    git checkout $VERSION && ./release.sh $VERSION"
    exit 1
fi

if [ ! -f "$DMG" ]; then
    echo "  $DMG not found."
    if confirm "  Build it now with ./package.sh?" yes; then
        if confirm "  Sign and notarize (needed for other people's Macs)?" yes; then
            ./package.sh --notarize
        else
            ./package.sh
        fi
    fi
fi

while [ ! -f "$DMG" ]; do
    echo "  Still no $DMG."
    ask DMG_PATH "  Path to the disk image (or blank to build): "
    if [ -z "$DMG_PATH" ]; then
        ./package.sh --notarize
    elif [ -f "$DMG_PATH" ]; then
        [ "$DMG_PATH" = "$DMG" ] || cp "$DMG_PATH" "$DMG"
    else
        echo "  No file at '$DMG_PATH'."
    fi
done

SIZE="$(du -h "$DMG" | awk '{print $1}')"
echo "  $DMG ($SIZE)"

# The Linux bridges, taken out of the image itself.
#
# A Linux host is offered these two files and nothing else — there is no
# app for it — so a release without them leaves anyone not running the
# one-click install with nowhere to get the bridge. Taking them from the
# DMG rather than from dist/ or from CI means what the release offers is
# BYTE-IDENTICAL to what the app installs; there is no version of this
# where the two disagree.
BRIDGE_DIR="$(mktemp -d)"
extract_bridges() {   # extract_bridges DMG DEST → prints what it found
    __mnt="$(mktemp -d)"
    if hdiutil attach "$1" -mountpoint "$__mnt" -nobrowse -readonly -quiet >/dev/null 2>&1; then
        for __app in "$__mnt"/*.app; do
            [ -d "$__app" ] || continue
            for __b in "$__app/Contents/Resources/mcp/OnyxMCP-linux-"*; do
                [ -f "$__b" ] || continue
                cp "$__b" "$2/" && basename "$__b"
            done
            break
        done
        hdiutil detach "$__mnt" -quiet >/dev/null 2>&1 \
            || hdiutil detach "$__mnt" -force -quiet >/dev/null 2>&1 || true
    fi
    rmdir "$__mnt" 2>/dev/null || true
}

INSIDE="$(dmg_app_version "$DMG")"
if [ -z "$INSIDE" ]; then
    echo "  WARNING: couldn't read the app version inside the image."
    confirm "  Publish it without checking?" || exit 1
elif [ "$INSIDE" != "$VERSION" ]; then
    echo "  ERROR: that image contains Onyx $INSIDE, not $VERSION."
    echo "         Publishing it would put the $INSIDE app behind every"
    echo "         $VERSION download link, with nothing to show for it but"
    echo "         a file name. Delete $DMG and build it again:"
    echo "           ./package.sh --notarize"
    exit 1
else
    echo "  Contains Onyx $INSIDE ✓"
fi

BRIDGES="$(extract_bridges "$DMG" "$BRIDGE_DIR" | tr '\n' ' ')"
if [ -n "$BRIDGES" ]; then
    echo "  Linux bridges: $BRIDGES"
else
    echo "  Linux bridges: NONE in this image."
    echo "  A Linux host will have nothing to download and the app can't"
    echo "  install onto one. Re-package with dist/mcp populated:"
    echo "    gh run download --name OnyxMCP-linux-x86_64 --dir dist/mcp"
    echo "    gh run download --name OnyxMCP-linux-arm64  --dir dist/mcp"
    confirm "  Publish without them?" || exit 1
fi

# Gatekeeper's verdict, not ours. An un-notarized DMG downloads fine and
# then refuses to open on every Mac but this one — worth knowing BEFORE
# it's the thing the website points at.
if xcrun stapler validate "$DMG" >/dev/null 2>&1; then
    echo "  Notarization: stapled ✓"
else
    echo "  Notarization: NOT stapled."
    echo "  Downloaders will get \"Apple could not verify Onyx is free of malware\"."
    if confirm "  Notarize it now (./package.sh --notarize)?" yes; then
        ./package.sh --notarize
        xcrun stapler validate "$DMG" >/dev/null 2>&1 \
            && echo "  Notarization: stapled ✓" \
            || { echo "  Still not stapled."; confirm "  Publish it anyway?" || exit 1; }
    else
        confirm "  Publish an un-notarized DMG anyway?" || exit 1
    fi
fi

# ---------------------------------------------------------------------
# 5. The notes
# ---------------------------------------------------------------------
echo ""
echo "==> Release notes"

if [ ! -f "$NOTES" ]; then
    echo "  $NOTES not found."
    ask NOTES_PATH "  Path to a notes file (blank = generate from commits): "
    if [ -n "$NOTES_PATH" ] && [ -f "$NOTES_PATH" ]; then
        NOTES="$NOTES_PATH"
    else
        PREV="$(git describe --tags --abbrev=0 "$VERSION^" 2>/dev/null || true)"
        NOTES="$(mktemp)"
        {
            echo "## Onyx $VERSION"
            echo ""
            if [ -n "$PREV" ]; then
                git log --no-merges --pretty='- %s' "$PREV..$VERSION"
            else
                git log --no-merges --pretty='- %s' "$VERSION" | head -50
            fi
        } > "$NOTES"
        echo "  Generated from commits${PREV:+ since $PREV}."
    fi
fi
echo "  Using $NOTES ($(wc -l < "$NOTES" | tr -d ' ') lines)"

# ---------------------------------------------------------------------
# 6. The appcast: what every installed copy checks for updates
# ---------------------------------------------------------------------
echo ""
echo "==> Appcast"

# Installed copies read the LATEST release's appcast.xml (SUFeedURL), so
# this release carries one naming itself, signed with the update key.
# The checks here are the ones that would otherwise fail silently on
# every user's Mac: an image with no key can never be updated again, and
# a signature from a different key is refused by every copy out there.
# docs/auto-update.md.
. scripts/lib/sparkle.sh
APPCAST=""
appcast_problem() {
    echo "  $1"
    echo "  Without an appcast, installed copies of Onyx won't see $VERSION."
    confirm "  Publish without one?" || exit 1
}
DMG_KEY="$(dmg_plist "$DMG" SUPublicEDKey)"
DMG_BUILD="$(dmg_plist "$DMG" CFBundleVersion)"
DMG_MIN_OS="$(dmg_plist "$DMG" LSMinimumSystemVersion)"
if [ -z "$DMG_KEY" ]; then
    appcast_problem "The app in $DMG has no SUPublicEDKey (scripts/sparkle-keys.sh, then package again)."
elif ! sparkle_tools; then
    appcast_problem "Sparkle's tools aren't in $SPARKLE_BIN (run swift build)."
else
    KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
    if [ -f "$KEYCHAIN" ] && ! security show-keychain-info "$KEYCHAIN" >/dev/null 2>&1; then
        echo "  Unlocking the login keychain (the update-signing key is there)..."
        security unlock-keychain "$KEYCHAIN" || true
    fi
    OUR_KEY="$(sparkle_keychain_public_key)"
    if [ -z "$OUR_KEY" ]; then
        appcast_problem "This account's keychain has no update-signing key ($SPARKLE_KEY_ACCOUNT). Restore it with scripts/sparkle-keys.sh --import FILE."
    elif [ "$OUR_KEY" != "$DMG_KEY" ]; then
        echo "  ERROR: the app trusts update key $DMG_KEY,"
        echo "         but this keychain's key is $OUR_KEY."
        echo "         Every installed copy would refuse this update. Import the"
        echo "         right key (scripts/sparkle-keys.sh --import FILE)."
        exit 1
    else
        SIGNATURE="$("$SPARKLE_BIN/sign_update" --account "$SPARKLE_KEY_ACCOUNT" -p "$DMG")"
        if [ -z "$SIGNATURE" ] || ! "$SPARKLE_BIN/sign_update" --account "$SPARKLE_KEY_ACCOUNT" \
                --verify "$DMG" "$SIGNATURE" >/dev/null 2>&1; then
            appcast_problem "sign_update couldn't sign $DMG (is the keychain locked?)."
        else
            APPCAST="$(mktemp -d)/appcast.xml"
            python3 scripts/make-appcast.py \
                --version "$VERSION" --build "$DMG_BUILD" --min-os "${DMG_MIN_OS:-14.0}" \
                --url "https://github.com/$REPO/releases/download/$VERSION/Onyx-$VERSION.dmg" \
                --length "$(stat -f %z "$DMG")" --signature "$SIGNATURE" \
                --notes "$NOTES" --release-page "https://github.com/$REPO/releases/tag/$VERSION" \
                > "$APPCAST"
            echo "  Signed: build $DMG_BUILD, key ${OUR_KEY:0:12}… ✓"
        fi
    fi
fi

# ---------------------------------------------------------------------
# 7. Create (or update) the release, then attach the DMG
# ---------------------------------------------------------------------
echo ""
echo "==> Publishing"

echo "  repository : $REPO"
echo "  tag        : $VERSION ($LOCAL_SHA)"
echo "  asset      : Onyx-$VERSION.dmg ($SIZE)"
echo "  bridges    : ${BRIDGES:-none}"
echo "  appcast    : $([ -n "$APPCAST" ] && echo "appcast.xml (build $DMG_BUILD)" || echo NONE)"
echo "  notes      : $NOTES"
echo "  visibility : $([ "$DRAFT" = "1" ] && echo draft || echo PUBLIC)"
echo ""
# The last point at which nothing has happened. Everything above this
# line only read state (the tag push aside, which was asked for on its
# own); everything below is visible to the world.
confirm "  Publish this?" yes || { echo "  Nothing published."; exit 0; }
echo ""

EXISTING="$(api GET "repos/$REPO/releases/tags/$VERSION" 2>/dev/null | json_field id || true)"

if [ -n "$EXISTING" ]; then
    echo "  Release $VERSION already exists (id $EXISTING)."
    confirm "  Update its notes and replace the DMG?" yes || exit 0
    UPDATE_NOTES=1
else
    UPDATE_NOTES=0
fi

if [ "$GH_OK" = "1" ]; then
    if [ -z "$EXISTING" ]; then
        CREATE_ARGS=(--repo "$REPO" --title "Onyx $VERSION" --notes-file "$NOTES")
        [ "$DRAFT" = "1" ] && CREATE_ARGS+=(--draft)
        gh release create "$VERSION" "${CREATE_ARGS[@]}" "$DMG"
    else
        [ "$UPDATE_NOTES" = "1" ] && gh release edit "$VERSION" --repo "$REPO" --notes-file "$NOTES" >/dev/null
        gh release upload "$VERSION" "$DMG" --repo "$REPO" --clobber
    fi
    if [ -n "$BRIDGES" ]; then
        echo "  Attaching the Linux bridges..."
        gh release upload "$VERSION" "$BRIDGE_DIR"/OnyxMCP-linux-* --repo "$REPO" --clobber
    fi
    if [ -n "$APPCAST" ]; then
        echo "  Attaching appcast.xml..."
        gh release upload "$VERSION" "$APPCAST" --repo "$REPO" --clobber
    fi
else
    # No gh: the same two calls against the REST API.
    BODY="$(python3 -c "import json,sys
notes = open(sys.argv[1]).read()
print(json.dumps({'tag_name': sys.argv[2], 'name': 'Onyx ' + sys.argv[2],
                  'body': notes, 'draft': sys.argv[3] == '1'}))" "$NOTES" "$VERSION" "$DRAFT")"

    if [ -z "$EXISTING" ]; then
        EXISTING="$(api POST "repos/$REPO/releases" "$BODY" | json_field id)"
        [ -n "$EXISTING" ] || { echo "  Could not create the release." >&2; exit 1; }
        echo "  Created release id $EXISTING."
    elif [ "$UPDATE_NOTES" = "1" ]; then
        api PATCH "repos/$REPO/releases/$EXISTING" "$BODY" >/dev/null
    fi

    # An asset of the same name is REPLACED rather than left for GitHub
    # to rename to Onyx-0.15.dmg.1 — the site links to the exact name, so
    # a rename is a broken link that looks like a success.
    # One uploader for every asset, so the DMG and the bridges can't
    # drift apart in how they replace what's already there.
    upload_asset() {   # upload_asset FILE NAME
        OLD_ID="$(api GET "repos/$REPO/releases/$EXISTING/assets" | python3 -c "import json,sys
try: assets = json.load(sys.stdin)
except Exception: sys.exit(0)
for a in assets if isinstance(assets, list) else []:
    if a.get('name') == sys.argv[1]: print(a['id'])" "$2")"
        [ -n "$OLD_ID" ] && api DELETE "repos/$REPO/releases/assets/$OLD_ID" >/dev/null
        echo "  Uploading $2 ($(du -h "$1" | awk '{print $1}'))..."
        curl -sS -X POST \
            -H "Authorization: Bearer $TOKEN" \
            -H "Content-Type: application/octet-stream" \
            --data-binary @"$1" \
            "https://uploads.github.com/repos/$REPO/releases/$EXISTING/assets?name=$2" \
            >/dev/null
    }

    upload_asset "$DMG" "Onyx-$VERSION.dmg"
    for BRIDGE in "$BRIDGE_DIR"/OnyxMCP-linux-*; do
        [ -f "$BRIDGE" ] || continue
        upload_asset "$BRIDGE" "$(basename "$BRIDGE")"
    done
    [ -n "$APPCAST" ] && upload_asset "$APPCAST" "appcast.xml"
fi

# ---------------------------------------------------------------------
# 8. Prove the link the website uses actually works
# ---------------------------------------------------------------------
echo ""
echo "==> Verifying the download link"

URL="https://github.com/$REPO/releases/download/$VERSION/Onyx-$VERSION.dmg"
echo "  $URL"

if [ "$DRAFT" = "1" ]; then
    echo "  Draft release — the download URL stays 404 until you publish it:"
    echo "    gh release edit $VERSION --repo $REPO --draft=false"
    exit 0
fi

# -L because the asset is a redirect to objects.githubusercontent.com,
# and the redirect target is what a browser actually fetches.
CODE="$(curl -sIL -o /dev/null -w '%{http_code}' "$URL" || echo 000)"
if [ "$CODE" = "200" ]; then
    echo "  HTTP $CODE ✓  the site's download button works."
    # And the bridges, which are what a Linux host is pointed at.
    for BRIDGE in "$BRIDGE_DIR"/OnyxMCP-linux-*; do
        [ -f "$BRIDGE" ] || continue
        NAME="$(basename "$BRIDGE")"
        BCODE="$(curl -sIL -o /dev/null -w '%{http_code}' \
            "https://github.com/$REPO/releases/download/$VERSION/$NAME" || echo 000)"
        echo "  HTTP $BCODE  $NAME"
    done
    # And what every installed copy will read next time it checks: the
    # LATEST release's appcast must be this one.
    if [ -n "$APPCAST" ]; then
        FEED="$(curl -sL "https://github.com/$REPO/releases/latest/download/appcast.xml" || true)"
        case "$FEED" in
            *"<sparkle:version>$DMG_BUILD</sparkle:version>"*)
                echo "  Appcast: the latest release offers $VERSION (build $DMG_BUILD) ✓" ;;
            *)
                echo "  Appcast: releases/latest/download/appcast.xml does NOT name build $DMG_BUILD."
                echo "  Installed copies won't be offered $VERSION. Is a newer release marked latest?" ;;
        esac
    fi
    rm -rf "$BRIDGE_DIR"
else
    echo "  HTTP $CODE ✗  that is what a visitor's browser will get."
    echo "  The release exists but the asset isn't reachable under that name."
    echo "  Check the asset list:  gh release view $VERSION --repo $REPO"
    exit 1
fi

echo ""
echo "Released: https://github.com/$REPO/releases/tag/$VERSION"
