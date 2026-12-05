#!/bin/bash
#
# Build Onyx.app and a distributable DMG.
#
#   ./package.sh                 → unsigned bundle + DMG (ad-hoc signed app)
#   ./package.sh --sign          → Developer ID signed, hardened runtime
#   ./package.sh --sign --notarize → …plus notarization and stapling
#
# Signing and notarization are OPT-IN and take every credential from the
# environment. Nothing secret belongs in this repo:
#
#   ONYX_SIGN_IDENTITY   "Developer ID Application: Your Name (TEAMID)"
#                        Defaults to the first Developer ID Application
#                        identity in your keychain.
#   ONYX_TEAM_ID         Apple Developer team ID.
#   ONYX_SKIP_LAUNCH_CHECK=1  Skip the post-build launch check (it opens
#                        the app for four seconds).
#   ONYX_APPLE_ID        Apple ID used for notarization.
#   ONYX_NOTARY_PROFILE  Only needed to override the default. Notarization
#                        uses a notarytool keychain profile named ONYX,
#                        created once with:
#                          xcrun notarytool store-credentials ONYX \
#                            --apple-id <id> --team-id <TEAMID>
#                        No password ever appears in a command line.
#
# The signing certificate lives in the login keychain of the user who owns
# it, so run this as that user — `security find-identity -v -p codesigning`
# should list it before you start.
#
set -e

APP_NAME="Onyx"
BUILD_DIR=".build/release"
DIST_DIR="dist"
STAGE_DIR="$DIST_DIR/stage"
APP_BUNDLE="$STAGE_DIR/$APP_NAME.app"

# The version, the keychain helpers and `ask` are shared with package-ios.sh.
. "$(dirname "$0")/scripts/lib/packaging.sh"
trap restore_keychain EXIT

DO_SIGN=0
DO_NOTARIZE=0
for arg in "$@"; do
    case "$arg" in
        --sign)     DO_SIGN=1 ;;
        --notarize) DO_SIGN=1; DO_NOTARIZE=1 ;;
        -h|--help)  sed -n '2,30p' "$0"; exit 0 ;;
        *) echo "unknown option: $arg" >&2; exit 2 ;;
    esac
done

DMG_PATH="$DIST_DIR/${APP_NAME}-${VERSION}.dmg"

echo ""
echo "  $APP_NAME $VERSION  (build $BUILD_NUMBER, $COMMIT)"
echo ""

# ---------------------------------------------------------------- build
echo "  Building (release)..."
# The Metal toolchain (SwiftTerm's shaders) is a cryptex mounted under a
# random name that changes with each mount — after every restart — and
# the cached build plans remember the old one: "unable to spawn process
# '…/MetalToolchain-v27…/metal'". Drop the plans when they name a mount
# that's gone; they're rebuilt in seconds.
PLANS=".build/out/Intermediates.noindex/XCBuildData"
if [ -d "$PLANS" ]; then
    for m in $(grep -rhoE '/var/run/com\.apple\.security\.cryptexd/mnt/[^/"]+' "$PLANS" 2>/dev/null | sort -u); do
        if [ ! -d "$m" ]; then
            echo "  (the Metal toolchain moved since the last build; clearing cached build plans)"
            rm -rf ".build/out/Intermediates.noindex/XCBuildData"
            break
        fi
    done
fi
swift build -c release

