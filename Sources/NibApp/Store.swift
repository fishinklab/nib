import CryptoKit
import ImageIO
import Foundation
import NibProtocol

func stamp(_ date: Date, _ format: String) -> String {
  let f = DateFormatter()
  f.locale = Locale(identifier: "en_US_POSIX")
  f.dateFormat = format
  return f.string(from: date)
}
enum StoreError: Error { case damaged, conflict }
struct Metadata: Codable, Equatable {
  var v = 1, id = UUID(), triggeredAtMs = Int64(Date().timeIntervalSince1970 * 1000)
  var sourceStatus = SourceStatus.failed, allowBackfill = true
  var originalUrl: String?, author: String?
  var sourceApp: String?, sourceUrl: String?, videoId: String?, positionSec: Double?,
    title: String?, quote: String?, asset: String?
  var snapshot: String?
  var snapshotTitle: String?, snapshotAuthor: String?, snapshotPositionSec: Double?
  var extraAssets: [String]?
  var files: [String] {
    get { [asset].compactMap { $0 } + (extraAssets ?? []) }
    set {
      asset = newValue.first
      extraAssets = newValue.count > 1 ? Array(newValue.dropFirst()) : nil
    }
  }
  var date: Date { Date(timeIntervalSince1970: Double(triggeredAtMs) / 1000) }
  var time: String? {
    guard let t = positionSec, t >= 0, t < 1e9 else { return nil }
    return String(format: "▶ %02d:%02d", Int(t) / 60, Int(t) % 60)
  }
  var label: String {
    let name = sourceUrl.flatMap { URL(string: $0)?.host }.flatMap { $0.isEmpty ? nil : $0 } ?? sourceApp
    return [name, title == name ? nil : title, author].compactMap { $0 }.joined(separator: " · ")
  }
  var displayLabel: String {
    let name = sourceUrl.flatMap { URL(string: $0)?.host }
    if let host = name, host == "douyin.com" || host.hasSuffix(".douyin.com"), let author {
      return "抖音 · " + (author.hasPrefix("@") ? author : "@" + author)
    }
    return label
  }
  mutating func normalize() {
    allowBackfill = sourceStatus == .failed && allowBackfill
    if sourceStatus == .removed {
      snapshot = nil
      snapshotTitle = nil
      snapshotAuthor = nil
      snapshotPositionSec = nil
      originalUrl = nil
      author = nil
      sourceApp = nil
      sourceUrl = nil
      videoId = nil
      positionSec = nil
      title = nil
      quote = nil
    }
  }
  var suffix: String { suffix(legacy: false) }
  func suffix(legacy: Bool) -> String {
    var s = ""
    if let quote { s += "\n\n> " + quote.replacingOccurrences(of: "\n", with: "\n> ") }
    if let app = sourceApp {
      let showApp = legacy || (title ?? app) != app
      let info = ([showApp ? app : nil, time].compactMap { $0 }).map { "\u{60}\($0)\u{60}" }.joined(
        separator: " · ")
      let text = (title ?? app).replacingOccurrences(of: "]", with: "\\]")
      let link = sourceUrl.map { "[\(text)](\($0))" } ?? text
      s += "\n\n- 来源：\(link)"
      if !info.isEmpty { s += "（\(info)）" }
    }
    if let snapshot { s += "\n- 快照：[离线快照](\(snapshot))" }
    for asset in files { s += "\n![](assets/\(asset))" }
    return s
  }
}
struct Note: Codable, Equatable, Identifiable {
  var meta = Metadata(), body = "", revision: Data?, month: String?
  var pending: [Data]?
  var draftAssets: [UUID]?
  mutating func sanitizeSource() {
    if meta.sourceStatus == .removed {
      captureTarget = nil
      meta.normalize()
    }
  }
  mutating func removeSource() {
    meta.sourceStatus = .removed
    sanitizeSource()
  }
  // 同一条已确认记录可以有独立的未提交修改，草稿标识不进入 Markdown。
  var captureTarget: SnapshotTarget?
  var draftID: UUID?
  var draftKey: UUID { draftID ?? id }
  var hasImages: Bool { !meta.files.isEmpty || pending?.isEmpty == false }
  var id: UUID { meta.id }
  func render() throws -> String {
    let enc = JSONEncoder()
    enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let json = String(decoding: try enc.encode(meta), as: UTF8.self).replacingOccurrences(
      of: "<", with: "\\u003c"
    ).replacingOccurrences(of: ">", with: "\\u003e")
    return
      "<!-- nib:\(json) -->\n### \(stamp(meta.date,"HH:mm"))\n\n\(body)\(meta.suffix)\n<!-- /nib:\(id) -->"
  }
}
// 可变缓存只在 queue 内访问。命中时只检查文件元数据。
final class MarkdownStore: @unchecked Sendable {
  private struct Signature: Equatable {
    let seconds: Int, nanos: Int, size: Int64, inode: UInt64
    init(_ url: URL) throws {
      var info = stat()
      guard stat(url.path, &info) == 0 else { throw POSIXError(.EIO) }
      seconds = info.st_mtimespec.tv_sec
      nanos = info.st_mtimespec.tv_nsec
      size = info.st_size
      inode = info.st_ino
    }
  }
  private struct Month {
    let signature: Signature
    let blocks: [Block]
    let sorted: [Note]
    init(_ signature: Signature, _ blocks: [Block]) {
      self.signature = signature
      self.blocks = blocks
      sorted = blocks.reversed().map(\.note).sorted { $0.meta.triggeredAtMs > $1.meta.triggeredAtMs }
    }
  }
  private var cache = [String: Month]()
  private var directory: (Signature, [URL])?
  private var loads = 0
  var monthLoads: Int { Self.queue.sync { loads } }
  private func records(_ url: URL) throws -> [Note] {
    let key = url.lastPathComponent
    let signature = try Signature(url)
    if let hit = cache[key], hit.signature == signature { return hit.sorted }
    loads += 1
    let blocks = try parse(String(contentsOf: url, encoding: .utf8), key)
    guard try Signature(url) == signature else { throw StoreError.conflict }
    let entry = Month(signature, blocks)
    cache[key] = entry
    return entry.sorted
  }
  private func months() throws -> [URL] {
    if let directory, (try? Signature(root)) == directory.0 { return directory.1 }
    try prepare()
    let signature = try Signature(root)
    let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
      .filter { $0.lastPathComponent.wholeMatch(of: /[0-9]{4}-[0-9]{2}\.md/) != nil }
      .sorted { $0.path > $1.path }
    directory = (signature, files)
    return files
  }
  let root: URL
  static let queue = DispatchQueue(label: "dev.fishink.nib.store")
  init(root: URL = URL.documentsDirectory.appending(path: "Nib Inbox")) { self.root = root }
  func prepare() throws {
    try FileManager.default.createDirectory(
      at: root.appending(path: "assets"), withIntermediateDirectories: true)
  }
  private struct Block { let note: Note, range: Range<String.Index> }
  private func parse(_ s: String, _ month: String) throws -> [Block] {
    var blocks = [Block]()
    var ids = Set<UUID>()
    var start: String.Index?
    var content: String.Index?
    var meta: Metadata?
    var cursor = s.startIndex
    while cursor < s.endIndex {
      let end = s[cursor...].firstIndex(of: "\n") ?? s.endIndex
      let line = s[cursor..<end]
      let next = end == s.endIndex ? end : s.index(after: end)
      if line.hasPrefix("<!-- nib:") {
        guard start == nil, line.hasSuffix(" -->"),
          let m = try? JSONDecoder().decode(
            Metadata.self, from: Data(line.dropFirst(9).dropLast(4).utf8)), m.v == 1,
          m.snapshot.map(Self.validPath) ?? true, ids.insert(m.id).inserted
        else { throw StoreError.damaged }
        start = cursor
        meta = m
        content = next
      } else if line.hasPrefix("<!-- /nib:") {
        guard let a = start, let b = content, let m = meta,
          line.lowercased() == "<!-- /nib:\(m.id) -->".lowercased()
        else { throw StoreError.damaged }
        let inner = s[b..<cursor]
        guard let split = inner.range(of: "\n\n"), inner[..<split.lowerBound].hasPrefix("### "),
          let suffix = [m.suffix, m.suffix(legacy: true)].first(where: {
            inner[split.upperBound...].hasSuffix($0 + "\n")
          })
        else { throw StoreError.damaged }
        let body = String(inner[split.upperBound...].dropLast(suffix.count + 1))
        let range = a..<end
        blocks.append(
          Block(
            note: Note(
              meta: m, body: body, revision: Data(SHA256.hash(data: Data(s[range].utf8))),
              month: month), range: range))
        start = nil
      } else if line.contains("<!-- nib") || line.contains("<!-- /nib") {
        throw StoreError.damaged
      }
      cursor = next
    }
    guard start == nil,
      s.isEmpty || !blocks.isEmpty || s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { throw StoreError.damaged }
    return blocks
  }
  func recent(_ count: Int) throws -> [Note] {
    try Self.queue.sync {
      var result = [Note]()
      for file in try months() {
        if result.count >= count { break }
        result += try records(file)
      }
      return Array(
        result.sorted { $0.meta.triggeredAtMs > $1.meta.triggeredAtMs }.prefix(max(0, count)))
    }
  }
  func today() throws -> [Note] {
    try Self.queue.sync {
      let month = stamp(Date(), "yyyy-MM") + ".md"
      let url = root.appending(path: month)
      guard FileManager.default.fileExists(atPath: url.path) else { return [] }
      return try records(url).filter { Calendar.current.isDateInToday($0.meta.date) }
    }
  }
  @discardableResult func save(_ n: Note) throws -> Note {
    guard let saved = try mutate(n, false).saved else { throw StoreError.damaged }
    return saved
  }
  func delete(_ n: Note) throws { _ = try mutate(n, true) }
  static func validPath(_ path: String) -> Bool {
    path.wholeMatch(of: /snapshots\/[0-9]{8}-[0-9]{6}-[A-Fa-f0-9]{8}\.(md|jpg)/) != nil
  }
  func snapshotURL(_ note: Note) -> URL? {
    guard let path = note.meta.snapshot, Self.validPath(path) else { return nil }
    let url = root.appending(path: path)
    guard safeDirectory(url.deletingLastPathComponent()),
      (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
      (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false
    else { return nil }
    return url
  }
  private func safeDirectory(_ dir: URL) -> Bool {
    var info = stat()
    return lstat(dir.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
  }
  @concurrent func publish(_ page: PageSnapshot, _ saved: Note, _ originalURL: String) async throws -> Note? {
    try Task.checkCancellation()
    return try attach(page, to: saved, originalURL: originalURL)
  }
  func attach(_ page: PageSnapshot, to saved: Note, originalURL: String) throws -> Note? {
    guard saved.revision != nil, saved.meta.snapshot == nil, saved.meta.sourceStatus == .captured,
      saved.meta.sourceApp == "Chrome" else { return nil }
    let now = Date()
    let name = "snapshots/" + stamp(now,"yyyyMMdd-HHmmss") + "-" + UUID().uuidString.prefix(8)
    var n = saved
    let bytes: Data
    if let text = page.markdown, saved.meta.videoId == nil, !text.isEmpty, text.utf16.count <= 40000 {
      n.meta.snapshot = name + ".md"
      let title = saved.meta.title ?? originalURL
      bytes = Data("# \(title)\n\n原网址：\(originalURL)\n\n快照时间：\(ISO8601DateFormatter().string(from: now))\n\n\(text)\n".utf8)
      guard bytes.count < 600000 else { return nil }
    } else if let jpg = page.jpeg, saved.meta.videoId != nil, let data = Data(base64Encoded: jpg),
      data.count < 500000, let image = CGImageSourceCreateWithData(data as CFData, nil),
      CGImageSourceGetType(image) as String? == "public.jpeg",
      CGImageSourceCreateImageAtIndex(image, 0, nil) != nil {
      bytes = data
      n.meta.snapshot = name + ".jpg"
      n.meta.snapshotTitle = page.title
      n.meta.snapshotAuthor = page.author
      n.meta.snapshotPositionSec = page.positionSec
    } else { return nil }
    return try mutate(n, false, attachment: bytes).saved
  }
  func mutate(_ input: Note, _ deleting: Bool, attachment: Data? = nil) throws -> (saved: Note?, previous: Note?) {
    try Self.queue.sync {
      try prepare()
      var n = input
      n.meta.normalize()
      let month = n.month ?? stamp(n.meta.date, "yyyy-MM") + ".md"
      guard month.wholeMatch(of: /[0-9]{4}-[0-9]{2}\.md/) != nil else { throw StoreError.damaged }
      let file = root.appending(path: month)
      var error: NSError?
      var result: Result<(Note?, Note?), Error>?
      NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &error) {
        url in
        result = Result {
          let fm = FileManager.default
          func snapshot() throws -> Data? {
            guard fm.fileExists(atPath: url.path) else { return nil }
            return try Data(contentsOf: url)
          }
          let before = try snapshot()
          guard var s = String(data: before ?? Data(), encoding: .utf8) else {
            throw StoreError.damaged
          }
          let blocks = try self.parse(s, month)
          var additions = [(URL, Data)]()
          if !deleting {
            for bytes in n.pending ?? [] {
              guard let png = Picture.png(bytes) else { throw StoreError.damaged }
              let name =
                stamp(n.meta.date, "yyyyMMdd-HHmmss") + "-" + UUID().uuidString.prefix(8) + ".png"
              n.meta.files.append(name)
              additions.append((self.root.appending(path: "assets/" + name), png))
            }
          }
          if let old = blocks.first(where: { $0.note.id == n.id }) {
            if let attachment, let path = n.meta.snapshot {
              guard old.note.revision == n.revision, Self.validPath(path) else { throw StoreError.conflict }
              let dest = self.root.appending(path: path)
              let dir = dest.deletingLastPathComponent()
              try fm.createDirectory(at: dir, withIntermediateDirectories: true)
              guard self.safeDirectory(dir) else { throw StoreError.damaged }
              additions.append((dest, attachment))
            } else if old.note.revision != n.revision {
              // 只容许后台补快照造成的版本差异，保留手工修改冲突检测。
              var base = old.note
              guard base.meta.snapshot != nil, n.meta.snapshot == nil else { throw StoreError.conflict }
              base.meta.snapshot = nil
              base.meta.snapshotTitle = nil
              base.meta.snapshotAuthor = nil
              base.meta.snapshotPositionSec = nil
              guard Data(SHA256.hash(data: Data(try base.render().utf8))) == n.revision
              else { throw StoreError.conflict }
              if n.meta.sourceStatus != .removed {
                n.meta.snapshot = old.note.meta.snapshot
                n.meta.snapshotTitle = old.note.meta.snapshotTitle
                n.meta.snapshotAuthor = old.note.meta.snapshotAuthor
                n.meta.snapshotPositionSec = old.note.meta.snapshotPositionSec
              }
            }
            if old.note.meta.sourceStatus == .removed {
              n.meta.sourceStatus = .removed
              n.meta.normalize()
            }
            s.replaceSubrange(old.range, with: try deleting ? "" : n.render())
          } else {
            guard !deleting, n.revision == nil else { throw StoreError.conflict }
            s += (s.isEmpty ? "" : "\n") + ((try n.render()) + "\n")
          }
          let tmp = url.deletingLastPathComponent().appending(path: ".\(UUID()).tmp")
          try Data(s.utf8).write(to: tmp, options: .withoutOverwriting)
          defer { if fm.fileExists(atPath: tmp.path) { try? fm.removeItem(at: tmp) } }
          let disk = try String(contentsOf: tmp, encoding: .utf8)
          let checked = try self.parse(disk, month)
          let saved = checked.first { $0.note.id == n.id }?.note
          guard disk.utf8.elementsEqual(s.utf8),
            checked.count == blocks.count + (deleting ? -1 : n.revision == nil ? 1 : 0),
            deleting || saved?.body == n.body
          else { throw StoreError.damaged }
          let handle = try FileHandle(forWritingTo: tmp)
          defer { try? handle.close() }
          guard fsync(handle.fileDescriptor) == 0 else { throw POSIXError(.EIO) }
          guard try snapshot() == before else { throw StoreError.conflict }
          // 先原子发布图片，最后发布引用它们的 Markdown。
          var written = [URL]()
          var committed = false
          defer { if !committed { for file in written { try? fm.removeItem(at: file) } } }
          if attachment != nil { try Task.checkCancellation() }
          for (file, data) in additions {
            let stage = file.deletingLastPathComponent().appending(path: UUID().uuidString)
            try data.write(to: stage, options: .withoutOverwriting)
            defer { try? fm.removeItem(at: stage) }
            try fm.moveItem(at: stage, to: file)
            written.append(file)
          }
          let signature = try Signature(tmp)
          if before == nil {
            try fm.moveItem(at: tmp, to: url)
          } else {
            _ = try fm.replaceItemAt(url, withItemAt: tmp)
          }
          committed = true
          self.cache[month] = Month(signature, checked)
          return (saved, blocks.first { $0.note.id == n.id }?.note)
        }
      }
      if let error { throw error }
      guard let result else { throw StoreError.conflict }
      return try result.get()
    }
  }
}
