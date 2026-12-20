import Foundation

@main struct Build110Stage16E2Smoke {
  @MainActor static func main() {
    var count = 0
    func check(_ value: Bool, _ label: String) { precondition(value, label); count += 1 }
    var p = RegionPiPRetirementRecovery(now: 100)
    check(p.poll(now: 102.99, active: true, suspended: false) == .wait, "first grace")
    check(p.poll(now: 103, active: true, suspended: false) == .retryStop, "first retry")
    check(p.poll(now: 103, active: true, suspended: false) == .wait, "duplicate tick")
    check(p.poll(now: 107.99, active: true, suspended: false) == .wait, "second grace")
    check(p.poll(now: 108, active: true, suspended: false) == .retryStop, "second retry")
    check(p.poll(now: 114.99, active: true, suspended: false) == .wait, "bounded retries")
    check(p.poll(now: 115, active: true, suspended: false) == .needsAttention, "deadline")
    check(p.poll(now: 116, active: false, suspended: false) == .needsAttention, "sticky exhaustion")
    for (began, now) in [(Double.nan, 0), (0, Double.infinity), (0, Double.nan), (-1, 0), (10, 9)] {
      var invalid = RegionPiPRetirementRecovery(now: began)
      check(invalid.poll(now: now, active: true, suspended: false) == .needsAttention, "invalid clock")
    }
    var delayed = RegionPiPRetirementRecovery(now: 0)
    check(delayed.poll(now: 9, active: true, suspended: false) == .retryStop, "delayed poll")
    check(delayed.poll(now: 9.5, active: true, suspended: false) == .wait, "no burst")
    check(delayed.poll(now: 12, active: true, suspended: false) == .retryStop, "minimum retry spacing")
    check(delayed.poll(now: 11, active: true, suspended: false) == .needsAttention, "regressed retry clock")
    // Real media gate, simulated native status/callbacks. No timeout or inactive
    // observation may release the renderer; parent can exit while it retires.
    let gate = MediaWorkerGate()
    for seed in 0..<100 {
      for active in [false, true] {
        for suspended in [false, true] {
          let root = gate.acquire()!
          let renderer = gate.acquireRenderer(of: root)!
          gate.release(root)
          var policy = RegionPiPRetirementRecovery(now: Double(seed))
          var retryCount = 0
          for step in 0...30 {
            let action = policy.poll(now: Double(seed) + Double(step)/2, active: active, suspended: suspended)
            if action == .retryStop { retryCount += 1 }
            check(gate.holdsRenderer(renderer) && gate.acquire() == nil, "retain until callback")
            if step == 30 { check(action == .needsAttention, "bounded recovery") }
          }
          check(retryCount == (active && !suspended ? 2 : 0), "safe retry count")
          // Explicit native terminal acknowledgement, then stale release.
          gate.release(renderer)
          let next = gate.acquire()!
          gate.release(renderer)
          check(gate.owns(next), "stale release cannot affect next task")
          gate.release(next)
        }
      }
    }
    print("PASS Stage16E2: \(count) retirement policy and media ownership assertions (native callbacks simulated)")
  }
}
