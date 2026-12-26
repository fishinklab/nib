import Foundation

// 串行写入，快捷键路径不等待磁盘。仅记录状态和固定错误码。
struct BridgeLog: Sendable {
  let url: URL
  private let queue = DispatchQueue(label: "dev.fishink.nib.log", qos: .utility)

  func write(_ event: String) {
    let date = Date()
    queue.async {
      do {
        let fd = open(url.path, O_CREAT | O_WRONLY | O_APPEND | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
          info.st_uid == geteuid(), fchmod(fd, 0o600) == 0 else { throw POSIXError(.EACCES) }
        let bytes = Data((date.ISO8601Format() + " " + event + "\n").utf8)
        if info.st_size + Int64(bytes.count) > 65536 { try file.truncate(atOffset: 0) }
        try file.write(contentsOf: bytes)
      } catch {
        NSLog("桥接日志写入失败 %@", String(describing: error))
      }
    }
  }

  static func reason(_ code: String) -> String {
    switch code {
    case "probe_failed", "windows_failed", "target_changed", "no_focus", "document_changed",
      "document_id", "message_failed", "missing_source", "hidden", "url_changed",
      "extract_exception", "video_identity", "video_not_ready", "video_changed", "invalid_time",
      "invalid_video_or_ad", "metadata_incomplete":
      return code
    default: return "extension_error"
    }
  }
}
