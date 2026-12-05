# Auto-update (Sparkle)

Onyx updates itself with [Sparkle](https://sparkle-project.org) 2, from
0.24 on. It's Phase 1, item 1 of [strategy/playbook.md](strategy/playbook.md):
before this, every user had to come back to the website for every release.

## Status: what's left before it works (2026-12-05)

The code shipped in fc4a06c. These steps are the release owner's, as
`michael`, because the key and the Developer ID live in that account's
keychain:

- [ ] **Make the key, once:** `scripts/sparkle-keys.sh`, then commit
      `Sources/OnyxApp/Info.plist`. Until then package.sh warns and
      builds can't update ([One-time setup](#one-time-setup-before-the-024-release)).
- [ ] **Back it up:** `scripts/sparkle-keys.sh --export ~/onyx-sparkle-key.txt`,
      store the file in a password manager, then delete it.
- [ ] **Rehearse an update** on a test user or a spare Mac, from a local
      feed, before 0.24 ships ([Rehearsing](#rehearsing-an-update-before-a-release)).
      It hasn't run end to end yet.
- [ ] **Tell people:** 0.23 and earlier have no updater. 0.24's release
      notes and the site should say that this one download is the last
      manual one.
- [ ] **Release 0.24** as usual. release.sh attaches the appcast and
      checks that `releases/latest` serves it.

Tick these here as they're done.

## How it works

- **The feed** is `appcast.xml` on the **latest GitHub release**. The app's
  `SUFeedURL` is
  `https://github.com/almostrealism/onyx/releases/latest/download/appcast.xml`,
  which GitHub redirects to the newest published, non-prerelease release.
  Each release carries an appcast naming only itself. There's no file to
  host and no site deploy: publishing the release *is* publishing the
  update.
- **The key.** Every update is checked against an Ed25519 public key in
  the app's Info.plist (`SUPublicEDKey`). The private half lives in the
  login keychain of whoever runs `release.sh`, under the account
  `ai.almostrealism.onyx`, and nowhere else. An update signed with any
  other key is refused, whatever feed named it.
- **Version order.** Sparkle compares `sparkle:version` with the installed
  `CFBundleVersion`. package.sh sets that to the commit count, so it only
  rises. The release number (`CFBundleShortVersionString`) is what people
  see.
- **The image.** Sparkle installs straight from the DMG. Its own signature
  check also wants the new app signed by the same team as the old one,
  which it always is.
- **In the app** (`SoftwareUpdater`, App layer):
  - Onyx → Check for Updates…;
  - Settings → General → UPDATES: check automatically (on by default,
    `SUEnableAutomaticChecks`), install in the background (off), Check
    Now, and when it last checked.
  - Sparkle keeps these per Mac in the app's user defaults, deliberately
    not as shared settings.
  - It checks once a day and sends no system profile.

### Which copies update

`UpdaterAvailability` decides, and Settings says why when it's no:

| Copy | Updates? | Why |
| --- | --- | --- |
| A release DMG (`package.sh`) | yes | bundle, https feed, key |
| `install.sh` | no | it deletes `SUFeedURL`, so a developer's build is never swapped for the last release |
| `swift run` / `.build/debug/Onyx` | no | not an app bundle |
| A package built before the key existed | no | no `SUPublicEDKey`. package.sh warns. |

**0.23 and earlier have no Sparkle.** Everyone updates to 0.24 by hand
once. Say so in 0.24's release notes and on the site.

## One-time setup (before the 0.24 release)

As the user who releases (the one with the Developer ID, `michael`):

```
scripts/sparkle-keys.sh                                   # makes the key, writes SUPublicEDKey
git commit -m "Sparkle: the update-signing public key" Sources/OnyxApp/Info.plist
scripts/sparkle-keys.sh --export ~/onyx-sparkle-key.txt   # back it up…
# …into a password manager, then delete the file
```

`sparkle-keys.sh` never replaces a key. If the plist already holds a
different one it stops: replacing it would strand every installed copy.
On another Mac, `scripts/sparkle-keys.sh --import FILE` restores the key.

**If the private key is ever lost,** installed copies can only be updated
by hand, with a DMG from the site. Back it up.

## Releasing

Nothing new to do. After the release notes, `release.sh`:

1. reads `SUPublicEDKey`, `CFBundleVersion` and `LSMinimumSystemVersion`
   from the app inside the DMG;
2. checks the keychain's key is the one the app trusts, and stops if it
   isn't;
3. signs the DMG (`sign_update`), verifies the signature, and writes
   `appcast.xml` with `scripts/make-appcast.py`. The release notes ride
   along as Markdown, which Sparkle renders in its update window;
4. attaches `appcast.xml` to the release with the DMG;
5. after publishing, fetches `releases/latest/download/appcast.xml` and
   confirms it names this build.

If there's no key in the image or the keychain, it asks before
publishing a release that installed copies won't be offered.

Notes:
- **A draft or prerelease isn't "latest"**, so it isn't offered until it's
  published as a full release. That makes a draft a safe place to stage.
- **Re-releasing the same version** with a rebuilt DMG re-signs and
  replaces the appcast. The signature covers the exact bytes, so the DMG
  and the appcast must always go up together, which release.sh does.
- Over SSH, `sign_update` needs the keychain unlocked; release.sh unlocks
  it. The first time, macOS may ask (in the GUI) to let `sign_update` use
  the key: run the first release from the desktop, or approve it once with
  "Always Allow".

## Rehearsing an update before a release

The first real update, 0.24 → 0.25, is the first time it runs on users'
Macs. Rehearse it before 0.24 ships. Use a test user or a spare Mac: the
app runs for real.

1. Build and install the 0.24 candidate (`./package.sh --sign`, copy the
   app to /Applications). **Move `dist/Onyx-<v>.dmg` aside first if it's
   a released image; package.sh overwrites it.**
2. Make a newer image:
   - commit anything, which raises the build number;
   - run `./package.sh --sign` again;
   - copy the DMG to a scratch folder as `Onyx-next.dmg`.
3. Sign it and write a feed beside it:
   ```
   . scripts/lib/sparkle.sh
   SIG=$("$SPARKLE_BIN/sign_update" --account "$SPARKLE_KEY_ACCOUNT" -p Onyx-next.dmg)
   python3 scripts/make-appcast.py --version 0.24 --build <new CFBundleVersion> \
     --min-os 14.0 --url http://127.0.0.1:8123/Onyx-next.dmg \
     --length $(stat -f %z Onyx-next.dmg) --signature "$SIG" \
     --notes docs/release-notes-0.23.md > appcast.xml
   python3 -m http.server 8123 --bind 127.0.0.1
   ```
4. Run the installed app against it:
   ```
   ONYX_UPDATE_FEED=http://127.0.0.1:8123/appcast.xml /Applications/Onyx.app/Contents/MacOS/Onyx
   ```
   Then choose Check for Updates…. Expect:
   - the update window with the notes;
   - Install and Relaunch;
   - About shows the new build number.

`ONYX_UPDATE_FEED` only changes where the app looks. The download must
still be signed with the release key.

## Measuring

Every installed copy fetches the latest release's `appcast.xml` about once
a day, and GitHub counts each fetch as a download. That count is the
first real retention number we have
([playbook → Metrics](strategy/playbook.md#metrics)):

```
gh api repos/almostrealism/onyx/releases/latest \
  -q '.assets[] | select(.name=="appcast.xml") | .download_count'
```

Sample it daily; the daily increase is roughly the number of copies that
are running and checking. The count restarts with each release, because
each release has its own asset.
