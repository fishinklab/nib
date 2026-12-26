import Foundation
import Testing
@testable import NibApp

struct RC3Tests {
  typealias Collector = FallbackContextCollector

  @Test func browserFallback() {
    for bundle in Collector.browsers {
      var base = Metadata()
      base.bind(nil)
      let result = Collector.collect(base, bundle: bundle, trusted: { false }, tab: { id in
        #expect(id == bundle)
        return .init(title: "网页", document: "https://example.org/a")
      }) {
        Issue.record("未授权时不应查询 AX")
        return .init()
      }
      #expect(result.sourceUrl == "https://example.org/a" && result.title == "网页")
      #expect(result.sourceStatus == .captured && !result.allowBackfill)
    }
  }

  @Test func browserTabPriority() {
    let result = Collector.collect(Metadata(), bundle: "com.google.Chrome", trusted: { true },
      tab: { _ in .init(title: "标签", document: "http://example.org") }) {
      .init(title: "页面", document: "http://example.org", selection: "  选中内容\n")
    }
    #expect(result.title == "标签")
    #expect(result.quote == "选中内容" && result.sourceStatus == .captured)
    let invalid = Collector.collect(Metadata(), bundle: "com.google.Chrome", trusted: { true },
      tab: { _ in .init(document: "https://user:secret@localhost") }) { .init() }
    #expect(invalid.sourceUrl == nil && invalid.allowBackfill)
  }

  @Test func selectionAndDocument() {
    let text = String(repeating: "好", count: 805)
    let result = Collector.collect(Metadata(), bundle: "com.apple.Preview", trusted: { true }) {
      .init(document: "file:///private/tmp/My%20Book.pdf", selection: "\n " + text + " ")
    }
    #expect(result.title == "My Book.pdf" && result.sourceUrl == nil)
    #expect(result.quote == String(text.prefix(800)))
  }

  @Test func sensitiveSelection() {
    for id in ["com.tencent.xinWeChat", "com.apple.mail", "com.1password.1password", "com.apple.keychainaccess"] {
      let result = Collector.collect(Metadata(), bundle: id, trusted: { true }) {
        Issue.record("敏感应用禁止访问")
        return .init(selection: "私密")
      }
      #expect(result.quote == nil)
    }
  }

  @Test func legacyMarkdown() throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let store = MarkdownStore(root: root)
    var note = Note(body: "原文")
    note.meta.sourceApp = "ChatGPT"
    #expect(note.meta.suffix == "\n\n- 来源：ChatGPT")
    let saved = try store.save(note)
    let file = root.appending(path: try #require(saved.month))
    let old = try String(contentsOf: file, encoding: .utf8)
      .replacingOccurrences(of: "- 来源：ChatGPT", with: "- 来源：ChatGPT（`ChatGPT`）")
    try old.write(to: file, atomically: true, encoding: .utf8)
    #expect(try store.recent(1).first?.body == "原文")
    note.meta.title = "ChatGPT"
    #expect(note.meta.displayLabel == "ChatGPT" && note.meta.suffix == "\n\n- 来源：ChatGPT")
  }

  // 静态核对调用顺序，避免测试程序激活窗口干扰正在使用的桌面。
  @Test func focusActivationOrder() throws {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/NibApp/App.swift")
    var source = try String(contentsOf: file, encoding: .utf8)[...]
    for step in ["func open(", "previousApp = front", "func present(", "mount()",
      "panel.contentView?.layoutSubtreeIfNeeded()", "NSApp.activate(ignoringOtherApps: true)",
      "panel.orderFrontRegardless()", "panel.makeKeyAndOrderFront(nil)", "panel.makeFirstResponder(input)",
      "input.setSelectedRange", "DispatchQueue.main.async", "self.panel.isVisible",
      "self.panel.makeFirstResponder(self.input)", "func close()", "panel.orderOut(nil)",
      "previousApp.activate(options: [])", "previousApp = nil"] {
      let match = try #require(source.range(of: step), "缺失或顺序错误：\(step)")
      source = source[match.upperBound...]
    }
  }
}
