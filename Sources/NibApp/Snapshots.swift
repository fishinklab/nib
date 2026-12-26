import SwiftUI

@MainActor struct Snapshots {
  enum SnapshotError: Error { case inputFocus, dragRegion }
  let dir: URL
  // 对固定样稿正文、引文区域采样，比较笔画实心像素与同一行底色。
  func contrast(_ bitmap: NSBitmapImageRep, _ y: Int) throws -> CGFloat {
    func luminance(_ x: Int, _ y: Int) -> CGFloat {
      let c = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
      func linear(_ v: CGFloat) -> CGFloat {
        v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
      }
      return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
    }
    let bg = luminance(1190, y) + 0.05
    var ratio: CGFloat = 1
    for row in y..<(y+30) {
      for x in 65..<460 {
        let ink = luminance(x, row) + 0.05
        ratio = max(ratio, ink/bg, bg/ink)
      }
    }
    guard ratio >= 4.5 else { print("文字对比度不足", ratio); throw CocoaError(.validationMissingMandatoryProperty) }
    return ratio
  }
  func save<V: View>(_ name: String, _ view: V) throws {
    let host = DraggableHostingView(rootView: view)
    let window = NSWindow(
      contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
    window.appearance = NSAppearance(named: name.hasSuffix("-dark") ? .darkAqua : .aqua)
    window.isOpaque = false
    window.backgroundColor = .clear
    window.contentView = host
    window.setContentSize(host.fittingSize)
    host.layoutSubtreeIfNeeded()
    if let composer = view as? Composer {
      composer.media.height = composer.input.measuredHeight
      host.invalidateIntrinsicContentSize()
      host.layoutSubtreeIfNeeded()
      window.setContentSize(host.fittingSize)
      host.layoutSubtreeIfNeeded()
    }
    let size = host.bounds.size
    guard
      let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { throw CocoaError(.fileWriteUnknown) }
    bitmap.size = size
    host.cacheDisplay(in: host.bounds, to: bitmap)
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
      throw CocoaError(.fileWriteUnknown)
    }
    if name.hasPrefix("01-float") {
      print(name, "正文、引文对比度", try contrast(bitmap, 52), try contrast(bitmap, bitmap.pixelsHigh-180))
    }
    try png.write(to: dir.appending(path: name + ".png"), options: .atomic)
    if let composer = view as? Composer {
      let input = composer.input
      guard input.window === window, window.makeFirstResponder(input),
        window.firstResponder === input else { throw SnapshotError.inputFocus }
      func drags(_ x: CGFloat, _ y: CGFloat) -> Bool {
        DragRegion.allows(NSPoint(x: x, y: y), in: host)
      }
      guard drags(310, size.height - 9), drags(8, size.height - 40),
        drags(612, size.height - 40), drags(310, 20),
        !drags(310, size.height - 40), !drags(24, 20), !drags(580, 20)
      else {
        print("落点排除区", DragRegion.exclusions(in: host))
        throw SnapshotError.dragRegion
      }
      print("PASS 离屏输入焦点与拖动落点", name)
    }
    print(name, bitmap.pixelsWide, bitmap.pixelsHigh, png.count)
  }
  private func verifyReuse() throws {
    let input = Input(frame: NSRect(x: 0, y: 0, width: 580, height: 60))
    let media = Media(), drawer = DrawerModel(), toast = ToastModel()
    let panel = Floating(editor: true), list = Floating(editor: true, drawer: true)
    let banner = Floating(editor: false)
    panel.mount(Composer(input: input, media: media, voice: Voice(), openSource: {}, camera: {}, mic: {}))
    list.mount(LiveDrawer(model: drawer, app: nil))
    banner.mount(LiveToast(model: toast, app: nil))
    let windows = [panel, list, banner]
    let hosts = windows.compactMap(\.contentView)
    let initial = panel.frame.height
    for i in 0..<10 {
      var note = Note(body: "检查")
      note.meta.quote = i.isMultiple(of: 2) ? "引文" : nil
      media.meta = note.meta
      drawer.tab = i.isMultiple(of: 2) ? .drafts : .today
      drawer.drafts = [note]
      toast.change = i.isMultiple(of: 2) ? (note, nil) : nil
      for host in hosts { host.invalidateIntrinsicContentSize(); host.layoutSubtreeIfNeeded() }
      guard hosts.count == 3, zip(windows, hosts).allSatisfy({ $0.contentView === $1 }),
        input.window === panel, (hosts[0].fittingSize.height > initial) == i.isMultiple(of: 2)
      else { throw SnapshotError.inputFocus }
    }
    print("PASS 三个常驻视图连续十轮状态切换、浮窗高度与输入框归属")
  }
  func render() throws {
    try verifyReuse()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var web = Note(body: "想试试把图片下载改成并发任务。等所有图片都准备好，再按原来的顺序显示。")
    web.meta.sourceUrl = "https://docs.swift.org/swift-book/documentation/the-swift-programming-language/concurrency/"
    web.meta.title = "Concurrency — Swift"
    web.meta.quote = "Swift has built-in support for writing asynchronous and\nparallel code in a structured way."
    var video = Note(body: "先听到下一幕的海浪声，画面才切到海边。下次剪片试试让声音提前半秒。")
    video.meta.sourceUrl = "https://www.douyin.com"
    video.meta.author = "剪辑笔记"
    video.meta.positionSec = 252
    video.meta.asset = "sample.png"
    var desktop = Note(body: "第 14 页的配色很适合地图，打印前记得检查灰度下的对比度。")
    desktop.meta.sourceApp = "Preview"
    desktop.meta.title = "地图设计指南.pdf"
    var yt = Note(body: "用排队买咖啡解释任务调度，这个例子可以放到周五的技术分享里。")
    yt.meta.sourceApp = "YouTube"
    yt.meta.positionSec = 85
    for (name, n) in [
      ("01-float-web", web), ("01-float-dark", web), ("02-float-video", video), ("03-float-desktop", desktop),
    ] {
      let input = Input(frame: NSRect(x: 0, y: 0, width: 580, height: 60))
      let media = Media()
      media.meta = n.meta
      input.string = n.body
      if n.hasImages {
        media.images = [
          NSImage(size: NSSize(width: 72, height: 44), flipped: false) { rect in
            NSColor.darkGray.setFill()
            rect.fill()
            for i in 0..<4 {
              NSColor.lightGray.setFill()
              NSRect(x: 6, y: 8 + i * 8, width: 48 - i * 5, height: 3).fill()
            }
            return true
          }
        ]
      }
      try save(
        name,
        Composer(
          input: input, media: media, voice: n.hasImages ? Voice.recordingSample() : Voice(),
          camera: {}, mic: {}))
    }
    try save("04-toast", Toast(edit: {}, undo: {}))
    var notes = [web, video, yt, desktop]
    for (i, t) in [(16, 48), (15, 30), (14, 40), (14, 12)].enumerated() {
      let date = Calendar.current.date(bySettingHour: t.0, minute: t.1, second: 0, of: Date())!
      notes[i].meta.triggeredAtMs = Int64(date.timeIntervalSince1970 * 1000)
    }
    try save(
      "05-drawer",
      Drawer(
        previewHover: web.id, today: notes, folder: {}, edit: { _ in }, remove: { _ in },
        settings: {}))
    try save("05-drawer-search", Drawer(size: CGSize(width: 380, height: 400),
      searching: true, query: .constant("剪辑"), today: notes, folder: {}, edit: { _ in },
      remove: { _ in }, settings: {}))
    try save(
      "05-drawer-empty",
      Drawer(today: [], folder: {}, edit: { _ in }, remove: { _ in }, settings: {}))
    var draft = notes[1]
    draft.meta.files = []
    draft.pending = [Data()]
    try save(
      "05-drawer-drafts",
      Drawer(previewHover: web.id, tab: .drafts, drafts: [notes[0], draft], today: Array(notes.suffix(2)),
        folder: {}, edit: { _ in }, remove: { _ in }, settings: {}))
    try save(
      "06-settings",
      SettingsView(
        prefs: Preferences(UserDefaults(suiteName: UUID().uuidString)!), change: { _, _ in false },
        choose: { false }))
  }
}

extension App {
  // 复用 Carbon 回调的 toggle 入口。离屏绘制到位图，避免抢占日用快捷键和前台焦点。
  func benchmark() {
    benchmarking = true
    setupPanels()
    let host = panel.contentView!
    var focus = [Double](), frames = [Double]()
    for i in 0..<55 {
      autoreleasepool {
        let start = CACurrentMediaTime()
        toggle(false)
        precondition(panel.firstResponder === input && host === panel.contentView)
        let ready = CACurrentMediaTime()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { print("首帧尺寸异常", host.bounds); exit(1) }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let end = CACurrentMediaTime()
        if i >= 5 {
          focus.append((ready-start)*1000)
          frames.append((end-start)*1000)
        }
        close()
      }
    }
    print(String(format: "热唤起 50 次，快捷键处理入口至离屏首帧 P95 %.2f ms，firstResponder P95 %.2f ms", frames.sorted()[47], focus.sorted()[47]))
  }
}
