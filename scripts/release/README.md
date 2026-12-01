# Release pipeline

Wharf ships outside the Mac App Store as a notarized, Hardened Runtime build
with Sparkle auto-update. This directory contains the release tooling; no
credentials or signing keys live in the repository.

## One-time setup

1. **EdDSA update-signing key.** Wharf has its own key pair; only one is ever
   needed for the project:

   ```sh
   scripts/release/generate-key.sh          # ~/.config/wharf/sparkle-ed-private.key
   ```

   The script stores the private key in the login keychain (account
   `ed25519-wharf`), exports it to 600-permission file outside the repository,
   and prints the matching public key. The public key is committed in
   `WharfApp/Wharf-Info.plist` (`SUPublicEDKey`); the private key goes into the
   repository secret `SPARKLE_PRIVATE_KEY_WHARF` (whole file, one line).

   Rotating the key invalidates every installed copy's ability to accept
   updates, so rotate only before the first public release.

2. **Notarization credentials.** Store an App Store Connect API key (or
   app-specific password) once:

   ```sh
   xcrun notarytool store-credentials WHARF_NOTARY_PROFILE \
       --apple-id <apple-id> --team-id <team-id> --password <app-specific-password>
   ```

3. **Sparkle tools.** `generate-key.sh` / `make-appcast.sh` / `release.sh` download
   the official Sparkle distribution into `~/.cache/wharf-sparkle/<version>`
   automatically, or use `SPARKLE_BIN_DIR` to point at an existing `bin/`
   directory.

## Cutting a release

The supported path is GitHub Actions, triggered by a tag — no store, no
external storage bucket:

```sh
git tag v1.0.1 && git push origin v1.0.1
```

`.github/workflows/release.yml` then builds Release (arm64), packages the
designed DMG, signs and notarizes it when the Developer ID secrets exist, feeds
it through `make-appcast.sh`, and publishes `Wharf-<version>.dmg` plus
`appcast.xml` as assets of the `v1.0.1` release.

- Feed URL: `SUFeedURL` in `WharfApp/Wharf-Info.plist` points at
  `https://github.com/<owner>/<repo>/releases/latest/download/appcast.xml`, so
  the newest release's appcast is what clients read. If the repository lives
  somewhere other than the committed URL, change that one string.
- Enclosures point at `releases/download/<tag>/Wharf-<version>.dmg`, i.e. the
  release that owns the DMG.
- Without Developer ID secrets the workflow still releases, but the DMG is
  ad-hoc signed and macOS quarantines it on download; add a local
  `xattr -dr com.apple.quarantine /Applications/Wharf.app` note in the README
  when you ship that way.

A fully local run is possible with:

```sh
export WHARF_SPARKLE_ED_KEY_FILE=~/.config/wharf/sparkle-ed-private.key
export WHARF_NOTARY_PROFILE=WHARF_NOTARY_PROFILE
export WHARF_DOWNLOAD_URL_PREFIX=https://github.com/CofficLab/Wharf/releases/download/v1.0.1/
scripts/release/release.sh 1.0.1 2
```

## Update drill (acceptance)

`drill-update.sh` proves the whole update path without touching production:
it builds an old and a new version, serves a signed appcast plus DMG over
local HTTP, and drives the old app through discovery, download, signature
verification and installation with a headless Sparkle user driver
(`scripts/update-drill`). It fails unless the old app bundle ends up at the
new version. Both copies are signed with one real code-signing identity from
the keychain (Sparkle rejects updates whose signature does not match the old
app; override the identity with `WHARF_DRILL_SIGN_IDENTITY`). The headless
driver runs as a background app bundle launched via LaunchServices, which
recent macOS requires for the installer's authorization.

```sh
WHARF_SPARKLE_ED_KEY_FILE=/secure/path/private.key.b64 scripts/release/drill-update.sh
```

## Security notes

- Updates are accepted only with a valid EdDSA signature matching
  `SUPublicEDKey`; the feed must be HTTPS in production.
- The private signing key and notarization credentials never enter the
  repository or CI logs.
- See `docs/security-model.md` for the sandbox / Hardened Runtime decision.