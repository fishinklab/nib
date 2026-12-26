import Testing
@testable import NibApp

struct RC4Tests {
  @Test func chromeSuffix() {
    for suffix in [" - 内存用量高 - 823 MB", " - 属于“参考”群组", " - 属于“参考”群组 - 正在播放音频"] {
      let result = FallbackContextCollector.collect(.init(), bundle: "com.google.Chrome", trusted: { true }) {
        .init(title: "作品 - YouTube" + suffix + " - Google Chrome")
      }
      #expect(result.title == "作品 - YouTube")
    }
  }

  @MainActor @Test func permissionDenied() async {
    var capturing = true
    var events = [String]()
    await ScreenCaptureService.capture(authorized: { false }, request: { events.append("request") },
      runner: { _ in Issue.record("未授权不应执行截图"); return 1 },
      hide: { events.append("hide") }, restore: { image in
        #expect(image == nil)
        capturing = false
        events.append("restore")
      })
    #expect(!capturing && events == ["request", "restore"])
  }
}
