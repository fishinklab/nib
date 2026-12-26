import Foundation
import NibProtocol

enum BridgeOutcome {
  case captured(SourcePayload), unavailable, rejected
  var payload: SourcePayload? {
    if case .captured(let value) = self { return value }
    return nil
  }
  func apply(to note: inout Note, target: SnapshotTarget?, fallback: (Note) -> Void) {
    note.meta.bind(payload)
    note.captureTarget = payload == nil ? nil : target
    if case .unavailable = self { fallback(note) }
  }
}

typealias Packet = BridgeEnvelope
@MainActor final class BridgeCoordinator {
  struct Peer {
    let profile: String
    let version: String?
    var lastCapture: BridgeStatus.Capture?
    var focus: FocusEvent?
    let send: (Packet) -> Void
  }
  struct Pending {
    let peer: UUID, request: Packet, deadline: ContinuousClock.Instant
    let done: (BridgeOutcome) -> Void
  }
  private var log: BridgeLog?
  private var lastCapture: BridgeStatus.Capture?
  private var startedAt: Int64 = 0
  private var peers = [UUID: Peer]()
  private var pending: Pending?
  private(set) var capturedTarget: SnapshotTarget?
  func takeTarget() -> SnapshotTarget? {
    defer { capturedTarget = nil }
    return capturedTarget
  }
  func cancelSnapshot(_ noteID: UUID) {
    for (key, wait) in snapshots where wait.noteID == noteID {
      snapshots.removeValue(forKey: key)?.resume.resume(returning: nil)
    }
  }
  private struct Waiting {
    let noteID: UUID
    let peer: UUID, deadline: ContinuousClock.Instant
    let resume: CheckedContinuation<PageSnapshot?, Never>
  }
  private var snapshots = [String: Waiting]()

  func snapshot(saved: Note, target: SnapshotTarget?) async -> PageSnapshot? {
    guard !Task.isCancelled, saved.revision != nil, saved.month != nil, saved.meta.snapshot == nil,
      saved.meta.sourceStatus == .captured, saved.meta.sourceApp == "Chrome",
      let target, saved.meta.videoId == target.videoId,
      let (id, peer) = peers.first(where: { $0.value.profile == target.profileId }),
      peers.values.filter({ $0.profile == target.profileId }).count == 1
    else { return nil }
    let key = UUID().uuidString
    let deadline = ContinuousClock.now + .seconds(3)
    return await withCheckedContinuation { resume in
      snapshots[key] = Waiting(noteID: saved.id, peer: id, deadline: deadline, resume: resume)
      Task {
        try? await Task.sleep(until: deadline, clock: .continuous)
        snapshots.removeValue(forKey: key)?.resume.resume(returning: nil)
      }
      peer.send(Packet(requestId: key, profileId: peer.profile, message: .snapshot(target)))
    }
  }
  private var unique: UUID? {
    let list = peers.filter { $0.value.focus?.focused == true }
    guard list.count == 1, let (id, p) = list.first,
      peers.values.filter({ $0.profile == p.profile }).count == 1
    else { return nil }
    return id
  }
  func disconnect(_ id: UUID) {
    if peers[id] != nil { log?.write("peer disconnected id=\(id.uuidString.prefix(8))") }
    peers[id] = nil
    if pending?.peer == id { miss("扩展断开连接") }
  }
  private func record(_ source: SourcePayload?, _ reason: String?) {
    let now = Int64(Date.now.timeIntervalSince1970 * 1000)
    let result = BridgeStatus.Capture(source == nil ? "failed" : "captured",
      now - startedAt, now, source?.positionSec != nil, reason)
    lastCapture = result
    if let id = pending?.peer { peers[id]?.lastCapture = result }
    let detail = reason.map { " error reason=\($0)" } ?? ""
    log?.write("capture result=\(result.status) elapsedMs=\(result.elapsedMs) timed=\(result.timed)\(detail)")
  }
  private func miss(_ reason: String) { finish(nil, reason) }

  private func finish(_ source: SourcePayload?, _ reason: String? = nil) {
    record(source, reason)
    let p = pending
    pending = nil
    p?.done(source.map(BridgeOutcome.captured) ?? .rejected)
  }

  var status: BridgeStatus {
    BridgeStatus(peers.values.map { .init($0.profile, $0.version, $0.focus, $0.lastCapture) }, lastCapture)
  }

