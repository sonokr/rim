# Development

Rim is a small AppKit menu bar app. It depends only on system frameworks (AppKit, Foundation, ServiceManagement) and vendors no third-party code. Private macOS APIs are resolved at run time.

## Layout

| Path | Purpose |
| --- | --- |
| `Sources/Core.swift` | Display policy, baseline saving, apply and restore |
| `Sources/SkyLight.swift` | Private macOS APIs, native settings, work-area renotification |
| `Sources/Brand.swift` | Vector drawing for the app icon and menu bar state icons |
| `Sources/StatusMenu.swift` | The status menu, where all settings live; Launch at Login via ServiceManagement |
| `Sources/Runtime.swift` | Menu bar app, display-change observers, recovery process |
| `Sources/main.swift` | Entry point and diagnostic commands |
| `Tests/` | Logic tests, status menu check, and a long-running AppKit work-area monitor |
| `scripts/` | Build, icon generation, packaging, and hardware verification |
| `.github/workflows/distribution-preview.yml` | Manually triggered packaging preview |

## Build and test

```sh
bash scripts/build.sh
bash scripts/test.sh
```

Building needs Xcode or the Command Line Tools. Python 3 is used for icon packing, Cask generation, and hardware tests. No packages are downloaded.

`test.sh` runs 19 policy, recovery, and settings tests, a check of the real status menu with in-memory displays and login items, and 9 Cask generation tests. None touch real display settings.

The default build targets the host CPU. Set `SCREENBAR_ARCHS='arm64 x86_64'` for a Universal Binary, and `SCREENBAR_BUILD_DIR` to change the output directory. For packaging and signing, see [DISTRIBUTION.md](DISTRIBUTION.md).

The bundle identifier is `io.github.sonokr.rim`. Releases up to 0.1.7 used `local.screenbar.app`, which the Cask still lists in `uninstall quit` so older copies are asked to quit and restore. For compatibility with earlier installs, the `Application Support/ScreenBar` directory (including its lock and recovery journal) and the `SCREENBAR_*` variables keep their original names.

### Hardware checks

> **Warning:** these scripts temporarily change your native menu bar settings and restore them afterward. Quit Rim before running them. If a run is interrupted, run `build/Rim.app/Contents/MacOS/Rim --restore`.

```sh
# Normal quit and SIGKILL recovery
python3 scripts/verify-runtime.py

# Work-area update in an already-running AppKit process
# (run with exactly one active external display)
python3 scripts/verify-live-work-area.py
```

See [VERIFICATION.md](../VERIFICATION.md) for what has and has not been tested.

## Diagnostic commands

```sh
# Read-only
build/Rim.app/Contents/MacOS/Rim --diagnose

# Restore from saved data
build/Rim.app/Contents/MacOS/Rim --restore

# Development probe: cycles display states for a few seconds each, then restores
build/Rim.app/Contents/MacOS/Rim --probe
```

Diagnostic output contains display names and display UUIDs. Redact them before posting it in a public issue.

## Menu bar control

Rim enables the native macOS menu bar auto-hide, then uses a forced-visible override for each display set to "Always Show". By default the built-in display is always visible and external displays auto-hide. No covering window is used.

Displays are identified by UUID, not by the numeric ID, which can change across reconnects. Any enabled display where `CGDisplayIsBuiltin` is false gets the external-display policy. Mirroring, AirPlay, Sidecar, and virtual displays are not classified separately.

Changes are driven by notifications: display reconfiguration, wake, Space change, and app activation. Rim applies them after things settle. It does not poll.

If an automatic apply fails, typically while a display is being connected or disconnected, Rim restores the original settings and retries after 1, 2, 4, 8, and 16 seconds. Only wake or a change in the set of connected display UUIDs starts a new round, so the work-area notifications that recovery posts cannot cause a retry loop. While waiting, Space and app-activation events are ignored. A manual pause is never resumed automatically. Each failure and retry is written to the system log with the prefix `Rim:`.

### Work-area renotification

Changing a per-display override alone can leave a stale `NSScreen.visibleFrame` in running apps. After a change is committed, Rim briefly toggles the native setting and back to force a work-area notification. Because that toggle can clear per-display overrides, Rim reapplies them before notifying. An unchanged reapply does not renotify.

## Persistence and recovery

Rim saves a baseline to `~/Library/Application Support/ScreenBar/baseline.json` before changing anything. It records `_HIHideMenuBar`, `AppleMenuBarVisibleInFullscreen`, the runtime auto-hide state, and each display's override. A key absent from the baseline is removed on restore.

The baseline is written ahead of the change. A separate watchdog process waits while Rim runs and restores from the baseline if Rim exits, including after a crash or `SIGKILL`. The baseline for a disconnected display, and the baseline after a failed restore, are kept for the next attempt.

User preferences live in `settings.json` in the same directory. They are independent of the baseline and keyed by display UUID, and preferences for disconnected displays are kept. If saving fails, the new policy is not applied. If applying fails, Rim pauses and tries to restore. If an automatic apply fails instead, Rim resumes by itself as described above. An unreadable settings file is preserved and reported as an error, and loading is retried on resume. If the user explicitly saves new settings over an unreadable file, the old data is first copied to `settings-unreadable-<UUID>.json`.

Resume checks that saved settings load and that the watchdog starts before anything is applied. Required private APIs are resolved at run time. If one is missing, Rim does not change settings.

### Private API caveat

The menu bar control relies on undocumented SkyLight APIs. Their behavior may change in any macOS release, and the app has not been validated on every version. Rim's implementation is its own. These references show the declarations and calling patterns:

- [Apple: `didChangeScreenParametersNotification`](https://developer.apple.com/documentation/appkit/nsapplication/didchangescreenparametersnotification)
- [yabai SkyLight declarations](https://github.com/asmvik/yabai/blob/master/src/misc/extern.h)
- [SketchyBar per-display menu bar example](https://github.com/FelixKratz/dotfiles/blob/master/.config/sketchybar/helpers/menus/menus.c)

## Icons

All artwork is drawn in code in `Sources/Brand.swift`: an abstract broken orbit on a 7×7 pixel grid. The app icon uses flat ink, ivory, and mint. The menu bar icon is a monochrome template on an 18 pt canvas with 2 pt cells, and macOS adapts it to light and dark appearances. Paused and attention states use different pixel patterns. There are no gradients and no third-party artwork.

![App icon and menu bar icons for normal, paused, and attention states](assets/brand-preview.png)

`scripts/build.sh` regenerates `Resources/AppIcon.icns` and `docs/assets/icon.png` when `Brand.swift` or `scripts/make-icon.swift` is newer than the icon. To regenerate them manually:

```sh
xcrun swiftc -swift-version 5 -module-cache-path build/ModuleCache -framework AppKit \
  Sources/Brand.swift scripts/make-icon.swift -o build/MakeIcon
build/MakeIcon build/AppIcon.iconset
python3 scripts/pack-icon.py build/AppIcon.iconset Resources/AppIcon.icns
cp build/AppIcon.iconset/icon_128x128@2x.png docs/assets/icon.png
```

To regenerate the preview image (no display settings are changed):

```sh
xcrun swiftc -swift-version 5 -module-cache-path build/ModuleCache -framework AppKit \
  Sources/Brand.swift scripts/preview-brand.swift -o build/PreviewBrand
build/PreviewBrand docs/assets/brand-preview.png
```
