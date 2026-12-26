import AppKit
import Testing
@testable import NibApp

struct InteractionTests {
  @Test func filterFields() {
    var note = Note(body: "画面")
    note.meta.title = "采访"
    note.meta.author = "小林"
    note.meta.sourceUrl = "https://Example.com/private"
    for q in ["画", "采访", "小林", "example.com", "  "] { #expect(note.matches(q)) }
    #expect(!note.matches("private"))
  }
  @Test func secondaryScreen() {
    let r = CGRect(x: -1440, y: 50, width: 1440, height: 900)
    for p in [CGPoint(x: -1500, y: -100), CGPoint(x: -10, y: 900)] {
      let f = Placement.clamp(CGRect(origin: p, size: CGSize(width: 620, height: 200)), to: r)
      #expect(r.contains(f))
    }
  }
  @MainActor @Test func textKit() {
    let input = Input(frame: NSRect(x: 0, y: 0, width: 580, height: 34))
    let panel = Floating(editor: true)
    panel.mount(Composer(input: input, media: Media(), voice: Voice(), camera: {}, mic: {}))
    panel.contentView?.layoutSubtreeIfNeeded()
    #expect(input.measuredHeight == 34)
    input.string = "一\n二"
    #expect(input.measuredHeight > 34 && input.measuredHeight < 168)
    input.string = String(repeating: "换行", count: 500)
    #expect(input.measuredHeight == 168)
  }
}
