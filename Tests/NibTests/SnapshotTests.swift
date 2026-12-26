import AppKit
import NibProtocol
import Testing
@testable import NibApp

struct SnapshotTests {
  let store = MarkdownStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
  func note(video: Bool = false) -> Note {
    var n = Note(body: "笔记")
    n.meta.sourceApp = "Chrome"
    n.meta.sourceStatus = .captured
    n.meta.sourceUrl = "https://example.com/"
    n.meta.videoId = video ? "abc" : nil
    return n
  }
  @MainActor @Test func protocolAndDraft() async throws {
    let target = SnapshotTarget("p", .init(windowId: 1, tabId: 2, documentId: "d",
      sampledAtMs: 0, focused: true), "https://example.com/", nil)
    let bridge = BridgeCoordinator()
    var sent = 0
    let id = UUID()
    func packet(_ m: Packet.Message) -> Packet { Packet(requestId: "test", profileId: "p", message: m) }
    bridge.receive(packet(.hello), from: id) { if case .snapshot = $0.message { sent += 1 } }
    let draft = await bridge.snapshot(saved: note(), target: target)
    #expect(draft == nil && sent == 0)
    func roundTrip(_ message: Packet.Message) throws -> Packet.Message {
      try JSONDecoder().decode(Packet.self, from: JSONEncoder().encode(packet(message))).message
    }
    guard case .snapshot(let t) = try roundTrip(.snapshot(target)),
      case .snapshotResult(let r) = try roundTrip(.snapshotResult(.init(markdown: "正文")))
    else { Issue.record("协议错误"); return }
    #expect(t == target && r.markdown == "正文")
  }
  @Test func paths() throws {
    for path in ["../a.md","snapshots/../a.md","/snapshots/20261222-120000-12345678.md",
      "snapshots/%2e%2e/a.jpg","snapshots/20261222-120000-12345678.app"] {
      #expect(!MarkdownStore.validPath(path))
    }
    try store.prepare()
    try FileManager.default.createSymbolicLink(at: store.root.appending(path: "snapshots"),
      withDestinationURL: store.root.appending(path: "assets"))
    let n = try store.save(note())
    #expect(throws: (any Error).self) { try store.attach(.init(markdown: "正文"), to: n, originalURL: "url") }
  }
  @Test func articleAndUndo() throws {
    let saved = try store.save(note())
    let page = PageSnapshot(markdown: "正文")
    let updated = try #require(try store.attach(page, to: saved, originalURL: "https://example.com/"))
    let url = try #require(store.snapshotURL(updated))
    #expect(url.pathExtension == "md")
    #expect(try String(contentsOf: url, encoding: .utf8).contains("正文"))
    try verify(updated)
    try store.delete(saved)
    #expect(try store.recent(1).isEmpty)
    let next = try store.save(note())
    try store.delete(next)
    #expect(throws: StoreError.conflict) { try store.attach(page, to: next, originalURL: "url") }
    #expect(try store.recent(1).isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path).count == 1)
  }
  @Test func jpeg() throws {
    let saved = try store.save(note(video: true))
    let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
      bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0))
    let bytes = try #require(bitmap.representation(using: .jpeg, properties: [:]))
    let updated = try #require(try store.attach(.init(jpeg: bytes.base64EncodedString()), to: saved, originalURL: "url"))
    let url = try #require(store.snapshotURL(updated))
    #expect(url.pathExtension == "jpg")
    #expect(try Data(contentsOf: url) == bytes)
    try verify(updated)
  }
  func verify(_ n: Note) throws {
    let file = try #require(n.month)
    let path = try #require(n.meta.snapshot)
    let text = try String(contentsOf: store.root.appending(path: file), encoding: .utf8)
    #expect(text.contains("\"snapshot\":\"\(path)\""))
    #expect(text.contains("\n- 快照：[离线快照](\(path))"))
    #expect(try store.recent(1).first == n)
  }
}
