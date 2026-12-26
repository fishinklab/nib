import AppKit
import ImageIO
import UniformTypeIdentifiers

enum Picture {
  static func thumbnail(_ data: Data) -> NSImage {
    thumbnail(CGImageSourceCreateWithData(data as CFData, nil))
  }
  static func thumbnail(_ file: URL) -> NSImage {
    thumbnail(CGImageSourceCreateWithURL(file as CFURL, nil))
  }
  private static func thumbnail(_ source: CGImageSource?) -> NSImage {
    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 200,
      kCGImageSourceShouldCacheImmediately: true]
    guard let source, let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return NSImage() }
    let bitmap = NSBitmapImageRep(cgImage: image)
    let thumbnail = NSImage(size: bitmap.size)
    thumbnail.addRepresentation(bitmap)
    return thumbnail
  }
  static func png(_ data: Data) -> Data? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      CGImageSourceGetStatus(source) == .statusComplete,
      let image = CGImageSourceCreateImageAtIndex(
        source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
      CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
    else { return nil }
    if CGImageSourceGetType(source) == UTType.png.identifier as CFString { return data }
    let bytes = NSMutableData()
    guard
      let dest = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(dest, image, nil)
    return CGImageDestinationFinalize(dest) ? bytes as Data : nil
  }
  static func load(_ url: URL) -> Data? {
    guard url.isFileURL, let data = try? Data(contentsOf: url) else { return nil }
    return png(data)
  }
  @MainActor static func paste(_ board: NSPasteboard) -> [Data] {
    let urls =
      board.readObjects(
        forClasses: [NSURL.self],
        options: [
          .urlReadingFileURLsOnly: true,
          .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]) as? [URL] ?? []
    if !urls.isEmpty { return urls.compactMap(load) }
    for type in [NSPasteboard.PasteboardType.png, .tiff] {
      if let data = board.data(forType: type), let image = png(data) { return [image] }
    }
    return []
  }
}

struct ScreenCaptureService {
  typealias Runner = @Sendable ([String]) throws -> Int32
  static func run(_ args: [String]) throws -> Int32 {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/sbin/screencapture")
    process.arguments = args
    let errors = Pipe()
    process.standardError = errors
    try process.run()
    let stderr = errors.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    NSLog("screencapture exit=%d stderr=%@", process.terminationStatus, String(decoding: stderr, as: UTF8.self))
    return process.terminationStatus
  }
  @MainActor static func openSettings() {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
  }
  @MainActor static func capture(
    authorized: () -> Bool = { CGPreflightScreenCaptureAccess() },
    request: () -> Void = { _ = CGRequestScreenCaptureAccess(); openSettings() },
    runner: @escaping Runner = run, hide: () -> Void,
    restore: (Data?) -> Void
  ) async {
    guard authorized() else {
      request()
      restore(nil)
      return
    }
    hide()
    try? await Task.sleep(for: .milliseconds(80))
    let data = await Task.detached { () -> Data? in
      let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".png")
      defer { try? FileManager.default.removeItem(at: file) }
      do {
        guard try runner(["-i", "-s", "-x", file.path]) == 0 else { return nil }
      } catch {
        NSLog("screencapture: %@", error.localizedDescription)
        return nil
      }
      return Picture.load(file)
    }.value
    restore(data)
  }
}
