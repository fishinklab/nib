import AppKit
import NibProtocol
import Testing
import os

@testable import NibApp

@MainActor private final class FakeSession: AudioSession {
  var discarded = false
  func begin(_ meter: @escaping Meter) throws { meter(0.5) }
  var onFinish: () -> Void = {}
  func finish() async throws -> String {
    onFinish()
    return "一段速记"
  }
  func discard() { discarded = true }
}

struct Block3Tests {
  let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
  var png: Data {
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 8, bitsPerPixel: 32)!
    return rep.representation(using: .png, properties: [:])!
  }
  @MainActor @Test func lateResultAfterCancel() async throws {
    let session = FakeSession()
    let voice = Voice { session }
    try await voice.prepare()
    try voice.start()
    session.onFinish = { [weak voice] in
      #expect(voice?.state == .finalizing)
      voice?.cancel()
    }
    let text = await voice.stop()
    #expect(text.isEmpty && session.discarded && voice.state == .idle)
  }
  @MainActor @Test func voiceLifecycle() async throws {
    let session = FakeSession()
    var calls = 0
    let voice = Voice {
      calls += 1
      return session
    }
    #expect(voice.state == .idle && calls == 0)
    try await voice.prepare()
    #expect(voice.state == .preparing)
    try voice.start()
    #expect(voice.state == .recording)
    let text = await voice.stop()
    #expect(text == "一段速记" && voice.state == .idle)
    try await voice.prepare()
    try voice.start()
    voice.cancel()
    #expect(session.discarded)
    let empty = await voice.stop()
    #expect(empty.isEmpty && voice.state == .idle)
  }
  @MainActor @Test func offlineOnly() async throws {
    #expect(throws: VoiceError.self) { try LocalSession.offlineRequest(supported: false) }
    let request = try LocalSession.offlineRequest(supported: true)
    #expect(request.requiresOnDeviceRecognition)
    let voice = Voice { throw VoiceError.unavailable }
    do {
      try await voice.prepare()
      Issue.record("不应启动")
    } catch {}
    #expect(voice.state == .unavailable)
  }
  @MainActor @Test func selection() async throws {
    let bytes = png
    let paths = OSAllocatedUnfairLock(initialState: Set<String>())
    var events = [String]()
    for mode in 0...3 {
      await ScreenCaptureService.capture(
        authorized: { true }, runner: { args in
          #expect(Array(args.dropLast()) == ["-i", "-s", "-x"])
          let path = args.last!
          #expect(paths.withLock { $0.insert(path).inserted })
          #expect(!FileManager.default.fileExists(atPath: path))
          if mode == 1 { return 0 }
          try (mode == 2 ? Data("bad".utf8) : bytes).write(to: URL(filePath: path))
          return mode == 3 ? 1 : 0
        }, hide: { events.append("hide") },
        restore: { result in
          events.append("restore")
          #expect(result == (mode == 0 ? bytes : nil))
        })
    }
    #expect(events == Array(repeating: ["hide", "restore"], count: 4).flatMap { $0 })
    #expect(paths.withLock { $0.allSatisfy { !FileManager.default.fileExists(atPath: $0) } })
  }
  @MainActor @Test func pasteAndKeys() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.setString("文字", forType: .string)
    #expect(Picture.paste(board).isEmpty)
    #expect(board.string(forType: .string) == "文字")
    board.clearContents()
    let bytes = png
    board.setData(bytes, forType: .png)
    #expect(Picture.paste(board) == [bytes])
    #expect(Key.action(9, .option, marked: false) == .voice)
    #expect(Key.action(1, [.command, .shift], marked: false) == .capture)
    #expect(Key.action(51, .command, marked: false) == .remove)
    #expect(Key.action(9, .option, marked: true) == .native)
  }
  @Test func attachments() throws {
    let store = MarkdownStore(root: root)
    let file = root.appending(path: "drafts.json")
    var drafts = try Drafts(file: file)
    let bytes = png
    try drafts.put(Note(pending: [bytes, bytes]))
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == ["draft-assets", "drafts.json"])
    let restored = try #require(try Drafts(file: file).notes.first)
    let saved = try store.save(restored)
    #expect(saved.pending == nil && Set(saved.meta.files).count == 2)
    let md = try String(contentsOf: root.appending(path: saved.month!), encoding: .utf8)
    for name in saved.meta.files {
      #expect(name.wholeMatch(of: /[0-9]{8}-[0-9]{6}-[A-F0-9]{8}\.png/) != nil)
      #expect(md.contains("![](assets/" + name + ")"))
      #expect(try Data(contentsOf: root.appending(path: "assets/" + name)) == bytes)
    }
    var edit = saved
    edit.meta.files.removeFirst()
    let updated = try store.save(edit)
    #expect(try store.recent(1).first == updated)
    #expect(updated.meta.files == Array(saved.meta.files.suffix(1)))
    #expect(throws: StoreError.self) { try store.save(Note(pending: [Data()])) }
    #expect(try store.recent(2).count == 1)
  }
  @Test func privacy() {
    var base = Metadata()
    base.sourceApp = "Preview"
    for id in [
      "com.tencent.xinWeChat", "com.apple.mail", "com.agilebits.onepassword7",
      "com.1password.1password", "com.apple.keychainaccess", "com.apple.Passwords",
    ] {
      let result = FallbackContextCollector.collect(base, bundle: id, trusted: { true }) {
        Issue.record("不应读取窗口")
        return .init()
      }
      #expect(result == base)
    }
    let untrusted = FallbackContextCollector.collect(
      base, bundle: "com.apple.Preview", trusted: { false }
    ) {
      Issue.record("未授权")
      return .init()
    }
    #expect(untrusted == base)
    let result = FallbackContextCollector.collect(
      base, bundle: "com.apple.Preview", trusted: { true }
    ) {
      .init(title: "报告.pdf")
    }
    #expect(
      result.label == "Preview · 报告.pdf" && result.sourceStatus == .failed && result.allowBackfill)
    base.sourceStatus = .removed
    base.normalize()
    let removed = FallbackContextCollector.collect(
      base, bundle: "com.apple.Preview", trusted: { true }
    ) {
      Issue.record("已移除")
      return .init()
    }
    #expect(removed.label.isEmpty && !removed.allowBackfill && removed.sourceStatus == .removed)
  }
  @Test func safari() {
    var base = Metadata()
    base.sourceApp = "Safari"
    let failed = FallbackContextCollector.collect(
      base, bundle: "com.apple.Safari", trusted: { true }
    ) {
      .init(title: "隐私", document: "file:///tmp/test")
    }
    #expect(failed == base)
    let web = FallbackContextCollector.collect(base, bundle: "com.apple.Safari", trusted: { true })
    {
      .init(title: "网页", document: "https://example.org/")
    }
    #expect(web.sourceStatus == .captured && !web.allowBackfill && web.title == "网页")
  }
}

