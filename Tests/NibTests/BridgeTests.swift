import Foundation
import NibProtocol
import Testing

@testable import NibApp

@MainActor struct BridgeTests {
  let bridge = BridgeCoordinator()
  let first = UUID(), second = UUID()
  var now: Int64 { Int64(Date.now.timeIntervalSince1970 * 1000) }
  func event(_ focused: Bool = true, doc: String = "document") -> FocusEvent {
    .init(windowId: 1, tabId: 2, documentId: doc, sampledAtMs: now, focused: focused)
  }
  func packet(_ id: UUID, _ message: Packet.Message, _ request: String = "sync") -> Packet {
    .init(requestId: request, profileId: id.uuidString, message: message)
  }
  func attach(_ id: UUID, _ focused: Bool, _ send: @escaping (Packet) -> Void) {
    bridge.receive(packet(id, .hello), from: id) { if case .capture = $0.message { send($0) } }
    bridge.receive(packet(id, .focus(event(focused))), from: id, send: send)
  }
  func answer(_ request: Packet, doc: String = "document") -> Packet {
    var data = SourcePayload()
    data.canonicalUrl = "https://www.douyin.com/video/789#nibtime=65.5"
    data.awemeId = "789"
    data.positionSec = 65.5
    data.author = "作者"
    data.title = "作品"
    data.quote = "甲\n乙\n丙"
    return packet(
      first, .result(.init(status: .captured, sample: event(doc: doc), source: data)),
      request.requestId)
  }
  @Test func liveCapture() throws {
    var req: Packet?
    var source: SourcePayload?
    bridge.receive(packet(first, .hello), from: first) { if case .capture = $0.message { req = $0 } }
    bridge.capture(now) { _ in }
    #expect(req == nil)
    for focus in [nil, event(doc: ""), event(false)] {
      req = nil
      source = nil
      if let focus { bridge.receive(packet(first, .focus(focus)), from: first) { _ in } }
      bridge.capture(now, chromeFrontmost: true) { source = $0.payload }
      bridge.receive(answer(try #require(req)), from: first) { _ in }
      #expect(source?.positionSec == 65.5)
    }
  }

  @Test func injectedDocumentAndFailedReply() throws {
    var req: Packet?
    var results = [Double?]()
    attach(first, true) { req = $0 }
    bridge.receive(packet(first, .focus(event(doc: ""))), from: first) { _ in }
    bridge.capture(now, chromeFrontmost: true) { results.append($0.payload?.positionSec) }
    let request = try #require(req)
    bridge.receive(packet(first, .focus(event())), from: first) { _ in }
    bridge.receive(answer(request), from: first) { _ in }
    bridge.capture(now) { results.append($0.payload?.positionSec) }
    let retry = try #require(req)
    bridge.receive(packet(first, .result(.init(status: .failed, sample: event(), source: nil)),
      retry.requestId), from: first) { _ in }
    bridge.receive(answer(retry), from: first) { _ in }
    #expect(results == [65.5, nil])
  }

  @Test func ambiguous() {
    var count = 0
    for flags in [(false, false), (true, true)] {
      attach(first, flags.0) { _ in Issue.record("误发") }
      attach(second, flags.1) { _ in Issue.record("误发") }
      bridge.capture(now, chromeFrontmost: true) { s in
        #expect(s.payload == nil)
        count += 1
      }
    }
    #expect(count == 2)
  }
  @Test func timeoutAndLateReply() async throws {
    var req: Packet?
    var calls = 0
    attach(first, true) { req = $0 }
    let start = ContinuousClock.now
    bridge.capture(now) { s in
      #expect(s.payload == nil)
      calls += 1
      #expect(start.duration(to: .now) >= .milliseconds(248))
    }
    // 并行的 AppKit 测试会短暂占用主线程，等回调本身，避免两个延迟任务争抢。
    for _ in 0..<100 where calls == 0 { try await Task.sleep(for: .milliseconds(10)) }
    #expect(calls == 1)
    bridge.receive(answer(try #require(req)), from: first) { _ in }
    #expect(calls == 1)
  }
  @Test func wrongDocumentAndFocusChange() throws {
    var req: Packet?
    var calls = 0
    attach(first, true) { req = $0 }
    bridge.capture(now) { s in
      #expect(s.payload == nil)
      calls += 1
    }
    bridge.receive(answer(try #require(req), doc: "other"), from: first) { _ in }
    bridge.capture(now) { s in
      #expect(s.payload == nil)
      calls += 1
    }
    attach(second, true) { _ in }
    #expect(calls == 2)
  }
  @Test func binding() throws {
    var n = Note()
    attach(second, false) { _ in Issue.record("后台误抓") }
    attach(first, true) { request in bridge.receive(answer(request), from: first) { _ in } }
    bridge.capture(now) { n.meta.bind($0.payload) }
    #expect(n.meta.time == "▶ 01:05")
    #expect(n.meta.label == "www.douyin.com · 作品 · 作者")
    #expect(n.meta.displayLabel == "抖音 · @作者")
    #expect(!n.meta.allowBackfill)
    #expect(try n.render().contains("> 甲\n> 乙\n> 丙"))
    n.meta.sourceStatus = .removed
    n.meta.normalize()
    #expect(n.meta.author == nil && n.meta.originalUrl == nil)
    var m = Metadata()
    m.bind(nil)
    #expect(m.allowBackfill && m.sourceStatus == .failed)
  }
  @Test func realHost() async throws {
    let dir = URL(filePath: ProcessInfo.processInfo.environment["NIB_TEST_DIR"] ?? "/tmp").appending(path: "nib-" + UUID().uuidString)
    let path = dir.appending(path: "bridge.sock").path
    var initial: Listener? = try Listener(path)
    let attrs = try FileManager.default.attributesOfItem(atPath: path)
    #expect(attrs[.posixPermissions] as? Int == 0o600)
    #expect(throws: (any Error).self) { try bridge.listen(path: path) }
    let host = Process()
    let input = Pipe()
    let output = Pipe()
    host.executableURL = URL(filePath: ".build/debug/NibHost")
    host.environment = ["NIB_TEST_SOCKET": path]
    host.standardInput = input
    host.standardOutput = output
    try host.run()
    defer { if host.isRunning { host.terminate() } }
    func send(_ p: Packet) throws {
      let bytes = try JSONEncoder().encode(p)
      #expect(Wire.sendFrame(bytes, input.fileHandleForWriting.fileDescriptor))
    }
    func read() async throws -> Packet {
      var f = pollfd(
        fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
      for _ in 0..<300 where poll(&f, 1, 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
      guard poll(&f, 1, 0) > 0, let d = Wire.readFrame(f.fd) else {
        throw POSIXError(.ETIMEDOUT)
      }
      return try JSONDecoder().decode(Packet.self, from: d)
    }
    try send(packet(first, .hello))
    // 首次连接模拟 App 退出，验证同一 Host 能在新 App 上重新握手。
    var server = pollfd(fd: try #require(initial?.fd), events: Int16(POLLIN), revents: 0)
    try #require(poll(&server, 1, 3000) > 0)
    let client = accept(server.fd, nil, nil)
    try #require(client >= 0)
    try #require(Wire.readFrame(client) != nil)
    initial = nil
    close(client)
    let listener = try bridge.listen(path: path)
    defer { withExtendedLifetime(listener) {} }
    guard case .hello = try await read().message else {
      Issue.record("握手失败")
      return
    }
    try send(packet(first, .focus(event())))
    try await Task.sleep(for: .milliseconds(30))
    var result: SourcePayload?
    bridge.capture(now) { result = $0.payload }
    let request = try await read()
    guard case .capture = request.message else {
      Issue.record("缺少请求")
      return
    }
    try send(answer(request))
    try await Task.sleep(for: .milliseconds(50))
    #expect(result?.awemeId == "789")
    try input.fileHandleForWriting.close()
    for _ in 0..<100 where host.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(!host.isRunning)
    if !host.isRunning { #expect(host.terminationStatus == 0) }
  }
}

extension BridgeTests {
  @Test func reloadBroadcast() throws {
    var sent = [Packet]()
    for id in [first, second] {
      bridge.receive(packet(id, .hello), from: id) { if case .reload = $0.message { sent.append($0) } }
    }
    let data = Data(#"{"v":1,"requestId":"rc5","profileId":"","message":{"reload":{}}}"#.utf8)
    let control = try JSONDecoder().decode(Packet.self, from: data)
    bridge.receive(control, from: first) { _ in Issue.record("扩展不能广播") }
    #expect(sent.isEmpty)
    bridge.receive(control, from: UUID()) { response in
      if case .reload = response.message {} else { Issue.record("未确认") }
    }
    #expect(sent.count == 2)
    #expect(Set(sent.map(\.profileId)) == [first.uuidString, second.uuidString])
    for message in sent {
      let encoded = try JSONEncoder().encode(message)
      let decoded = try JSONDecoder().decode(Packet.self, from: encoded)
      #expect(decoded.requestId == "rc5")
      if case .reload = decoded.message {} else { Issue.record("刷新帧未往返") }
    }
    bridge.disconnect(first)
    bridge.disconnect(second)
    bridge.receive(control, from: UUID()) { response in
      if case .error = response.message {} else { Issue.record("空连接不应报成功") }
    }
  }

  @Test func dragTargets() {
    let bounds = CGRect(x: 0, y: 0, width: 620, height: 132)
    let excluded = [CGRect(x: 20, y: 54, width: 580, height: 60),
                    CGRect(x: 530, y: 8, width: 72, height: 24)]
    func drag(_ x: CGFloat, _ y: CGFloat) -> Bool {
      DragRegion.allows(CGPoint(x: x, y: y), bounds: bounds, exclusions: excluded)
    }
    #expect(!drag(300, 75))
    #expect(!drag(550, 18))
    #expect(drag(310, 20))
    #expect(drag(310, 122))
    #expect(drag(8, 75))
    #expect(drag(612, 75))
    #expect(!drag(-1, 20))
  }
}

extension BridgeTests {
  @Test func identicalFocusWhileCapturing() throws {
    var request: Packet?
    var received: SourcePayload?
    attach(first, true) { request = $0 }
    bridge.capture(now) { received = $0.payload }
    bridge.receive(packet(first, .focus(event())), from: first) { _ in }
    bridge.receive(answer(try #require(request)), from: first) { _ in }
    #expect(received?.positionSec == 65.5)
    let status = bridge.status
    #expect(status.connected == 1 && status.profiles.first?.lastCapture?.timed == true)
    let encoded = String(decoding: try JSONEncoder().encode(status), as: UTF8.self)
    #expect(!encoded.contains("douyin") && !encoded.contains("作者") && !encoded.contains("documentId"))
  }

  @Test func extensionFailureAndControlFrames() throws {
    let data = Data(#"{"v":1,"requestId":"req","profileId":"p","message":{"error":{"_0":"hidden"}}}"#.utf8)
    let error = try JSONDecoder().decode(Packet.self, from: data)
    guard case .error(let reason) = error.message else { Issue.record("错误帧解码"); return }
    #expect(reason == "hidden")
    #expect(BridgeLog.reason("https://example.org/private") == "extension_error")
    var request: Packet?
    attach(first, true) { request = $0 }
    bridge.capture(now) { #expect($0.payload == nil) }
    bridge.receive(packet(first, .error(reason), try #require(request).requestId), from: first) { _ in }
    #expect(bridge.status.lastCapture?.reason == "hidden")
    let status = Packet(requestId: "read", profileId: "", message: .status)
    bridge.receive(status, from: first) { _ in Issue.record("扩展不能查询其他资料") }
    bridge.receive(status, from: UUID()) { packet in
      guard case .statusResult(let value) = packet.message else { Issue.record("未返回状态"); return }
      #expect(value.connected == 1 && value.profiles.first?.focused == true)
    }
  }
}

extension BridgeTests {
  @Test func rollingLog() async throws {
    let dir = URL(filePath: ProcessInfo.processInfo.environment["NIB_TEST_DIR"] ?? "/tmp").appending(path: "nib-log-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700])
    let file = dir.appending(path: "bridge.log")
    try String(repeating: "old\n", count: 16384).write(to: file, atomically: true, encoding: .utf8)
    let log = BridgeLog(url: file)
    log.write("hello")
    for _ in 0..<100 {
      let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
      if lines.last?.hasSuffix(" hello") == true {
        #expect(lines.count == 1)
        return
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("日志未写入")
  }
}

extension BridgeTests {
  @Test func onlyDisconnectedMayFallback() {
    var note = Note()
    var calls = 0
    func apply(_ result: BridgeOutcome) {
      result.apply(to: &note, target: nil) { _ in calls += 1 }
    }
    bridge.capture(now, done: apply)
    #expect(calls == 1)
    attach(first, true) { _ in }
    attach(second, true) { _ in }
    bridge.capture(now, chromeFrontmost: true, done: apply)
    #expect(calls == 1 && note.meta.sourceStatus == .failed && note.meta.allowBackfill)
  }
}
