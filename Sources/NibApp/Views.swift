import NibProtocol
import SwiftUI

struct Drafts {
  let file: URL
  private(set) var notes: [Note]
  private var assets: URL { file.deletingLastPathComponent().appending(path: "draft-assets") }
  private func asset(_ id: UUID) -> URL { assets.appending(path: id.uuidString + ".png") }

  init(file: URL) throws {
    self.file = file
    notes = []
    guard FileManager.default.fileExists(atPath: file.path) else { return }
    var next = Array(try JSONDecoder().decode([Note].self, from: Data(contentsOf: file)).reversed())
    var migrate = false
    for i in next.indices {
      let old = next[i]
      next[i].sanitizeSource()
      migrate = migrate || old.pending != nil || old != next[i]
      if let ids = old.draftAssets {
        next[i].pending = try ids.map { try Data(contentsOf: asset($0), options: .alwaysMapped) }
      }
    }
    notes = next
    if migrate { try commit(next) }
  }
  mutating func put(_ input: Note, clear: Bool = false) throws {
    var note = input
    note.sanitizeSource()
    var next = notes.filter { $0.draftKey != note.draftKey }
    if !clear && (!note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || note.hasImages) {
      next.insert(note, at: 0)
    }
    if next != notes { try commit(next) }
  }
  // 先发布新附件，再原子替换清单，成功后才回收失去引用的旧附件。
  private mutating func commit(_ input: [Note]) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    var next = input
    var created = [URL]()
    var published = false
    defer { if !published { for url in created { try? fm.removeItem(at: url) } } }
    for i in next.indices {
      next[i].sanitizeSource()
      guard let images = next[i].pending, !images.isEmpty else {
        next[i].draftAssets = nil
        next[i].pending = nil
        continue
      }
      if let old = notes.first(where: { $0.draftKey == next[i].draftKey }),
        let ids = old.draftAssets, ids.count == images.count, old.pending == images {
        next[i].draftAssets = ids
        continue
      }
      try fm.createDirectory(at: assets, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let ids = try images.map { data in
        let id = UUID(), url = asset(id)
        try data.write(to: url, options: .withoutOverwriting)
        created.append(url)
        return id
      }
      next[i].draftAssets = ids
      next[i].pending = try ids.map { try Data(contentsOf: asset($0), options: .alwaysMapped) }
    }
    let disk = next.reversed().map { value in
      var copy = value
      copy.pending = nil
      return copy
    }
    try JSONEncoder().encode(disk).write(to: file, options: .atomic)
    published = true
    let stale = Set(notes.flatMap { $0.draftAssets ?? [] }).subtracting(next.flatMap { $0.draftAssets ?? [] })
    notes = next
    for id in stale { try fm.removeItem(at: asset(id)) }
  }
}
enum Key {
  case save, newline, hide, remove, clear, voice, capture, native
  static func action(_ code: UInt16, _ flags: NSEvent.ModifierFlags, marked: Bool) -> Key {
    if marked { return .native }
    switch code {
    case 36, 76: return flags.contains(.shift) ? .newline : .save
    case 9 where flags.intersection([.command, .shift, .option, .control]) == .option: return .voice
    case 1 where flags.intersection([.command, .shift, .option, .control]) == [.command, .shift]:
      return .capture
    case 53: return .hide
    case 51 where flags.contains(.command): return flags.contains(.function) ? .clear : .remove
    case 117 where flags.contains(.command): return .clear
    default: return .native
    }
  }
}
final class Input: NSTextView {
  var reflow: () -> Void = {}
  override func didChangeText() {
    super.didChangeText()
    needsDisplay = true
    if !hasMarkedText() { reflow() }
  }
  override func unmarkText() {
    super.unmarkText()
    needsDisplay = true
    reflow()
  }
  override func draw(_ rect: NSRect) {
    super.draw(rect)
    if string.isEmpty && !hasMarkedText() {
      ("记一句..." as NSString).draw(at: textContainerOrigin, withAttributes: [
        .font: font ?? NSFont.systemFont(ofSize: 16.5), .foregroundColor: NSColor.placeholderTextColor])
    }
  }
  var measuredHeight: CGFloat {
    guard let manager = layoutManager, let container = textContainer else { return 34 }
    manager.ensureLayout(for: container)
    let end = max(manager.usedRect(for: container).maxY, manager.extraLineFragmentRect.maxY)
    return min(168, max(34, ceil(end) + 8))
  }
  var handle: (Key) -> Void = { _ in }
  var attach: ([Data]) -> Void = { _ in }
  func intercept(_ e: NSEvent) -> Bool {
    let k = Key.action(e.keyCode, e.modifierFlags, marked: hasMarkedText())
    if e.isARepeat && (k == .voice || k == .capture) { return true }
    switch k {
    case .native: return false
    case .newline: insertNewlineIgnoringFieldEditor(nil)
    default: handle(k)
    }
    return true
  }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.contains(.command) {
      if intercept(event) { return true }
      switch event.charactersIgnoringModifiers {
      case "a": selectAll(nil)
      case "v":
        let images = Picture.paste(.general)
        if images.isEmpty { pasteAsPlainText(nil) } else { attach(images) }
      case "c": copy(nil)
      case "x": cut(nil)
      case "z":
        if event.modifierFlags.contains(.shift) { undoManager?.redo() } else { undoManager?.undo() }
      default: return super.performKeyEquivalent(with: event)
      }
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
  override func keyDown(with event: NSEvent) { if !intercept(event) { super.keyDown(with: event) } }
}
struct Editor: NSViewRepresentable {
  let input: Input
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    input.isRichText = false
    input.drawsBackground = false
    input.allowsUndo = true
    input.textContainerInset = .zero
    input.textContainer?.lineFragmentPadding = 0
    input.font = .systemFont(ofSize: 16.5, weight: .medium)
    let paragraph = NSMutableParagraphStyle()
    paragraph.minimumLineHeight = 25
    input.defaultParagraphStyle = paragraph
    input.textStorage?.addAttribute(
      .paragraphStyle, value: paragraph,
      range: NSRange(location: 0, length: input.string.utf16.count))
    input.textColor = .labelColor
    input.insertionPointColor = .systemBlue
    input.isVerticallyResizable = true
    input.isHorizontallyResizable = false
    input.autoresizingMask = [.width]
    input.textContainer?.widthTracksTextView = true
    input.textContainer?.containerSize = NSSize(width: 580, height: CGFloat.greatestFiniteMagnitude)
    scroll.documentView = input
    return scroll
  }
  func updateNSView(_ nsView: NSScrollView, context: Context) {}
}
// SwiftUI 的 plain 按钮不一定有 NSButton，透明标记只提供实时布局范围。
struct ButtonRegion: NSViewRepresentable {
  var hand = false
  final class Marker: NSView {
    var hand = false
    override func resetCursorRects() {
      super.resetCursorRects()
      if hand { addCursorRect(visibleRect, cursor: .pointingHand) }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }
  func makeNSView(context: Context) -> Marker { Marker() }
  func updateNSView(_ view: Marker, context: Context) {
    guard view.hand != hand else { return }
    view.hand = hand
    view.window?.invalidateCursorRects(for: view)
  }
}

private struct SourceLink<Content: View>: View {
  let enabled: Bool
  let action: () -> Void
  @ViewBuilder let content: (Bool) -> Content
  @State private var hovered = false

