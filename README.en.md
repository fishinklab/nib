<p align="center">
  <img src="docs/demo.gif" width="100%" alt="Nib silent demo showing quick capture with exact video timestamp and menu bar drawer" />
</p>

<h1 align="center">Nib (落笔)</h1>

<p align="center">
  A lightweight native macOS menu bar capture utility. Press a shortcut, jot down one thought in 3 seconds with automatic web context, exact YouTube/Douyin timestamps, and offline snapshots, stored as plain local Markdown.
</p>

<p align="center">
  <a href="README.md">简体中文</a> | English
</p>

## Install

Builds use local ad-hoc signing by default, so no paid Apple Developer account is required:

```bash
git clone https://github.com/fishinklab/nib.git
cd nib
./Scripts/install.sh
open ~/Applications/Nib.app
```

The script builds `~/Applications/Nib.app` and registers the Chrome Native Messaging Host automatically. Nib stays in the menu bar with no Dock icon.

To enable selected-text quotes, exact YouTube/Douyin timestamps, and offline snapshots in Chrome, load the unpacked extension once:

1. Open `chrome://extensions/` in Chrome and enable Developer mode.
2. Click Load unpacked and select the `ChromeExtension/` directory in this repository.

## Requirements

- OS: macOS 26.0 or later (uses Apple's native on-device `SpeechAnalyzer`)
- Toolchain: Swift 6+ (Xcode Command Line Tools are sufficient; full Xcode is not required)
- Browser (optional, recommended): Google Chrome for exact video timestamps, selected-text quotes, offline snapshots, and Douyin deep-seek jump

## Features

- **Fullscreen-safe floating bar**: Native Swift (AppKit + SwiftUI) non-activating `NSPanel` that floats over fullscreen browsers, videos, and PDFs without exiting fullscreen or switching Spaces. Supports native light/dark vibrancy, auto-growing input height, per-display drag position memory, and seamless focus handback.
- **Exact Chrome video timestamps and deep jump**: Lightweight MV3 extension over local Native Messaging (no listening network ports) with multi-profile focus isolation. YouTube generates `&t=<sec>s` links; Douyin web (feed, detail page, and profile modal) extracts the canonical video ID with `#nibtime=<sec>` and automatically seeks back when reopened in Chrome; regular web pages capture title, canonical URL, and selected text.
- **Silent offline snapshots**: After pressing Return, Nib asynchronously saves a reader-mode Markdown snapshot for web pages or a visible-tab JPEG frame for videos under `snapshots/` without delaying capture.
- **Confirmed notes vs. isolated drafts**: Pressing Return appends to the monthly Markdown file. Dismissing unsaved text or screenshots (`Esc` or clicking away) moves them into an isolated Drafts tab without polluting notes, while the next invocation always starts fresh for your current context. Click the menu bar icon to browse Today and Drafts, click sources or timestamps to jump back, or press `⌘ + F` to filter.
- **On-device voice and selection screenshots**: Uses macOS 26's native on-device speech transcription (offline-only, never uploads audio) and invokes system `screencapture` to a temporary file without touching your clipboard, with `⌘V` image paste, drag-and-drop, and thumbnail preview. All permissions are requested strictly on demand.

<p align="center">
  <img src="docs/screenshots/float-dark.png" width="580" alt="Dark native vibrancy floating capture bar" />
</p>

<p align="center">
  <img src="docs/screenshots/float-video.png" width="580" alt="Floating bar with video timestamp, on-device dictation, and thumbnail" />
</p>

### Shortcuts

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

### Local Markdown Format

Stored in `~/Documents/Nib Inbox/` by default (configurable in Settings):

```text
Nib Inbox/
├── 2026-12.md
├── assets/
│   └── 20261222-153012-9F2C1A4B.png
└── snapshots/
    ├── 20261222-153012-9F2C1A4B.jpg
    └── 20261222-164803-E5F6A7B8.md
```

Each entry is wrapped in hidden HTML comment anchors for atomic amends, undo, and snapshot backfills while staying clean in any Markdown editor:

```markdown
<!-- nib:{"allowBackfill":false,"author":"@剪辑笔记","id":"9F2C1A4B-8E7D-4C3A-B1F2-5D6E7A8B9C0D","positionSec":252.4,"snapshot":"snapshots/20261222-153012-9F2C1A4B.jpg","sourceApp":"Chrome","sourceStatus":"captured","sourceUrl":"https://www.douyin.com/video/7400000000000000001#nibtime=252.4","title":"声音提前半秒的 J-Cut 剪辑技巧","triggeredAtMs":1797924612000,"v":1,"videoId":"7400000000000000001"} -->
### 15:30

先听到下一幕的海浪声，画面才切到海边。下次剪片试试让声音提前半秒。

- 来源：[声音提前半秒的 J-Cut 剪辑技巧](https://www.douyin.com/video/7400000000000000001#nibtime=252.4)（`Chrome` · `▶ 04:12`）
- 快照：[离线快照](snapshots/20261222-153012-9F2C1A4B.jpg)
<!-- /nib:9F2C1A4B-8E7D-4C3A-B1F2-5D6E7A8B9C0D -->
```

## FAQ

<details>
<summary>Why does Nib require macOS 26 or later?</summary>

On-device voice transcription uses `SpeechAnalyzer` / `SpeechTranscriber` introduced in macOS 26, avoiding bundling hundreds of megabytes of third-party speech models inside a menu bar utility.

</details>

<details>
<summary>Will macOS ask for permissions again after rebuilding?</summary>

Ad-hoc signatures change across rebuilds, which may require re-approving Accessibility or Screen Recording. If you have a local Apple Development certificate, build with `NIB_SIGN_IDENTITY=auto ./Scripts/install.sh` to keep granted permissions across updates.

</details>

<details>
<summary>Is <code>key</code> in <code>ChromeExtension/manifest.json</code> a private key?</summary>

No. It is strictly an RSA public key documented by Chrome to keep unpacked extension IDs deterministic for Native Messaging allowlists. No private keys exist in this repository.

</details>

<details>
<summary>Does Nib send data to any server?</summary>

No. Notes, drafts, screenshots, offline snapshots, and voice transcription stay strictly on your Mac.

</details>

<details>
<summary>How do I run the test suite?</summary>

Run `swift test` for Swift unit tests, or `./Scripts/verify-smoke.sh` for the full smoke suite (unit tests, headless Chrome E2E, strict codesign verification, and UI snapshot checks).

</details>

## License

[MIT License](LICENSE)
