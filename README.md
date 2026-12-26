<p align="center">
  <img src="docs/demo.gif" width="100%" alt="落笔 Nib 静音演示动图" />
</p>

<h1 align="center">落笔 · Nib</h1>

<p align="center">
  macOS 原生菜单栏速记工具。按快捷键 3 秒记下一句话，自动带上网页、YouTube / 抖音精确秒数和离线快照，存成纯本地 Markdown。
</p>

<p align="center">
  简体中文 | <a href="README.en.md">English</a>
</p>

## 安装

默认用本地 ad-hoc 自签，不需要付费 Apple 开发者账号：

```bash
git clone https://github.com/fishinklab/nib.git
cd nib
./Scripts/install.sh
open ~/Applications/Nib.app
```

脚本会把应用编译到 `~/Applications/Nib.app` 并自动注册 Chrome Native Messaging Host。启动后常驻顶部菜单栏，不占 Dock。

需要抓取 Chrome 网页划选引文、YouTube / 抖音精确秒数与离线快照时，加载一次本地扩展即可：

1. 打开 `chrome://extensions/`，开启右上角开发者模式；
2. 点击加载已解压的扩展程序，选择本仓库下的 `ChromeExtension/` 目录。

## 环境要求

- 系统：macOS 26.0 及以上（端侧离线语音直接调用系统原生 `SpeechAnalyzer`）
- 编译工具：Swift 6+（装 Xcode Command Line Tools 即可，不需要完整 Xcode）
- 浏览器（可选，推荐）：Google Chrome（用于精确视频秒数、划选引文、离线快照与抖音时间回跳；不装扩展也可正常记录网页与桌面软件）

## 详细功能

- **全屏不切屏悬浮**：用原生 Swift（AppKit + SwiftUI）的非激活 `NSPanel` 实现，在全屏浏览器、视频或 PDF 上呼出浮窗不会退全屏、不会切桌面；收起后焦点自动还给原窗口，并按显示器记住拖动位置。
- **Chrome 视频精确秒数与回跳**：配套轻量 MV3 扩展走本地 Native Messaging（不监听网络端口），多 Profile 下只认当前聚焦窗口防串号。YouTube 生成 `&t=<秒数>s` 直链；抖音网页版（推荐流、详情页、主页弹窗）提取真实作品 ID 与 `#nibtime=<秒数>`，在 Chrome 点开时由扩展自动跳回那一秒；普通网页同步抓标题、链接和当前划选段落。
- **后台静默离线快照**：按回车确认保存后，后台静默留一份本地快照到 `snapshots/`，不影响保存速度。普通网页存阅读模式纯 Markdown，YouTube / 抖音视频存当前画面 JPEG，原链接失效后依然能看。
- **确认笔记与草稿隔离**：按 `Enter` 写入月度 Markdown；没保存就按 `Esc` 或点窗外关掉的内容会收进独立草稿区，不混进正式笔记，下次唤起永远抓取当前新页面。点顶部菜单栏图标可在抽屉里切换今日和草稿，点击来源或时间戳直接跳回原页，按 `⌘ + F` 可过滤。
- **端侧语音与系统选区截图**：调用 macOS 26 原生端侧语音转写（仅离线，不上传音频）；选区截图直接调系统 `screencapture` 写入临时文件，不覆盖剪贴板，浮窗内支持 `⌘V` 贴图、拖图和缩略图预览。所有系统权限都在首次用到时按需触发。

<p align="center">
  <img src="docs/screenshots/float-dark.png" width="580" alt="深色原生毛玻璃浮窗" />
</p>

<p align="center">
  <img src="docs/screenshots/float-video.png" width="580" alt="视频精确秒数、端侧语音与缩略图" />
</p>

### 常用快捷键

| 快捷键 | 动作 |
|---|---|
| `⌥ + Space` | 唤起或收起浮窗（可在设置中修改） |
| `⌥ + Shift + Space` | 拉回刚保存的记录原地补一句（可在设置中修改） |
| `Enter` / `Shift + Enter` | 保存记录 / 正文换行 |
| `Esc` | 收起浮窗（未保存的文字或图片自动转入草稿） |
| `⌥ + V` | 浮窗内端侧语音速记 |
| `⌘ + Shift + S` | 浮窗内选区截图 |
| `⌘ + Backspace` | 剥离当前自动抓取的来源 |
| `⌘ + F` | 在菜单栏抽屉内呼出或隐藏搜索框 |

### 本地 Markdown 格式

默认保存在 `~/Documents/Nib Inbox/`，可在设置里改成任意本地或网盘同步目录：

```text
Nib Inbox/
├── 2026-12.md
├── assets/
│   └── 20261222-153012-9F2C1A4B.png
└── snapshots/
    ├── 20261222-153012-9F2C1A4B.jpg
    └── 20261222-164803-E5F6A7B8.md
```

每条记录用隐藏 HTML 注释包裹，方便原地补改、撤销和异步回填快照，在普通 Markdown 编辑器里打开依然干净：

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
<summary>为什么要求 macOS 26 及以上？</summary>

端侧离线语音直接调用了 macOS 26 引入的 `SpeechAnalyzer` / `SpeechTranscriber`，避免在轻量菜单栏工具里捆绑几百 MB 的第三方本地模型。

</details>

<details>
<summary>重新编译覆盖后，系统权限需要重勾吗？</summary>

默认 ad-hoc 签名在重编后会改变代码标识，macOS 可能会让你重新勾选辅助功能或录屏权限。如果你本机有自己的 Apple Development 证书，用 `NIB_SIGN_IDENTITY=auto ./Scripts/install.sh` 编译签名即可跨版本保留授权。

</details>

<details>
<summary><code>ChromeExtension/manifest.json</code> 里的 <code>key</code> 是私钥吗？</summary>

不是。它只是 Chrome 官方文档规定的 RSA 公钥，用来固定本地未上架扩展的 ID，让 Native Messaging 白名单稳定握手。仓库里没有任何私钥文件。

</details>

<details>
<summary>数据会上传到任何服务器吗？</summary>

不会。所有笔记、草稿、截图、离线快照和语音识别都在本机完成，没有账号系统，也不连任何云端服务。

</details>

<details>
<summary>如何运行测试？</summary>

运行 `swift test` 执行 Swift 单元测试，或运行 `./Scripts/verify-smoke.sh` 跑含无头 Chrome E2E、严签和离屏界面检查的完整冒烟验证。

</details>

## 开源许可

[MIT License](LICENSE)
