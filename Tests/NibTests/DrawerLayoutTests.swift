import Foundation
import Testing

@testable import NibApp

struct DrawerLayoutTests {
  let screen = CGRect(x: 0, y: 40, width: 1440, height: 836)

  @Test func centeredBelowButton() {
    let button = CGRect(x: 900, y: 870, width: 30, height: 24)
    let frame = DrawerLayout.frame(button: button, visible: screen, count: 0)
    #expect(frame == CGRect(x: 725, y: 664, width: 380, height: 200))
  }

  @Test func notchAndRightEdge() {
    let button = CGRect(x: 1410, y: 890, width: 30, height: 24)
    let frame = DrawerLayout.frame(button: button, visible: screen, count: 8)
    #expect(frame.maxY == screen.maxY - 6)
    #expect(frame.maxX == screen.maxX - 8)
    #expect(screen.contains(frame))
  }

  @Test func negativeDisplayOrigin() {
    let visible = screen.offsetBy(dx: -1440, dy: -1100)
    let button = CGRect(x: -1420, y: -224, width: 30, height: 24)
    let frame = DrawerLayout.frame(button: button, visible: visible, count: 2)
    #expect(frame.minX == -1432)
    #expect(frame.maxY == -230)
    #expect(visible.contains(frame))
  }

  @Test func smallScreen() {
    let visible = CGRect(x: 0, y: 0, width: 360, height: 400)
    let button = CGRect(x: 300, y: 400, width: 30, height: 24)
    let frame = DrawerLayout.frame(button: button, visible: visible, count: 8)
    #expect(frame == CGRect(x: 8, y: 0, width: 344, height: 394))
  }

  @Test func compactAndCappedHeight() {
    #expect((0...5).map { DrawerLayout.height(for: $0) } == [200, 210, 322, 434, 546, 560])
    #expect(DrawerLayout.height(for: 8) == 560)
  }
}
