import AppKit
import Carbon
import SwiftUI

final class DraggableHostingView<Content: View>: NSHostingView<Content> {
  override var mouseDownCanMoveWindow: Bool { true }
}

enum DragRegion {
  static func allows(_ point: NSPoint, bounds: NSRect, exclusions: [NSRect]) -> Bool {
    bounds.contains(point) && !exclusions.contains { $0.contains(point) }
  }

  @MainActor static func exclusions(in view: NSView) -> [NSRect] {
    guard !view.isHidden else { return [] }
    if view is ButtonRegion.Marker || view is NSScrollView || view is NSControl {
      return [view.convert(view.bounds, to: nil)]
    }
    return view.subviews.flatMap { exclusions(in: $0) }
  }

  @MainActor static func allows(_ point: NSPoint, in host: NSView) -> Bool {
    var hit = host.hitTest(host.superview?.convert(point, from: nil) ?? point)
    while let view = hit {
      if view is NSTextView || view is NSScrollView || view is NSControl { return false }
      if view === host { break }
      hit = view.superview
    }
    return allows(point, bounds: host.convert(host.bounds, to: nil), exclusions: exclusions(in: host))
  }
}

final class Floating: NSPanel {
  var resetPosition: (() -> Void)?
  var rememberPosition: (() -> Void)?
  var keyHandler: ((NSEvent) -> Bool)?
  var editor = false
  override var canBecomeKey: Bool { editor }
  override var canBecomeMain: Bool { false }
  init(editor: Bool, drawer: Bool = false) {
    super.init(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    self.editor = editor
    isMovableByWindowBackground = editor && !drawer
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications]
    level = .floating
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    hidesOnDeactivate = false
  }
  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown, keyHandler?(event) == true { return }
    if editor, isMovableByWindowBackground, event.type == .leftMouseDown,
      let host = contentView, DragRegion.allows(event.locationInWindow, in: host) {
      if event.clickCount == 2 && event.locationInWindow.y <= 40 { resetPosition?(); return }
      let before = frame.origin
      performDrag(with: event)
      if frame.origin != before { rememberPosition?() }
      return
    }
    super.sendEvent(event)
  }

  func mount<V: View>(_ view: V) {
    let host: NSHostingView<V> = isMovableByWindowBackground
      ? DraggableHostingView(rootView: view) : NSHostingView(rootView: view)
    contentView = host
    setContentSize(host.fittingSize)
  }
}
struct EditorSession {
  let note: Note
  let baseline: Note?
  init(_ target: Note?, resume: Bool = false, source: String? = nil) {
    var value = target ?? Note()
    if target == nil { value.meta.sourceApp = source }
    if !resume, target != nil { value.draftID = UUID() }
    note = value
    baseline = !resume && target != nil ? value : nil
  }
}

@MainActor final class DrawerModel: ObservableObject {
  @Published var searching = false
  @Published var query = ""
  @Published var size: CGSize?
  @Published var tab = DrawerTab.today
  @Published var today = [Note]()
  @Published var drafts = [Note]()
}
struct LiveDrawer: View {
  @ObservedObject var model: DrawerModel
  weak var app: App?
  var body: some View {
    Drawer(size: model.size, tab: model.tab, drafts: model.drafts,
      openSource: { [weak app] in app?.openSource($0) },
      snapshotURL: { [weak app] in app?.store.snapshotURL($0) },
      openSnapshot: { [weak app] note in
        guard let app, let url = app.store.snapshotURL(note) else { return }
        app.dismissDrawer()
        NSWorkspace.shared.open(url)
      }, select: { [weak app] value in
        app?.tab = value
        do { try app?.refresh() } catch { app?.report(error) }
      }, searching: model.searching, query: $model.query, today: model.today, folder: { [weak app] in
        if let app { NSWorkspace.shared.open(app.store.root) }
      }, edit: { [weak app] in app?.open($0, resume: model.tab == .drafts) },
      remove: { [weak app] note in
        guard let app else { return }
        if model.tab == .today { app.remove(note) }
        else if app.persist(note, clear: true) {
          do { try app.refresh() } catch { app.report(error) }
        }
      }, settings: { [weak app] in app?.settings() })

  }
}
@MainActor final class ToastModel: ObservableObject {
  @Published var change: (Note, Note?)?
}
struct LiveToast: View {
  @ObservedObject var model: ToastModel
  weak var app: App?
  var body: some View {
    Toast(edit: { [weak app] in
      if let note = model.change?.0 { app?.open(note) }
    }, undo: { [weak app] in
      guard let app, let (note, previous) = model.change else { return }
      app.dismissToast()
      if var old = previous {
        old.revision = note.revision
        do { app.last = try app.store.save(old) } catch { app.report(error) }
      } else { app.remove(note) }
    }).onHover { [weak app] in app?.hoverToast($0) }
  }
}

