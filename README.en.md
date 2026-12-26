<p align="center">
  <img src="docs/logo.png" width="96" height="96" alt="Nib" />
</p>

<h1 align="center">Nib (落笔)</h1>

<p align="center">
  A lightweight native macOS menu bar capture utility. Press a shortcut, jot down one thought in 3 seconds with automatic web context, exact YouTube/Douyin timestamps, and offline snapshots, stored as plain local Markdown.
</p>

<p align="center">
  <a href="README.md">简体中文</a> | English
</p>

<p align="center">
  <img src="docs/screenshots/float-video.png" width="600" alt="Floating capture bar with video timestamp, on-device dictation, and thumbnail" />
</p>

<p align="center">
  <img src="docs/screenshots/float-dark.png" width="600" alt="Dark native vibrancy capture bar on a web page" />
</p>

## Install

Requirements: **macOS 26.0 or later** (uses Apple's on-device `SpeechAnalyzer`) and Swift 6+ (Xcode Command Line Tools are enough; full Xcode is not required). Builds use local ad-hoc signing by default, so no paid Apple Developer account is needed.

```bash
git clone https://github.com/imfishink/nib.git
cd nib
./Scripts/install.sh
open ~/Applications/Nib.app
```

The install script builds `~/Applications/Nib.app` and registers the Chrome Native Messaging Host automatically. Nib lives quietly in the menu bar with no Dock icon.

To enable selected-text quotes, exact YouTube/Douyin video timestamps, and offline snapshots in Chrome, load the unpacked extension once:

1. Open `chrome://extensions/` in Chrome and enable Developer mode.
2. Click Load unpacked and select the `ChromeExtension/` directory in this repository.

## What It Does

- **Fullscreen-safe floating bar**: Built with native Swift (AppKit + SwiftUI) using a non-activating `NSPanel`. Invoking Nib over fullscreen browsers, videos, or PDFs never exits fullscreen or switches Spaces; dismissing it hands focus back to the previous window and remembers per-display drag positions.
- **Exact Chrome video timestamps and deep jump**: A minimal MV3 extension communicates over local Native Messaging (no listening network ports). YouTube notes store `&t=<sec>s` direct links; Douyin web (feed, detail page, and profile modal) extracts the canonical video ID with `#nibtime=<sec>` and automatically seeks back when reopened in Chrome; general web pages capture title, canonical URL, and selected text.
- **Silent offline snapshots**: After saving a note, Nib asynchronously stores a reader-mode Markdown snapshot for web pages or a visible-tab JPEG frame for videos under `snapshots/` without delaying the capture flow.
- **Confirmed notes vs. isolated drafts**: Pressing Return appends to the monthly Markdown file. Dismissing unsaved text or screenshots (`Esc` or clicking away) stores them in an isolated Drafts tab without touching your Markdown notes, and the next invocation always starts fresh for your current context. Click the menu bar icon to switch between Today and Drafts, or press `⌘ + F` to filter.
- **On-device voice and selection screenshots**: Uses macOS 26's native on-device speech transcription (offline-only, never uploads audio) and invokes system `screencapture` to a temporary file without touching your clipboard. Permissions are requested only when first used.

<p align="center">
  <img src="docs/screenshots/drawer.png" width="340" alt="Menu bar drawer with Today and Drafts tabs" />
</p>

## Shortcuts

| Shortcut | Action |
|---|---|
| `⌥ + Space` | Toggle floating capture bar (configurable) |
| `⌥ + Shift + Space` | Reopen the last saved note to amend (configurable) |
| `Return` / `Shift + Return` | Save note / Insert newline |
| `Esc` | Dismiss bar (unsaved content moves to Drafts) |
| `⌥ + V` | On-device voice dictation |
| `⌘ + Shift + S` | Selection screenshot |
| `⌘ + Backspace` | Remove auto-captured source |
| `⌘ + F` | Toggle search bar inside the menu bar drawer |

## Local Markdown Format

Stored in `~/Documents/Nib Inbox/` by default (changeable to any local or synced folder in Settings):

```text
Nib Inbox/
├── 2026-12.md
├── assets/
│   └── 20261222-153012-9F2C1A4B.png
└── snapshots/
    ├── 20261222-153012-9F2C1A4B.jpg
    └── 20261222-164803-E5F6A7B8.md
```

Each entry is wrapped in hidden HTML comment anchors so Nib can amend, undo, and attach snapshots atomically while keeping the file clean in any Markdown editor:

```markdown
<!-- nib:{"allowBackfill":false,"author":"@剪辑笔记","id":"9F2C1A4B-8E7D-4C3A-B1F2-5D6E7A8B9C0D","positionSec":252.4,"snapshot":"snapshots/20261222-153012-9F2C1A4B.jpg","sourceApp":"Chrome","sourceStatus":"captured","sourceUrl":"https://www.douyin.com/video/7400000000000000001#nibtime=252.4","title":"声音提前半秒的 J-Cut 剪辑技巧","triggeredAtMs":1797924612000,"v":1,"videoId":"7400000000000000001"} -->
### 15:30

先听到下一幕的海浪声，画面才切到海边。下次剪片试试让声音提前半秒。

- 来源：[声音提前半秒的 J-Cut 剪辑技巧](https://www.douyin.com/video/7400000000000000001#nibtime=252.4)（`Chrome` · `▶ 04:12`）
- 快照：[离线快照](snapshots/20261222-153012-9F2C1A4B.jpg)
<!-- /nib:9F2C1A4B-8E7D-4C3A-B1F2-5D6E7A8B9C0D -->
```

## FAQ

### Why does Nib require macOS 26 or later?

On-device voice transcription uses `SpeechAnalyzer` / `SpeechTranscriber` introduced in macOS 26, avoiding bundling hundreds of megabytes of local speech models inside a menu bar utility.

### Will macOS ask for permissions again after rebuilding?

Ad-hoc signatures change across rebuilds, which may require re-approving Accessibility or Screen Recording. If you have a local Apple Development certificate, build with `NIB_SIGN_IDENTITY=auto ./Scripts/install.sh` to keep granted permissions across updates.

### Is `key` in `ChromeExtension/manifest.json` a private key?

No. It is strictly an RSA public key documented by Chrome to keep unpacked extension IDs deterministic for Native Messaging allowlists. No private keys exist in this repository.

### Does Nib send data to any server?

No. Notes, drafts, screenshots, offline snapshots, and voice transcription stay strictly on your Mac.

### How do I run the test suite?

Run `swift test` for Swift unit tests, or `./Scripts/verify-smoke.sh` for the full smoke suite (unit tests, headless Chrome E2E, strict codesign verification, and UI snapshot checks).

## License

[MIT](LICENSE)
