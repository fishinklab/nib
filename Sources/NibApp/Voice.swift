import AVFoundation
@preconcurrency import Speech
import SwiftUI

enum VoiceState { case idle, preparing, recording, finalizing, unavailable }
@MainActor protocol VoiceTranscriptionService: AnyObject {
  var state: VoiceState { get }
  func prepare() async throws
  func start() throws
  func stop() async -> String
  func cancel()
}

enum VoiceError: Error { case unavailable }
typealias Meter = @Sendable (Double) -> Void
@MainActor protocol AudioSession: AnyObject {
  func begin(_ meter: @escaping Meter) throws
  func finish() async throws -> String
  func discard()
}

@MainActor final class Voice: ObservableObject, VoiceTranscriptionService {
  @Published private(set) var state = VoiceState.idle
  @Published var bars = Array(repeating: 0.0, count: 30)
  var since = Date()
  var busy: Bool { state != .idle && state != .unavailable }
  private var token = UUID()
  private var session: AudioSession?
  private let factory: @MainActor () async throws -> AudioSession
  init(factory: @escaping @MainActor () async throws -> AudioSession = LocalSession.make) {
    self.factory = factory
  }
  static func recordingSample() -> Voice {
    let v = Voice()
    v.state = .recording
    v.since = Date().addingTimeInterval(-12)
    v.bars = (0..<30).map { Double(1 + ($0 * 17 % 23)) / 25 }
    return v
  }
  func prepare() async throws {
    try Task.checkCancellation()
    guard !busy else { throw CancellationError() }
    token = UUID()
    let id = token
    state = .preparing
    do {
      let next = try await factory()
      guard token == id else {
        next.discard()
        throw CancellationError()
      }
      session = next
    } catch {
      if token == id { state = .unavailable }
      throw error
    }
  }
  func start() throws {
    guard state == .preparing, let session else { throw CancellationError() }
    let id = token
    do {
      try session.begin { [weak self] level in
        Task { @MainActor in
          guard let self, self.token == id, self.state == .recording else { return }
          self.bars = Array(self.bars.dropFirst()) + [level]
        }
      }
      since = Date()
      bars = Array(repeating: 0, count: 30)
      state = .recording
    } catch {
      cancel()
      state = .unavailable
      throw error
    }
  }
  func stop() async -> String {
    guard state == .recording, let session else { return "" }
    state = .finalizing
    let id = token
    let result = try? await session.finish()
    guard id == token else { return "" }
    self.session = nil
    state = result == nil ? .unavailable : .idle
    return result ?? ""
  }
  func interrupt(_ job: inout Task<Void, Never>?) {
    job?.cancel()
    job = nil
    cancel()
  }
  func cancel() {
    token = UUID()
    session?.discard()
    session = nil
    state = .idle
  }
}

// tap 在音频线程执行，转换器只由该 tap 串行访问。
private final class Feed: @unchecked Sendable {
  private var input: AVAudioPCMBuffer?
  let converter: AVAudioConverter?
  let stream: AsyncStream<AnalyzerInput>.Continuation?
  let request: SFSpeechAudioBufferRecognitionRequest?
  init(
    from: AVAudioFormat, to: AVAudioFormat?, stream: AsyncStream<AnalyzerInput>.Continuation?,
    request: SFSpeechAudioBufferRecognitionRequest?
  ) throws {
    self.stream = stream
    self.request = request
    converter = to.flatMap { AVAudioConverter(from: from, to: $0) }
    if to != nil && converter == nil { throw VoiceError.unavailable }
  }
  func tap(_ meter: @escaping Meter) -> AVAudioNodeTapBlock {
    { [self] buffer, _ in
      guard buffer.frameLength > 0 else { return }
      if let channel = buffer.floatChannelData?[0] {
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += channel[i] * channel[i] }
        meter(min(1, Double(sqrt(sum / Float(buffer.frameLength))) * 12))
      }
      if let request {
        request.append(buffer)
        return
      }
      guard let converter else { return }
      let format = converter.outputFormat
      let size = ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate)
      guard
        let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size) + 32)
      else { return }
      input = buffer
      defer { input = nil }
      let status = converter.convert(to: out, error: nil) { [self] _, flag in
        guard let buffer = input else {
          flag.pointee = .noDataNow
          return nil
        }
        input = nil
        flag.pointee = .haveData
        return buffer
      }
      if status != .error && out.frameLength > 0 { stream?.yield(AnalyzerInput(buffer: out)) }
    }
  }
}