@main @MainActor
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextViewDelegate {
  static let shared = App()
  static func main() {
    let app = NSApplication.shared
    if CommandLine.arguments.contains("--benchmark") {
      app.setActivationPolicy(.prohibited)
      shared.benchmark()
      return
    }
    if let i = CommandLine.arguments.firstIndex(of: "--render-ui-snapshots") {
      guard CommandLine.arguments.indices.contains(i + 1) else { exit(64) }
      app.setActivationPolicy(.prohibited)
      do {
        try Snapshots(dir: URL(fileURLWithPath: CommandLine.arguments[i + 1], isDirectory: true))
          .render()
      } catch {
        NSLog("截图失败 %@", String(describing: error))
        exit(1)
      }
      return
    }
    app.setActivationPolicy(.accessory)
    app.delegate = shared
    app.run()
  }
  var benchmarking = false
  let bridge = BridgeCoordinator()
  var listener: Listener?
  var opening: UUID?
  var previousApp: NSRunningApplication?
  let prefs = Preferences()
  lazy var store = MarkdownStore(root: prefs.folder)
  var settingsWindow: NSWindow?
  lazy var item = NSStatusBar.system.statusItem(withLength: 30)
  let dot = NSView(frame: NSRect(x: 21, y: 14, width: 6, height: 6))
  let panel = Floating(editor: true), toast = Floating(editor: false), drawerPanel = Floating(editor: true, drawer: true)
  let input = Input(frame: NSRect(x: 0, y: 0, width: 580, height: 60))
  var drafts: Drafts?, current: Note?, baseline: Note?, last: Note?
  var tab = DrawerTab.today
  var hotkeys = [Int: EventHotKeyRef]()
  var toastID = UUID()
  var toastDeadline: TimeInterval?
  var remaining = 1.6
  var entered = false
  var preview: Floating?
  var savedScreen: NSScreen?
  var display: NSScreen? { NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main }
  let voice = Voice(), media = Media()
  var voiceJob: Task<Void, Never>?
  let drawerModel = DrawerModel(), toastModel = ToastModel()
  var lookupJob: Task<Void, Never>?
  var snapshots = [UUID: Task<Void, Never>]()
  enum Operation { case idle, capture, save }
  var operation = Operation.idle
  var capturing: Bool { operation == .capture }
  var screen: NSRect {
    (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?
      .visibleFrame ?? .zero
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    do { listener = try bridge.listen() } catch { NSLog("桥接启动失败 %@", String(describing: error)) }
    let button = item.button!
    button.image = NSImage(systemSymbolName: "pencil.tip", accessibilityDescription: "落笔")
    button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    button.action = #selector(statusClick)
    button.target = self
    dot.wantsLayer = true
    dot.layer?.backgroundColor = NSColor.systemOrange.cgColor
    dot.layer?.cornerRadius = 3
    button.addSubview(dot)
    setupPanels()
    do {
      drafts = try Drafts(
        file: URL.applicationSupportDirectory.appending(path: "dev.fishink.nib/drafts.json"))
    } catch { report(error) }
    indicator()
    registerKeys()
    if CommandLine.arguments.contains("--smoke") {
      current = Note()
      mount()
      panel.contentView?.layoutSubtreeIfNeeded()
      guard input.window === panel, input.frame.width > 500, panel.frame.width == 620,
        panel.canBecomeKey, !toast.canBecomeKey, hotkeys.count == 2
      else { exit(2) }
      print("启动、浮窗布局、双快捷键通过")
      NSApp.terminate(nil)
    }
  }
  func setupPanels() {
    panel.delegate = self
    drawerPanel.delegate = self
    input.delegate = self
    panel.mount(Composer(input: input, media: media, voice: voice,
      openSource: { [weak self] in if let note = self?.current { self?.openSource(note) } },
      camera: { [weak self] in self?.handle(.capture) },
      mic: { [weak self] in self?.handle(.voice) }))
    drawerPanel.mount(LiveDrawer(model: drawerModel, app: self))
    toast.mount(LiveToast(model: toastModel, app: self))
    input.attach = { [weak self] in self?.attach($0) }
    media.remove = { [weak self] in self?.removeImage($0) }
    input.handle = { [weak self] in self?.handle($0) }
    panel.resetPosition = { [weak self] in self?.position(reset: true) }
    panel.rememberPosition = { [weak self] in self?.remember() }
    input.reflow = { [weak self] in self?.resize() }
    media.preview = { [weak self] in self?.showImage($0) }
    drawerPanel.keyHandler = { [weak self] event in
      guard let self else { return false }
      if (drawerPanel.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
      if event.keyCode == 53 {
        if drawerModel.searching { search(false) } else { dismissDrawer() }
      } else if event.charactersIgnoringModifiers == "f",
        event.modifierFlags.intersection([.command,.control,.option,.shift]) == .command {
        search(true)
      } else { return false }
      return true
    }
  }
  func registerKeys() {
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let status = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, _ in
        var key = EventHotKeyID()
        let result = GetEventParameter(
          event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
          MemoryLayout<EventHotKeyID>.size, nil, &key)
        guard result == noErr, key.signature == 0x4E49_4230 else {
          return OSStatus(eventNotHandledErr)
        }
        let id = key.id
        MainActor.assumeIsolated {
          let prefs = App.shared.prefs
          if let record = prefs.recordingHandler {
            record(prefs.keys[id == 2 ? 1 : 0])
          } else {
            App.shared.toggle(id == 2)
          }
        }
        return noErr
      }, 1, &spec, nil, nil)
    guard status == noErr else {
      NSLog("快捷键监听失败 %d", status)
      return
    }
    for (i, key) in prefs.keys.enumerated() {
      hotkeys[i] = key.register(i)
      if hotkeys[i] == nil { prefs.conflicts.insert(i) }
    }
  }
  func report(_ error: Error) {
    NSLog("落笔 %@", String(describing: error))
    item.button?.image = NSImage(
      systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "保存异常")
  }
  func indicator() { dot.isHidden = drafts?.notes.isEmpty != false }
  func toggle(_ amend: Bool) {
    guard !capturing else { return }
    if panel.isVisible {
      hide()
      if panel.isVisible { return }
    }
    do {
      if amend { if let n = try last ?? store.recent(1).first { open(n) } } else { open(nil) }
    } catch { report(error) }
  }
  func open(_ target: Note?, resume: Bool = false) {
    guard !capturing else { return }
    let front = benchmarking ? nil : NSWorkspace.shared.frontmostApplication
    opening = nil
    dismissDrawer()
    dismissToast()
    if panel.isVisible {
      hide()
      if panel.isVisible { return }
    }
    if let front, front.bundleIdentifier != Bundle.main.bundleIdentifier {
      previousApp = front
    }
    let session = EditorSession(target, resume: resume, source: front?.localizedName)
    let n = session.note
    baseline = session.baseline
    if target == nil && front?.bundleIdentifier?.lowercased() == "com.google.chrome" {
      opening = n.id
      bridge.capture(n.meta.triggeredAtMs, chromeFrontmost: true) { [weak self] source in
        guard let self, self.opening == n.id else { return }
        self.opening = nil
        var captured = n
        source.apply(to: &captured, target: self.bridge.takeTarget()) { note in
          if let front { self.lookup(note, front) }
        }
        self.present(captured)
      }
    } else {
      if target == nil, let front { lookup(n, front) }
      present(n)
    }
  }
  func lookup(_ n: Note, _ front: NSRunningApplication) {
    lookupJob = FallbackContextCollector.lookup(
      n.meta, bundle: front.bundleIdentifier, pid: front.processIdentifier
    ) { [weak self] result in
      guard let self, var note = self.current, note.id == n.id,
        note.meta.sourceStatus == .failed, note.meta.positionSec == nil else { return }
      let files = note.meta.files
      note.meta = result
      note.meta.files = files
      self.current = note
      self.media.meta = note.meta
      self.resize()
    }
  }
  func present(_ n: Note) {
    current = n
    input.string = n.body
    input.undoManager?.removeAllActions()
    mount()
    panel.contentView?.layoutSubtreeIfNeeded()
    animateEntry()
    if !benchmarking {
      NSApp.activate(ignoringOtherApps: true)
      panel.orderFrontRegardless()
      panel.makeKeyAndOrderFront(nil)
    }
    panel.makeFirstResponder(input)
    input.setSelectedRange(NSRange(location: input.string.utf16.count, length: 0))
    input.scrollRangeToVisible(input.selectedRange())
    if benchmarking { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, self.panel.isVisible, self.current?.id == n.id else { return }
      self.panel.makeFirstResponder(self.input)
    }
  }
  func mount() {
    guard let n = current else { return }
    media.meta = n.meta
    media.images =
      n.meta.files.map { name in
        guard name == (name as NSString).lastPathComponent, name.hasSuffix(".png")
        else { return NSImage() }
        return Picture.thumbnail(store.root.appending(path: "assets/" + name))
      } + (n.pending ?? []).map(Picture.thumbnail)
    resize()
    position(reset: false)
  }
  func windowDidResignKey(_ notification: Notification) {
    if let preview {
      if notification.object as? NSWindow === preview { endPreview() }
      return
    }
    if notification.object as? NSWindow === drawerPanel {
      // 再点图标时由按钮动作负责切换，避免鼠标抬起又打开抽屉。
      if item.button?.window?.frame.contains(NSEvent.mouseLocation) != true {
        dismissDrawer()
      }
      return
    }
    if current != nil && !capturing && voice.state != .preparing { hide() }
  }
  func openSource(_ note: Note) {
    guard let url = note.meta.openableURL else { return }
    if current != nil {
      hide(restoreFocus: false)
      guard current == nil else { return }
    }
    dismissDrawer()
    SourceOpener.open(url, sourceApp: note.meta.sourceApp)
  }
  func hide(restoreFocus: Bool = true) {
    guard var n = current else { return }
    cancelVoice()
    n.body = input.string
    if !persist(n, clear: n == baseline) { return }
    if !restoreFocus { previousApp = nil }
    close()
  }
  func persist(_ n: Note, clear: Bool) -> Bool {
    guard drafts != nil else { return clear || (n.body.isEmpty && !n.hasImages) }
    do {
      try drafts?.put(n, clear: clear)
      indicator()
      return true
    } catch {
      report(error)
      return false
    }
  }
  func close() {
    savedScreen = panel.screen
    endPreview(restore: false)
    cancelVoice()
    lookupJob?.cancel()
    lookupJob = nil
    current = nil
    baseline = nil
    media.images = []
    media.meta = Metadata()
    input.string = ""
    input.undoManager?.removeAllActions()
    panel.orderOut(nil)
    if let previousApp, !previousApp.isTerminated { previousApp.activate(options: []) }
    previousApp = nil
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if panel.isVisible || capturing {
      hide()
      if current != nil { return .terminateCancel }
    }
    return .terminateNow
  }
  func handle(_ action: Key) {
    guard operation == .idle, var n = current else { return }
    switch action {
    case .voice: toggleVoice()
    case .capture: capture()
    case .hide: if voice.busy { cancelVoice() } else { hide() }
    case .clear: if persist(n, clear: true) { close() }
    case .remove:
      lookupJob?.cancel()
      lookupJob = nil
      snapshots[n.id]?.cancel()
      bridge.cancelSnapshot(n.id)
      n.removeSource()
      n.body = input.string
      if drafts?.notes.contains(where: { $0.draftKey == n.draftKey }) == true {
        _ = persist(n, clear: false)
      }
      current = n
      media.meta = n.meta
      resize()
    case .save:
      if voice.state == .preparing { cancelVoice() }
      guard !voice.busy, !input.hasMarkedText(),
        n.hasImages || !input.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else { return }
      operation = .save
      defer { operation = .idle }
      n.body = input.string
      do {
        let change = try store.mutate(n, false)
        guard let saved = change.saved else { throw StoreError.damaged }
        last = saved
        _ = persist(n, clear: true)
        close()
        notify(saved, previous: change.previous)
        if change.previous == nil, let target = n.captureTarget {
          let destination = store
          snapshots[n.id] = Task { [weak self] in
            guard let self else { return }
            defer { snapshots[saved.id] = nil }
            guard let page = await bridge.snapshot(saved: saved, target: target),
              !Task.isCancelled,
              let updated = try? await destination.publish(page, saved, target.sourceUrl),
              !Task.isCancelled else { return }
            if last?.revision == saved.revision { last = updated }
            if drawerPanel.isVisible && tab == .today { try? refresh() }
          }
        }
      } catch {
        report(error)
        _ = persist(n, clear: false)
      }
    default: break
    }
  }
  func dismissDrawer() {
    search(false)
    drawerPanel.orderOut(nil)
    drawerModel.today = []
    drawerModel.drafts = []
  }
  func dismissToast() {
    toastID = UUID()
    entered = false
    toastDeadline = nil
    toast.orderOut(nil)
    toastModel.change = nil
  }
  func notify(_ note: Note, previous: Note?) {
    let token = UUID()
    toastID = token
    toastModel.change = (note, previous)
    remaining = 1.6
    toast.alphaValue = 1
    let r = savedScreen?.visibleFrame ?? screen
    let point = NSPoint(x: r.maxX - toast.frame.width - 14, y: r.maxY - toast.frame.height - 10)
    toast.setFrameOrigin(NSPoint(x: point.x + 18, y: point.y))
    toast.orderFrontRegardless()
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0.12
      toast.animator().setFrameOrigin(point)
    } completionHandler: { [weak self] in
      MainActor.assumeIsolated {
        guard let self, self.toastID == token else { return }
        self.entered = true
        self.hoverToast(self.toast.frame.contains(NSEvent.mouseLocation))
      }
    }
  }
  func remove(_ n: Note) {
    do {
      try store.delete(n)
      if last?.id == n.id { last = nil }
      if drawerPanel.isVisible { try refresh() }
    } catch { report(error) }
  }
  func refresh() throws {
    let today = try store.today()
    let pending = drafts?.notes ?? []
    let selected = tab
    let notes = selected.rows(today: today, drafts: pending)
    guard let anchor = item.button?.window, let display = anchor.screen else {
      dismissDrawer()
      return
    }
    let frame = DrawerLayout.frame(
      button: anchor.frame, visible: display.visibleFrame, count: notes.count)
    drawerModel.size = frame.size
    drawerModel.tab = selected
    drawerModel.today = today
    drawerModel.drafts = pending
    drawerPanel.setFrame(frame, display: true)
    drawerPanel.makeKeyAndOrderFront(nil)
  }
  @objc func drawer() {
    guard operation == .idle else { return }
    if drawerPanel.isVisible {
      dismissDrawer()
      return
    }
    if panel.isVisible { hide(); if panel.isVisible { return } }
    tab = .today
    do {
      try refresh()
    } catch {
      // 收件箱不可读时仍应能打开设置切换目录。
      report(error)
      settings()
      return
    }
  }
}

