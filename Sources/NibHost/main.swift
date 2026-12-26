import Foundation
import NibProtocol
import Synchronization

signal(SIGPIPE, SIG_IGN)
let socketPath = ProcessInfo.processInfo.environment["NIB_TEST_SOCKET"] ?? Wire.path
// 断线期间只缓存握手。每次重连都要求扩展重新核对焦点。
struct State {
  var fd: Int32 = -1
  var hello: Data?
}
let state = Mutex(State())
DispatchQueue.global().async {
  while let frame = Wire.readFrame(STDIN_FILENO) {
    guard let msg = try? JSONDecoder().decode(BridgeEnvelope.self, from: frame), msg.v == 1 else {
      exit(1)
    }
    state.withLock { s in
      if case .hello = msg.message { s.hello = frame }
      if s.fd >= 0 && !Wire.sendFrame(frame, s.fd) { shutdown(s.fd, SHUT_RDWR) }
    }
  }
  exit(0)
}
var delay: UInt32 = 50000
while true {
  guard let fd = try? Wire.socketAt(socketPath) else {
    usleep(delay)
    delay = min(1_000_000, delay * 2)
    continue
  }
  delay = 50000
  state.withLock { s in
    s.fd = fd
    if let hello = s.hello {
      if !Wire.sendFrame(hello, fd) { shutdown(fd, SHUT_RDWR) }
    }
  }
  while let frame = Wire.readFrame(fd) {
    if !Wire.sendFrame(frame, STDOUT_FILENO) { exit(0) }
  }
  state.withLock { s in
    s.fd = -1
    close(fd)
  }
}