echo "  Assembling $APP_NAME.app..."
rm -rf "$STAGE_DIR"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BUILD_DIR/$APP_NAME" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "Sources/OnyxApp/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
# SPM resource bundles — Bundle.module needs these at runtime.
# NB: .build/release is a SYMLINK to arm64-apple-macosx/release, and BSD
# find does not follow symlinks, so `find "$BUILD_DIR" -name '*.bundle'`
# silently matched NOTHING and every install shipped without them (the
# dock icon is loaded via Bundle.module, so it quietly went missing).
for bundle in "$BUILD_DIR"/*.bundle; do
    [ -e "$bundle" ] && cp -R "$bundle" "$APP_BUNDLE/Contents/Resources/"
done

# Sparkle (auto-update, docs/auto-update.md). The binary finds it through
# the @executable_path/../Frameworks rpath Package.swift links in. ditto,
# not cp: a framework is symlinks (Versions/Current), and a copy that
# flattened them would fail its signature check.
mkdir -p "$APP_BUNDLE/Contents/Frameworks"
ditto "$BUILD_DIR/Sparkle.framework" "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"

# ------------------------------------------------- MCP bridge payload
#
# The app installs this bridge onto remote hosts in one click, so the
# binaries have to travel inside the bundle. The macOS one is built right
# here; the Linux ones are built on Linux by .github/workflows/
# mcp-binaries.yaml, because cross-compiling Swift to Linux needs the
# swift.org toolchain and a static SDK that Xcode's Swift can't use.
#
# Missing Linux binaries are a WARNING, not an error: a Mac-only bundle
# is still useful, and blocking the release on a CI artifact would be
# worse than shipping without it. The app tells the user plainly when a
# host's architecture isn't carried, rather than failing at install time
# with something cryptic.
MCP_DIR="$APP_BUNDLE/Contents/Resources/mcp"
mkdir -p "$MCP_DIR"
cp "$BUILD_DIR/OnyxMCP" "$MCP_DIR/OnyxMCP-macos-arm64"
chmod +x "$MCP_DIR/OnyxMCP-macos-arm64"

# Linux binaries, in order of preference:
#   1. dist/mcp/            — fetched or built by hand
#   2. this version's release
#   3. the latest successful 'MCP binaries' run on master — the case that
#      matters when packaging a version that hasn't been released yet,
#      which is every build before a release. That workflow runs whenever
#      the bridge or OnyxVersion changes, so a version bump rebuilds them.
#   4. an older release      — closer to right than shipping none
#
# Sources 1–3 are only accepted if the binary was built for THIS version.
# dist/mcp/ outlives the release it was fetched for: 0.18 was about to be
# packaged with the 0.17 bridges still sitting there, preferred over CI's
# fresh ones. The bridge compiles OnyxVersion.current in as a plain
# string, so `strings` can read it without running a Linux binary here.
bridge_is_this_version() {   # bridge_is_this_version FILE
    strings "$1" 2>/dev/null | grep -Fqx "$VERSION"
}

CI_RUN=""
if command -v gh >/dev/null 2>&1; then
    CI_LINE="$(gh run list --workflow mcp-binaries.yaml --branch master --status success \
              --limit 1 --json databaseId,headSha -q '.[0] | "\(.databaseId) \(.headSha)"' 2>/dev/null || true)"
    CI_RUN="${CI_LINE%% *}"
    CI_SHA="${CI_LINE#* }"
    # The version string can't tell two builds of the same version apart:
    # a bridge fix committed after the last CI run still says 0.19. So the
    # run is only used if the bridge's sources haven't changed since the
    # commit it built — otherwise this would package the bridge from
    # BEFORE the fix, silently, while CI was still building the new one.
    if [ -n "$CI_RUN" ] && [ -n "$CI_SHA" ] && \
       ! git diff --quiet "$CI_SHA" HEAD -- Sources/OnyxMCP Sources/OnyxVersion Package.swift 2>/dev/null; then
        echo "  The latest 'MCP binaries' run ($CI_RUN) built $(git rev-parse --short "$CI_SHA" 2>/dev/null || echo "$CI_SHA"),"
        echo "  and the bridge has changed since. Not using it: wait for the run on"
        echo "  $(git rev-parse --short HEAD) to finish, then package again."
        CI_RUN=""
    fi
fi

for arch in linux-x86_64 linux-arm64; do
    BIN="OnyxMCP-$arch"
    FOUND=""
    __tmp="$(mktemp -d)"

    if [ -f "$DIST_DIR/mcp/$BIN" ]; then
        if bridge_is_this_version "$DIST_DIR/mcp/$BIN"; then
            cp "$DIST_DIR/mcp/$BIN" "$MCP_DIR/"; FOUND="dist/mcp"
        else
            echo "  Skipping dist/mcp/$BIN: it wasn't built for $VERSION."
        fi
    fi
    if [ -z "$FOUND" ] && command -v gh >/dev/null 2>&1 \
        && gh release download "$VERSION" --pattern "$BIN" --dir "$__tmp" --clobber >/dev/null 2>&1 \
        && bridge_is_this_version "$__tmp/$BIN"; then
        cp "$__tmp/$BIN" "$MCP_DIR/"; FOUND="the $VERSION release"
    fi
    if [ -z "$FOUND" ] && [ -n "$CI_RUN" ]; then
        rm -f "$__tmp/$BIN"
        if gh run download "$CI_RUN" --name "$BIN" --dir "$__tmp" >/dev/null 2>&1 \
            && bridge_is_this_version "$__tmp/$BIN"; then
            cp "$__tmp/$BIN" "$MCP_DIR/"; FOUND="'MCP binaries' run $CI_RUN"
        fi
    fi
    if [ -z "$FOUND" ] && command -v gh >/dev/null 2>&1 \
        && gh release download --pattern "$BIN" --dir "$MCP_DIR" --clobber >/dev/null 2>&1; then
        # Nothing built for this version — the newest release that has a
        # bridge is closer to right than shipping none.
        FOUND="an older release"
        echo "  NOTE: $BIN came from an older release, not $VERSION."
    fi
    rm -rf "$__tmp"

    if [ -z "$FOUND" ]; then
        echo "  WARNING: no $BIN — hosts on that architecture"
        echo "           won't be able to install the bridge from this build."
        echo "           Run the 'MCP binaries' workflow, then re-package."
        continue
    fi
    echo "  $BIN from $FOUND"
    chmod +x "$MCP_DIR/$BIN"
done
echo "  MCP bridges: $(ls "$MCP_DIR" | tr '\n' ' ')"

# Stamp the real version into the bundle's Info.plist.
#
# Short version is what a person reads (the About panel's "Version 0.17");
# CFBundleVersion is the build, and macOS shows it in parentheses beside
# it and in every crash report — so it has to identify the build without
# ever contradicting the release.
cp "Sources/OnyxApp/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
PLIST="$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :OnyxBuildCommit string $COMMIT" "$PLIST" >/dev/null 2>&1 \
    || /usr/libexec/PlistBuddy -c "Set :OnyxBuildCommit $COMMIT" "$PLIST"

# A release without the update key can't update itself, ever: the key is
# what every later update is checked against. Say so now, not after it
# ships. scripts/sparkle-keys.sh writes it, once.
SU_KEY="$(/usr/libexec/PlistBuddy -c "Print :SUPublicEDKey" "$PLIST" 2>/dev/null || true)"
if [ -z "$SU_KEY" ]; then
    echo "  WARNING: no SUPublicEDKey in Sources/OnyxApp/Info.plist. This build"
    echo "           won't update itself. Run scripts/sparkle-keys.sh once, commit"
    echo "           the key, and package again."
fi

# ----------------------------------------------------------------- sign
if [ "$DO_SIGN" = "1" ]; then
    ensure_keychain_unlocked "codesign needs the private key"

    IDENTITY="${ONYX_SIGN_IDENTITY:-}"
    if [ -z "$IDENTITY" ]; then
        IDENTITY=$(security find-identity -v -p codesigning \
            | grep "Developer ID Application" | head -1 \
            | sed 's/.*"\(.*\)"/\1/')
    fi
    if [ -z "$IDENTITY" ]; then
        # Ask rather than exit. A certificate can't be typed into
        # existence — that's the one thing a prompt can't fix — but the
        # usual causes are a locked keychain (already handled above), a
        # non-default keychain, or an identity whose name we didn't
        # match. All of those the user can answer right here.
        echo ""
        echo "  No Developer ID Application identity was found automatically."
        echo "  Identities visible to this account:"
        security find-identity -v -p codesigning 2>/dev/null | sed 's/^/    /' || true
        echo ""
        echo "  Enter the identity to sign with (paste the full name in"
        echo "  quotes from the list above), or leave blank to build an"
        echo "  UNSIGNED DMG and stop before notarization."
        ask IDENTITY "  Identity: "
        if [ -z "$IDENTITY" ]; then
            echo "  Continuing unsigned."
            DO_SIGN=0
            DO_NOTARIZE=0
        fi
    fi
fi

# Re-check: the prompt above may have turned signing off.
if [ "$DO_SIGN" = "1" ]; then
    echo "  Signing as: $IDENTITY"
    # Hardened runtime is required for notarization. Onyx spawns ssh and
    # scp as child processes, so it needs the inherit exception; without
    # it the hardened runtime kills those children.
    ENTITLEMENTS="$DIST_DIR/onyx.entitlements"
    cat > "$ENTITLEMENTS" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.cs.allow-unsigned-executable-memory</key>
    <true/>
    <key>com.apple.security.cs.disable-library-validation</key>
    <true/>
    <key>com.apple.security.cs.allow-dyld-environment-variables</key>
    <true/>
    <key>com.apple.security.inherit</key>
    <true/>
    <!-- Sending Apple events is blocked by the hardened runtime without
         this. Needed for the iMessage alert-forwarding route, which asks
         Messages.app to text the user. -->
    <key>com.apple.security.automation.apple-events</key>
    <true/>
    <!-- Today's calendar on the monitor. The hardened runtime blocks the
         Calendar database without it, prompt or no prompt. -->
    <key>com.apple.security.personal-information.calendars</key>
    <true/>
</dict>
</plist>
PLIST
    # Nested code FIRST, inside-out: the bundle's signature seals its
    # resources, so anything signed after the bundle breaks that seal.
    #
    # The macOS MCP bridge in Contents/Resources/mcp is a real Mach-O
    # executable, and notarization checks every executable in the bundle,
    # not just the app's. Nothing local complains about it being
    # unsigned — `codesign --verify --deep --strict` passes, because to
    # codesign a file in Resources is a resource — so the first sign of
    # trouble is Apple answering "Invalid" several minutes later with no
    # reason attached. That is exactly what happened the first time this
    # bundle carried a bridge.
    #
    # The Linux bridges beside it are ELF: not code as far as macOS is
    # concerned, and codesign refuses them. Hence the macos-* glob.
    for nested in "$MCP_DIR"/OnyxMCP-macos-*; do
        [ -f "$nested" ] || continue
        echo "  Signing $(basename "$nested")..."
        codesign --force --options runtime --timestamp \
            --sign "$IDENTITY" "$nested"
    done

    # The session widget (Apps/OnyxWidget, docs/compact-window-and-widget-plan.md).
    #
    # A widget is an app extension, which SwiftPM can't build, so Xcode
    # builds it unsigned and it is signed here with everything else. It
    # must be sandboxed, and it reads what the app writes through an App
    # Group named for the signing TEAM — so the group is only known now,
    # from the identity's "(TEAMID)". Without Xcode or a team the app
    # still ships; it just has no widget, and says so.
    SIGN_TEAM=$(printf '%s' "$IDENTITY" | sed -n 's/.*(\([A-Z0-9]\{10\}\)).*/\1/p')
    SIGN_TEAM="${SIGN_TEAM:-${ONYX_TEAM_ID:-}}"
    if [ -n "$SIGN_TEAM" ] && [ "${ONYX_SKIP_WIDGET:-0}" != "1" ] && command -v xcodebuild >/dev/null 2>&1; then
        APP_GROUP="$SIGN_TEAM.ai.almostrealism.onyx"
        echo "  Building the session widget..."
        WIDGET_DD="$DIST_DIR/widget-build"
        if xcodebuild -project Apps/OnyxWidget/OnyxWidget.xcodeproj -scheme OnyxWidget \
                -configuration Release -derivedDataPath "$WIDGET_DD" \
                -skipPackagePluginValidation CODE_SIGNING_ALLOWED=NO \
                MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
                build >"$DIST_DIR/widget-build.log" 2>&1; then
            mkdir -p "$APP_BUNDLE/Contents/PlugIns"
            rm -rf "$APP_BUNDLE/Contents/PlugIns/OnyxWidget.appex"
            cp -R "$WIDGET_DD/Build/Products/Release/OnyxWidget.appex" "$APP_BUNDLE/Contents/PlugIns/"
            WIDGET_ENTITLEMENTS="$DIST_DIR/widget.entitlements"
            cat > "$WIDGET_ENTITLEMENTS" <<WPLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key>
    <true/>
    <key>com.apple.security.application-groups</key>
    <array>
        <string>$APP_GROUP</string>
    </array>