  var body: some View {
    if enabled {
      Button(action: action) { content(hovered).contentShape(Rectangle()) }
        .buttonStyle(.plain).background(ButtonRegion(hand: true))
        .onHover { hovered = $0 }
    } else {
      content(false).allowsHitTesting(false)
    }
  }
}

struct Composer: View {
  let input: Input
  @ObservedObject var media: Media
  @ObservedObject var voice: Voice
  var meta: Metadata { media.meta }
  var openSource: () -> Void = {}
  let camera: () -> Void, mic: () -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 12) {
        Editor(input: input).frame(height: media.height)
        let linked = meta.openableURL != nil
        if !meta.displayLabel.isEmpty {
          HStack {
            HStack(spacing: 5) {
              SourceLink(enabled: linked, action: openSource) { hovered in
                HStack(spacing: 5) {
                  Image(systemName: meta.time == nil ? "link" : "play")
                  Text(meta.displayLabel).lineLimit(1)
                }.foregroundStyle(hovered ? Color.blue : .primary).frame(height: 26)
              }
              Button {
                input.handle(.remove)
              } label: {
                Image(systemName: "xmark").font(.system(size: 9))
              }.buttonStyle(MicroStyle()).background(ButtonRegion())
            }.padding(.horizontal, 9).frame(height: 26).background(
              .gray.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
            if let time = meta.time {
              SourceLink(enabled: linked, action: openSource) { _ in
                Text(time).monospaced().foregroundStyle(.blue).padding(.horizontal, 9).frame(
                  height: 26
                ).background(.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
              }
            }
          }
        }
        if let q = meta.quote {
          Text(q).lineLimit(2).lineSpacing(3).foregroundStyle(Color.primary.opacity(0.78)).padding(.horizontal, 10)
            .padding(.vertical, 4).frame(
              maxWidth: .infinity, alignment: .leading
            ).background(.gray.opacity(0.04)).overlay(alignment: .leading) {
              Rectangle().fill(.gray.opacity(0.3)).frame(width: 2)
            }
        }
        if voice.state == .recording || !media.images.isEmpty {
          HStack(spacing: 10) {
            if voice.state == .recording { VoiceStrip(voice: voice) }
            if !media.images.isEmpty {
              ScrollView(.horizontal) {
                HStack(spacing: 8) {
                  ForEach(Array(media.images.enumerated()), id: \.offset) { index, image in
                    Image(nsImage: image).resizable().scaledToFill()
                      .frame(width: 72, height: 44).clipShape(RoundedRectangle(cornerRadius: 8))
                      .contentShape(Rectangle()).onTapGesture { media.preview(index) }
                      .background(ButtonRegion(hand: true))
                      .overlay(alignment: .topTrailing) {
                        Button {
                          media.remove(index)
                        } label: {
                          Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white).frame(width: 15, height: 15).background(
                              .black.opacity(0.6), in: Circle())
                        }.buttonStyle(MicroStyle()).background(ButtonRegion())
                      }
                  }
                }
              }.scrollIndicators(.hidden).frame(
                width: min(
                  voice.state == .recording ? 232 : 580, CGFloat(media.images.count * 80 - 8)),
                height: 44)
            }
          }
        }
      }.padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 14)
      Divider()
      HStack(spacing: 18) {
        Button(action: camera) { Image(systemName: "camera") }.buttonStyle(MicroStyle()).background(ButtonRegion())
        Button(action: mic) {
          switch voice.state {
          case .preparing, .finalizing: ProgressView().controlSize(.small)
          case .unavailable: Image(systemName: "mic.slash")
          case .recording: Image(systemName: "stop.fill").foregroundStyle(.red)
          case .idle: Image(systemName: "mic")
          }
        }.buttonStyle(MicroStyle()).background(ButtonRegion())
        Spacer()
        Button {
          input.handle(.save)
        } label: {
          HStack {
            Text("保存").fontWeight(.medium)
            Image(systemName: "return").padding(4).background(
              Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
          }
        }.buttonStyle(MicroStyle()).background(ButtonRegion())
      }.font(.system(size: 13)).padding(.horizontal, 16).frame(height: 40).background(
        .gray.opacity(0.05))
    }.frame(width: 620).font(.system(size: 12)).buttonStyle(.plain).modifier(Glass())
      .dropDestination(for: URL.self) { urls, _ in
        let images = urls.compactMap(Picture.load)
        if !images.isEmpty { input.attach(images) }
        return !images.isEmpty
      }
  }
}
struct Card: View {
  let note: Note, edit: () -> Void, remove: () -> Void
  let openSource: () -> Void
  var snapshotURL: URL?
  var openSnapshot: () -> Void = {}
  var previewHover = false
  @State private var hovering = false
  var hover: Bool { previewHover || hovering }
  var body: some View {
    let linked = note.meta.openableURL != nil
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(stamp(note.meta.date, "HH:mm")).monospacedDigit().foregroundStyle(Color.primary.opacity(0.76))
        Spacer()
        if hover {
          if let snapshotURL {
            Button(action: openSnapshot) {
              Image(systemName: snapshotURL.pathExtension == "md" ? "doc.text" : "photo")
            }.buttonStyle(MicroStyle())
          }
          Button(action: edit) { Image(systemName: "square.and.pencil") }.buttonStyle(MicroStyle())
          Button(action: remove) { Image(systemName: "trash") }.buttonStyle(MicroStyle())
        }
        if !hover && note.hasImages {
          Text("\(note.meta.files.count + (note.pending?.count ?? 0)) 图").foregroundStyle(Color.primary.opacity(0.76)).padding(.horizontal, 6)
            .padding(.vertical, 1).background(
              .gray.opacity(0.09), in: RoundedRectangle(cornerRadius: 5))
        }
        if let t = note.meta.time, linked || !hover {
          SourceLink(enabled: linked, action: openSource) { _ in
            Text(t).monospaced().fontWeight(.semibold).foregroundStyle(.blue).padding(
              .horizontal, 6
            ).padding(.vertical, 1).background(
              .blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 5))
          }
        }
      }.frame(height: 24)
      Text(note.body).font(.system(size: 13)).lineSpacing(3).lineLimit(2).allowsHitTesting(false)
      if !note.meta.displayLabel.isEmpty {
        SourceLink(enabled: linked, action: openSource) { hovered in
          Label(note.meta.displayLabel, systemImage: "link").lineLimit(1)
            .foregroundStyle(hovered ? Color.blue.opacity(0.85) : Color.primary.opacity(0.76))
        }
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.clear.contentShape(Rectangle()).onTapGesture(perform: edit))
      .font(.system(size: 11.5)).padding(.horizontal, 12).padding(.vertical, 8).background(
      hover ? Color(nsColor: .controlBackgroundColor) : Color.gray.opacity(0.045), in: RoundedRectangle(cornerRadius: 10)
    ).overlay(RoundedRectangle(cornerRadius: 10).stroke(.gray.opacity(0.18))).onHover {
      hovering = $0
    }
  }
}
enum DrawerTab {
  case today, drafts
  func rows(today: [Note], drafts: [Note]) -> [Note] { self == .today ? today : drafts }
}

