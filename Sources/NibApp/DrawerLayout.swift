import Foundation

enum DrawerLayout {
  static let width: CGFloat = 380

  static func height(for count: Int) -> CGFloat {
    // 标题、底栏、分隔线和列表内边距共约 106 点，卡片之间留 8 点。
    count == 0 ? 200 : min(560, 106 + CGFloat(count) * 104 + CGFloat(count - 1) * 8)
  }

  static func frame(button: CGRect, visible: CGRect, count: Int) -> CGRect {
    let top = min(button.minY, visible.maxY) - 6
    let w = min(width, max(0, visible.width - 16))
    let h = min(height(for: count), max(0, top - visible.minY))
    let x = min(max(button.midX - w / 2, visible.minX + 8), visible.maxX - w - 8)
    return CGRect(x: x, y: top - h, width: w, height: h)
  }
}
