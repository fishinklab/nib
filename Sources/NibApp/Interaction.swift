import SwiftUI

enum Placement {
  static func clamp(_ frame: CGRect, to r: CGRect) -> CGRect {
    var f = frame
    f.origin.x = max(r.minX, min(f.minX, r.maxX - f.width))
    f.origin.y = max(r.minY, min(f.minY, r.maxY - f.height))
    return f
  }
}

extension App {
  func positionKey(_ screen: NSScreen) -> String {
    let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    let uuid = CGDisplayCreateUUIDFromDisplayID(id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
    return "dev.fishink.nib.editor.position." + (uuid ?? String(id))
  }
  func remember() {
    guard let display = panel.screen else { return }
    let r = display.visibleFrame, f = Placement.clamp(panel.frame, to: r)
    panel.setFrame(f, display: true)
    UserDefaults.standard.set([(f.midX-r.minX)/r.width, (r.maxY-f.maxY)/r.height], forKey: positionKey(display))
  }
  func position(reset: Bool) {
    guard let display = reset ? panel.screen : display else { return }
    let key = positionKey(display), r = display.visibleFrame
    if reset { UserDefaults.standard.removeObject(forKey: key) }
    let offset = UserDefaults.standard.array(forKey: key) as? [CGFloat] ?? []
    let xy = offset.count == 2 ? offset : [0.5, 0.22]
    var f = panel.frame
    f.origin = CGPoint(x: r.minX + xy[0]*r.width - f.width/2, y: r.maxY - xy[1]*r.height - f.height)
    move(Placement.clamp(f, to: r), animate: reset)
  }
  func move(_ frame: CGRect, animate: Bool) {
    guard animate, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
      panel.setFrame(frame, display: true)
      return
    }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.11
      panel.animator().setFrame(frame, display: true)
    }
  }
  func animateEntry() {
    panel.alphaValue = 1
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    panel.alphaValue = 0
    let zoom = CABasicAnimation(keyPath: "transform.scale")
    zoom.fromValue = 0.985
    zoom.toValue = 1
    zoom.duration = 0.09
    panel.contentView?.wantsLayer = true
    panel.contentView?.layer?.add(zoom, forKey: "entry")
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0.09
      panel.animator().alphaValue = 1
    }
  }

  func hoverToast(_ inside: Bool) {
    guard entered else { return }
    let now = ProcessInfo.processInfo.systemUptime
    if let deadline = toastDeadline { remaining = max(0.6, deadline - now) }
    toastDeadline = nil
    let token = UUID()
    toastID = token
    toast.alphaValue = 1
    guard !inside else { return }
    toastDeadline = now + remaining
    DispatchQueue.main.asyncAfter(deadline: .now() + remaining) { [weak self] in
      guard let self, token == self.toastID else { return }
      NSAnimationContext.runAnimationGroup { ctx in
        ctx.duration = 0.14
        self.toast.animator().alphaValue = 0
      } completionHandler: { [weak self] in
        MainActor.assumeIsolated {
          if self?.toastID == token { self?.dismissToast() }
        }
      }
    }
  }

  func search(_ active: Bool) {
    if !active { drawerModel.query = "" }
    withAnimation(.easeOut(duration: 0.13)) { drawerModel.searching = active }
  }
  @objc func statusClick() {
    guard let e = NSApp.currentEvent, e.type == .rightMouseUp || e.modifierFlags.contains(.control)
    else { drawer(); return }
    dismissDrawer()
    let menu = NSMenu()
    func add(_ title: String, _ action: Selector) {
      menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
    }
    add("新建记录（\(prefs.keys[0].title)）", #selector(newEntry))
    add("补一句（\(prefs.keys[1].title)）", #selector(amendEntry))
    menu.addItem(.separator())
    add("打开收件箱", #selector(inbox))
    add("设置…", #selector(showSettings))
    menu.addItem(.separator())
    add("退出落笔", #selector(quit))
    menu.popUp(positioning: nil, at: .zero, in: item.button)
  }
  @objc func newEntry() { toggle(false) }
  @objc func amendEntry() { toggle(true) }
  @objc func inbox() { NSWorkspace.shared.open(store.root) }
  @objc func showSettings() { settings() }
  @objc func quit() { NSApp.terminate(nil) }

  func showImage(_ index: Int) {
    guard let n = current, media.images.indices.contains(index), preview == nil else { return }
    let image: NSImage?
    if index < n.meta.files.count {
      let file = n.meta.files[index]
      guard file == (file as NSString).lastPathComponent, file.hasSuffix(".png") else { return }
      image = NSImage(contentsOf: store.root.appending(path: "assets/" + file))
    } else {
      guard let data = n.pending?[index - n.meta.files.count] else { return }
      image = NSImage(data: data)
    }
    guard let image, image.size.width > 0, image.size.height > 0 else { return }
    let r = panel.screen?.visibleFrame ?? screen
    let ratio = min(1, 0.8*r.width/image.size.width, 0.8*r.height/image.size.height)
    let p = Floating(editor: true, drawer: true)
    p.mount(Image(nsImage: image).resizable().frame(width: image.size.width*ratio, height: image.size.height*ratio)
      .clipShape(RoundedRectangle(cornerRadius: 10)))
    p.setFrameOrigin(CGPoint(x: r.midX-p.frame.width/2, y: r.midY-p.frame.height/2))
    p.keyHandler = { [weak self] e in
      guard e.keyCode == 53 else { return false }
      self?.endPreview()
      return true
    }
    preview = p
    p.delegate = self
    panel.addChildWindow(p, ordered: .above)
    p.makeKeyAndOrderFront(nil)
  }
  func endPreview(restore: Bool = true) {
    guard let p = preview else { return }
    p.delegate = nil
    panel.removeChildWindow(p)
    p.orderOut(nil)
    preview = nil
    if restore { panel.makeKeyAndOrderFront(nil); panel.makeFirstResponder(input) }
  }
}
