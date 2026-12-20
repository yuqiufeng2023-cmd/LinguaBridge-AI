import Foundation

@main struct Build110Stage9VSmoke {
  static func main() throws {
    let config = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0.1, y: 0.2, width: 0.8, height: 0.5, landscape: true, language: "it", diagnosticsOnly: true, ocrDiagnostic: true, fixtureDiagnostic: true)
    var statusOnly = config; statusOnly.fixtureDiagnostic = nil
    var ordinary = statusOnly; ordinary.diagnosticsOnly = nil; ordinary.ocrDiagnostic = nil
    var invalid = config; invalid.ocrDiagnostic = nil
    var wrongLanguage = config
    wrongLanguage = .init(id: config.id, armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "en", diagnosticsOnly: true, ocrDiagnostic: true, fixtureDiagnostic: true)
    precondition(config.valid && config.isFixtureDiagnostic && config.performsOCR && !invalid.valid && !wrongLanguage.valid)
    precondition(RegionFixtureCue.match("Grazie  mille") == .thanks)
    for raw in ["grazie mille", "Grazie mille!", "Grazie mille private text", "非常感谢", "Grazie mille LBPIP6E", String(repeating: "a", count: 4097), ""] { precondition(RegionFixtureCue.match(raw) == nil) }
    var gate = RegionFixtureGate()
    for i in 0..<20_000 {
      let cue = RegionFixtureCue.allCases[i % 3]
      let t = 100 + Double(i) * 3
      precondition(gate.observe(cue.source, time: t, pts: t) == nil)
      precondition(gate.observe(cue.source, time: t+0.5, pts: t+0.5) == cue)
      precondition(gate.observe(cue.source, time: t+0.5, pts: t+0.5) == nil)
      precondition(gate.observe(cue.caption, time: t+1, pts: t+1) == nil)
      precondition(gate.observe(cue.source, time: t+1.5, pts: t+1.5) == nil)
      gate.reset()
    }
    let segment = UUID()
    func frame(_ t: Double, _ cue: RegionFixtureCue? = nil, text: String = "", completed: Bool = true, state: RegionCaptureSnapshot.State = .running) -> RegionCaptureSnapshot {
      .init(id: config.id, time: t, state: state, text: text, diagnosticFrame: completed ? true : nil, segmentID: segment, diagnosticOCRCompleted: completed ? true : nil, fixtureCue: cue)
    }
    let first = frame(101, .greeting)
    precondition(first.current(for: config, now: 101))
    precondition(!first.current(for: statusOnly, now: 101) && !first.current(for: ordinary, now: 101))
    let bad = [frame(102, .thanks, text: "private text"), frame(102, .thanks, completed: false), frame(102, .thanks, state: .paused)]
    for item in bad { precondition(!item.current(for: config, now: 102)) }
    precondition(first.run?.allows(first, for: config, now: 101) == false)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let channel = RegionCaptureChannel(directory: dir)
    try channel.arm(config); precondition(channel.claim(config, now: 100))
    try channel.publish(first)
    for item in bad { try channel.publish(item); precondition(channel.latest(for: config, now: 102) == first) }
    let path = channel.sessionDirectory(for: config.id).appendingPathComponent("latest.json")
    let raw = try String(contentsOf: path, encoding: .utf8)
    precondition(raw.contains("greeting") && !raw.contains("Buongiorno") && !raw.contains("早上好") && !raw.contains("private text"))
    var lifecycle = RegionPiPProbeLifecycle()
    func tick(_ t: Double, _ snap: RegionCaptureSnapshot?) -> String? { lifecycle.label(expected: config, actual: config, snapshot: snap, now: t, uptime: t) }
    precondition(tick(100, nil) != nil)
    precondition(tick(101, first) == "固定测试译文：早上好")
    let blank = frame(102)
    try channel.publish(blank)
    precondition(tick(102, channel.latest(for: config, now: 102)) == "未匹配稳定测试句")
    let thanks = frame(103, .thanks); try channel.publish(thanks)
    precondition(tick(103, channel.latest(for: config, now: 103)) == "固定测试译文：非常感谢")
    precondition(tick(108, thanks) == "暂无新鲜视频帧；等待恢复")
    precondition(tick(115.01, frame(115.01, .arrival)) == nil && lifecycle.ended)
    try channel.stop(ifMatching: config); precondition(channel.configurationIsAbsent)
    print("PASS Stage 9V: 20000 fixture transitions, duplicate and feedback rejection, mode isolation, actual mailbox enum only, blank/stale/expired cue clearing")
  }
}
