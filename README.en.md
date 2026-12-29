<p align="center"><img src="Data/Brand/AppIcon.png" alt="KeySail" width="144"></p>

# KeySail

**Type naturally. Let your keyboard follow.**

KeySail is a native macOS menu bar utility that detects text typed in the wrong keyboard layout and corrects it for you. It is built for people who switch between Russian and English throughout the day, without sending their typing to a cloud service. It also includes a screenshot editor and on-device text recognition.

[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](https://www.swift.org/) [![Platform](https://img.shields.io/badge/macOS-Apple%20Silicon-222222?logo=apple&logoColor=white)](https://www.apple.com/macos/) [![License](https://img.shields.io/badge/code%20license-MIT-green)](LICENSE) [![Release](https://img.shields.io/badge/release-0.9.6-0F766E)](https://github.com/Serzh-Shpalyutin/KeySail/releases/latest)

[Installation](#installation) · [Features](#features) · [Screenshots](#screenshots) · [Getting started](#getting-started) · [Build from source](#build-from-source) · [Privacy](#privacy) · [Contributing](#contributing)

[Русский язык](README.md)

## Installation

**[Download KeySail for macOS (Apple Silicon)](https://github.com/Serzh-Shpalyutin/KeySail/releases/latest)**

Open the DMG, drag KeySail into Applications, quit other keyboard layout switchers and launch KeySail.

### If macOS blocks KeySail on first launch

> [!IMPORTANT]
> KeySail is free and uses an ad-hoc signature, without Apple notarization. On first launch, macOS may say that Apple could not check the app for malicious software. This means Apple has not verified the app; it does not mean malware was detected.
>
> Continue only if you downloaded the DMG from the official Releases page and checked its SHA-256 against the accompanying checksum file.

1. Click Done in the warning dialog.
2. Open System Settings → Privacy & Security.
3. Scroll to Security and click Open Anyway next to KeySail. The button is available for about an hour after the attempted launch.
4. Confirm and enter your Mac password if prompted.

macOS remembers the exception for that build. Do not disable Gatekeeper, SIP or other system protections. An update may require approval again. Do not follow these steps for warnings about a damaged app or detected malware.

[Official Apple instructions](https://support.apple.com/en-us/102445).

### In-app updates (from 0.9.0)

**In-app updates are available from 0.9.0 onward.** The community build uses [Sparkle](https://sparkle-project.org/): checks on launch and daily, with installation requiring user confirmation. Checks can be disabled from the menu or About. EdDSA verifies the signed update archive and feed; system profiling is disabled. Typing correction remains local. Versions 0.8.60 and earlier need a one-time manual installation of a newer DMG. With ad-hoc signing, macOS may require permissions again after an update.

## Features

| Feature | What it does |
| --- | --- |
| Automatic layout correction | Detects Russian and English words entered in the wrong layout, with context-aware decisions. |
| Early correction | Corrects confident matches before you finish the word or press Space. |
| Spelling correction | Fixes common Russian and English typos without changing the intended language. |
| Sentence capitalization | Capitalizes the beginning of a sentence in compatible text fields. |
| Manual correction and undo | Fixes selected text or the preceding word on demand; safely undoes a recent correction when the editor still matches. |
| Text substitutions and personal dictionary | Expands custom triggers and protects words, names, abbreviations, and phrases from unwanted changes. |
| Translation and case conversion | Translates selected RU/EN text with Apple's on-device translation framework and changes selected text case. |
| App exclusions and customizable shortcuts | Adjust behavior per app, record your own keyboard shortcuts, or temporarily pause all features. |
| Subtle feedback | An optional soft keyboard sound confirms a successful correction. |
| Screenshot editor and OCR | Capture a region or window, annotate it, extract text, save or copy the final image. |

## Screenshots

**Control + Option + S (⌃⌥S)** or use the capture command in the KeySail menu. The shortcut is customizable.

- Select a region with the mouse, press Space to select a window, or Escape to cancel.
- Draw with a pencil or highlighter; add arrows, rectangles, ellipses, text, emoji and numbered comments. Set colors and line thickness.
- Move and resize annotations, duplicate or reorder layers, and undo or redo edits.
- Blur areas or cover sensitive pixels with an opaque redaction.
- Choose OCR and drag a dashed selection around the desired text; whole-image OCR is also available. Apple Vision recognizes text on-device; edit or copy the result.
- Save the flattened PNG (⌘S) or copy it (⌘C). Numbered comments are exported in a separate column.

On first capture, grant Screen & System Audio Recording permission in macOS System Settings. KeySail does not record audio, capture the screen in the background, or upload screenshots or OCR results. Use **opaque redaction**, not blur, for secrets and inspect the output before sharing.

[Detailed screenshot guide (Russian)](docs/SCREENSHOTS.md).

## Getting started

KeySail lives in the macOS menu bar. Click its icon to access quick settings, pause the utility, or open the full settings window. Open KeySail windows appear in Cmd+Tab; the app remains menu-bar-only after closing them.

- Apple's standard Russian and English input sources must be installed.
- Accessibility permission is required for editing text in other apps. Some input monitoring capabilities may require additional permission. The first-launch guide explains these settings and provides a draggable KeySail app icon for the permission lists; permissions are granted by you in System Settings.
- Automatic correction, early detection, spelling and sentence capitalization can be enabled independently. Translation, substitutions, custom dictionary and app exceptions are configurable in Settings.
- The current app interface is in Russian. This repository provides an English overview for contributors and users.

### Default shortcuts

| Shortcut | Action |
| --- | --- |
| `Control + Option + K` | Correct the layout of the selection or preceding word |
| `Control + Option + Z` | Undo the last verified correction (within 10 seconds) |
| `Control + Option + T` | Translate selected text (when enabled) |
| `Control + Option + C` | Change the case of selected text (when enabled) |
| `Control + Option + S` | Take a screenshot |

Try a simple example in an empty TextEdit document: with the English keyboard selected, type `ghbdtn` and press Space with automatic correction enabled. KeySail should produce `привет` when the context is supported. Never test using real passwords or sensitive information.

## Project status

The current release is **0.9.6**, adding an integrated screenshot capture and annotation editor, selected-region on-device OCR and PNG export. It retains the input features of 0.9.1, including Yandex Browser focus recovery and TextEdit/Codex fixes, and improves spelling resilience to system dictionary differences. In-app updates are available from 0.9.0 onward. Diagnostics remain developer-build-only. See [GitHub Actions](https://github.com/Serzh-Shpalyutin/KeySail/actions) for CI status. Development and manual compatibility work have been performed on Apple Silicon with macOS 27. The deployment target is macOS 15, but older versions have not been comprehensively tested. Local translation requires macOS 26+ and downloaded language assets.

Text replacement depends on the capabilities exposed by each application. Browser search fields, web editors, Telegram, Spotlight and Finder are supported through guarded editor-specific paths; compatibility may vary. Automated tests are not a substitute for real keyboard input testing.

The Apple Silicon DMG is available as an ad-hoc-signed release without Developer ID or Apple notarization via [GitHub Releases](https://github.com/Serzh-Shpalyutin/KeySail/releases/latest). macOS may block an unnotarized app; keep Gatekeeper and other system protections enabled. See [distribution notes](docs/DISTRIBUTION.md) for signing and packaging details. The source can be built locally today.

## Build from source

**Requirements:** Apple Silicon Mac, full Xcode 27 (Swift 6 toolchain), with Xcode components installed. Sparkle is the only third-party runtime dependency, checksum-pinned by SwiftPM. No custom backend is required.

From the repository root:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test --scratch-path .build-xcode --jobs 2 --no-parallel
KEYSAIL_BUILD_PATH=.build-xcode KEYSAIL_SIGN_IDENTITY=- ./scripts/build-app.sh release
open .artifacts/development/KeySail.app
```

Quit KeySail before rebuilding; development builds reuse the same bundle path. This produces an ad-hoc-signed local application, not a notarized distribution. For community DMG packaging:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./scripts/package-dmg.sh --unnotarized
```

Build outputs remain local in `.artifacts/`. Do not distribute local development signing credentials. CI uses the `xcode-27` GitHub-hosted runner to execute tests and compile an optimized executable; publishing is a separate, manual step.

## Architecture

KeySail is written in Swift 6 with SwiftUI and AppKit. The Swift Package Manager workspace contains four components:

| Module | Responsibility |
| --- | --- |
| `KeySailCore` | Independent layout conversion, language scoring, spelling and edit planning. |
| `KeySailMac` | macOS Accessibility and input integration, safe editor transactions, permissions, shortcuts, feedback and translation. |
| `KeySailCapture` | On-demand capture, independent annotation editor, local OCR and PNG export. |
| `KeySailApp` | Native menu bar experience, settings, onboarding and diagnostics. |

The language engine uses local word-frequency, character-pattern and context evidence, together with macOS language tools. The application does not depend on a remote AI model. For more information, see the [architecture](docs/ARCHITECTURE.md) and [editor compatibility notes](docs/EDITOR_COMPATIBILITY.md).

## Privacy

KeySail is designed to work locally. It does not send typed text to a server, maintain a keystroke history, or use the clipboard for automatic correction. Accessibility reads are restricted to relevant editor context, and protected or unsupported fields are skipped when the available system indicators identify them. User dictionaries, shortcuts, exclusions and feature preferences are stored locally.

Screen capture is explicitly initiated by the user. Screenshots and OCR remain on-device; the clipboard is used by the screenshot editor only for explicit copy actions. Temporary capture files are removed after processing or cancellation, and there is no built-in screenshot history.

On-device translation uses Apple's system language assets. Starting with 0.9.0 the app can check for and download signed updates from GitHub Pages/Releases (checks can be disabled); no typed text or dictionary contents are included. Diagnostic reports are opt-in, editable and not sent automatically. See [SECURITY.md](SECURITY.md) for responsible reporting and safe testing guidance.

## Contributing

Bug reports and contributions are welcome. Include the app version, macOS version, editor type, and a short synthetic example that reproduces the problem. Avoid posting real conversations, passwords, confirmation codes, or other sensitive information. See [CONTRIBUTING.md](CONTRIBUTING.md) for build and testing guidance.

## License

KeySail's original application code, tests and tooling are available under the [MIT License](LICENSE).

Bundled data and assets have separate licensing and attribution:

- Frequency and context language data: [CC BY-SA 4.0](Data/LanguageModel/LICENSE.txt), with CC0-derived data as documented in the [language data notice](Data/LanguageModel/NOTICE.md).
- Correction sound: [MIT](Data/Sounds/LICENSE.txt), adapted from NERF MAN's *Thocky Silent* pack. See the [sound notice](Data/Sounds/NOTICE.md).

The MIT license for the application does not override the separate terms for these third-party resources.

- Updates: [Sparkle and third-party components](Data/ThirdParty/Sparkle-LICENSE.txt).
