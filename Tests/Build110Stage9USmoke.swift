import Foundation

@main struct Build110Stage9USmoke {
  static func main() throws {
    let config = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0.1, y: 0.2, width: 0.5, height: 0.3, landscape: true, language: "it", diagnosticsOnly: true, ocrDiagnostic: true)
    var frameOnly = config; frameOnly.ocrDiagnostic = nil
    var invalid = config; invalid.diagnosticsOnly = nil
    precondition(config.valid && config.isDiagnostic && config.isOCRDiagnostic && config.performsOCR)
    precondition(frameOnly.valid && !frameOnly.performsOCR && !invalid.valid)
    let extent = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    precondition(RegionCaptureGeometry.crop(config: config, extent: extent) != nil)
    precondition(RegionCaptureGeometry.crop(config: frameOnly, extent: extent) == nil)
    precondition(RegionCaptureGeometry.crop(config: config, extent: CGRect(x: 0, y: 0, width: 1080, height: 1920)) == nil)
    precondition(RegionOCRLanguagePlan.resolve(for: config, supported: { _ in ["it"] }) == .fast("it"))
    precondition(RegionOCRLanguagePlan.resolve(for: frameOnly, supported: { _ in preconditionFailure("unexpected Vision probe") }) == nil)
    let segment = UUID()
    func frame(_ t: Double, _ state: RegionCaptureSnapshot.State = .running, complete: Bool = true) -> RegionCaptureSnapshot {
      .init(id: config.id, time: t, state: state, text: "", diagnosticFrame: complete ? true : nil, segmentID: segment, diagnosticOCRCompleted: complete ? true : nil)
    }
    let good = frame(101)
    let legacy = RegionCaptureSnapshot(id: config.id, time: 101, state: .running, text: "", diagnosticFrame: true, segmentID: segment)
    let leaked = RegionCaptureSnapshot(id: config.id, time: 102, state: .running, text: "private text", diagnosticFrame: true, segmentID: segment, diagnosticOCRCompleted: true)
    let cue = RegionCaptureSnapshot(id: config.id, time: 102, state: .running, text: "", diagnosticFrame: true, segmentID: segment, cueID: UUID(), diagnosticOCRCompleted: true)
    let wrong = frame(102, .paused)
    precondition(good.current(for: config, now: 101))
    precondition(!legacy.current(for: config, now: 101) && legacy.current(for: frameOnly, now: 101))
    precondition(!good.current(for: frameOnly, now: 101))
    precondition(!leaked.current(for: config, now: 102) && !cue.current(for: config, now: 102) && !wrong.current(for: config, now: 102))
    precondition(good.run?.allows(good, for: config, now: 101) == false)
    let encoded = try JSONEncoder().encode(config)
    let decoded = try JSONDecoder().decode(RegionCaptureConfig.self, from: encoded)
    precondition(decoded == config)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let channel = RegionCaptureChannel(directory: folder)
    try channel.arm(config)
    precondition(channel.claim(config, now: 100))
    try channel.publish(good)
    for rejected in [legacy, leaked, cue, wrong] { try channel.publish(rejected); precondition(channel.latest(for: config, now: 102) == good) }
    let mailbox = try String(contentsOf: channel.sessionDirectory(for: config.id).appendingPathComponent("latest.json"), encoding: .utf8)
    precondition(!mailbox.contains("private text"))
    let failure = frame(103, .unavailable, complete: false)
    try channel.publish(failure)
    precondition(channel.latest(for: config, now: 103) == failure)
    var probe = RegionPiPProbeLifecycle()
    func tick(_ t: Double, _ snapshot: RegionCaptureSnapshot?) -> String? {
      probe.label(expected: config, actual: config, snapshot: snapshot, now: t, uptime: t)
    }
    precondition(tick(100, nil) != nil)
    precondition(tick(101, good) == "区域 OCR 已完成（无文字共享）")
    precondition(tick(102, good) != nil)
    precondition(tick(103, failure) != nil)
    precondition(tick(112, frame(112, .running, complete: false)) != nil)
    precondition(tick(113.01, frame(113.01)) == nil && probe.ended)
    probe = .init()
    precondition(tick(100, nil) != nil)
    precondition(tick(219, RegionCaptureSnapshot(id: config.id, time: 219, state: .running, text: "", diagnosticFrame: true)) != nil)
    precondition(tick(220.01, frame(220.01)) == nil)
    probe = .init()
    for i in 0..<20_000 {
      let t = 100 + Double(i) * 0.5
      precondition(tick(t, frame(t)) == "区域 OCR 已完成（无文字共享）")
    }
    let t = 10100.0
    precondition(tick(t, frame(t, .stopped, complete: false)) == nil)
    try channel.stop(ifMatching: config)
    precondition(channel.configurationIsAbsent)
    print("PASS Stage 9U: 20000 OCR completion heartbeats, mode isolation, actual mailbox rejects text/cue and legacy frames, no translation authorization, stale/failed/lifecycle deadline, ROI and language checks")
  }
}
