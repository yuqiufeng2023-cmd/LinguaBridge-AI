import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private final class PartFixture: URLProtocol {
  static var count = 0
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    Self.count += 1
    let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
    client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client!.urlProtocol(self, didLoad: Data(#"{"choices":[{"message":{"content":"Hello"}}],"data":{"translations":[{"translatedText":"Hello"}]}}"#.utf8))
    client!.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

@main struct Stage9HSmoke {
  @MainActor static func main() async throws {
    let conf = URLSessionConfiguration.ephemeral
    conf.protocolClasses = [PartFixture.self]
    let session = URLSession(configuration: conf)
    defer { session.invalidateAndCancel() }
    let chat = Provider(name: "test", base: "https://fixture.invalid/v1", model: "test", mode: .chat)
    for provider in [chat, Provider.googleTranslatePreset] {
      let api = TranslationAPI(provider: provider, key: "test-key", session: session)
      for size in [4, 4096] {
        PartFixture.count = 0
        var checks = 0
        do {
          _ = try await api.translate(String(repeating: "a", count: size), from: "Italian", to: "English",
            authorizePart: { checks += 1; return size == 4096 && checks == 1 })
          fatalError("revocation ignored")
        } catch let error as AppError { precondition(error.recovery == .pause) }
        precondition(checks == (size == 4 ? 1 : 2) && PartFixture.count == checks - 1)
      }
    }
    print("PASS Stage 9H: revoked before first and second chunk, chat and Google, no replay (URLProtocol)")

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let c = RegionCaptureChannel(directory: dir)
    let config = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it")
    try c.arm(config)
    var pause = RegionBroadcastPauseState()
    let owner = UUID(), digest = String(repeating: "a", count: 64)
    func frame(_ t: Double, _ state: RegionCaptureSnapshot.State = .running, _ text: String = "ciao") -> RegionCaptureSnapshot {
      .init(id: config.id, time: t, state: state, text: text, segmentID: pause.segmentID)
    }
    let initial = frame(100).run!
    let legacy = RegionCaptureSnapshot(id: config.id, time: 100, state: .running, text: "ciao")
    try c.publish(legacy)
    let read = c.latest(for: config, now: 100)
    precondition(read == legacy && read?.run == nil && !initial.allows(read, for: config, now: 100))
    precondition(!initial.allows(frame(100), for: config, now: 104.1))
    precondition(!initial.allows(frame(100), for: config, now: .nan))
    precondition(!initial.allows(frame(101, .paused, ""), for: config, now: 101))
    precondition(!RegionCaptureRun(sessionID: UUID(), segmentID: pause.segmentID).allows(frame(101), for: config, now: 101))
    for index in 0..<500 {
      let t = 101 + Double(index) * 4
      try c.publish(frame(t))
      let approved = c.latest(for: config, now: t)!.run!
      try c.publishFeedback(.init(sessionID: config.id, rendererID: owner, created: t, digest: digest), for: config)
      func display(_ now: Double) -> Bool {
        c.permitsLiveDisplay(digest: digest, rendererID: owner, for: config, run: approved,
          source: "ciao", frameTime: t, now: now, uptime: now)
      }
      precondition(display(t))
      precondition(pause.transition(to: true))
      let interrupted = pause.segmentID
      precondition(!pause.transition(to: true) && pause.segmentID == interrupted)
      try c.publish(frame(t + 0.1, .paused, ""))
      precondition(pause.transition(to: false) && !pause.transition(to: false))
      precondition(pause.segmentID == interrupted && approved.segmentID != interrupted)
      try c.publish(frame(t + 0.2, .running, ""))
      try c.publish(frame(t + 0.7))
      // First host read since approval. The pause and resume were overwritten.
      let latest = c.latest(for: config, now: t + 0.8)!
      precondition(!approved.allows(latest, for: config, now: t + 0.8))
      precondition(latest.run!.allows(latest, for: config, now: t + 0.8))
      precondition(!display(t + 0.8))
      try c.publish(frame(t + 1, .running, RegionOverlayGuard.marker))
      let overlay = c.latest(for: config, now: t + 1)!
      precondition(overlay.state == .overlayDetected && overlay.run == latest.run)
      precondition(!latest.run!.allows(overlay, for: config, now: t + 1))
    }
    try c.stop()
    print("PASS Stage 9H: 500 unseen pause/resume cycles in real single-slot IPC, identical OCR and valid digest, owner invalidation, duplicate events, marker, legacy and expiry")
  }
}
