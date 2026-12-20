import Foundation
@main struct Stage16D2Smoke {
  static func main() {
    var checks = 0
    func check(_ condition: @autoclosure () -> Bool) { precondition(condition()); checks += 1 }
    var h = LiveHeartbeatPolicy(now: 0)
    check(h.tick(now: 0) == .wait)
    check(h.tick(now: 14.999) == .wait)
    guard case .ping(let a) = h.tick(now: 15) else { fatalError("first probe") }
    check(h.tick(now: 15) == .wait)
    check(h.tick(now: 22.999) == .wait)
    check(!h.acceptPong(UUID(), now: 20))
    check(h.acceptPong(a, now: 22.999))
    check(!h.acceptPong(a, now: 23))
    check(h.tick(now: 29.999) == .wait)
    guard case .ping(let b) = h.tick(now: 30) else { fatalError("second probe") }
    check(a != b)
    check(!h.acceptPong(a, now: 31))
    h.eventReceived(now: 37)
    check(!h.eventsQuiet(now: 38))
    check(h.tick(now: 38) == .timeout)
    check(!h.acceptPong(b, now: 38))
    check(h.tick(now: 100) == .timeout)
    var fresh = LiveHeartbeatPolicy(now: 100)
    check(!fresh.acceptPong(b, now: 101))
    check(fresh.tick(now: 114) == .wait)
    check(!fresh.eventsQuiet(now: 129.999))
    check(fresh.eventsQuiet(now: 130))
    fresh.eventReceived(now: 130)
    check(!fresh.eventsQuiet(now: 130))
    check(!LiveHeartbeatPolicy.captureStalled(now: 3.999, started: 0, lastCapture: nil))
    check(LiveHeartbeatPolicy.captureStalled(now: 4, started: 0, lastCapture: nil))
    check(!LiveHeartbeatPolicy.captureStalled(now: 10, started: 0, lastCapture: 9))
    check(LiveHeartbeatPolicy.captureStalled(now: 13, started: 0, lastCapture: 9))
    for i in 0..<1000 {
      let t = Double(i * 100)
      var state = LiveHeartbeatPolicy(now: t)
      guard case .ping(let token) = state.tick(now: t + 15) else { fatalError("probe") }
      check(state.tick(now: t + 16) == .wait)
      check(state.acceptPong(token, now: t + 17))
      check(!state.acceptPong(token, now: t + 18))
      check(state.tick(now: t + 29) == .wait)
    }
    print("Stage16D2 heartbeat policy: \(checks) assertions passed (synthetic monotonic time; no network)")
  }
}
