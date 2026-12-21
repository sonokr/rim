<p align="center">
  <img src="docs/assets/icon.png" width="112" height="112" alt="Rim icon">
</p>

<h1 align="center">Rim</h1>

<p align="center">
  Always show the menu bar on your built-in display. Auto-hide it on external displays.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-0.1.7-3977a8" alt="Version 0.1.7">
  <img src="https://img.shields.io/badge/Swift-AppKit-f05138" alt="Swift and AppKit">
  <img src="https://img.shields.io/badge/status-prototype-8a6d3b" alt="Prototype">
</p>

<p align="center">
  <a href="#features">Features</a> ·
  <a href="#install">Install</a> ·
  <a href="#usage">Usage</a> ·
  <a href="#faq">FAQ</a>
</p>

Rim is a macOS menu bar utility that sets the menu bar behavior separately for a MacBook's built-in display and its external displays. It hides the menu bar automatically on external displays, so that space is available to your windows.

| Display | Default menu bar behavior |
| --- | --- |
| MacBook built-in display | Always shown |
| External displays | Auto-hidden. Move the pointer to the top edge of the screen to show it |

## Features

- **Per-display behavior.** Controls the standard macOS menu bar.
- **Everything in the menu.** Check a display to auto-hide its menu bar, uncheck it to always show it. There is no separate settings window.
- **Abstract pixel icons.** A shared 8-bit mark for the app and menu bar.
- **Menu bar control.** Pause, resume, and quit from the menu bar. Rim does not appear in the Dock.
- **Automatic recovery.** If applying settings fails after a display change, Rim restores the original settings and retries automatically.
- **Restores your settings when you are done.** Rim saves your settings from before launch and restores them on quit. If Rim is force-quit, a separate recovery process tries to restore them.
- **Stays on your Mac.** Rim makes no network connections and does not ask for Accessibility, Screen Recording, or Automation permission.

## Install

### Homebrew

Requires macOS 26 or later.

```sh
brew install --cask sonokr/tap/rim
open /Applications/Rim.app
```

Rim 0.1.7 is an **experimental, ad-hoc signed, unnotarized test release**. macOS may block the first launch. Verify the download source and follow [Apple's guidance](https://support.apple.com/102445) to allow it in **System Settings → Privacy & Security**, if appropriate. The Cask preserves quarantine and does not change macOS security settings.

Dismiss the initial warning with **Done** before opening Privacy & Security. If Rim's **Open Anyway** entry is missing, quit and reopen System Settings to refresh the page, then choose **Open Anyway** and confirm **Open**.

You can also download the app from [Releases](https://github.com/sonokr/screenbar-releases/releases/tag/v0.1.7). Source code is available under the [MIT License](LICENSE). See the [distribution guide](docs/DISTRIBUTION.md) for packaging details.

### Build from source

You need Apple's Command Line Tools and Python 3. No external packages are installed.

```sh
git clone https://github.com/sonokr/rim.git
cd rim
bash scripts/build.sh
open build/Rim.app
```

`scripts/build.sh` produces `build/Rim.app`, which you can open directly. See [Launch at Login](#launch-at-login) for the current login-item limitation.

### Requirements

- Build target: macOS 14 or later.
- `scripts/build.sh` builds for the CPU of the Mac that runs it. `scripts/package.sh` produces a universal binary (arm64 and x86_64).
- Hardware checks: Apple Silicon on macOS 26 and 27 with external displays, including native settings and normal/forced-quit recovery.

Rim is still a prototype. These are not yet verified:

- Using the built-in and external displays at the same time on physical hardware
- Full-screen apps
- Plugging and unplugging cables
- Waking from sleep
- Intel hardware
- Upgrades between published Homebrew releases

The [verification record](VERIFICATION.md) lists what has been confirmed.

The built app is ad-hoc signed. It is not signed with a Developer ID and not notarized by Apple.

## Usage

1. Open Rim. Your display settings are applied to each screen.
2. Click the pixel icon in the menu bar to control Rim.
3. On an external display, move the pointer to the top edge of the screen to show the menu bar.

| Menu item | Action |
| --- | --- |
| A display under **Auto-hide Menu Bar** | Checked: the menu bar auto-hides on that display. Unchecked: it is always shown |
| Pause & Restore | Restores the settings from before launch |
| Resume | Reapplies the per-display settings |
| Reapply Settings | Checks and applies settings for the current display configuration |
| Launch at Login | Turns Launch at Login on or off |
| Quit & Restore | Restores the settings from before launch, then quits |

### Per-display settings

Every connected display is listed under **Auto-hide Menu Bar**. Choose a display to check or uncheck it. A display you have never changed follows its type: external displays are checked and the built-in display is unchecked. Your choices are remembered per display and carry over to future connections and launches.

Changes are saved and applied immediately. While Rim is paused, changes are only saved, and they are applied when you resume.

### Launch at Login

Rim never turns on **Launch at Login** by itself, and opening the menu does not register it as a login item.

Whether the **Launch at Login** item is available depends on how macOS sees the app. Launching the current build from the build directory returns `SMAppService.notFound`, so the item is disabled there. Moving the app to the Applications folder is not a confirmed fix: registering from the Applications folder is still unverified.

Rim changed its bundle identifier after 0.1.7. If you turned Launch at Login on in 0.1.7 or earlier, turn it off before upgrading, or remove the old Rim entry in **System Settings → General → Login Items** afterward, then turn it on again from Rim's menu.

When the item is available, choose it to turn Launch at Login on. If macOS asks for approval, Rim opens Login Items in System Settings so you can approve it there. Until you do, the menu also shows **Approve in System Settings…**.

## FAQ

### The menu bar is hidden, but a blank strip remains at the top

Version 0.1.1 added a step that notifies open apps of the updated work area. When the menu bar setting changes, the menu bar may appear for about 0.3 seconds. If the setting is already what you want, this step is not repeated each time you switch apps.

### How do I restore the settings manually after quitting?

With Rim not running, you can run only the restore step:

```sh
build/Rim.app/Contents/MacOS/Rim --restore
```

Your original settings are saved in `~/Library/Application Support/ScreenBar/baseline.json`. The location is unchanged so that restore data and the duplicate-launch guard carry over from the former name, ScreenBar. Do not delete this file before restoring. Restore data for displays that are currently disconnected is kept for their next connection.

If the recovery process is also terminated, or after a power failure or restart, an immediate restore cannot be guaranteed. Rim tries to restore from the saved data at its next launch.

### Will it keep working after macOS updates?

Rim uses private SkyLight APIs, so macOS updates may change its behavior. If a required API is missing, Rim shows an error and does not change any settings. Rim is not intended for the Mac App Store.

## Development

Rim is written in Swift and AppKit. For build and test commands, the restore process, and the API structure, see the [development guide](docs/DEVELOPMENT.md). To report a problem, open an [issue](https://github.com/sonokr/rim/issues) with your macOS version, display setup, and steps to reproduce.

## License

[MIT](LICENSE) © 2026 sonokr.
