import Foundation

@main struct Build110Stage9ZSmoke {
  static func main() {
    let run = RegionCaptureRun(sessionID: UUID(), segmentID: UUID())
    let nextRun = RegionCaptureRun(sessionID: run.sessionID, segmentID: UUID())
    func cue(_ source: String, _ scope: RegionCaptureRun? = nil) -> RegionDynamicAppleCue {
      .init(run: scope ?? run, cueID: UUID(), source: source)
    }
    func caption(_ cue: RegionDynamicAppleCue, _ text: String = "你好") -> RegionDynamicAppleCaption {
      .init(cue: cue, text: text)
    }
    var policy = RegionDynamicReusePolicy(), gate = RegionDynamicAppleGate()
    let a = cue("Come stai?"), b = cue("Come stai!"), again = cue("Come stai?")
    gate.select(a); let work = gate.begin()!
    precondition(!gate.canBegin && !gate.reuse("你好", current: a))
    precondition(gate.finish(work, result: "你好", current: a))
    policy.remember(gate.caption!, now: 1)
    gate.select(b); precondition(policy.lookup(b, now: 2) == nil)
    gate.select(again); precondition(gate.visible(current: again) == nil)
    let hit = policy.lookup(again, now: 3)!
    precondition(!gate.reuse(hit, current: a))
    precondition(gate.reuse(hit, current: again) && gate.caption?.cue == again && !gate.canBegin)
    precondition(gate.visible(current: a) == nil)
    precondition(policy.lookup(again, now: 300.99) == "你好")
    precondition(policy.lookup(again, now: 301) == nil && policy.count == 0)
    policy.remember(caption(again), now: 302)
    precondition(policy.lookup(cue(again.source, nextRun), now: 303) == nil && policy.count == 0)
    policy.remember(caption(again), now: 304)
    policy.tick(now: 604, activeRun: nil); precondition(policy.count == 0)
    policy.remember(caption(again), now: 605)
    policy.tick(now: 606, activeRun: nextRun); precondition(policy.count == 0)
    policy.remember(caption(again), now: 607)
    precondition(policy.lookup(again, now: .nan) == nil && policy.count == 0)
    precondition(!policy.admit(cloud: true, now: 606))
    precondition(policy.admit(cloud: true, now: 608))
    precondition(!policy.admit(cloud: true, now: 608.99))
    precondition(policy.admit(cloud: false, now: 608.99))
    policy.clearCache(); precondition(!policy.admit(cloud: true, now: 608.999))
    precondition(policy.admit(cloud: true, now: 609))
    policy.remember(caption(cue("Bad target"), "not Chinese"), now: 609)
    precondition(policy.count == 0)
    var lru = RegionDynamicReusePolicy()
    for i in 0..<64 { lru.remember(caption(cue("Line \(i)")), now: Double(i)) }
    precondition(lru.count == 64 && lru.lookup(cue("Line 0"), now: 64) != nil)
    lru.remember(caption(cue("Line 64")), now: 65)
    precondition(lru.count == 64 && lru.lookup(cue("Line 1"), now: 65) == nil && lru.lookup(cue("Line 0"), now: 65) != nil)
    // Same cue reappears after a different cue. Reuse creates a fresh display
    // identity; cancelled work cannot fill cache, even if its text is identical.
    var simulation = RegionDynamicReusePolicy(), state = RegionDynamicAppleGate()
    var misses = 0, hits = 0
    for i in 0..<20_000 {
      let now = Double(i) * 2
      let selected = cue("Subtitle \(i % 8)")
      state.select(selected)
      if let cached = simulation.lookup(selected, now: now) {
        precondition(state.reuse(cached, current: selected)); hits += 1
      } else {
        precondition(simulation.admit(cloud: true, now: now))
        let pending = state.begin()!; misses += 1
        precondition(state.finish(pending, result: "测试译文", current: selected))
        simulation.remember(state.caption!, now: now)
      }
      precondition(state.visible(current: selected)?.cue == selected && simulation.count <= 64 && !state.canBegin)
      state.select(nil); precondition(state.visible(current: selected) == nil)
    }
    // Each of eight keys recurs every 16 seconds; TTL expires on its 19th recurrence.
    let expectedMisses = 8 * ((2500 + 18) / 19)
    precondition(misses == expectedMisses && hits == 20_000 - expectedMisses)
    state.select(a); let obsolete = state.begin()!
    state.select(b); state.select(again)
    precondition(!state.reuse("你好", current: again) && !state.finish(obsolete, result: "旧译文", current: again))
    precondition(state.reuse("你好", current: again) && state.caption?.cue == again)
    print("PASS Stage 9Z: 20000 simulated cues (\(hits) cache hits, \(misses) misses), exact matching, new cue identity, LRU/TTL/run isolation, pause cleanup, monotonic rate admission, stale completion protection")
  }
}
