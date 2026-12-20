import Foundation
@main struct Build110Stage11NSmoke {
  final class Raster { let text: String; init(_ text: String) { self.text = text } }
  static func main() throws {
    typealias P = RegionDynamicPageState
    typealias C = RegionDynamicOCRClassification
    let run = RegionCaptureRun(sessionID: UUID(), segmentID: UUID())
    let source = RegionDynamicAppleCue(run: run, cueID: UUID(), source: "Andiamo in centro")
    let samples = ["明天去市中心。然后一起吃午饭。", "请联系 Mario Rossi，然后回家。", "中文 AAAAAAAAAAAAAAAAAAAA", "我们一起回家！明天再见。", "你好👨‍👩‍👧‍👦世界。", "中文 12.50 欧元。"]
    var multi = 0, whole = 0
    for i in 0..<20_000 {
      let text = String(String(repeating: samples[i % samples.count], count: 1 + (i / 6) % 4).prefix(120))
      let c = RegionDynamicAppleCaption(cue: source, text: text), cap = 1 + (i / 24) % 120
      let fit: (String) -> Bool = { $0.count <= cap }
      let expected = RegionPiPPreviewPages.split(text, fits: fit).flatMap { P.safePages($0) ? $0 : nil } ?? [text]
      var state = P(); state.select(c, font: 32, fits: fit)
      if expected.count > 1 { multi += 1 } else { whole += 1 }
      precondition(expected.joined() == text && expected.allSatisfy { P.safePages([$0]) })
      for j in expected.indices {
        let t = 10.0 + Double(j) * 10
        let actual = state.proposed(at: t)!
        precondition(actual.0 == j && actual.1 == expected[j])
        precondition(state.permits(c, index: j, text: actual.1, at: t))
        precondition(!state.permits(c, index: j, text: actual.1 + "x", at: t))
        precondition(!state.permits(c, index: j+1, text: actual.1, at: t))
        precondition(C.classify(actual.1) { RegionFeedbackLease.key($0) == RegionFeedbackLease.key(actual.1) } == .overlay)
        precondition(C.classify(actual.1) { _ in false } == .unavailable)
        state.didEnqueue(j, at: t, enqueuedAt: t + 0.1)
      }
      precondition(state.proposed(at: 1000)?.0 == expected.count-1)
      state.suspend(); precondition(state.proposed(at: 2000)?.0 == expected.count-1)
      precondition(state.proposed(at: .nan) == nil && state.proposed(at: -1) == nil)
      let other = RegionDynamicAppleCaption(cue: .init(run: run, cueID: UUID(), source: source.source), text: text)
      state.select(other, font: 32, fits: fit)
      precondition(state.proposed(at: 3000)?.0 == 0)
      precondition(!state.permits(c, index: 0, text: expected[0], at: 3000))
      state.select(nil, font: 32, fits: fit); precondition(state.proposed(at: 4000) == nil)
    }
    precondition(!P.safePages(["你好", "Mario Rossi"]))
    precondition(!P.safePages(["你好", "LBPIP6E 中文"]))
    precondition(!P.safePages(["中文", "123"]))
    precondition(C.classify("L B P I P 6 E") { _ in fatalError("marker first") } == .overlay)
    precondition(C.classify("Ciao Mario") { _ in false } == .source("Ciao Mario"))
    precondition(C.classify("中文 Mario") { _ in false } == .unavailable)
    precondition(C.classify("Mario") { RegionFeedbackLease.key($0) == "中文 Mario" } == .source("Mario"))
    precondition(C.classify(String(repeating:"A", count: 4097)) { _ in fatalError("oversize") } == .unavailable)
    var cache = RegionDynamicRasterCache<Raster>(); let c = RegionDynamicAppleCaption(cue: source, text: "甲乙丙丁")
    precondition(cache.select(c))
    var draws = 0
    func draw(_ s: String) -> Raster? { draws += 1; return Raster(s) }
    let first = cache.image(text:"甲乙", make:draw)
    for _ in 0..<20_000 { precondition(cache.image(text:"甲乙", make:draw) === first) }
    precondition(draws == 1 && cache.image(text:"丙丁", make:draw)?.text == "丙丁" && draws == 2)
    precondition(cache.caption == c)
    cache.clear(); precondition(cache.caption == nil && cache.image(make:draw)?.text == "等待有效字幕")
    // Exercise the existing atomic mailbox with distinct synthetic page digests.
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let channel = RegionCaptureChannel(directory: folder)
    let config = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it", diagnosticsOnly: true, ocrDiagnostic: true, appleDynamicDiagnostic: true)
    try channel.arm(config)
    let a = String(repeating: "a", count: 64), b = String(repeating: "b", count: 64), owner = UUID()
    try channel.publishFeedback(.init(sessionID: config.id, rendererID: owner, created: 101, digest: a), for: config)
    precondition(channel.feedbackMatches(digest: a, for: config, uptime: 101))
    try channel.publishFeedback(.init(sessionID: config.id, rendererID: owner, created: 104, digest: b), for: config)
    precondition(!channel.feedbackMatches(digest: a, for: config, uptime: 104))
    precondition(channel.feedbackMatches(digest: b, for: config, uptime: 104))
    precondition(!channel.feedbackMatches(digest: b, for: config, uptime: 119))
    try channel.revokeFeedback(for: config, rendererID: owner)
    precondition(!channel.feedbackMatches(digest: b, for: config, uptime: 105))
    let overlay = RegionCaptureSnapshot(id: config.id, time: 106, state: .overlayDetected, text: "", segmentID: UUID())
    precondition(overlay.compatible(with: config) && RegionDynamicAppleCue.current(overlay, config: config, now: 106) == nil)
    try channel.stop()
    print("PASS Stage 11N mailbox: page digest replacement, expiry, owner revoke, overlay cannot authorize a source")
    print("PASS Stage 11N: 20,000 simulated dynamic page plans (\(multi) multi, \(whole) whole), exact current cue/page, no Latin-only pages, marker-first/exact OCR classification, 20,000 cached page refreshes")
  }
}
