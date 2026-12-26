import Foundation
import ServiceManagement
import Testing

@testable import NibApp

struct SettingsTests {
  @Test @MainActor func persistence() {
    let db = UserDefaults(suiteName: UUID().uuidString)!
    let prefs = Preferences(db)
    #expect(prefs.keys == Shortcut.defaults)
    #expect(prefs.folder == MarkdownStore().root)
    #expect(!prefs.change(0, prefs.keys[1], install: { true }))
    let key = Shortcut(code: 0, flags: 2048, name: "A")
    #expect(!prefs.change(0, key, install: { false }))
    #expect(prefs.keys == Shortcut.defaults)
    #expect(prefs.change(0, key, install: { true }))
    let destination = URL.temporaryDirectory.appending(path: "测试", directoryHint: .isDirectory)
    prefs.select(destination)
    let next = Preferences(db)
    #expect(next.keys == [key, Shortcut.defaults[1]])
    #expect(next.folder.path == destination.path)
  }
  @Test @MainActor func ignoreUnscopedDefaults() throws {
    let db = UserDefaults(suiteName: UUID().uuidString)!
    let keys = Array(Shortcut.defaults.reversed())
    db.set(try JSONEncoder().encode(keys), forKey: "shortcuts")
    db.set(URL.temporaryDirectory, forKey: "inbox")
    let prefs = Preferences(db)
    #expect(prefs.keys == Shortcut.defaults)
    #expect(prefs.folder.path == MarkdownStore().root.path)
    #expect(db.data(forKey: "dev.fishink.nib.shortcuts") == nil)
    prefs.select(URL.temporaryDirectory)
    #expect(Preferences(db).folder.path == URL.temporaryDirectory.path)
  }
  @Test func loginPolicy() {
    let unavailable = NSError(
      domain: SMAppServiceErrorDomain, code: Int(kSMErrorServiceUnavailable))
    #expect(LaunchAtLoginService.fallback(unavailable, .notRegistered))
    #expect(!LaunchAtLoginService.fallback(unavailable, .requiresApproval))
    #expect(!LaunchAtLoginService.fallback(unavailable, .enabled))
    for code in [
      kSMErrorLaunchDeniedByUser, kSMErrorAuthorizationFailure, kSMErrorInvalidSignature,
    ] {
      #expect(
        !LaunchAtLoginService.fallback(
          NSError(domain: SMAppServiceErrorDomain, code: Int(code)), .notRegistered))
    }
    #expect(
      !LaunchAtLoginService.fallback(
        NSError(domain: NSPOSIXErrorDomain, code: unavailable.code), .notRegistered))
  }
  @Test func agent() throws {
    let service = LaunchAtLoginService(
      home: URL.temporaryDirectory.appending(path: UUID().uuidString))
    try service.writeAgent()
    let data = try Data(contentsOf: service.file)
    let dict = try #require(
      PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    #expect(dict["RunAtLoad"] as? Bool == true)
    #expect(dict["Label"] as? String == "dev.fishink.nib")
    #expect(
      dict["ProgramArguments"] as? [String] == [
        "/usr/bin/open", "-gj", service.home.appending(path: "Applications/Nib.app").path,
      ])
    #expect(throws: (any Error).self) { try service.writeAgent() }
  }
}