@MainActor final class LocalSession: AudioSession {
  let engine = AVAudioEngine()
  var analyzer: SpeechAnalyzer?
  var format: AVAudioFormat?
  var stream: AsyncStream<AnalyzerInput>.Continuation?
  var reader: Task<String, Error>?
  var recognizer: SFSpeechRecognizer?
  var request: SFSpeechAudioBufferRecognitionRequest?
  var recognition: SFSpeechRecognitionTask?
  var legacyResult: AsyncThrowingStream<String, Error>.Continuation?
  var tapped = false

  static func offlineRequest(supported: Bool) throws -> SFSpeechAudioBufferRecognitionRequest {
    guard supported else { throw VoiceError.unavailable }
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.requiresOnDeviceRecognition = true
    return request
  }
  static func make() async throws -> AudioSession {
    guard await AVCaptureDevice.requestAccess(for: .audio) else { throw VoiceError.unavailable }
    try Task.checkCancellation()
    let locale = Locale(identifier: "zh-CN")
    let session = LocalSession()
    if SpeechTranscriber.isAvailable,
      let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
    {
      do {
        let module = SpeechTranscriber(locale: supported, preset: .progressiveTranscription)
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
          try await install.downloadAndInstall()
        }
        try Task.checkCancellation()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
        else { throw VoiceError.unavailable }
        let analyzer = SpeechAnalyzer(modules: [module])
        try await analyzer.prepareToAnalyze(in: format)
        let pair = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: pair.stream)
        session.stream = pair.continuation
        session.analyzer = analyzer
        session.format = format
        session.reader = Task {
          var text = ""
          for try await result in module.results where result.isFinal {
            text += String(result.text.characters)
          }
          return text
        }
        return session
      } catch { try Task.checkCancellation() }
    }
    try Task.checkCancellation()
    guard let recognizer = SFSpeechRecognizer(locale: locale),
      recognizer.supportsOnDeviceRecognition
    else {
      throw VoiceError.unavailable
    }
    let auth = await withCheckedContinuation { continuation in
      SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
    }
    guard auth == .authorized else { throw VoiceError.unavailable }
    session.recognizer = recognizer
    session.request = try offlineRequest(supported: recognizer.supportsOnDeviceRecognition)
    return session
  }

  func begin(_ meter: @escaping Meter) throws {
    let node = engine.inputNode
    let source = node.outputFormat(forBus: 0)
    guard source.sampleRate > 0, source.channelCount > 0 else { throw VoiceError.unavailable }
    let feed = try Feed(from: source, to: format, stream: stream, request: request)
    if let recognizer, let request {
      guard recognizer.supportsOnDeviceRecognition, request.requiresOnDeviceRecognition else {
        throw VoiceError.unavailable
      }
      let pair = AsyncThrowingStream<String, Error>.makeStream()
      legacyResult = pair.continuation
      recognition = recognizer.recognitionTask(
        with: request, resultHandler: Self.handler(pair.continuation))
      reader = Task {
        for try await text in pair.stream { return text }
        return ""
      }
    }
    node.installTap(onBus: 0, bufferSize: 2048, format: source, block: feed.tap(meter))
    tapped = true
    try engine.start()
  }
  nonisolated static func handler(_ output: AsyncThrowingStream<String, Error>.Continuation)
    -> @Sendable (SFSpeechRecognitionResult?, Error?) -> Void
  {
    { result, error in
      if let result, result.isFinal {
        output.yield(result.bestTranscription.formattedString)
        output.finish()
      } else if let error {
        output.finish(throwing: error)
      }
    }
  }
  func end() {
    guard tapped else { return }
    engine.inputNode.removeTap(onBus: 0)
    tapped = false
    engine.stop()
    stream?.finish()
    request?.endAudio()
  }
  func finish() async throws -> String {
    end()
    do {
      try await analyzer?.finalizeAndFinishThroughEndOfInput()
      return try await reader?.value ?? ""
    } catch {
      discard()
      throw error
    }
  }
  func discard() {
    end()
    stream?.finish()
    recognition?.cancel()
    legacyResult?.finish()
    reader?.cancel()
    if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
  }
}
