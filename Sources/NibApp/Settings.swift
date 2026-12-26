import Carbon
import ServiceManagement
import SwiftUI

struct Shortcut: Codable, Equatable {
  var code: UInt32
  var flags: UInt32
  var name: String
  static let defaults = [
    Shortcut(code: 49, flags: UInt32(optionKey), name: "Space"),
    Shortcut(code: 49, flags: UInt32(optionKey | shiftKey), name: "Space"),
  ]
  var title: String {
    [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")].compactMap {
      flags & UInt32($0.0) == 0 ? nil : $0.1
    }.joined() + " " + name
  }
  init(code: UInt32, flags: UInt32, name: String) {
    self.code = code
    self.flags = flags
    self.name = name
  }
  init?(_ e: NSEvent) {
    let m = e.modifierFlags
    guard !m.intersection([.control, .command, .option]).isEmpty,
      Key.action(e.keyCode, m, marked: false) == .native,
      let key = e.characters(byApplyingModifiers: [])?.uppercased(), key.count == 1,
      key == " " || key.rangeOfCharacter(from: .alphanumerics) != nil
    else { return nil }
    var f = 0
    if m.contains(.control) { f |= controlKey }
    if m.contains(.command) { f |= cmdKey }
    if m.contains(.option) { f |= optionKey }
    if m.contains(.shift) { f |= shiftKey }
    self.init(code: UInt32(e.keyCode), flags: UInt32(f), name: key == " " ? "Space" : key)
  }
  func register(_ i: Int) -> EventHotKeyRef? {
    var ref: EventHotKeyRef?
    guard
      RegisterEventHotKey(
        code, flags, EventHotKeyID(signature: 0x4E49_4230, id: UInt32(i + 1)),
        GetApplicationEventTarget(), 0, &ref) == noErr
    else { return nil }
    return ref
  }
}

struct LaunchAtLoginService {
  static let label = Bundle.main.bundleURL.pathExtension == "app" ? (Bundle.main.bundleIdentifier ?? "dev.fishink.nib") : "dev.fishink.nib"
  var home = URL.homeDirectory
  var file: URL { home.appending(path: "Library/LaunchAgents/\(Self.label).plist") }
  var status: SMAppService.Status { SMAppService.mainApp.status }
  var enabled: Bool {
    status == .enabled
      || (status == .notRegistered && FileManager.default.fileExists(atPath: file.path))
  }
  static func fallback(_ error: NSError, _ status: SMAppService.Status) -> Bool {
    status == .notRegistered && error.domain == SMAppServiceErrorDomain
      && [Int(kSMErrorInternalFailure), Int(kSMErrorServiceUnavailable)].contains(error.code)
  }
  func writeAgent() throws {
    let plist: [String: Any] = [
      "Label": Self.label,
      "ProgramArguments": [
        "/usr/bin/open", "-gj", Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.bundlePath : home.appending(path: "Applications/Nib.app").path,
      ], "RunAtLoad": true,
    ]
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(
      to: file, options: .withoutOverwriting)
  }
  func set(_ value: Bool) throws {
    if value {
      if status == .requiresApproval {
        SMAppService.openSystemSettingsLoginItems()
        return
      }
      guard !enabled else { return }
      do { try SMAppService.mainApp.register() } catch {
        guard Self.fallback(error as NSError, status) else { throw error }
        try writeAgent()
      }
      if status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    } else {
      if status == .enabled || status == .requiresApproval { try SMAppService.mainApp.unregister() }
      if FileManager.default.fileExists(atPath: file.path) {
        try FileManager.default.trashItem(at: file, resultingItemURL: nil)
      }
    }
  }
}

@MainActor final class Preferences: ObservableObject {
  var recordingHandler: ((Shortcut) -> Void)?
  let db: UserDefaults
  @Published var keys: [Shortcut]
  @Published var folder: URL
  @Published var conflicts = Set<Int>()
  init(_ db: UserDefaults = .standard) {
    self.db = db
    let saved = db.data(forKey: "dev.fishink.nib.shortcuts").flatMap {
      try? JSONDecoder().decode([Shortcut].self, from: $0)
    }
    keys = saved?.count == 2 ? saved! : Shortcut.defaults
    folder = db.url(forKey: "dev.fishink.nib.inbox") ?? MarkdownStore().root
  }
  func change(_ i: Int, _ key: Shortcut, install: () -> Bool) -> Bool {
    let other = keys[1 - i]
    guard other.code != key.code || other.flags != key.flags else { return false }
    if key == keys[i] && !conflicts.contains(i) { return true }
    guard install() else { return false }
    keys[i] = key
    conflicts.remove(i)
    db.set(try? JSONEncoder().encode(keys), forKey: "dev.fishink.nib.shortcuts")
    return true
  }
  func select(_ url: URL) {
    folder = url
    db.set(url, forKey: "dev.fishink.nib.inbox")
  }
}

