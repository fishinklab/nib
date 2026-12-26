import Foundation

package enum SourceStatus: String, Codable, Sendable { case captured, failed, removed }
package struct SourcePayload: Codable, Equatable, Sendable {
  package var originalUrl: String?
  package var sourceApp: String?
  package var canonicalUrl: String?
  package var title: String?
  package var author: String?
  package var awemeId: String?
  package var videoId: String?
  package var positionSec: Double?
  package var quote: String?
  package init() {}
}
package struct FocusEvent: Codable, Sendable {
  package let windowId: Int, tabId: Int, documentId: String, sampledAtMs: Int64
  package let focused: Bool
  package init(windowId: Int, tabId: Int, documentId: String, sampledAtMs: Int64, focused: Bool) {
    self.windowId = windowId
    self.tabId = tabId
    self.documentId = documentId
    self.sampledAtMs = sampledAtMs
    self.focused = focused
  }
}
package struct CaptureRequest: Codable, Sendable {
  package let triggeredAtMs: Int64
  package let target: FocusEvent
  package init(triggeredAtMs: Int64, target: FocusEvent) {
    self.triggeredAtMs = triggeredAtMs
    self.target = target
  }
}
package struct CaptureResult: Codable, Sendable {
  package let status: SourceStatus, sample: FocusEvent, source: SourcePayload?
  package var sourceUrl: String?
  package let reason: String?
  package init(status: SourceStatus, sample: FocusEvent, source: SourcePayload?, reason: String? = nil) {
    self.reason = reason
    self.status = status
    self.sample = sample
    self.source = source
  }
}
package struct BridgeEnvelope: Codable, Sendable {
  package enum Message: Codable, Sendable {
    case hello
    case reload
    case status
    case statusResult(BridgeStatus)
    case snapshot(SnapshotTarget)
    case snapshotResult(PageSnapshot)
    case focus(FocusEvent)
    case capture(CaptureRequest)
    case result(CaptureResult)
    case error(String)
  }
  package let v: Int, requestId: String, profileId: String, message: Message
  package let extensionVersion: String?
  package init(requestId: String, profileId: String, message: Message, extensionVersion: String? = nil) {
    self.extensionVersion = extensionVersion
    v = 1
    self.requestId = requestId
    self.profileId = profileId
    self.message = message
  }
}

// 状态查询不返回页面地址、文档 ID、标题、选区或笔记内容。
package struct BridgeStatus: Codable, Sendable {
  package struct Capture: Codable, Sendable {
    package let status: String, elapsedMs: Int64, atMs: Int64, timed: Bool, reason: String?
    package init(_ status: String, _ elapsedMs: Int64, _ atMs: Int64, _ timed: Bool, _ reason: String?) {
      self.status = status
      self.elapsedMs = elapsedMs
      self.atMs = atMs
      self.timed = timed
      self.reason = reason
    }
  }
  package struct Profile: Codable, Sendable {
    package let profileId: String, version: String?, focused: Bool?, documentReady: Bool
    package let focusAtMs: Int64?, lastCapture: Capture?
    package init(_ id: String, _ version: String?, _ focus: FocusEvent?, _ last: Capture?) {
      profileId = id
      self.version = version
      focused = focus?.focused
      documentReady = focus?.documentId.isEmpty == false
      focusAtMs = focus?.sampledAtMs
      lastCapture = last
    }
  }
  package let connected: Int, profiles: [Profile], lastCapture: Capture?
  package init(_ profiles: [Profile], _ last: Capture?) {
    self.profiles = profiles
    connected = profiles.count
    lastCapture = last
  }
}

package struct SnapshotTarget: Codable, Equatable, Sendable {
  package let profileId: String, windowId: Int, tabId: Int, documentId: String
  package let sourceUrl: String, videoId: String?
  package init(_ profile: String, _ focus: FocusEvent, _ url: String, _ video: String?) {
    profileId = profile
    windowId = focus.windowId
    tabId = focus.tabId
    documentId = focus.documentId
    sourceUrl = url
    videoId = video
  }
}

package struct PageSnapshot: Codable, Sendable {
  package var markdown: String?, jpeg: String?, title: String?, author: String?, positionSec: Double?
  package init(markdown: String? = nil, jpeg: String? = nil) {
    self.markdown = markdown
    self.jpeg = jpeg
  }
}