</dict>
</plist>
WPLIST
            echo "  Signing OnyxWidget.appex (group $APP_GROUP)..."
            codesign --force --options runtime --timestamp \
                --entitlements "$WIDGET_ENTITLEMENTS" \
                --sign "$IDENTITY" "$APP_BUNDLE/Contents/PlugIns/OnyxWidget.appex"
            # The app writes into the same group's container.
            /usr/libexec/PlistBuddy -c "Add :com.apple.security.application-groups array" \
                -c "Add :com.apple.security.application-groups:0 string $APP_GROUP" "$ENTITLEMENTS"
        else
            echo "  WARNING: the session widget didn't build — shipping without it." >&2
            echo "           See $DIST_DIR/widget-build.log" >&2
            tail -5 "$DIST_DIR/widget-build.log" >&2
        fi
    else
        echo "  NOTE: no session widget in this build (needs Xcode and a team-signed identity)."
    fi

    # Sparkle, inside-out as its documentation lays out: the XPC
    # services, the installer tool and the updater app, then the
    # framework. Sparkle signs them with its own team; notarization wants
    # ours, with the hardened runtime. The Downloader service keeps its
    # entitlements (it's sandboxed, and needs network access).
    SPARKLE="$APP_BUNDLE/Contents/Frameworks/Sparkle.framework/Versions/B"
    echo "  Signing Sparkle.framework..."
    for nested in "$SPARKLE/XPCServices/Installer.xpc" "$SPARKLE/Autoupdate" "$SPARKLE/Updater.app"; do
        codesign --force --options runtime --timestamp --sign "$IDENTITY" "$nested"
    done
    codesign --force --options runtime --timestamp --preserve-metadata=entitlements \
        --sign "$IDENTITY" "$SPARKLE/XPCServices/Downloader.xpc"
    codesign --force --options runtime --timestamp \
        --sign "$IDENTITY" "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"

    codesign --force --options runtime --timestamp \
        --entitlements "$ENTITLEMENTS" \
        --sign "$IDENTITY" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
    codesign --force --options runtime --timestamp \
        --entitlements "$ENTITLEMENTS" \
        --sign "$IDENTITY" "$APP_BUNDLE"
    codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

    # Ask the question Apple will ask, here, where it costs a second
    # instead of a round trip to Cupertino: is every Mach-O in this
    # bundle signed WITH A DEVELOPER ID and a hardened runtime?
    #
    # "Is it signed" is the wrong question and answers yes: on Apple
    # silicon the linker ad-hoc signs everything it produces, so an
    # untouched binary reports `Signature=adhoc, linker-signed` and
    # passes `codesign --verify --strict` cleanly. Notarization wants a
    # real identity and the runtime flag, and says so only afterwards.
    BAD=""
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        case "$(/usr/bin/file -b "$f" 2>/dev/null)" in
            *Mach-O*) ;;
            *) continue ;;
        esac
        info="$(codesign -dvvv "$f" 2>&1 || true)"
        case "$info" in
            *"Authority=Developer ID Application"*) ;;
            *) BAD="$BAD
  $f
      not signed with a Developer ID (ad-hoc or unsigned)"
               continue ;;
        esac
        if ! printf '%s' "$info" | grep -q '^CodeDirectory .*flags=[^ ]*runtime'; then
            BAD="$BAD
  $f
      signed without the hardened runtime"
        fi
    done <<EOF
