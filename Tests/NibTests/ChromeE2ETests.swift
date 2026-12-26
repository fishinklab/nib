import Foundation
import NibProtocol
import Testing
@testable import NibApp

@MainActor struct ChromeE2ETests {
  // 只在冒烟脚本中运行。触发器只存在于测试进程，不给生产 Socket 增加远程采集能力。
  @Test(.enabled(if: ProcessInfo.processInfo.environment["NIB_E2E_HOST"] != nil))
  func chromeEndToEnd() async throws {
    let dir = URL(filePath: ProcessInfo.processInfo.environment["NIB_TEST_DIR"] ?? "/tmp").appending(path: "nib-e2e-profile-" + UUID().uuidString)
    let path = dir.appending(path: "bridge.sock").path
    let bridge = BridgeCoordinator()
    let listener = try bridge.listen(path: path)
    defer { withExtendedLifetime(listener) {} }
    let store = MarkdownStore(root: dir.appending(path: "notes"))
    let node = Process(), input = Pipe(), output = Pipe()
    node.executableURL = URL(filePath: "/usr/bin/env")
    node.arguments = ["node", "Tests/Chrome/e2e.mjs", dir.path]
    node.standardInput = input
    node.standardOutput = output
    try node.run()
    defer { if node.isRunning { node.terminate() } }
    var captures = 0
    var deferred: (Note, SnapshotTarget)?
    for try await command in output.fileHandleForReading.bytes.lines {
      if command == "switched", let (saved, target) = deferred {
        let result = await bridge.snapshot(saved: saved, target: target)
        #expect(result == nil)
        #expect(try store.recent(1).first?.meta.snapshot == nil)
        try input.fileHandleForWriting.write(contentsOf: Data("discarded\n".utf8))
        continue
      }
      try #require(["capture", "article", "defer", "reject"].contains(command))
      if captures == 0 {
        // 冷启动时 Native Messaging Host 的签名核验可能晚于网页初始化。
        let deadline = ContinuousClock.now + .seconds(5)
        while bridge.status.connected == 0 && ContinuousClock.now < deadline {
          try await Task.sleep(for: .milliseconds(25))
        }
        try #require(bridge.status.connected == 1)
      }
      var note = Note()
      let source = await withCheckedContinuation { continuation in
        bridge.capture(note.meta.triggeredAtMs, chromeFrontmost: true) { continuation.resume(returning: $0.payload) }
      }
      if command == "reject" {
        #expect(source == nil)
        try input.fileHandleForWriting.write(contentsOf: Data("rejected\n".utf8))
        continue
      }
      note.meta.bind(source)
      note.body = "端到端验收"
      try store.save(note)
      let saved = try #require(store.recent(1).first)
      #expect(saved.meta == note.meta)
      #expect(source?.sourceApp == "Chrome")
      let target = try #require(bridge.capturedTarget)
      if command == "defer" {
        deferred = (saved, target)
        try input.fileHandleForWriting.write(contentsOf: Data("saved\n".utf8))
        continue
      }
      if command != "article" { #expect(saved.meta.time?.hasPrefix("▶ ") == true) }
      let result = await bridge.snapshot(saved: saved, target: target)
      let page = try #require(result)
      let updated = try #require(try store.attach(page, to: saved, originalURL: target.sourceUrl))
      #expect(try store.recent(1).first == updated)
      #expect(bridge.status.lastCapture?.status == "captured")
      let data = try JSONEncoder().encode(updated.meta)
      try input.fileHandleForWriting.write(contentsOf: data + Data([10]))
      captures += 1
    }
    node.waitUntilExit()
    #expect(node.terminationStatus == 0)
    #expect(captures > 0)
  }
}
