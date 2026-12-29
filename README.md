<div align="center">

<img src="docs/images/icon.png" width="112" alt="Clipwise app icon">

# Clipwise: clipboard manager for macOS

**Free, open-source clipboard history for Mac that also finds the text inside your screenshots.**

[![Latest release](https://img.shields.io/github/v/release/dungnguyenv/Clipwise?label=release)](https://github.com/dungnguyenv/Clipwise/releases/latest)
[![macOS 14 or later](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)](#requirements)
[![MIT license](https://img.shields.io/github/license/dungnguyenv/Clipwise)](LICENSE)

[**Download for Mac**](https://github.com/dungnguyenv/Clipwise/releases/latest) · [Install](#install) · [FAQ](#faq) · [Tiếng Việt](README.vi.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/history-dark.png">
  <img src="docs/images/history-light.png" width="800" alt="Clipwise clipboard history on macOS, listing copied text, links and images, with a preview of the selected image">
</picture>

</div>

Clipwise is a clipboard manager that lives in your Mac's menu bar. It remembers the text, images and files you copy, so you can search your clipboard history and paste any item back with the keyboard. It is a native Swift app with no third-party dependencies, and your history stays on your Mac.

## Features

- **Clipboard history:** keeps text, links, images and files, from 10 up to 1,000 items. Copying the same thing twice doesn't create a duplicate.
- **Search text in images:** find a screenshot by the words in it, in English or Vietnamese, and copy that text out.
- **Fast search:** start typing to filter, with exact, fuzzy and regex modes.
- **Paste from the keyboard:** press `⌘⇧V` to open your history at the cursor, choose an item and press `Return`.
- **Password and API key protection:** hides copied text that looks like a secret, and can delete it after a set time.
- **Built-in editor:** fix copied text, or crop, annotate and redact an image before you paste it.
- **Pinned items:** keep what you reuse at the top of the list.
- **Previews:** hover over or select an item to see all of it.
- **Ignored apps:** choose apps Clipwise should never save from. Popular password managers are on the list from the start.
- **Light and dark mode:** follows your system appearance.

### Find screenshots by the text inside them

Search for a word and Clipwise also looks inside the images you copied. Right-click an image and choose **Copy Text from Image** to get the text. Recognition (OCR) runs on your Mac with Apple's Vision framework, and you can turn it off in Settings.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/search-dark.png">
  <img src="docs/images/search-light.png" width="720" alt="Searching the clipboard history for the word invoice finds a screenshot that contains it">
</picture>

### Edit and annotate before you paste

Press `⌘E` to open the selected item in the editor. Images can be cropped, rotated, resized and marked up with arrows, shapes, text and a highlighter, or pixelated where they show something private. Save over the original or as a copy.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/editor-dark.png">
  <img src="docs/images/editor-light.png" width="720" alt="Clipwise image editor with an arrow, a highlight and a pixelated account number on an invoice">
</picture>

## Privacy

- **Local only:** Clipwise has no account, analytics or sync, and contains no networking code.
- **Secrets are hidden:** copied text that looks like a password, API key, token or private key shows as `••••••••` and is left out of search. Images that show a private key or a known type of API key are hidden too.
- **Secrets can expire:** delete unpinned secrets from history after 1, 5 or 15 minutes, or 1 hour. This is off by default.
- **Password managers are skipped:** Clipwise doesn't save copies that an app marks as concealed, or anything copied in an ignored app.

Detection works by pattern, so it can miss a secret or hide something harmless. Ordinary passwords in screenshots are not detected. Right-click any item to mark it as sensitive or not sensitive. The history file on your Mac is not encrypted by Clipwise.

## Requirements

- macOS 14 Sonoma or later. Reading text in images has not been tested on an Intel Mac.
- Permission to control other apps, used only to press `⌘V` for you. Without it, choose an item and press `⌘V` yourself.

## Install

1. Download the `.dmg` file from the [latest release](https://github.com/dungnguyenv/Clipwise/releases/latest).
2. Open it and drag **Clipwise** to **Applications**.
3. Open Clipwise. It is not notarized by Apple, so macOS blocks the first launch. Go to **System Settings → Privacy & Security**, scroll down, click **Open Anyway** and confirm.
4. Allow Clipwise to paste, in **System Settings → Privacy & Security**:

   | macOS version | Where to allow it |
   |---|---|
   | 27.3 or later | **System & App Protection Override** → **+** → Clipwise → **Override System Protections** |
   | 27.0 to 27.2 | **Device Control and Data Access** |
   | 26 or earlier | **Accessibility** |

Each release includes a SHA-256 checksum. If you would rather not run a download that isn't notarized, you can [build Clipwise from source](#build-from-source).

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| `⌘⇧V` | Open clipboard history at the cursor |
| `⌘⇧C` | Open or close clipboard history under the menu bar icon |
| Type | Search |
| `↑` `↓` | Move through items |
| `Return` | Paste the selected item |
| `⌘E` | Edit the selected item |
| `⌘P` | Pin or unpin the selected item |
| `⌫` | Delete the selected item, unless it is pinned or the search field has text |
| `Esc` | Close |

Right-click an item to pin, copy, delete or edit it, or to change whether it is hidden.

## FAQ

### How do I see my clipboard history on a Mac?

Install Clipwise and press `⌘⇧V` in any app. What you copy while Clipwise is running appears there, newest first, with pinned items on top. It can't recover what you copied before you installed it.

### Is Clipwise free?

Yes. It is free and open source under the MIT license, with no paid version.

### Can it search for text in screenshots?

Yes, once you copy the screenshot to the clipboard. To send a screenshot straight there, hold `Control` while taking it, for example `⌃⇧⌘4`. The first image can take a minute or more while macOS prepares text recognition.

### Does Clipwise send my clipboard anywhere?

No. History is stored on your Mac, and text recognition runs there too.

### Why does macOS warn me when I open it?

Notarization requires a paid Apple Developer account, which this project doesn't have. The source code is public, so you can check it or build the app yourself.

### Pasting stopped working after an update. What should I do?

macOS may not recognize the updated app. In the settings pane listed under [Install](#install), remove Clipwise and add it again. Since 1.1.0, releases are signed with a fixed certificate, so later updates should keep the permission.

## Build from source

You need Xcode 16 or later (the Command Line Tools alone are not enough) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
git clone https://github.com/dungnguyenv/Clipwise.git
cd Clipwise
brew install xcodegen
make doctor        # check the toolchain
make run           # debug build, then launch
make test          # unit tests
make signing-cert  # once: keeps the permission to paste across your release builds
make release       # release build
make dmg           # package release/Clipwise-<version>.dmg
```

Clipwise is written in Swift with SwiftUI and AppKit, stores its history with SwiftData, and reads text in images with Vision.

## Feedback

Found a bug or missing a feature? [Open an issue](https://github.com/dungnguyenv/Clipwise/issues). Please remove anything private from screenshots first.

## License

[MIT](LICENSE) © 2026 Dũng Nguyễn. Inspired by [Maccy](https://maccy.app/).