struct SettingsView: View {
  @ObservedObject var prefs: Preferences
  let change: (Int, Shortcut) -> Bool, choose: () -> Bool
  let login = LaunchAtLoginService()
  @State private var recording: Int?
  @State private var monitor: Any?
  @State private var failed: Int?
  @State private var enabled = false
  @State private var screenAllowed = CGPreflightScreenCaptureAccess()
  @State private var trusted = AXIsProcessTrusted()
  func stop() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    prefs.recordingHandler = nil
    monitor = nil
    recording = nil
  }
  var body: some View {
    VStack(spacing: 0) {
      ForEach(0..<2, id: \.self) { i in
        HStack {
          Text(i == 0 ? "唤起快捷键" : "补一句快捷键")
          Spacer()
          if failed == i || prefs.conflicts.contains(i) { Text("冲突").foregroundStyle(.red) }
          Button(recording == i ? "按下组合键" : prefs.keys[i].title) {
            stop()
            failed = nil
            recording = i
            // 已有全局组合键由 Carbon 消费，不会产生本地 keyDown。
            prefs.recordingHandler = { key in
              failed = change(i, key) ? nil : i
              stop()
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
              if e.keyCode == 53 {
                stop()
                return nil
              }
              guard let key = Shortcut(e) else {
                NSSound.beep()
                return nil
              }
              prefs.recordingHandler?(key)
              return nil
            }
          }
        }.frame(height: 46)
        Divider()
      }
      HStack {
        Text("本地收件箱").fixedSize()
        Spacer()
        Text((prefs.folder.path as NSString).abbreviatingWithTildeInPath).lineLimit(1)
          .truncationMode(.middle).foregroundStyle(.secondary).help(prefs.folder.path)
        Button(failed == 2 ? "不可用" : "更改") {
          stop()
          failed = choose() ? nil : 2
        }
      }.frame(height: 46)
      Divider()
      HStack {
        Text("辅助功能")
        Spacer()
        if trusted {
          Text("已开启").foregroundStyle(.secondary)
        } else {
          Button("前往开启") {
            stop()
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
          }
        }
      }.frame(height: 46)
      Divider()
      HStack {
        Text("屏幕录制")
        Spacer()
        if screenAllowed {
          Text("已开启").foregroundStyle(.secondary)
        } else {
          Button("前往开启") {
            stop()
            ScreenCaptureService.openSettings()
          }
        }
      }.frame(height: 46)
      Divider()
      HStack {
        Text("开机自启")
        Spacer()
        if failed == 3 { Text("未完成").foregroundStyle(.red) }
        Toggle(
          "开机自启",
          isOn: Binding(
            get: { enabled },
            set: { value in
              stop()
              do {
                try login.set(value)
                failed = nil
              } catch { failed = 3 }
              enabled = login.enabled
            })
        ).labelsHidden().toggleStyle(.switch)
      }.frame(height: 46)
    }.padding(.horizontal, 20).padding(.vertical, 6).frame(width: 420).background(.background)
      .onAppear { enabled = login.enabled }.onDisappear { stop() }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) {
        _ in stop()
      }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) {
        _ in
        enabled = login.enabled
        trusted = AXIsProcessTrusted()
        screenAllowed = CGPreflightScreenCaptureAccess()
      }
  }
}

extension App {
  func settings() {
    dismissDrawer()
    if settingsWindow == nil {
      let window = NSWindow(
        contentViewController: NSHostingController(
          rootView: SettingsView(
            prefs: prefs,
            change: { i, key in
              self.prefs.change(i, key) {
                guard let ref = key.register(i) else { return false }
                if let old = self.hotkeys.updateValue(ref, forKey: i) { UnregisterEventHotKey(old) }
                return true
              }
            },
            choose: {
              let dialog = NSOpenPanel()
              dialog.canChooseDirectories = true
              dialog.canChooseFiles = false
              dialog.canCreateDirectories = true
              dialog.directoryURL = self.store.root
              guard dialog.runModal() == .OK, let url = dialog.url, url != self.store.root else {
                return true
              }
              guard self.drafts?.notes.isEmpty == true, self.current == nil, !self.capturing else {
                return false
              }
              let next = MarkdownStore(root: url)
              do {
                try next.prepare()
                guard FileManager.default.isWritableFile(atPath: url.path) else { return false }
              } catch { return false }
              self.toast.orderOut(nil)
              self.last = nil
              self.store = next
              self.prefs.select(url)
              return true
            })))
      window.styleMask = [.titled, .closable]
      window.title = "设置"
      window.isReleasedWhenClosed = false
      window.center()
      settingsWindow = window
    }
    NSApp.activate()
    settingsWindow?.makeKeyAndOrderFront(nil)
  }
}