extension App {
  func resize() {
    guard let host = panel.contentView, current != nil else { return }
    if !input.hasMarkedText() {
      let h = input.measuredHeight
      if media.height != h { media.height = h }
    }
    host.invalidateIntrinsicContentSize()
    host.layoutSubtreeIfNeeded()
    let top = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
    let size = host.fittingSize
    var frame = CGRect(x: top.x, y: top.y - size.height, width: size.width, height: size.height)
    frame = Placement.clamp(frame, to: panel.screen?.visibleFrame ?? screen)
    if frame != panel.frame { move(frame, animate: panel.isVisible) }
  }
  func attach(_ data: [Data]) {
    guard var n = current else { return }
    n.pending = (n.pending ?? []) + data
    current = n
    media.images += data.map(Picture.thumbnail)
    resize()
  }
  func removeImage(_ i: Int) {
    guard var n = current, media.images.indices.contains(i) else { return }
    let count = n.meta.files.count
    if i < count {
      n.meta.files.remove(at: i)
    } else {
      n.pending?.remove(at: i - count)
      if n.pending?.isEmpty == true { n.pending = nil }
    }
    current = n
    media.images.remove(at: i)
    resize()
  }
  func capture() {
    guard operation == .idle, var n = current else { return }
    cancelVoice()
    n.body = input.string
    current = n
    guard persist(n, clear: n == baseline) else { return }
    operation = .capture
    let id = n.id
    Task { [weak self] in
      guard let self else { return }
      await ScreenCaptureService.capture {
        panel.orderOut(nil)
      } restore: { data in
        operation = .idle
        guard current?.id == id else { return }
        if let data { attach([data]) }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(input)
        input.scrollRangeToVisible(input.selectedRange())
      }
    }
  }
  func cancelVoice() {
    voice.interrupt(&voiceJob)
    resize()
  }
  func toggleVoice() {
    guard operation == .idle else { return }
    switch voice.state {
    case .preparing, .finalizing: cancelVoice()
    case .recording:
      voiceJob = Task {
        let text = await voice.stop()
        guard !Task.isCancelled else { return }
        if !text.isEmpty { input.insertText(text, replacementRange: input.selectedRange()) }
        resize()
      }
    case .idle, .unavailable:
      voiceJob?.cancel()
      voiceJob = Task {
        do {
          try await voice.prepare()
          try Task.checkCancellation()
          guard panel.isKeyWindow, operation == .idle else {
            cancelVoice()
            return
          }
          try voice.start()
          resize()
        } catch { return }
      }
    }
  }
}
