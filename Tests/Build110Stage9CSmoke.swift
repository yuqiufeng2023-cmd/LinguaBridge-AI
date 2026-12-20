import Foundation
@main struct Stage9CSmoke {
 static func main() throws {
  let fm = FileManager.default
  let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try fm.createDirectory(at: folder, withIntermediateDirectories: false)
  defer { try? fm.removeItem(at: folder) }
  let channel = RegionCaptureChannel(directory: folder)
  let config = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it")
  let owner = UUID(), replacement = UUID()
  let a = String(repeating: "a", count: 64), b = String(repeating: "b", count: 64)
  try channel.arm(config)
  func lease(_ t: Double, _ digest: String = a, _ id: UUID = owner) -> RegionFeedbackLease {
    .init(sessionID: config.id, rendererID: id, created: t, digest: digest)
  }
  let url = channel.sessionDirectory(for: config.id).appendingPathComponent("foreground-feedback.json")
  for i in 0..<2000 {
   let t = 100 + Double(i) * 20
   try channel.publishFeedback(lease(t), for: config)
   precondition(channel.feedbackMatches(digest: a, for: config, uptime: t))
   precondition(!channel.feedbackMatches(digest: b, for: config, uptime: t))
   precondition(!channel.feedbackMatches(digest: a, for: config, uptime: t - 0.1))
   try channel.publishFeedback(lease(t+1), for: config)
   precondition(channel.feedbackMatches(digest: a, for: config, uptime: t+14.99))
   precondition(!channel.feedbackMatches(digest: a, for: config, uptime: t+15))
   try channel.publishFeedback(lease(t+5), for: config)
   precondition(channel.feedbackMatches(digest: a, for: config, uptime: t+15))
   do { try channel.publishFeedback(lease(t+4), for: config); preconditionFailure("backwards write") } catch {}
   try channel.publishFeedback(lease(t+6,b,replacement), for: config)
   try channel.revokeFeedback(for: config, rendererID: owner)
   precondition(channel.feedbackMatches(digest: b, for: config, uptime: t+6))
   try channel.revokeFeedback(for: config, rendererID: replacement)
   precondition(!channel.feedbackMatches(digest: b, for: config, uptime: t+6))
  }
  for invalid in ["", "hello", String(repeating: "z", count: 64), String(repeating: "A", count: 64)] {
   do { try channel.publishFeedback(lease(50000,invalid), for: config); preconditionFailure("bad digest") } catch {}
  }
  try Data("bad data".utf8).write(to: url)
  precondition(!channel.feedbackMatches(digest: a, for: config, uptime: 50000))
  try channel.publishFeedback(lease(50000), for: config)
  precondition(!channel.feedbackMatches(digest: a, for: config, uptime: .nan))
  let next = RegionCaptureConfig(id: UUID(), armedAt: 50100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it", diagnosticsOnly: true)
  try channel.arm(next)
  precondition(!fm.fileExists(atPath: url.path))
  precondition(!channel.feedbackMatches(digest: a, for: config, uptime: 50001))
  do { try channel.publishFeedback(.init(sessionID: next.id, rendererID: owner, created: 50100, digest: a), for: next); preconditionFailure("diagnostic allowed") } catch {}
  try channel.stop()
  for text in ["你 好\n世界", "こん にち は", "안녕 하세요", "New York", "e\u{301}", "中文，测试", "", String(repeating: "中", count: 1500)] {
   precondition(RegionFeedbackLease.key(text) == RegionOverlayFingerprint.key(text))
  }
  #if canImport(CryptoKit)
  precondition(RegionFeedbackLease.nativeDigest(sessionID: config.id, text: "你好") == RegionFeedbackLease.nativeDigest(sessionID: config.id, text: "你 好"))
  precondition(RegionFeedbackLease.nativeDigest(sessionID: config.id, text: "你好") != RegionFeedbackLease.nativeDigest(sessionID: next.id, text: "你好"))
  #endif
  print("PASS Stage 9C: 2000 lease/refresh/revoke cycles, owner isolation, expiry, malformed digests, session cleanup, diagnostic rejection, canonical key parity")
 }
}