  func capture(_ time: Int64, chromeFrontmost: Bool = false, done: @escaping (BridgeOutcome) -> Void) {
    capturedTarget = nil
    if pending != nil { miss("新请求取代旧请求") }
    startedAt = Int64(Date.now.timeIntervalSince1970 * 1000)
    log?.write("capture start connected=\(peers.count) chromeFrontmost=\(chromeFrontmost)")
    let age = Int64(Date.now.timeIntervalSince1970 * 1000) - time
    let single = chromeFrontmost && peers.count == 1
    guard (0..<250).contains(age) else {
      record(nil, "触发时间超出窗口")
      done(.rejected)
      return
    }
    guard let id = unique ?? (single ? peers.keys.first : nil),
      let p = peers[id] else {
      record(nil, peers.isEmpty ? "无连接" : "无唯一焦点或多 Profile 冲突")
      done(peers.isEmpty ? .unavailable : .rejected)
      return
    }
    // 未收到焦点快照时只允许唯一连接现场核验，已知的窗口与标签仍须匹配。
    let focus = p.focus.flatMap { $0.focused ? $0 : nil } ??
      FocusEvent(windowId: -1, tabId: -1, documentId: "", sampledAtMs: time, focused: false)
    guard focus.sampledAtMs <= time + 5,
      single || (focus.windowId >= 0 && focus.tabId >= 0 && !focus.documentId.isEmpty)
    else {
      record(nil, "焦点快照无效")
      done(.rejected)
      return
    }
    let req = Packet(
      requestId: UUID().uuidString, profileId: p.profile,
      message: .capture(.init(triggeredAtMs: time, target: focus)))
    let end = ContinuousClock.now + .milliseconds(250 - age)
    pending = Pending(peer: id, request: req, deadline: end, done: done)
    Task {
      try? await Task.sleep(until: end, clock: .continuous)
      if pending?.request.requestId == req.requestId { miss("超时") }
    }
    p.send(req)
  }
  func receive(_ m: Packet, from id: UUID, send: @escaping (Packet) -> Void) {
    guard m.v == 1 else { return }
    // 只接受独立的本机控制连接，扩展必须用非空 profile 握手。
    if case .status = m.message, m.profileId.isEmpty, peers[id] == nil {
      send(Packet(requestId: m.requestId, profileId: "", message: .statusResult(status)))
      return
    }
    if case .reload = m.message, m.profileId.isEmpty, peers[id] == nil {
      for peer in peers.values {
        peer.send(Packet(requestId: m.requestId, profileId: peer.profile, message: .reload))
      }
      send(Packet(requestId: m.requestId, profileId: "",
        message: peers.isEmpty ? .error("没有已连接的扩展") : .reload))
      return
    }
    guard !m.profileId.isEmpty else { return }
    if case .hello = m.message {
      disconnect(id)
      let version = m.extensionVersion.flatMap { value in
        value.count <= 24 && value.allSatisfy({ $0.isNumber || $0 == "." }) ? value : nil
      }
      peers[id] = Peer(profile: m.profileId, version: version, send: send)
      log?.write("hello id=\(id.uuidString.prefix(8)) version=\(version ?? "legacy")")
      send(m)
      if let p = pending, case .capture(let c) = p.request.message,
        unique != p.peer || c.target.documentId.isEmpty { miss("连接变化") }
      return
    }
    guard peers[id]?.profile == m.profileId else { return }
    if case .snapshotResult(let page) = m.message, let wait = snapshots[m.requestId], wait.peer == id {
      snapshots[m.requestId] = nil
      wait.resume.resume(returning: ContinuousClock.now < wait.deadline &&
        (page.markdown != nil || page.jpeg != nil) ? page : nil)
      return
    }
    if case .error(let code) = m.message {
      let reason = BridgeLog.reason(code)
      if pending?.peer == id && pending?.request.requestId == m.requestId { miss(reason) }
      else { log?.write("error reason=\(reason)") }
      return
    }
    if case .focus(let f) = m.message {
      log?.write("focus id=\(id.uuidString.prefix(8)) focused=\(f.focused) documentReady=\(!f.documentId.isEmpty)")
      peers[id]?.focus = f
      if let p = pending, case .capture(let c) = p.request.message {
        if unique != p.peer || (p.peer == id && !Self.matches(c.target, f)) { miss("焦点变化") }
      }
      return
    }
    guard let p = pending, p.peer == id, p.request.requestId == m.requestId,
      case .capture(let c) = p.request.message, case .result(let r) = m.message
    else { return }
    let s = r.sample
    let live = c.target.documentId.isEmpty && peers.count == 1
    guard ContinuousClock.now < p.deadline else { return miss("超时") }
    guard r.status == .captured else { return miss(r.reason.map(BridgeLog.reason) ?? "扩展返回 failed") }
    guard unique == id || live,
      s.focused, s.windowId >= 0, s.tabId >= 0, !s.documentId.isEmpty,
      Self.matches(c.target, s),
      !live || peers[id]?.focus.map({ !$0.focused || Self.matches($0, s) }) != false,
      s.sampledAtMs >= c.triggeredAtMs, s.sampledAtMs - c.triggeredAtMs < 250,
      let source = r.source, let url = source.canonicalUrl, let u = URL(string: url),
      ["https", "http", "file"].contains(u.scheme)
    else {
      miss("焦点、采样时间或来源校验失败")
      return
    }
    if let url = r.sourceUrl, let scheme = URL(string: url)?.scheme, ["http","https"].contains(scheme) {
      capturedTarget = SnapshotTarget(m.profileId, s, url, source.videoId ?? source.awemeId)
    }
    finish(source, r.reason.map(BridgeLog.reason))
  }

