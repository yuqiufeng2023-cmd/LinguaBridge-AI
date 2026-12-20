import Foundation

@main struct Build110Stage8ESmoke {
  static func main() {
    let config = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "auto", diagnosticsOnly: true)
    func frame(_ time: Double, _ state: RegionCaptureSnapshot.State = .running, video: Bool = true) -> RegionCaptureSnapshot {
      .init(id: config.id, time: time, state: state, text: "", diagnosticFrame: video ? true : nil)
    }
    var probe = RegionPiPProbeLifecycle()
    func tick(_ time: Double, _ snapshot: RegionCaptureSnapshot? = nil, uptime: Double? = nil) -> String? {
      probe.label(expected: config, actual: config, snapshot: snapshot, now: time, uptime: uptime ?? time)
    }
    precondition(tick(100) != nil)
    precondition(tick(219, frame(219, video: false)) != nil)
    precondition(tick(221, frame(221)) == nil && probe.ended)
    precondition(tick(222, frame(222)) == nil)
    probe = .init()
    precondition(tick(100, frame(100)) != nil)
    for i in 1...4 { precondition(tick(100 + Double(i), frame(100)) != nil) }
    precondition(tick(111, frame(111, .paused, video: false)) != nil)
    precondition(tick(113, frame(113)) == nil)
    probe = .init()
    precondition(tick(103, frame(100)) != nil)
    precondition(tick(112) != nil)
    precondition(tick(112.01) == nil)
    probe = .init()
    precondition(tick(100) != nil)
    for i in 0..<172800 {
      let t = 100 + Double(i) * 0.5
      precondition(tick(t, frame(t)) == "已收到广播视频帧")
    }
    let end = 86500.0
    precondition(tick(end, frame(end, .stopped, video: false)) == nil)
    probe = .init()
    precondition(tick(100, frame(100)) != nil)
    precondition(tick(101, frame(101)) != nil)
    precondition(tick(102, frame(100)) == nil)
    probe = .init()
    precondition(tick(101, frame(101)) != nil)
    precondition(tick(100, frame(100)) == nil)
    probe = .init()
    precondition(tick(100, frame(100), uptime: 50) != nil)
    precondition(tick(101, frame(101), uptime: 49) == nil)
    probe = .init()
    precondition(tick(100, frame(100)) != nil)
    precondition(probe.label(expected: config, actual: nil, snapshot: nil, now: 101, uptime: 101) == nil)
    probe = .init()
    precondition(tick(100, frame(100)) != nil)
    precondition(tick(100, frame(100, .paused, video: false)) == nil)
    print("PASS: Stage 8E diagnostic watchdog, start expiry, stale lease, duplicate and lifecycle heartbeat rejection, stop/revoke, clock rollback, 172800 video callbacks / 24h simulated")
  }
}