struct Drawer: View {
  var size: CGSize?
  var previewHover: UUID?
  var tab: DrawerTab = .today
  var drafts: [Note] = []
  var openSource: (Note) -> Void = { _ in }
  var snapshotURL: (Note) -> URL? = { _ in nil }
  var openSnapshot: (Note) -> Void = { _ in }
  var select: (DrawerTab) -> Void = { _ in }
  var searching = false
  var query: Binding<String> = .constant("")
  @FocusState private var focused: Bool
  var notes: [Note] { tab.rows(today: today, drafts: drafts).filter { $0.matches(query.wrappedValue) } }
  let today: [Note], folder: () -> Void, edit: (Note) -> Void, remove: (Note) -> Void,
    settings: () -> Void
  func tabButton(_ value: DrawerTab, _ title: String, _ total: Int) -> some View {
    let orange = value == .drafts && total > 0
    return Button { select(value) } label: {
      HStack(spacing: 5) {
        Text(title).font(.system(size: 13.5, weight: tab == value ? .semibold : .regular))
          .foregroundStyle(tab == value ? Color.primary : Color.primary.opacity(0.76))
        Text(String(total)).font(.system(size: 11, weight: .medium)).monospacedDigit()
          .foregroundStyle(orange ? Color(red: 180/255, green: 83/255, blue: 9/255) : Color.primary.opacity(0.76))
          .padding(.horizontal, 6).padding(.vertical, 1)
          .background(orange ? Color(red: 254/255, green: 243/255, blue: 199/255) : Color.gray.opacity(0.1), in: Capsule())
      }.frame(height: 32).contentShape(Rectangle())
    }.accessibilityAddTraits(tab == value ? .isSelected : [])
  }
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 16) {
        tabButton(.today, "今日", today.count)
        tabButton(.drafts, "草稿", drafts.count)
        Spacer()
        Button(action: folder) { Image(systemName: "folder") }
      }.padding(.horizontal, 16).frame(height: 46)
      Divider()
      if searching {
        HStack {
          Image(systemName: "magnifyingglass").foregroundStyle(Color.primary.opacity(0.76))
          TextField("", text: query).textFieldStyle(.plain).focused($focused)
            .onAppear { focused = true }
        }.padding(.horizontal, 16).frame(height: 34)
          .transition(.move(edge: .top).combined(with: .opacity))
        Divider()
      }
      if notes.isEmpty {
        Text(!query.wrappedValue.isEmpty ? "无匹配记录" : (tab == .today ? "暂无记录" : "暂无草稿")).font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.76))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(spacing: 8) {
            ForEach(notes, id: \.draftKey) { n in
              Card(
                note: n, edit: { edit(n) }, remove: { remove(n) },
                openSource: { openSource(n) }, snapshotURL: tab == .today ? snapshotURL(n) : nil,
                openSnapshot: { openSnapshot(n) }, previewHover: n.id == previewHover)
            }
          }.padding(.horizontal, 12).padding(.vertical, 10)
        }
      }
      Divider()
      HStack {
        Circle().fill(.green).frame(width: 6, height: 6)
        Text("本地收件箱")
        Spacer()
        Text(stamp(Date(), "yyyy-MM") + ".md").monospaced()
        Button(action: settings) { Image(systemName: "gearshape") }.contextMenu {
          Button("退出") { NSApp.terminate(nil) }
        }
      }.font(.system(size: 11.5)).foregroundStyle(Color.primary.opacity(0.76)).padding(.horizontal, 14).frame(
        height: 38
      ).background(.gray.opacity(0.05))
    }.frame(
      width: size?.width ?? DrawerLayout.width,
      height: size?.height ?? DrawerLayout.height(for: notes.count)
    ).background(Color(nsColor: .windowBackgroundColor)).clipShape(
      RoundedRectangle(cornerRadius: 14)
    ).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.09))).buttonStyle(
      .plain
    )
  }
}
struct Toast: View {
  let edit: () -> Void, undo: () -> Void
  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: "checkmark.circle.fill").font(.system(size: 16)).foregroundStyle(.green)
      Text("已保存").font(.system(size: 12.5))
      Divider().frame(height: 12).overlay(.white.opacity(0.3))
      Button("补一句", action: edit)
      Button("撤销", action: undo).foregroundStyle(.white.opacity(0.8))
    }
    .buttonStyle(.plain).foregroundStyle(.white).font(.system(size: 12)).padding(.horizontal, 14)
    .frame(height: 36).background(Color(red: 0.102, green: 0.114, blue: 0.129).opacity(0.92))
    .background(.thinMaterial).clipShape(
      Capsule()
    ).overlay(Capsule().strokeBorder(.white.opacity(0.12)))
  }
}

