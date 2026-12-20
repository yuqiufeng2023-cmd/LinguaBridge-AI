import Foundation
@main struct Build110Stage9OSmoke {
  static func main() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let channel = RegionCaptureChannel(directory: dir)
    let config = RegionCaptureConfig(id: UUID(), armedAt: 1, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it")
    let run = RegionCaptureRun(sessionID: config.id, segmentID: UUID())
    let owner = UUID(), generation = UUID(), hash = String(repeating: "a", count: 64)
    try channel.arm(config)
    try channel.publishFeedback(.init(sessionID: config.id, rendererID: owner, created: 1, digest: hash), for: config)
    var now = 2.0
    func publish(_ cue: UUID, _ text: String) throws {
      now += 0.5
      try channel.publish(.init(id: config.id, time: now, state: .running, text: text, segmentID: run.segmentID, cueID: cue))
    }
    func read() -> RegionLiveRenderCue? {
      guard let latest = channel.latest(for: config, now: now), let cue = latest.cueID,
        channel.permitsLiveDisplay(digest: hash, rendererID: owner, for: config, run: run, source: latest.text, frameTime: latest.time, now: now, uptime: 2, cueID: cue) else { return nil }
      return .init(run: run, generation: generation, rendererID: owner, cueID: cue, text: "你好")
    }
    let a = UUID(), b = UUID()
    var gate = RegionLiveRenderGate(), raster = RegionLiveRasterCache<String>()
    try publish(a, "ciao")
    let first = read()!
    precondition(gate.select(first) && raster.select(first.text))
    precondition(raster.image(make: { $0 }) == first.text)
    // Source changes while the raster is being made, with identical translated pixels.
    try publish(b, "salve")
    let second = read()!
    precondition(first.text == second.text && first != second)
    precondition(!gate.permits(first, current: second, allowed: true))
    precondition(gate.select(second) && !raster.select(second.text))
    precondition(gate.permits(second, current: read(), allowed: true))
    precondition(!gate.permits(second, current: read(), allowed: false))
    try channel.revokeFeedback(for: config, rendererID: owner)
    precondition(read() == nil && !gate.permits(second, current: read(), allowed: true))
    precondition(gate.select(nil) && raster.select(nil))
    precondition(gate.permits(nil, current: nil, allowed: true))
    precondition(!gate.permits(nil, current: first, allowed: true))
    precondition(!gate.permits(nil, current: nil, allowed: false))
    let changedOwner = RegionLiveRenderCue(run: run, generation: generation, rendererID: UUID(), cueID: b, text: second.text)
    let changedGeneration = RegionLiveRenderCue(run: run, generation: UUID(), rendererID: owner, cueID: b, text: second.text)
    let changedRun = RegionLiveRenderCue(run: .init(sessionID: run.sessionID, segmentID: UUID()), generation: generation, rendererID: owner, cueID: b, text: second.text)
    for different in [changedOwner, changedGeneration, changedRun] {
      _ = gate.select(second)
      precondition(!gate.permits(second, current: different, allowed: true))
    }
    var builds = 0
    _ = gate.select(nil); _ = raster.select(nil)
    for _ in 0..<20_000 {
      let cue = RegionLiveRenderCue(run: run, generation: generation, rendererID: owner, cueID: UUID(), text: "same")
      precondition(gate.select(cue))
      _ = raster.select(cue.text)
      precondition(raster.image(make: { builds += 1; return $0 }) == "same")
      precondition(gate.permits(cue, current: cue, allowed: true))
      precondition(!gate.permits(cue, current: nil, allowed: true))
    }
    precondition(builds == 1)
    print("PASS Stage 9O: real mailbox replacement/revocation at enqueue, same-text cue identity, blank/owner/run/generation isolation; 20000 cue changes with one raster build")
  }
}
