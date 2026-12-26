import Darwin
import Foundation

package enum Wire {
  package static let path = URL.applicationSupportDirectory.appending(path: "dev.fishink.nib/bridge.sock")
    .path
  package static func socketAt(_ path: String, server: Bool = false) throws -> Int32 {
    var a = sockaddr_un()
    a.sun_family = sa_family_t(AF_UNIX)
    a.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    let bytes = Array(path.utf8) + [0]
    guard bytes.count <= MemoryLayout.size(ofValue: a.sun_path) else {
      throw POSIXError(.ENAMETOOLONG)
    }
    withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: bytes) }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw POSIXError(.ENFILE) }
    let rc = withUnsafePointer(to: &a) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        server
          ? bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
          : connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard rc == 0, server || trusted(fd) else {
      let code = POSIXErrorCode(rawValue: errno) ?? .EACCES
      close(fd)
      throw POSIXError(code)
    }
    return fd
  }
  package static func trusted(_ fd: Int32) -> Bool {
    var uid: uid_t = 0
    var gid: gid_t = 0
    var yes: Int32 = 1
    return getpeereid(fd, &uid, &gid) == 0 && uid == geteuid()
      && setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4) == 0
  }
  package static func readFrame(_ fd: Int32) -> Data? {
    func exact(_ n: Int) -> Data? {
      var data = Data(count: n)
      let ok = data.withUnsafeMutableBytes { buf in
        var offset = 0
        while offset < n {
          let k = read(fd, buf.baseAddress! + offset, n - offset)
          if k < 0 && errno == EINTR { continue }
          guard k > 0 else { return false }
          offset += k
        }
        return true
      }
      return ok ? data : nil
    }
    guard let h = exact(4) else { return nil }
    let n = h.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
    return (1...1_048_576).contains(n) ? exact(n) : nil
  }
  package static func sendFrame(_ data: Data, _ fd: Int32) -> Bool {
    guard (1...1_048_576).contains(data.count) else { return false }
    var frame = withUnsafeBytes(of: UInt32(data.count).littleEndian) { Data($0) }
    frame.append(data)
    return frame.withUnsafeBytes { buf in
      var i = 0
      while i < buf.count {
        let n = write(fd, buf.baseAddress! + i, buf.count - i)
        if n < 0 && errno == EINTR { continue }
        guard n > 0 else { return false }
        i += n
      }
      return true
    }
  }
}
