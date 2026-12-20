import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
private final class RequestCounter: @unchecked Sendable {
  private let lock = NSLock(); private var value = 0
  func reset() { lock.lock(); defer { lock.unlock() }; value = 0 }
  func increment() { lock.lock(); defer { lock.unlock() }; value += 1 }
  var count: Int { lock.lock(); defer { lock.unlock() }; return value }
}
private final class NativeCloudFixture: URLProtocol {
  static let counter = RequestCounter()
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    Self.counter.increment()
    let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
    client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client!.urlProtocol(self, didLoad: Data(#"{"choices":[{"message":{"content":"你好"}}],"status":"completed","output_text":"你好","candidates":[{"finishReason":"STOP","content":{"parts":[{"text":"你好"}]}}]}"#.utf8))
    client!.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}
@main struct Smoke {
  @MainActor static func main() async throws {
    var count = 0
    func check(_ condition: @autoclosure () -> Bool, _ why: String) { precondition(condition(), why); count += 1 }
    let pair = RegionDynamicApplePair.resolve(source: "it-IT", target: "zh-CN")!
    for i in 0..<120 {
      let id = UUID(), start = Double(i)*100 + 10
      var gate = RegionNativeLiveGate(); check(gate.activate(id), "activate")
      let a = RegionNativeLiveCue(id: UUID(), sessionID: id, pair: pair, source: "Ciao", capturedAt: start)
      let w = gate.begin(a, foreground: true, now: start, cloud: true)!
      check(gate.begin(a, foreground: true, now: start+0.1, cloud: true) == nil, "one in flight")
      check(gate.finish(w, current: a, output: "你好", foreground: true, now: start+0.1) == "你好", "first")
      let b = RegionNativeLiveCue(id: UUID(), sessionID: id, pair: pair, source: "Buongiorno", capturedAt: start+0.2)
      check(gate.begin(b, foreground: true, now: start+0.2, cloud: true) == nil, "rate limit")
      check(gate.caption == nil, "new cue invalidates prior caption")
      check(gate.begin(b, foreground: true, now: start+0.9, cloud: true) == nil, "no early start")
      let next = gate.begin(b, foreground: true, now: start+1, cloud: true)!
      check(!gate.permits(next, current: b, foreground: false, now: start+1.1), "foreground required")
      gate.observe(nil, foreground: false, now: start+1.1)
      check(!gate.permits(next, current: b, foreground: true, now: start+1.2), "sticky revoke")
      check(gate.finish(next, current: b, output: "早上好", foreground: true, now: start+1.2) == nil, "no late publish")
      check(gate.begin(b, foreground: true, now: start+2, cloud: true) == nil, "no replay")
      let c = RegionNativeLiveCue(id: UUID(), sessionID: id, pair: pair, source: "Arrivederci", capturedAt: start+2)
      let last = gate.begin(c, foreground: true, now: start+2, cloud: true)!
      gate.revoke(); check(!gate.activate(UUID()), "held until drain")
      check(gate.finish(last, current: c, output: "再见", foreground: true, now: start+2.1) == nil, "revoked output")
      check(gate.activate(UUID()), "new session after drain")
      check(gate.begin(c, foreground: true, now: start+2.2, cloud: true) == nil, "old cue cannot cross session")
    }
    let providers = [
      Provider(name: "OpenAI", base: "https://api.openai.com/v1", model: "gpt-4.1-mini", mode: .responses),
      Provider(name: "Gemini", base: "https://generativelanguage.googleapis.com/v1beta", model: "gemini-4-hydrogen", mode: .gemini),
      Provider(name: "DeepSeek", base: "https://api.deepseek.com/v1", model: "deepseek-v4-flash", mode: .chat)]
    let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [NativeCloudFixture.self]
    let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
    let secret = "fixture-not-real-key"
    for provider in providers {
      let id = UUID()
      let ticket = try RegionDynamicCloudAuthorization(sessionID: id, sourceID: "it-IT", targetID: "zh-CN", provider: provider, key: secret)
      check(!String(reflecting: ticket).contains(secret), "redacted")
      for wrong in [(UUID(), "it-IT", "zh-CN"), (id, "en-US", "zh-CN"), (id, "it-IT", "zh-TW")] {
        NativeCloudFixture.counter.reset()
        do { _ = try await ticket.translateBound("Ciao", sessionID: wrong.0, sourceID: wrong.1, targetID: wrong.2, session: session) { true }; fatalError("bad identity") }
        catch let err as AppError { check(err.recovery == .pause, "bad identity rejected") }
        check(NativeCloudFixture.counter.count == 0, "identity check before transport")
      }
      for deniedAt in [1,2,3] {
        NativeCloudFixture.counter.reset(); var calls = 0
        do { _ = try await ticket.translateBound("Ciao", sessionID: id, sourceID: "it-IT", targetID: "zh-CN", session: session) { calls += 1; return calls < deniedAt }; fatalError("revocation ignored") }
        catch let err as AppError { check(err.recovery == .pause, "revocation rejected") }
        check(NativeCloudFixture.counter.count == (deniedAt == 3 ? 1 : 0), "no extra request")
      }
      NativeCloudFixture.counter.reset()
      let output = try await ticket.translateBound("Ciao", sessionID: id, sourceID: "it-IT", targetID: "zh-CN", session: session) { true }
      check(output == "你好", "valid provider output")
      check(NativeCloudFixture.counter.count == 1, "one transport request for short cue")
      for source in RegionDynamicApplePair.Source.allCases { for target in RegionDynamicApplePair.Target.allCases {
        let approved = try RegionDynamicCloudAuthorization(sessionID: id, sourceID: source.rawValue, targetID: target.rawValue, provider: provider, key: secret)
        NativeCloudFixture.counter.reset()
        let result = try await approved.translateBound("Test", sessionID: id, sourceID: source.rawValue, targetID: target.rawValue, session: session) { true }
        check(result == "你好" && NativeCloudFixture.counter.count == 1, "supported locale pair")
      }}
      let unsupported = try RegionDynamicCloudAuthorization(sessionID: id, sourceID: "ja-JP", targetID: "zh-CN", provider: provider, key: secret)
      NativeCloudFixture.counter.reset()
      do { _ = try await unsupported.translateBound("Test", sessionID: id, sourceID: "ja-JP", targetID: "zh-CN", session: session) { true }; fatalError("unsupported pair") }
      catch let err as AppError { check(err.recovery == .pause, "unsupported pair rejected") }
      check(NativeCloudFixture.counter.count == 0, "no unsupported request")
      var changed = provider; changed.model = "changed"
      check(!ticket.matches(sessionID: id, sourceID: "it-IT", targetID: "zh-CN", provider: changed, key: secret), "model mismatch")
      check(!ticket.matches(sessionID: id, sourceID: "it-IT", targetID: "zh-CN", provider: provider, key: "other-fixture-key"), "key mismatch")
      check(!ticket.matches(sessionID: id, sourceID: "it-IT", targetID: "zh-CN", provider: nil, key: secret), "removed provider")
    }
    print("PASS \(count) native cloud policy and mocked transport assertions (no real service)")
  }
}
