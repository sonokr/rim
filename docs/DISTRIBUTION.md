# Distribution

## Repositories

| Repository | Contents |
| --- | --- |
| [sonokr/rim](https://github.com/sonokr/rim) (public) | Source, tests, development docs, packaging scripts |
| [sonokr/screenbar-releases](https://github.com/sonokr/screenbar-releases) (public) | Binary releases and the product README |
| [sonokr/homebrew-tap](https://github.com/sonokr/homebrew-tap) (public) | Homebrew Cask |

The binary releases repository and tap keep their original names so that current install URLs keep working.

## Current status

The current public test release is 0.1.6. It is ad-hoc signed and **not notarized**. The Cask requires macOS 26 or later (`depends_on macos: :tahoe`). The build target is macOS 14, but older systems have not been validated.

```sh
brew install --cask sonokr/tap/rim
open /Applications/Rim.app
```

## Package a test release

```sh
bash scripts/test.sh
bash scripts/package.sh --unnotarized
```

| Mode | Result |
| --- | --- |
| `--preview` | Ad-hoc signed build and a draft-only Cask. |
| `--unnotarized` | Ad-hoc signed build and a Cask that discloses the lack of notarization. |
| `--notarize` | Developer ID signed, notarized, and stapled build (see below). |

No mode publishes anything. The packager builds a clean app bundle in `build/distribution/staging/`, checks both `arm64` and `x86_64`, and writes:

- `build/distribution/Rim-<version>-universal.zip`
- `build/distribution/SHA256SUMS`
- `build/distribution/manifest.json`
- `build/distribution/homebrew-tap/Casks/rim.rb`

The Cask generator checks the archive name, version, architectures, and SHA-256 against the manifest. Placeholder checksums are never used.

Before publishing, check that:

- The ZIP contains only the app bundle: the executable, `Info.plist`, app icon, and signature resources. It must have no source, scripts, module cache, or credentials.
- `codesign --verify --strict --all-architectures` passes.
- Version, build number, manifest, `SHA256SUMS`, and the Cask all agree.

`SCREENBAR_*` environment variables keep their original names. The download repository defaults to `sonokr/screenbar-releases`; override it with `SCREENBAR_RELEASE_REPOSITORY`.

### GitHub workflow

`.github/workflows/distribution-preview.yml` is manual (`workflow_dispatch`) with read-only permissions. Its actions are pinned to commit SHAs. It runs the tests, builds a `--preview` package, checks the Cask syntax, and uploads the artifacts for 14 days. It publishes nothing and uses no secrets.

## Publish

1. Commit the source to the public `sonokr/rim` repository.
2. Build with `--unnotarized`, then inspect the ZIP and verify signatures, architectures, and checksums.
3. Create a draft prerelease on `sonokr/screenbar-releases` with the exact ZIP, manifest, and checksum file.
4. Publish it as an experimental prerelease. Confirm the ZIP downloads without authentication and the checksum matches.
5. Copy the generated Cask to `sonokr/homebrew-tap/Casks/rim.rb`, then commit and push. Do not publish a Cask before its binary URL is available.
6. Verify Homebrew install and uninstall, ideally with an isolated app directory. Keep the READMEs and [VERIFICATION.md](../VERIFICATION.md) accurate.

A published ZIP is immutable. Never replace it. Release a new version for any new binary.

## Signing and first launch

Because the test release is not notarized, macOS blocks its first launch. Users should verify where it came from and follow [Apple's guidance](https://support.apple.com/102445) to decide whether to open it:

1. Try to open Rim, then choose **Done** to dismiss the warning.
2. Open System Settings > Privacy & Security. If no entry for Rim is shown, close and reopen System Settings.
3. Choose **Open Anyway**, then **Open**.

Quarantine stays enabled. The Cask has no hooks that remove quarantine or change Gatekeeper or other security settings, and none should be added. The tap is independent; this is not a request to join the official `homebrew/cask` repository.

### Future: Developer ID and notarization

This is optional and requires an Apple Developer Program membership. The values below are placeholders:

```sh
export SCREENBAR_SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)'
export SCREENBAR_NOTARY_PROFILE='your-notarytool-profile'
bash scripts/package.sh --notarize
```

This mode requires an accepted notary result. It then staples and validates the ticket and assesses the app before writing the final archive. Never store signing keys, passwords, or tokens in any of these repositories.

## Recovery data on uninstall

The Cask asks the app to quit before removal. It deliberately has no `zap` stanza. `~/Library/Application Support/ScreenBar` may hold pending recovery data and saved preferences, and deleting it before restoration completes could leave native menu bar settings changed. Do not remove that directory manually until Rim has restored the original state.

## Verification limits

See [VERIFICATION.md](../VERIFICATION.md). Several scenarios remain unverified, including simultaneous built-in and external displays, full screen, sleep/wake, Intel hardware, upgrades between published versions, and Launch at Login from `/Applications`. State these limits in release notes.
