import Foundation

@main struct Build110Stage9WSmoke {
  static func main() throws {
    let config = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0.1, y: 0.2, width: 0.8, height: 0.5, landscape: true, language: "it", diagnosticsOnly: true, ocrDiagnostic: true, appleDynamicDiagnostic: true)
    var status = config; status.appleDynamicDiagnostic = nil
    var fixture = status; fixture.fixtureDiagnostic = true
    var ordinary = status; ordinary.diagnosticsOnly = nil; ordinary.ocrDiagnostic = nil
    var invalid = config; invalid.fixtureDiagnostic = true
    var invalid2 = config; invalid2.ocrDiagnostic = nil
    precondition(config.valid && config.isAppleDynamicDiagnostic && !invalid.valid && !invalid2.valid)
    for value in ["", "你好", "Hello 中文", "LBPIP6E", "12345", String(repeating: "a", count: 513)] {
      precondition(RegionDynamicAppleText.source(value) == nil)
    }
    precondition(RegionDynamicAppleText.source("Perché  no?") == "Perché no?")
    precondition(RegionDynamicAppleText.target("Hello") == nil)
    precondition(RegionDynamicAppleText.target("你好 LBPIP6E") == nil)
    precondition(RegionDynamicAppleText.preview(String(repeating: "你", count: 130))?.count == 120)
    let segment = UUID()
    func frame(_ t: Double, _ text: String, _ id: UUID? = nil, evidence: Bool = true, run: UUID? = segment) -> RegionCaptureSnapshot {
      .init(id: config.id, time: t, state: .running, text: text,
        previousMatchingTime: evidence && !text.isEmpty ? t-0.5 : nil,
        diagnosticFrame: true, segmentID: run, cueID: id, diagnosticOCRCompleted: true)
    }
    func cue(_ snap: RegionCaptureSnapshot, at time: Double? = nil) -> RegionDynamicAppleCue? {
      .current(snap, config: config, now: time ?? snap.time)
    }
    let a = frame(101,"Come stai?", UUID())
    precondition(cue(a) != nil && cue(a, at: 105.001) == nil)
    for old in [status, fixture, ordinary] { precondition(!a.current(for: old, now: a.time)) }
    for bad in [frame(102,"A", UUID(), evidence: false), frame(102,"A"), frame(102,"中文", UUID()), frame(102,"A  B", UUID()), frame(102,"A", UUID(), run: nil), frame(102,"", UUID())] {
      precondition(cue(bad) == nil && !bad.compatible(with: config))
    }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let channel = RegionCaptureChannel(directory: dir)
    try channel.arm(config); precondition(channel.claim(config, now: 100))
    try channel.publish(a); precondition(channel.latest(for: config, now: 101) == a)
    let lease = RegionFeedbackLease(sessionID: config.id, rendererID: UUID(), created: 101, digest: String(repeating: "a", count: 64))
    try channel.publishFeedback(lease, for: config)
    precondition(channel.feedbackMatches(digest: lease.digest, for: config, uptime: 102))
    try channel.revokeFeedback(for: config, rendererID: lease.rendererID)
    precondition(!channel.feedbackMatches(digest: lease.digest, for: config, uptime: 102))
    let blank = frame(102, "")
    try channel.publish(blank); precondition(channel.latest(for: config, now: 102) == blank && cue(blank) == nil)
    let again = frame(103,"Come stai?",UUID()); try channel.publish(again)
    precondition(cue(again) != cue(a))
    let raw = try String(contentsOf: channel.sessionDirectory(for: config.id).appendingPathComponent("latest.json"), encoding: .utf8)
    precondition(raw.contains("Come stai?") && !raw.contains("你好"))
    var lifecycle = RegionPiPProbeLifecycle()
    precondition(lifecycle.label(expected: config, actual: config, snapshot: a, now: 101, uptime: 101) != nil)
    precondition(lifecycle.label(expected: config, actual: config, snapshot: again, now: 103, uptime: 103) != nil)
    precondition(lifecycle.label(expected: config, actual: config, snapshot: again, now: 116, uptime: 116) == nil)
    try channel.stop(ifMatching: config); precondition(channel.configurationIsAbsent && channel.latest(for: config, now: 103) == nil)
    var gate = RegionDynamicAppleGate()
    for i in 0..<20_000 {
      let t = 100 + Double(i)*5
      let a = cue(frame(t+0.5,"Come stai?",UUID()))!
      let b = cue(frame(t+1,"Dove sei?",UUID()))!
      let a2 = cue(frame(t+1.5,"Come stai?",UUID()))!
      gate.select(a); let first = gate.begin()!
      precondition(gate.authorizes(first, current: a) && gate.begin() == nil)
      gate.select(b); gate.select(a2)
      precondition(!gate.authorizes(first, current: a2) && gate.begin() == nil)
      precondition(!gate.finish(first, result: "你好", current: a2))
      let next = gate.begin()!
      precondition(gate.finish(next, result: "你好", current: a2))
      precondition(gate.visible(current: a2)?.text == "你好" && gate.visible(current: b) == nil && gate.begin() == nil)
      gate.select(b); let paused = gate.begin()!
      gate.select(nil); gate.select(b)
      precondition(!gate.authorizes(paused, current: b) && !gate.finish(paused, result: "你在哪儿？", current: b))
      let resumed = gate.begin()!
      precondition(!gate.finish(paused, result: "旧结果", current: b))
      precondition(gate.pending == resumed && gate.finish(resumed, result: "你在哪儿？", current: b))
      gate.select(nil); precondition(gate.visible(current: b) == nil)
    }
    print("PASS Stage 9W: 20000 simulated latest-only transitions, cancellation ownership, same-cue revocation, strict stable source & target, dynamic-only real mailbox, digest lease, watchdog & cleanup")
  }
}
