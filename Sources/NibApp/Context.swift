import AppKit
import NibProtocol

struct FallbackContextCollector {
  struct Window: Sendable {
    var title: String?
    var document: String?
    var selection: String?
  }

  static let browsers = [
    "com.google.Chrome", "com.apple.Safari", "company.thebrowser.Browser",
    "com.microsoft.edgemac", "com.brave.Browser",
  ]

  static func clean(_ text: String?) -> String? {
    guard let value = text?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty
    else { return nil }
    return value
  }

  static func collect(
    _ base: Metadata, bundle: String?, trusted: () -> Bool,
    tab: (String) -> Window? = { _ in nil }, read: () -> Window
  ) -> Metadata {
    guard base.sourceStatus != .removed, let id = bundle?.lowercased(),
      ![
        "com.tencent.xinwechat", "com.tencent.wechat", "com.apple.mail", "com.agilebits.", "com.1password.",
        "com.apple.keychainaccess", "com.apple.passwords", "com.apple.mobilesms",
        "com.bitwarden.", "org.keepassxc.",
      ].contains(where: id.hasPrefix)
    else { return base }
    let window = trusted() ? read() : Window()
    var result = base
    var title = clean(window.title)
    if let browser = browsers.first(where: { $0.lowercased() == id }) {
      func webURL(_ value: String?) -> String? {
        guard let raw = clean(value), let url = URL(string: raw),
          ["https", "http"].contains(url.scheme?.lowercased()), let host = url.host, !host.isEmpty,
          url.user == nil, url.password == nil else { return nil }
        return url.absoluteString
      }
      let axURL = webURL(window.document)
      let chrome = browser == "com.google.Chrome"
      let page = chrome || axURL == nil ? tab(browser) : nil
      if chrome {
        title = clean(title?.replacingOccurrences(
          of: #"(?:(?: - )(?:Google Chrome|正在播放音频|属于“[^”]*”群组|内存用量高 - [\d.,]+\s*[KMGT]?B))+$"#,
          with: "", options: .regularExpression))
      }
      if let url = axURL {
        if webURL(page?.document) == url { title = clean(page?.title) ?? title }
        result.sourceUrl = url
      } else if let page, let url = webURL(page.document) {
        result.sourceUrl = url
        title = clean(page.title) ?? title
      } else if clean(window.document) != nil {
        return base
      }
      if result.sourceUrl != nil {
        result.sourceStatus = .captured
        result.allowBackfill = false
      }
    } else if let raw = window.document, let url = URL(string: raw), url.isFileURL,
      title == nil || title == base.sourceApp {
      title = clean(url.lastPathComponent)
    }
    if let first = title?.components(separatedBy: .newlines).first, first != base.sourceApp {
      result.title = first
    }
    if let selection = clean(window.selection) { result.quote = String(selection.prefix(800)) }
    return result
  }

  // 只向固定浏览器请求标签页属性。独立进程让自动化授权或浏览器卡顿不阻塞主线程。
  private static func activeTab(_ browser: String, process task: Process) -> Window? {
    let safari = browser == "com.apple.Safari"
    let script = """
      tell application id "\(browser)"
        set t to \(safari ? "current" : "active") tab of front window
        return (URL of t as text) & linefeed & (\(safari ? "name" : "title") of t as text)
      end tell
      """
    let pipe = Pipe()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    task.arguments = ["-e", script]
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    let deadline = DispatchTime.now() + .milliseconds(300)
    do { try task.run() } catch { return nil }
    if Task.isCancelled && task.isRunning { task.terminate() }
    DispatchQueue.global().asyncAfter(deadline: deadline) {
      if task.isRunning { task.terminate() }
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard DispatchTime.now() <= deadline, task.terminationStatus == 0,
      let output = String(data: data, encoding: .utf8), let split = output.firstIndex(of: "\n")
    else { return nil }
    return Window(title: String(output[split...]), document: String(output[..<split]))
  }

  static func lookup(
    _ base: Metadata, bundle: String?, pid: pid_t,
    done: @MainActor @escaping @Sendable (Metadata) -> Void
  ) -> Task<Void, Never> {
    let end = ContinuousClock.now + .milliseconds(140)
    return Task.detached(priority: .userInitiated) {
      let process = Process()
      let result = await withTaskCancellationHandler {
        collect(base, bundle: bundle, trusted: { AXIsProcessTrusted() }, tab: { Task.isCancelled ? nil : activeTab($0, process: process) }) {
          func get(_ element: AXUIElement?, _ key: String) -> CFTypeRef? {
            guard !Task.isCancelled, let element, ContinuousClock.now < end else { return nil }
            AXUIElementSetMessagingTimeout(element, 0.04)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else {
              return nil
            }
            return value
          }
          func element(_ parent: AXUIElement?, _ key: String) -> AXUIElement? {
            guard let ref = get(parent, key), CFGetTypeID(ref) == AXUIElementGetTypeID()
            else { return nil }
            return (ref as! AXUIElement)
          }
          let app = AXUIElementCreateApplication(pid)
          let focus = element(app, kAXFocusedUIElementAttribute)
          let selection = (get(focus, kAXSubroleAttribute) as? String) == kAXSecureTextFieldSubrole
            ? nil : get(focus, kAXSelectedTextAttribute) as? String
          let window = element(app, kAXFocusedWindowAttribute)
          let title = clean(get(window, kAXTitleAttribute) as? String)
          let owner = title == nil ? element(focus, kAXWindowAttribute) : nil
          return Window(
            title: title ?? get(owner, kAXTitleAttribute) as? String,
            document: get(window, kAXDocumentAttribute) as? String ?? get(owner, kAXDocumentAttribute) as? String,
            selection: selection)
        }
      } onCancel: {
        if process.isRunning { process.terminate() }
      }
      if result != base && !Task.isCancelled { await MainActor.run { if !Task.isCancelled { done(result) } } }
    }
  }
}