@MainActor final class Media: ObservableObject {
  @Published var height: CGFloat = 34
  var preview: (Int) -> Void = { _ in }
  @Published var meta = Metadata()
  @Published var images = [NSImage]()
  var remove: (Int) -> Void = { _ in }
}

struct VoiceStrip: View {
  @ObservedObject var voice: Voice
  var body: some View {
    HStack(spacing: 8) {
      Circle().frame(width: 8, height: 8).background(Circle().fill(.red.opacity(0.18)).padding(-3))
      TimelineView(.periodic(from: voice.since, by: 1)) { tick in
        let t = max(0, Int(tick.date.timeIntervalSince(voice.since)))
        Text(String(format: "%02d:%02d", t / 60, t % 60)).font(
          .system(size: 13, weight: .semibold, design: .monospaced)
        )
        .foregroundStyle(Color(red: 0.73, green: 0.11, blue: 0.11))
      }
      Spacer()
      HStack(spacing: 3) {
        ForEach(voice.bars.indices, id: \.self) { i in
          Capsule().frame(width: 2.5, height: 3 + 19 * voice.bars[i])
        }
      }.opacity(0.78)
    }.foregroundStyle(Color(red: 0.898, green: 0.282, blue: 0.302))
      .padding(.horizontal, 12).frame(height: 44)
      .background(
        Color(red: 0.992, green: 0.949, blue: 0.949), in: RoundedRectangle(cornerRadius: 10)
      )
      .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.red.opacity(0.21)))
  }
}

