import Foundation
import NibProtocol
import Testing

@testable import NibApp

struct Tests {
  let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
  var store: MarkdownStore { MarkdownStore(root: root) }
  @Test func validateMarkers() throws {
    let note = try store.save(Note(body: "旧记录"))
    let file = root.appending(path: try #require(note.month))
    let raw = try String(contentsOf: file, encoding: .utf8)
    #expect(raw.hasPrefix("<!-- nib:") || raw.contains("\n<!-- nib:"))
    let other = try store.save(Note(body: "新记录"))
    var old = try #require(store.today().first { $0.id == note.id })
    old.body += "补一句"
    let edit = try store.mutate(old, false)
    #expect(edit.previous?.body == "旧记录")
    #expect(try store.today().map(\.id) == [other.id, note.id])
    try raw.replacingOccurrences(of: "/nib:", with: "/invalid:").write(to: file, atomically: true, encoding: .utf8)
    #expect(throws: StoreError.damaged) { try store.today() }
  }
  @Test func lifecycle() throws {
    var n = Note(body: "第一句\n\n> 正文")
    n.meta.sourceApp = "Chrome"
    n.meta.sourceUrl = "https://example.org/"
    n.meta.title = "示例"
    n.meta.quote = "引文\n第二行"
    n.meta.positionSec = 252.4
    n.meta.videoId = "123"
    n.meta.asset = "a.png"
    n.meta.sourceStatus = .captured
    var saved = try store.save(n)
    #expect(!saved.meta.allowBackfill)
    #expect(saved.meta.time == "▶ 04:12")
    #expect(try store.today() == [saved])
    let second = try store.save(Note(body: "另一条"))
    saved.body += "\n补一句"
    let change = try store.mutate(saved, false)
    #expect(change.previous?.body == n.body)
    var edited = try #require(change.saved)
    edited.body = "改写"
    edited = try store.save(edited)
    #expect(try store.recent(1) == [second])
    try store.delete(second)
    #expect(try store.today() == [edited])
    try store.delete(edited)
    #expect(try store.today().isEmpty)
  }
  @Test func removed() throws {
    var n = Note(body: "隐私")
    n.meta.sourceStatus = .removed
    n.meta.sourceApp = "Chrome"
    n.meta.quote = "敏感"
    n = try store.save(n)
    #expect(!n.meta.allowBackfill && n.meta.quote == nil && n.meta.sourceApp == nil)
    n.meta.sourceStatus = .failed
    n.meta.allowBackfill = true
    let updated = try store.save(n)
    #expect(updated.meta.sourceStatus == .removed && !updated.meta.allowBackfill)
    let failed = try store.save(Note(body: "无来源"))
    #expect(failed.meta.allowBackfill)
  }
  @Test func externalChange() throws {
    var n = try store.save(Note(body: "原文"))
    let file = root.appending(path: try #require(n.month))
    let raw = try String(contentsOf: file, encoding: .utf8).replacingOccurrences(
      of: "原文", with: "外部修改")
    try raw.write(to: file, atomically: true, encoding: .utf8)
    n.body = "冲突"
    #expect(throws: StoreError.conflict) { try store.save(n) }
    #expect(throws: StoreError.conflict) { try store.delete(n) }
    #expect(try String(contentsOf: file, encoding: .utf8) == raw)
  }
  @Test func damaged() throws {
    let n = try store.save(Note(body: "测试"))
    let file = root.appending(path: try #require(n.month))
    let raw = try String(contentsOf: file, encoding: .utf8)
    for bad in [
      raw + raw, raw.replacingOccurrences(of: "/nib:", with: "/x:"),
      raw.replacingOccurrences(of: "/nib:", with: "/nib:0"),
      raw.replacingOccurrences(of: "<!-- nib:", with: "<!-- bad:"),
    ] {
      try bad.write(to: file, atomically: true, encoding: .utf8)
      #expect(throws: StoreError.damaged) { try store.save(Note(body: "拒绝")) }
      #expect(try String(contentsOf: file, encoding: .utf8) == bad)
    }
  }
  @Test func concurrent() async throws {
    let s = store
    try await withThrowingTaskGroup(of: Void.self) { group in
      for i in 0..<32 { group.addTask { try s.save(Note(body: String(i))) } }
      try await group.waitForAll()
    }
    #expect(try Set(s.today().map(\.body)).count == 32)
  }
  @Test func drafts() throws {
    let file = root.appending(path: "d.json")
    var d = try Drafts(file: file)
    let a = Note(body: "草稿")
    let b = Note(body: "补一句")
    try d.put(a)
    try d.put(b)
    d = try Drafts(file: file)
    #expect(d.notes == [b, a])
    var updated = a
    updated.body += "续写"
    try d.put(updated)
    #expect(try Drafts(file: file).notes == [updated, b])
    try d.put(a)
    try d.put(b, clear: true)
    #expect(try Drafts(file: file).notes == [a])
    var empty = a
    empty.body = ""
    try d.put(empty)
    #expect(try Drafts(file: file).notes.isEmpty)
  }
  @Test func freshAndResume() throws {
    var drafts = try Drafts(file: root.appending(path: "drafts.json"))
    let a = EditorSession(nil, source: "A").note
    var draft = a
    draft.body = "未确认"
    try drafts.put(draft)
    let b = EditorSession(nil, source: "B")
    #expect(b.note.id != draft.id && b.note.body.isEmpty && b.note.meta.sourceApp == "B")
    #expect(b.baseline == nil && drafts.notes == [draft])
    let resumed = EditorSession(drafts.notes.first, resume: true)
    #expect(resumed.note == draft && resumed.baseline == nil)
    let saved = try store.save(resumed.note)
    try drafts.put(resumed.note, clear: true)
    #expect(try Drafts(file: drafts.file).notes.isEmpty)
    #expect(try store.today() == [saved])
  }
  @Test func unchangedAmendKeepsOtherDraft() throws {
    var drafts = try Drafts(file: root.appending(path: "drafts.json"))
    let saved = try store.save(Note(body: "已确认"))
    var edit = EditorSession(saved).note
    edit.body += "补充"
    try drafts.put(edit)
    let reopened = EditorSession(saved)
    try drafts.put(reopened.note, clear: reopened.note == reopened.baseline)
    #expect(drafts.notes == [edit])
    #expect(try store.today() == [saved])
    try drafts.put(edit, clear: true)
    #expect(try Drafts(file: drafts.file).notes.isEmpty)
    #expect(try store.today() == [saved])
  }
  @Test func tabHeights() {
    let drafts = [Note(), Note()]
    for tab in [DrawerTab.today, .drafts] {
      #expect(DrawerLayout.height(for: tab.rows(today: [], drafts: []).count) == 200)
      let count = tab.rows(today: [Note()], drafts: drafts).count
      #expect(DrawerLayout.height(for: count) == (tab == .today ? 210 : 322))
    }
  }
  @Test func keys() {
    for code: UInt16 in [36, 76, 53, 51, 117] {
      #expect(Key.action(code, [], marked: true) == .native)
    }
    #expect(Key.action(36, [], marked: false) == .save)
    #expect(Key.action(36, .shift, marked: false) == .newline)
    #expect(Key.action(53, [], marked: false) == .hide)
    #expect(Key.action(51, .command, marked: false) == .remove)
    #expect(Key.action(117, .command, marked: false) == .clear)
  }
  @Test func protocolRoundTrip() throws {
    let focus = FocusEvent(
      windowId: 7, tabId: 8, documentId: "doc", sampledAtMs: 100, focused: true)
    var payload = SourcePayload()
    payload.awemeId = "789"
    payload.positionSec = 252.4
    payload.quote = "句子"
    payload.canonicalUrl = "https://example.com"
    let messages: [BridgeEnvelope.Message] = [
      .focus(focus), .capture(.init(triggeredAtMs: 101, target: focus)),
      .result(.init(status: .captured, sample: focus, source: payload)),
    ]
    let enc = JSONEncoder()
    enc.outputFormatting = .sortedKeys
    for m in messages {
      let data = try enc.encode(BridgeEnvelope(requestId: "id", profileId: "p", message: m))
      let decoded = try JSONDecoder().decode(BridgeEnvelope.self, from: data)
      #expect(decoded.v == 1)
      #expect(try enc.encode(decoded) == data)
    }
  }
}
