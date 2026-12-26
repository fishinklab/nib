import Foundation
import Testing

@testable import NibApp

struct SourceOpenerTests {
  @Test func web() {
    for raw in ["https://example.org/watch?t=12", "http://localhost:8080/", "https://[::1]/"] {
      #expect(Metadata(sourceUrl: raw).openableURL?.absoluteString == raw)
    }
  }

  @Test func rejected() {
    #expect(Metadata(sourceApp: "Chrome").openableURL == nil)
    for raw in ["javascript:alert(1)", "data:text/html,test", "ftp://example.org",
      "https:///path", "http:relative", "https://bad host/", "https://bad%2Fhost/",
      "https://localhost:65536", "file://remote/etc/hosts", "file:///missing-\(UUID())"] {
      #expect(Metadata(sourceUrl: raw).openableURL == nil)
    }
  }

  @Test func local() {
    let file = URL(fileURLWithPath: #filePath)
    #expect(Metadata(sourceUrl: file.absoluteString).openableURL == file)
    #expect(Metadata(sourceUrl: file.deletingLastPathComponent().absoluteString).openableURL == nil)
    #expect(!SourceOpener.prefersChrome(file, sourceApp: "Chrome"))
  }

  @Test func routing() throws {
    for raw in ["https://douyin.com", "https://www.douyin.com/video/1",
      "https://example.org/v#nibtime=252.123"] {
      let url = try #require(Metadata(sourceUrl: raw).openableURL)
      #expect(url.absoluteString == raw)
      #expect(SourceOpener.prefersChrome(url, sourceApp: nil))
    }
    let other = try #require(URL(string: "http://notdouyin.com"))
    #expect(!SourceOpener.prefersChrome(other, sourceApp: "Safari"))
    #expect(SourceOpener.prefersChrome(other, sourceApp: "Google Chrome"))
    #expect(SourceOpener.prefersChrome(other, sourceApp: "Chrome"))
  }
}
