import Foundation
@main struct Smoke {
  static func main() {
    var count = 0
    func check(_ condition: @autoclosure () -> Bool, _ why: String) { precondition(condition(), why); count += 1 }
    typealias P = RegionNativeBackgroundPolicy
    for mask in 0..<128 {
      let b = (0..<7).map { (mask & (1 << $0)) != 0 }
      let allowed = P.canContinue(requested: b[0], declared: b[1], continuous: b[2], running: b[3], protectedData: b[4], authorized: b[5], healthy: b[6])
      check(allowed == (mask == 127), "all seven gates required")
      for foreground in [false, true] {
        check(P.permits(state: .active, foregroundAuthorized: foreground, backgroundAuthorized: allowed) == foreground, "active")
        check(!P.permits(state: .inactive, foregroundAuthorized: foreground, backgroundAuthorized: allowed), "inactive denied")
        check(P.permits(state: .background, foregroundAuthorized: foreground, backgroundAuthorized: allowed) == (foreground && allowed), "background authorization")
      }
    }
    for i in 0..<300 {
      let base = Double(i)*100 + 1
      var p = P()
      p.observeFrame(now: base); check(!p.healthy(now: base), "no activation")
      p.activate(now: base); check(!p.healthy(now: base), "no frame")
      p.observeFrame(now: base + 1); check(p.healthy(now: base + 16), "inclusive gap")
      check(!p.healthy(now: base + 16.001), "expired gap")
      p.observeFrame(now: base + 16.001); check(p.gapLost && !p.healthy(now: base + 16.001), "no revival after gap")
      p.observeFrame(now: base + 17); check(!p.healthy(now: base + 17), "sticky failure")
      var rollback = P(); rollback.activate(now: base); rollback.observeFrame(now: base + 1)
      rollback.observeFrame(now: base); check(rollback.gapLost && !rollback.healthy(now: base + 1), "clock reversal")
      var late = P(); late.activate(now: base); late.observeFrame(now: base + 15.001); check(late.gapLost, "late first frame")
      var normal = P(); normal.activate(now: base)
      for j in 1...8 { normal.observeFrame(now: base + Double(j)*2); check(normal.healthy(now: base + Double(j)*2), "ongoing frame renewal") }
      let id = UUID(), pair = RegionDynamicApplePair.resolve(source: "it-IT", target: "zh-CN")!
      let cue = RegionNativeLiveCue(id: UUID(), sessionID: id, pair: pair, source: "Ciao", capturedAt: base)
      var g = RegionNativeLiveGate(); check(g.activate(id), "activate live")
      check(g.begin(cue, foreground: P.permits(state: .background, foregroundAuthorized: true, backgroundAuthorized: false), now: base, cloud: true) == nil, "unauthorized no send")
      let allow = P.permits(state: .background, foregroundAuthorized: true, backgroundAuthorized: true)
      let w = g.begin(cue, foreground: allow, now: base, cloud: true)!
      check(g.permits(w, current: cue, foreground: allow, now: base+1), "authorized background request")
      g.observe(cue, foreground: false, now: base+1)
      check(!g.permits(w, current: cue, foreground: allow, now: base+1.1), "revoked cannot revive")
      check(g.begin(cue, foreground: allow, now: base+1.1, cloud: true) == nil, "drain before replacement")
      check(g.finish(w, current: cue, output: "你好", foreground: allow, now: base+1.2) == nil && g.caption == nil, "no late output")
      check(g.begin(cue, foreground: allow, now: base+1.3, cloud: true) == nil, "no replay")
      let second = RegionNativeLiveCue(id: UUID(), sessionID: id, pair: pair, source: "Arrivederci", capturedAt: base+2)
      let w2 = g.begin(second, foreground: allow, now: base+2, cloud: true)!
      check(g.finish(w2, current: second, output: "再见", foreground: allow, now: base+2.1) == "再见", "new cue publishes")
      g.observe(second, foreground: false, now: base+2.2); check(g.caption == nil, "revoke clears caption")
    }
    for bad in [Double.nan, Double.infinity, -1] {
      var p = P(); p.activate(now: bad); check(p.gapLost, "invalid start")
      var q = P(); q.activate(now: 0); q.observeFrame(now: bad); check(q.gapLost, "invalid frame")
      var r = P(); r.activate(now: 0); r.observeFrame(now: 1); check(!r.healthy(now: bad), "invalid now")
    }
    print("PASS \(count) background policy and live gate assertions")
  }
}