extension Note {
  func matches(_ query: String) -> Bool {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return term.isEmpty || [body, meta.title, meta.author, meta.sourceUrl.flatMap { URL(string: $0)?.host }]
      .compactMap { $0 }.contains { $0.localizedStandardContains(term) }
  }
}

private struct MicroStyle: ButtonStyle {
  @State private var hover = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.frame(minWidth: 24, minHeight: 24)
      .background(Color.primary.opacity(configuration.isPressed ? 0.12 : hover ? 0.06 : 0),
        in: RoundedRectangle(cornerRadius: 6))
      .contentShape(Rectangle()).onHover { hover = $0 }
      .scaleEffect(configuration.isPressed ? 0.94 : 1)
      .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
  }
}

private struct Backdrop: NSViewRepresentable {
  func makeNSView(context: Context) -> NSVisualEffectView {
    let view = NSVisualEffectView()
    view.material = .popover
    view.blendingMode = .behindWindow
    view.state = .active
    return view
  }
  func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct Glass: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) var solid
  @Environment(\.displayScale) var scale
  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: 16)
    content.background {
      ZStack {
        if !solid { Backdrop() }
        Color(nsColor: .windowBackgroundColor).opacity(solid ? 1 : 0.34)
      }.allowsHitTesting(false)
    }.clipShape(shape).overlay(shape.strokeBorder(.white.opacity(0.32), lineWidth: 1 / scale))
  }
}
