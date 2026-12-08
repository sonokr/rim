# Verification

This is a summary of what has been tested and what has not. Rim changes native macOS menu bar settings, so treat the unverified areas below as real limitations.

## Automated tests

`bash scripts/test.sh` runs 28 tests, plus a check of the real status menu. None of them touch real display settings.

- **19 policy, recovery, and settings tests.** They cover saving the baseline before any change, per-display application, restoring the original state, and keeping the original data on reapply. They also cover the following cases:
  - A failed save leaves settings unchanged.
  - A failed apply rolls back.
  - A display that reconnects with a different numeric ID is restored by UUID.
  - A failed restore keeps the data and retries.
  - Newly connected displays are saved before they are changed.
  - Corrupt or future-format data is rejected without being deleted.
  - Notifications fire after a change is committed, with no loop on unchanged reapply.
  - Restore ordering is correct when the native auto-hide change clears a per-display override.
  - An apply interrupted by a display disconnect is rolled back, a later reapply succeeds, and the original state is still restored after the display reconnects.
  - Checking or unchecking a display flips only that display, and toggling back leaves no stored override.
  - The automatic retry policy is bounded, is not renewed by Rim's own work-area notifications, and does nothing after a manual pause. The app's timer wiring around it is not unit-tested.
- **9 Cask generation tests.** They check the manifest, archive name, version, architectures, SHA-256, and the notarization disclosure.

## Native UI checks

`scripts/test.sh` also builds the real status menu with in-memory displays and login items, so it changes no real settings. It covers:

- The menu layout, the default checkmarks, and checking or unchecking individual displays.
- The paused, error, and automatic-resume notes, and editing while paused.
- Launch at Login on, off, approval-pending, failure, and unavailable states.

Settings live only in the menu; there is no settings window. The menu has not yet been inspected by eye on hardware.

The menu bar icons use a 7×7 pixel grid. All three states were rendered at 1× and 2×, with 18 pt images and only fully opaque or transparent edges. They were checked on light and dark backgrounds.

## Hardware checks

Earlier builds were tested on Apple Silicon with macOS 26 and macOS 27, using one or two external displays. Checks included:

- Measuring `NSScreen.visibleFrame` from a separate process in the always-visible, forced-visible, auto-hide, and restored states.
- Normal quit restoring the original state.
- `SIGKILL` of a running instance, followed by automatic recovery from the saved baseline. Settings, overrides, and work area matched the pre-test state.
- Work-area updates in an already-running AppKit process, without restarting it. Releases before 0.1.1 left a stale top inset in such processes.

The 0.1.6 release app, which still had a settings window, also opened it and restored the exact native state on normal exit.

## Packaging and distribution checks

For the 0.1.6 test release:

- Universal (`arm64` and `x86_64`) build, strict ad-hoc signature, version, and build number.
- The published archive contains only the executable, `Info.plist`, app icon, and signature resources. It contains no source or credentials. Builds from the public source also include the MIT license notice.
- The ZIP, manifest, SHA-256, and generated Cask agree.
- The published ZIP downloaded anonymously and matched the manifest's SHA-256.
- Homebrew install and uninstall using an isolated app directory. The installed app had the expected version, contents, and signature, and the quarantine attribute was preserved. Uninstall removed the app and Cask metadata and left user settings and recovery files untouched.

The downloaded app was not launched through Gatekeeper by the automated checks. First-launch approval is a manual step. Dismiss the unnotarized-app warning before opening Privacy & Security; if the **Open Anyway** entry is missing, quit and reopen System Settings to refresh it. The tests do not remove quarantine or change security policy.

## Not verified

- Simultaneous built-in and external displays on physical hardware.
- Full-screen apps.
- Real cable changes and sleep/wake.
- Intel hardware. The binary contains an `x86_64` slice, but it has not been run on Intel.
- Upgrading between published versions through Homebrew.
- Launch at Login from `/Applications`. From a build directory the system reports the login item as not found, so the app disables the menu item and explains why in its tooltip.
- macOS versions older than those listed above.