$(find "$APP_BUNDLE" -type f)
EOF
    if [ -n "$BAD" ]; then
        echo "  ERROR: executables Apple will reject:" >&2
        printf '%s\n' "$BAD" >&2
        echo "  Notarization would return \"Invalid\" for these, minutes" >&2
        echo "  from now, and name them only in its log." >&2
        exit 1
    fi
    echo "  Every executable in the bundle is Developer ID signed, hardened."
else
    # Ad-hoc: required for the binary to run at all on Apple Silicon.
    # Gatekeeper will still warn on another Mac — that's what --sign is for.
    codesign --force --sign - "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
    codesign --force --sign - "$APP_BUNDLE"
fi

# --------------------------------------------------------------- verify
# Launch the assembled app and confirm it's still alive a moment later.
#
# The first packaged DMG crashed in OnyxApp.init() — before any window —
# because Bundle.module couldn't find its resource bundle. Nothing in the
# build caught it: SPM's fallback is an absolute path into THIS machine's
# .build directory, so on the build machine it always resolves. That is
# also this check's blind spot; BundleResourceTests is the real guard.
# What this catches is the gross stuff — a missing dylib, a bad signature,
# an immediate abort — which is worth the four seconds.
if [ "${ONYX_SKIP_LAUNCH_CHECK:-0}" != "1" ]; then
    echo "  Checking the app starts..."
    LAUNCH_LOG=$(mktemp)
    "$APP_BUNDLE/Contents/MacOS/$APP_NAME" >"$LAUNCH_LOG" 2>&1 &
    LAUNCH_PID=$!
    sleep 4
    if kill -0 "$LAUNCH_PID" 2>/dev/null; then
        kill -9 "$LAUNCH_PID" 2>/dev/null || true
        wait "$LAUNCH_PID" 2>/dev/null || true
        echo "  Starts cleanly."
    else
        echo "  ERROR: the app exited immediately after launch." >&2
        echo "  ---" >&2
        tail -20 "$LAUNCH_LOG" >&2
        echo "  ---" >&2
        echo "  Refusing to build a DMG that won't start." >&2
        rm -f "$LAUNCH_LOG"
        exit 1
    fi
    rm -f "$LAUNCH_LOG"
