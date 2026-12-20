import Foundation
@main struct Stage8JSmoke {
  static func main() throws {
    let c = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it")
    let other = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it")
    func frame(_ t: Double, _ state: RegionCaptureSnapshot.State = .running, _ text: String = "") -> RegionCaptureSnapshot { .init(id: c.id, time: t, state: state, text: text) }
    func poll(_ l: inout RegionCaptureLifecycle, _ t: Double, _ f: RegionCaptureSnapshot?, actual: RegionCaptureConfig? = c, uptime: Double? = nil) -> RegionCaptureLifecycle.Outcome {
      l.observe(expected: c, actual: actual, snapshot: f, now: t, uptime: uptime ?? t)
    }
    var l = RegionCaptureLifecycle()
    precondition(poll(&l, 100, nil) == .waiting)
    precondition(poll(&l, 220, nil) == .waiting)
    precondition(poll(&l, 221, frame(221)) == .ended)
    precondition(poll(&l, 222, frame(222)) == .ended)
    l = .init(); precondition(poll(&l, 100, frame(100)) == .live)
    precondition(poll(&l, 104, frame(100)) == .live)
    precondition(poll(&l, 105, frame(100)) == .stale)
    precondition(poll(&l, 113, frame(113)) == .ended)
    l = .init(); precondition(poll(&l, 100, frame(100)) == .live)
    precondition(poll(&l, 101, frame(101,.paused)) == .paused)
    precondition(poll(&l, 102, frame(102)) == .live)
    precondition(poll(&l, 103, frame(103,.stopped)) == .ended)
    l = .init(); precondition(poll(&l, 100, frame(100)) == .live)
    precondition(poll(&l, 101, frame(101), actual: other) == .ended)
    l = .init(); precondition(poll(&l, 100, frame(100)) == .live)
    precondition(poll(&l, 101, frame(100,.running,"changed")) == .ended)
    l = .init(); precondition(poll(&l, 100, frame(100)) == .live)
    precondition(poll(&l, 101, frame(101), uptime: 99) == .ended)
    l = .init(); precondition(poll(&l, 100, frame(100)) == .live); l.suspend()
    precondition(poll(&l, 10_000, frame(9999)) == .live)
    l.suspend(); precondition(poll(&l, 20_000, frame(9999)) == .ended)
    l = .init()
    for i in 0...86400 { let t = 100 + Double(i); precondition(poll(&l, t, frame(t)) == .live) }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
    let ch = RegionCaptureChannel(directory: dir)
    try ch.arm(c); try ch.arm(other); try ch.stop(ifMatching: c); precondition(ch.config() == other)
    try ch.stop(ifMatching: other); precondition(ch.configurationIsAbsent)
    print("PASS Stage 8J: start/expiry, stale duplicate, pause/stop, replacement, mutated callback, rollback, suspension, 24h active, owned cleanup")
  }
}
