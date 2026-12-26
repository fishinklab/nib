import AppKit

extension Metadata {
  var openableURL: URL? {
    guard let sourceUrl, let url = URL(string: sourceUrl),
      !sourceUrl.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    else { return nil }
    switch url.scheme?.lowercased() {
    case "http", "https":
      guard let host = url.host, SourceOpener.validHost(host),
        url.port.map({ (1...65535).contains($0) }) ?? true
      else { return nil }
      return url
    case "file":
      guard ["", "localhost"].contains(url.host?.lowercased() ?? ""),
        url.user == nil, url.password == nil, url.port == nil,
        url.path.hasPrefix("/"), !url.path.contains("\0"),
        (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
      else { return nil }
      return url
    default: return nil
    }
  }
}

enum SourceOpener {
  static func validHost(_ host: String) -> Bool {
    if host.contains(":") {
      var address = in6_addr()
      return inet_pton(AF_INET6, host, &address) == 1
    }
    let name = host.hasSuffix(".") ? host.dropLast() : host[...]
    guard !name.isEmpty, name.utf8.count <= 253 else { return false }
    return name.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
      (1...63).contains(label.count) && label.first != "-" && label.last != "-"
        && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
  }

  static func prefersChrome(_ url: URL, sourceApp: String?) -> Bool {
    guard ["http", "https"].contains(url.scheme?.lowercased()) else { return false }
    let host = url.host?.lowercased() ?? ""
    return sourceApp == "Chrome" || sourceApp == "Google Chrome"
      || url.absoluteString.contains("#nibtime=") || host == "douyin.com"
      || host.hasSuffix(".douyin.com")
  }

  @MainActor static func open(_ url: URL, sourceApp: String?) {
    let workspace = NSWorkspace.shared
    guard prefersChrome(url, sourceApp: sourceApp),
      let chrome = workspace.urlForApplication(withBundleIdentifier: "com.google.Chrome")
    else {
      workspace.open(url)
      return
    }
    workspace.open([url], withApplicationAt: chrome, configuration: .init()) { _, error in
      if error != nil { Task { @MainActor in NSWorkspace.shared.open(url) } }
    }
  }
}