fi

# ------------------------------------------------------------------ dmg
echo "  Building DMG..."
# A symlink to /Applications so the window is a drag-to-install target.
ln -sf /Applications "$STAGE_DIR/Applications"
rm -f "$DMG_PATH"
hdiutil create -volname "$APP_NAME $VERSION" \
    -srcfolder "$STAGE_DIR" -ov -format UDZO "$DMG_PATH" >/dev/null

if [ "$DO_SIGN" = "1" ]; then
    codesign --force --sign "$IDENTITY" --timestamp "$DMG_PATH"
fi

# ------------------------------------------------------------- notarize
#
# The contract for this section: it finishes with a notarized DMG, or it
# keeps asking you for what it needs. It does not stop to tell you to go
# and run something yourself.
prompt_notary_credentials() {
    NOTARY_CONF="$HOME/.onyx-notary.conf"
    [ -f "$NOTARY_CONF" ] && . "$NOTARY_CONF"

    DEFAULT_ID="${ONYX_APPLE_ID:-${SAVED_APPLE_ID:-}}"
    if [ -n "$DEFAULT_ID" ]; then
        ask APPLE_ID "  Apple ID [$DEFAULT_ID]: "
        APPLE_ID="${APPLE_ID:-$DEFAULT_ID}"
    else
        ask APPLE_ID "  Apple ID: "
    fi

    DEFAULT_TEAM="${ONYX_TEAM_ID:-${SAVED_TEAM_ID:-}}"
    if [ -n "$DEFAULT_TEAM" ]; then
        ask TEAM_ID "  Team ID [$DEFAULT_TEAM]: "
        TEAM_ID="${TEAM_ID:-$DEFAULT_TEAM}"
    else
        ask TEAM_ID "  Team ID: "
    fi

    ask APP_PASSWORD "  App-specific password: " --secret

    # Remember the non-secret half so this is normally just the password.
    umask 077
    cat > "$NOTARY_CONF" <<CONF
SAVED_APPLE_ID="$APPLE_ID"
SAVED_TEAM_ID="$TEAM_ID"
CONF
}