extension Block3Tests {
  @Test func draftMigrationAndCleanup() throws {
    let file = root.appending(path: "drafts.json")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let bytes = png
    let note = Note(body: "迁移", pending: [bytes])
    try JSONEncoder().encode([note]).write(to: file)
    var drafts = try Drafts(file: file)
    var loaded = try #require(drafts.notes.first)
    #expect(loaded.pending == [bytes])
    let json = try String(contentsOf: file, encoding: .utf8)
    #expect(!json.contains("pending") && json.contains("draftAssets"))
    let assets = root.appending(path: "draft-assets")
    let names = try FileManager.default.contentsOfDirectory(atPath: assets.path)
    #expect(names.count == 1)
    loaded.body += "后"
    try drafts.put(loaded)
    #expect(try FileManager.default.contentsOfDirectory(atPath: assets.path) == names)
    #expect(try Drafts(file: file).notes.first?.pending == [bytes])
    try MarkdownStore(root: root).save(loaded)
    try drafts.put(loaded, clear: true)
    #expect(try FileManager.default.contentsOfDirectory(atPath: assets.path).isEmpty)
  }

  @Test func removedSourceCannotReachDisk() throws {
    let file = root.appending(path: "drafts.json")
    var drafts = try Drafts(file: file)
    var n = Note(body: "保留正文")
    let url = "https://private.invalid/#/secret"
    let target = SnapshotTarget("p", .init(windowId: 1, tabId: 2, documentId: "d",
      sampledAtMs: 0, focused: true), url, nil)
    n.meta.sourceUrl = url
    n.captureTarget = target
    n.removeSource()
    #expect(n.captureTarget == nil && !n.meta.allowBackfill)
    n.captureTarget = target
    n.meta.originalUrl = url
    try drafts.put(n)
    let json = try String(contentsOf: file, encoding: .utf8)
    #expect(!json.contains("private.invalid") && !json.contains("captureTarget"))
    #expect(try Drafts(file: file).notes.first?.body == n.body)
  }

  @Test func thumbnailBudget() throws {
    let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2000, pixelsHigh: 1000,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 8000, bitsPerPixel: 32))
    let data = try #require(rep.representation(using: .png, properties: [:]))
    let small = try #require(Picture.thumbnail(data).representations.first)
    print("缩略图像素", small.pixelsWide, small.pixelsHigh)
    #expect(small.pixelsWide == 200)
    #expect(small.pixelsHigh == 100)
  }

  @Test func hotMonthAndExternalEdit() throws {
    let store = MarkdownStore(root: root)
    let n = try store.save(Note(body: "甲"))
    let file = root.appending(path: try #require(n.month))
    for _ in 0..<100 {
      #expect(try store.today().first == n)
      #expect(try store.recent(1).first == n)
    }
    #expect(store.monthLoads == 0)
    let text = try String(contentsOf: file, encoding: .utf8)
    try text.replacingOccurrences(of: "甲", with: "乙").write(to: file, atomically: true, encoding: .utf8)
    #expect(try store.today().first?.body == "乙")
    #expect(try store.recent(1).first?.body == "乙")
    #expect(store.monthLoads == 1)
    try text.replacingOccurrences(of: "甲", with: "外部编辑").write(to: file, atomically: false, encoding: .utf8)
    #expect(try store.recent(1).first?.body == "外部编辑")
    #expect(store.monthLoads == 2)
  }

  @MainActor @Test func interruptBeforeScreenshot() async throws {
    let session = FakeSession()
    let voice = Voice { session }
    try await voice.prepare()
    try voice.start()
    var job: Task<Void, Never>? = Task {}
    voice.interrupt(&job)
    #expect(job == nil && session.discarded && !voice.busy)
    #expect(throws: CancellationError.self) { try voice.start() }
  }
}