  private static func matches(_ target: FocusEvent, _ sample: FocusEvent) -> Bool {
    (target.windowId < 0 || sample.windowId == target.windowId) &&
    (target.tabId < 0 || sample.tabId == target.tabId) &&
    (target.documentId.isEmpty || sample.documentId == target.documentId)
  }

  func listen(path: String = Wire.path) throws -> Listener {
    let listener = try Listener(path)
    let logger = BridgeLog(url: URL(filePath: path).deletingLastPathComponent().appending(path: "bridge.log"))
    log = logger
    logger.write("listening")
    let fd = listener.fd
    DispatchQueue.global().async { [weak self] in
      while true {
        let client = accept(fd, nil, nil)
        if client < 0 {
          if errno == EINTR { continue }
          return
        }
        guard Wire.trusted(client) else {
          logger.write("error reason=untrusted_peer")
          close(client)
          continue
        }
        let handle = FileHandle(fileDescriptor: client, closeOnDealloc: true)
        let writer = DispatchQueue(label: "dev.fishink.nib.writer")
        let id = UUID()
        DispatchQueue.global().async { [weak self] in
          var first = true
          while let data = Wire.readFrame(handle.fileDescriptor) {
            guard let m = try? JSONDecoder().decode(Packet.self, from: data) else {
              logger.write("error reason=invalid_packet")
              break
            }
            if first && !m.profileId.isEmpty { logger.write("peer connected id=\(id.uuidString.prefix(8))") }
            first = false
            DispatchQueue.main.async { [weak self] in
              self?.receive(m, from: id) { request in
                writer.async {
                  if let bytes = try? JSONEncoder().encode(request),
                    !Wire.sendFrame(bytes, handle.fileDescriptor)
                  {
                    shutdown(handle.fileDescriptor, SHUT_RDWR)
                  }
                }
              }
            }
          }
          DispatchQueue.main.async { [weak self] in self?.disconnect(id) }
        }
      }
    }
    return listener
  }
}

final class Listener {
  let fd: Int32, lock: Int32, path: String
  init(_ path: String) throws {
    self.path = path
    let dir = URL(filePath: path).deletingLastPathComponent()
    try FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    var info = stat()
    guard lstat(dir.path, &info) == 0, info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFDIR,
      chmod(dir.path, 0o700) == 0
    else { throw POSIXError(.EACCES) }
    lock = open(path + ".lock", O_CREAT | O_RDWR | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK, 0o600)
    guard lock >= 0 else { throw POSIXError(.EADDRINUSE) }
    if lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFSOCK { unlink(path) }
    do { fd = try Wire.socketAt(path, server: true) } catch {
      close(lock)
      throw error
    }
    guard chmod(path, 0o600) == 0, Darwin.listen(fd, 16) == 0 else {
      close(fd)
      unlink(path)
      close(lock)
      throw POSIXError(.EACCES)
    }
  }
  deinit {
    shutdown(fd, SHUT_RDWR)
    close(fd)
    unlink(path)
    close(lock)
  }
}

extension Metadata {
  mutating func bind(_ source: SourcePayload?) {
    guard sourceStatus != .removed else { return }
    guard let source else {
      sourceStatus = .failed
      allowBackfill = true
      return
    }
    sourceStatus = .captured
    allowBackfill = false
    sourceApp = "Chrome"
    sourceUrl = source.canonicalUrl
    originalUrl = source.originalUrl
    title = source.title
    author = source.author
    videoId = source.videoId ?? source.awemeId
    positionSec = source.positionSec
    quote = source.quote
  }
}