if [ "$DO_NOTARIZE" = "1" ]; then
    ensure_keychain_unlocked "notarytool reads its profile from the keychain"
    PROFILE="${ONYX_NOTARY_PROFILE:-ONYX}"

    NOTARY_ARGS=""
    # A profile is used only if it actually WORKS — not if it merely
    # exists. Locked, unreadable and absent all end in asking the human,
    # but they are NOT the same problem, and this used to swallow the
    # answer: "no working profile" was all anyone saw, for a profile that
    # was fine and an Apple agreement that needed accepting, or a
    # password that had been revoked. Apple's own words are shown now.
    PROFILE_CHECK="$(xcrun notarytool history --keychain-profile "$PROFILE" 2>&1)" \
        && PROFILE_OK=1 || PROFILE_OK=0
    if [ "$PROFILE_OK" = "1" ]; then
        echo "  Using notary profile: $PROFILE"
        NOTARY_ARGS="--keychain-profile $PROFILE"
    else
        echo ""
        echo "  The '$PROFILE' notary profile didn't work. notarytool said:"
        printf '%s\n' "$PROFILE_CHECK" | tail -5 | sed 's/^/    /'
        case "$PROFILE_CHECK" in
            *"No Keychain password item found"*|*"could not find"*|*"not found"*)
                echo "  → There's no profile by that name in this keychain." ;;
            *"agreement"*|*"contract"*|*"403"*)
                echo "  → Apple wants an updated agreement accepted. Sign in at"
                echo "    https://developer.apple.com/account and accept it; the"
                echo "    profile itself is fine and will work again after that." ;;
            *"401"*|*"nauthorized"*|*"credentials"*|*"password"*)
                echo "  → Apple rejected the stored password: the app-specific"
                echo "    password was probably revoked or rotated. Enter a new"
                echo "    one below; it will be saved to the profile." ;;
            *"locked"*|*"interaction is not allowed"*)
                echo "  → The keychain is locked. Unlock it with"
                echo "    security unlock-keychain ~/Library/Keychains/login.keychain-db" ;;
            *"network"*|*"offline"*|*"timed out"*|*"resolve"*)
                echo "  → Apple couldn't be reached. Check the network and re-run." ;;
        esac
    fi

    NOTARIZED=0
    for attempt in 1 2 3; do
        if [ -z "$NOTARY_ARGS" ]; then
            echo ""
            if [ "$attempt" = "1" ]; then
                echo "  Notarization credentials needed."
            else
                echo "  That didn't authenticate. Try again (attempt $attempt of 3)."
                echo "  The password is an APP-SPECIFIC password from"
                echo "  appleid.apple.com, not your Apple ID password."
            fi
            echo ""
            prompt_notary_credentials

            # Save a profile so future runs need no prompt. Best effort:
            # macOS refuses this write over SSH even with the keychain
            # unlocked, which must never block a release.
            if xcrun notarytool store-credentials "$PROFILE" \
                    --apple-id "$APPLE_ID" --team-id "$TEAM_ID" \
                    --password "$APP_PASSWORD" >/dev/null 2>&1; then
                echo "  Saved profile '$PROFILE' for next time."
                NOTARY_ARGS="--keychain-profile $PROFILE"
            else
                echo "  (Keychain wouldn't store the profile — macOS blocks"
                echo "   that write over SSH. Using the credentials directly"
                echo "   for this run.)"
                # NB: this puts the password in this process's argv, which
                # is readable via `ps` by other users on the machine for
                # the duration of the submit. The keychain profile avoids
                # that; run once from the desktop session to store it.
                NOTARY_ARGS="--apple-id $APPLE_ID --team-id $TEAM_ID --password $APP_PASSWORD"
            fi
        fi

        echo "  Submitting for notarization (this waits for Apple)..."
        # `notarytool submit --wait` EXITS 0 FOR A REJECTED SUBMISSION:
        # it succeeded at submitting and at waiting, and the verdict is
        # in its output, not its exit status. Trusting the exit status
        # sent a DMG Apple had called Invalid straight on to `stapler`,
        # which failed with a CloudKit "Record not found" — the ticket
        # doesn't exist because there is no ticket — and that is the
        # error a person was left holding.
        SUBMIT_LOG="$(mktemp)"
        # shellcheck disable=SC2086
        xcrun notarytool submit "$DMG_PATH" $NOTARY_ARGS --wait >"$SUBMIT_LOG" 2>&1 || true
        cat "$SUBMIT_LOG"
        SUB_ID="$(sed -n 's/^ *id: *\([0-9a-fA-F-]*\).*/\1/p' "$SUBMIT_LOG" | head -1)"
        SUB_STATUS="$(sed -n 's/^ *status: *\(.*\)$/\1/p' "$SUBMIT_LOG" \
            | tail -1 | tr -d '\r')"
        rm -f "$SUBMIT_LOG"

        if [ "$SUB_STATUS" = "Accepted" ]; then
            NOTARIZED=1
            unset APP_PASSWORD
            break
        fi

        if [ -n "$SUB_STATUS" ]; then
            # Apple answered, so the credentials were fine and retrying
            # changes nothing. What's wrong is the bundle, and the log
            # says which file — the one thing the status never does.
            echo ""
            echo "  Apple returned: $SUB_STATUS"
            if [ -n "$SUB_ID" ]; then
                echo "  Asking Apple why (submission $SUB_ID)..."
                # shellcheck disable=SC2086
                xcrun notarytool log "$SUB_ID" $NOTARY_ARGS 2>&1 | head -80
            fi
            unset APP_PASSWORD
            break
        fi

        # No status at all: the submission never happened — bad
        # credentials, no network. Drop them and go round again.
        NOTARY_ARGS=""
        unset APP_PASSWORD
    done

    if [ "$NOTARIZED" != "1" ]; then
        echo "" >&2
        echo "  Notarization did not succeed." >&2
        echo "  The DMG at $DMG_PATH is signed but NOT notarized:" >&2
        echo "  Gatekeeper will refuse it on other Macs." >&2
        echo "  The log above names the files Apple objected to; fix those" >&2
        echo "  and run this again. Nothing was stapled." >&2
        exit 1
    fi

    xcrun stapler staple "$DMG_PATH"
    xcrun stapler validate "$DMG_PATH"
    spctl -a -t open --context context:primary-signature -vv "$DMG_PATH" || true
    echo "  Notarized and stapled."
fi

echo ""
echo "  $DMG_PATH"
du -h "$DMG_PATH" | awk '{print "  " $1}'
if [ "$DO_SIGN" != "1" ]; then
    echo ""
    echo "  NOTE: unsigned. On another Mac, Gatekeeper will refuse to open"
    echo "  it until the user right-clicks → Open, or you run with --sign."
fi
echo ""
