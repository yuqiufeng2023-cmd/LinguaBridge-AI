import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
private final class DynamicFixture: URLProtocol {
  static var count = 0
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    Self.count += 1
    let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
    client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client!.urlProtocol(self, didLoad: Data(#"{"choices":[{"message":{"content":"你好"}}],"status":"completed","output_text":"你好","candidates":[{"finishReason":"STOP","content":{"parts":[{"text":"你好"}]}}]}"#.utf8))
    client!.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}
@main struct Stage9YSmoke {
  @MainActor static func main() async throws {
    let id = UUID(), provider = Provider(name: "fixture", base: "https://fixture.invalid/v1", model: "test", mode: .chat)
    let secret = "test-secret-never-send-real"
    let authorization = try RegionDynamicCloudAuthorization(sessionID: id, sourceID: "it-IT", targetID: "zh-CN", provider: provider, key: secret)
    var changed = provider; changed.model = "changed"
    for _ in 0..<20_000 {
      precondition(authorization.matches(sessionID: id, sourceID: "it-IT", targetID: "zh-CN", provider: provider, key: secret))
      precondition(!authorization.matches(sessionID: UUID(), sourceID: "it-IT", targetID: "zh-CN", provider: provider, key: secret))
      precondition(!authorization.matches(sessionID: id, sourceID: "en-US", targetID: "zh-CN", provider: provider, key: secret))
      precondition(!authorization.matches(sessionID: id, sourceID: "it-IT", targetID: "zh-TW", provider: provider, key: secret))
      precondition(!authorization.matches(sessionID: id, sourceID: "it-IT", targetID: "zh-CN", provider: changed, key: secret))
      precondition(!authorization.matches(sessionID: id, sourceID: "it-IT", targetID: "zh-CN", provider: nil, key: secret))
      precondition(!authorization.matches(sessionID: id, sourceID: "it-IT", targetID: "zh-CN", provider: provider, key: "other"))
    }
    precondition(!String(reflecting: authorization).contains(secret))
    for bad in [Provider(name: "bad", base: "http://fixture.invalid/v1", model: "test", mode: .chat), Provider.ollamaPreset] {
      do { _ = try RegionDynamicCloudAuthorization(sessionID: id, sourceID: "it-IT", targetID: "zh-CN", provider: bad, key: secret); fatalError("bad provider accepted") } catch is AppError {}
    }
    let config = RegionCaptureConfig(id: id, armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it-IT", diagnosticsOnly: true, ocrDiagnostic: true, appleDynamicDiagnostic: true, appleDynamicTarget: "zh-CN", cloudDynamicDiagnostic: true)
    precondition(config.valid && config.isCloudDynamicDiagnostic)
    let bytes = try JSONEncoder().encode(config)
    let serialized = String(decoding: bytes, as: UTF8.self)
    precondition(!serialized.contains(secret) && !serialized.contains(provider.base) && !serialized.contains(provider.id.uuidString))
    let decoded = try JSONDecoder().decode(RegionCaptureConfig.self, from: bytes); precondition(decoded == config)
    var apple = config; apple.cloudDynamicDiagnostic = nil; precondition(apple.valid && !apple.isCloudDynamicDiagnostic && apple != config)
    var bad = config; bad.appleDynamicDiagnostic = nil; precondition(!bad.valid)
    bad = config; bad.appleDynamicTarget = nil; precondition(!bad.valid)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let channel = RegionCaptureChannel(directory: dir)
    try channel.arm(config); precondition(channel.claim(config, now: 100))
    let frame = RegionCaptureSnapshot(id: id, time: 101, state: .running, text: "Buongiorno", previousMatchingTime: 100.5, diagnosticFrame: true, segmentID: UUID(), cueID: UUID(), diagnosticOCRCompleted: true)
    try channel.publish(frame)
    precondition(channel.latest(for: apple, now: 101) == nil)
    let cue = RegionDynamicAppleCue.current(channel.latest(for: config, now: 101), config: config, now: 101)!
    var gate = RegionDynamicAppleGate(); gate.select(cue); let work = gate.begin()!
    let conf = URLSessionConfiguration.ephemeral; conf.protocolClasses = [DynamicFixture.self]
    let session = URLSession(configuration: conf); defer { session.invalidateAndCancel() }
    // Denial before request and denial between wrapper and transport admission.
    for deniedAt in [1, 2, 3] {
      DynamicFixture.count = 0; var checks = 0
      do {
        _ = try await authorization.translate(cue.source, from: "Italian", to: "Simplified Chinese", session: session) { checks += 1; return checks < deniedAt }
        fatalError("revocation ignored")
      } catch let error as AppError { precondition(error.recovery == .pause) }
      precondition(DynamicFixture.count == (deniedAt == 3 ? 1 : 0))
    }
    DynamicFixture.count = 0
    let result = try await authorization.translate(cue.source, from: "Italian", to: "Simplified Chinese", session: session) { true }
    precondition(result == "你好" && DynamicFixture.count == 1)
    for configured in [
      Provider(name: "OpenAI", base: "https://api.openai.com/v1", model: "gpt-4.1-mini", mode: .responses),
      Provider(name: "Gemini", base: "https://generativelanguage.googleapis.com/v1beta", model: "gemini-2.5-flash", mode: .gemini),
      Provider(name: "DeepSeek", base: "https://api.deepseek.com/v1", model: "deepseek-chat", mode: .chat)
    ] {
      let approved = try RegionDynamicCloudAuthorization(sessionID: id, sourceID: "it-IT", targetID: "zh-CN", provider: configured, key: secret)
      DynamicFixture.count = 0
      let output = try await approved.translate(cue.source, from: "Italian", to: "Simplified Chinese", session: session) { true }
      precondition(output == "你好" && DynamicFixture.count == 1)
    }
    print("PASS Stage 9Y: OpenAI Responses, Gemini native, DeepSeek Chat mock responses")
    gate.select(nil); precondition(!gate.finish(work, result: result, current: cue)); precondition(gate.visible(current: cue) == nil)
    try channel.stop(ifMatching: config); precondition(channel.configurationIsAbsent)
    print("PASS Stage 9Y: 20000 consent identity rounds, HTTPS and redaction, real mailbox mode isolation, mock HTTP preflight/late revocation and stale result rejection")
  }
}
