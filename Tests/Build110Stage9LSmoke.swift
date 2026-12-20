import Foundation
@main struct ReturnTransitionSmoke {
  static func main() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let ch = RegionCaptureChannel(directory: dir)
    let cfg = RegionCaptureConfig(id: UUID(), armedAt: 1, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it")
    try ch.arm(cfg)
    let sid = UUID()
    func frame(_ t: Double, _ text: String = "ciao", _ state: RegionCaptureSnapshot.State = .running,
               segment: UUID? = nil, evidence: Bool = true) -> RegionCaptureSnapshot {
      .init(id: cfg.id, time: t, state: state, text: text,
        previousMatchingTime: evidence && state == .running ? t - 0.6 : nil, segmentID: segment ?? sid)
    }
    let first = frame(3)
    func ticket(_ f: RegionCaptureSnapshot?) -> RegionOfflineReturn {
      var value = RegionOfflineReturn(config: cfg, frame: first, now: 3, source: "it", target: "zh", appleSelected: true)!
      value.depart(at: 4)
      value.reenter(at: 101, uptime: 99, config: cfg, frame: f)
      return value
    }
    let last = frame(100)
    let host = frame(101.1, "host")
    var value = ticket(last)
    func take(_ live: RegionCaptureSnapshot?, now: Double = 101.2, uptime: Double = 99.2,
              apple: Bool = true, foreground: Bool = true) -> String? {
      value.take(config: cfg, frame: live, now: now, uptime: uptime,
        source: "it", target: "zh", appleSelected: apple, foreground: foreground)
    }
    for invalid in [nil, frame(99), frame(100,"conflict"), frame(101.1, "", .paused),
                    frame(101.1, "", .stopped), frame(101.1, segment: UUID()), frame(102)] {
      value = ticket(last)
      precondition(take(invalid) == nil && take(host) == nil)
    }
    for bad in [nil, frame(100, evidence: false), frame(100, RegionOverlayGuard.marker),
                frame(101), frame(100, segment: UUID()), frame(100, "", .wrongOrientation)] {
      value = ticket(bad)
      precondition(take(host) == nil)
    }
    value = ticket(last); precondition(take(host, uptime: 102.01) == nil)
    value = ticket(last); precondition(take(host, now: 104.01) == nil)
    value = ticket(last); precondition(take(host, apple: false) == nil)
    value = ticket(last); precondition(take(host, foreground: false) == nil)
    value = ticket(last); value.discardTransitionFrame(); precondition(take(host) == nil)
    value = ticket(last); precondition(take(frame(100.5, "nuovo")) == "nuovo")
    value = ticket(last); precondition(take(frame(100.5, evidence: false)) == nil)
    value = ticket(last); precondition(take(last, uptime: 102.1) == nil)
    for i in 0..<10_000 {
      value = ticket(last)
      let next = i.isMultiple(of: 2) ? host : frame(101.1, "", .wrongOrientation)
      precondition(take(next) == "ciao" && take(next) == nil)
      precondition(value.recoveryFrame(config: cfg, latest: next, now: 101.2, uptime: 99.2) == nil)
    }
    var life = RegionCaptureLifecycle()
    precondition(life.observe(expected: cfg, actual: cfg, snapshot: first, now: 3, uptime: 1) == .live)
    life.suspend()
    try ch.publish(last)
    value = ticket(ch.latest(for: cfg, now: 101))
    try ch.publish(frame(101.1, "", .wrongOrientation))
    let newest = ch.latest(for: cfg, now: 101.2)
    let retained = value.recoveryFrame(config: cfg, latest: newest, now: 101.2, uptime: 99.2)
    precondition(life.observe(expected: cfg, actual: ch.config(), snapshot: retained, now: 101.2, uptime: 99.2) == .live)
    precondition(life.observe(expected: cfg, actual: ch.config(), snapshot: newest, now: 101.2, uptime: 99.2) == .paused)
    precondition(take(newest) == "ciao")
    try ch.stop()
    print("PASS 9L: 10000 one-shot transitions, real mailbox overwrite after long suspension, orientation, conflicts, clear, dual clocks, segment and permission")
  }
}
