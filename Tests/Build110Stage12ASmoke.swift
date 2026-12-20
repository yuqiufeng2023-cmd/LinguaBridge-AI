import Foundation

@main struct Build110Stage12ASmoke {
  static func main() {
    let run = RegionCaptureRun(sessionID: UUID(), segmentID: UUID())
    let other = RegionCaptureRun(sessionID: run.sessionID, segmentID: UUID())
    func source(_ i: Int) -> String { "Line \(i) " + String(repeating: "a", count: 490) }
    func cue(_ i: Int, _ runID: RegionCaptureRun? = nil) -> RegionDynamicAppleCue {
      .init(run: runID ?? run, cueID: UUID(), source: source(i))
    }
    let large = String(repeating: "汉", count: 240)
    let small = "你好"
    func caption(_ i: Int, _ text: String = large) -> RegionDynamicAppleCaption { .init(cue: cue(i), text: text) }
    func weight(_ i: Int, _ text: String) -> Int { source(i).utf8.count + text.utf8.count }
    precondition(RegionDynamicAppleText.target(large) == large)
    var cache = RegionDynamicReusePolicy()
    var model: [(id: Int, text: String, created: Double)] = []
    var seed: UInt64 = 1234567
    func random(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1; return Int((seed >> 32) % UInt64(n)) }
    var budgetEvictions = 0
    for step in 0..<20_000 {
      let now = Double(step) / 10
      model.removeAll { now - $0.created >= 300 }
      let id = random(110)
      switch random(250) {
      case 0: cache.clearCache(); model.removeAll()
      case 1: cache.tick(now: now, activeRun: other); model.removeAll()
      case 2...50:
        let expected = model.firstIndex { $0.id == id }.map { index -> String in
          let hit = model.remove(at: index); model.append(hit); return hit.text
        }
        precondition(cache.lookup(cue(id), now: now) == expected)
      default:
        let text = random(5) == 0 ? small : large
        cache.remember(caption(id, text), now: now)
        model.removeAll { $0.id == id }
        model.append((id, text, now))
        while model.count > 64 || model.reduce(0, { $0 + weight($1.id, $1.text) }) > 65_536 {
          if model.count <= 64 { budgetEvictions += 1 }
          model.removeFirst()
        }
      }
      let expectedBytes = model.reduce(0) { $0 + weight($1.id, $1.text) }
      precondition(cache.count == model.count && cache.bytes == expectedBytes && cache.bytes <= 65_536 && cache.count <= 64)
    }
    precondition(budgetEvictions > 0)
    // Deterministic pressure; touching the oldest keeps it, but not its TTL.
    cache = .init()
    for i in 0..<53 { cache.remember(caption(i), now: Double(i)) }
    precondition(cache.count == 53 && cache.lookup(cue(0), now: 53) == large)
    for i in 53..<60 { cache.remember(caption(i), now: Double(i)); precondition(cache.bytes <= 65_536) }
    precondition(cache.lookup(cue(0), now: 60) == large && cache.lookup(cue(1), now: 60) == nil)
    precondition(cache.lookup(cue(0), now: 300) == nil)
    cache.tick(now: 600, activeRun: nil); precondition(cache.count == 0 && cache.bytes == 0)
    cache.remember(caption(1), now: 601)
    precondition(cache.lookup(cue(1), now: .nan) == nil && cache.bytes == 0)
    // Memory warning uses clearCache only: current caption, pending work,
    // authorization and cloud admission clock belong to separate state.
    var gate = RegionDynamicAppleGate()
    let first = cue(1); gate.select(first)
    let work = gate.begin()!; precondition(gate.finish(work, result: small, current: first))
    cache.remember(gate.caption!, now: 602)
    precondition(cache.admit(cloud: true, now: 602))
    cache.clearCache()
    precondition(cache.bytes == 0 && gate.visible(current: first)?.text == small)
    precondition(!cache.admit(cloud: true, now: 602.5))
    let next = cue(2); gate.select(next); let pending = gate.begin()!
    cache.clearCache(); precondition(gate.pending == pending && !gate.canBegin)
    gate.select(first); precondition(!gate.finish(pending, result: small, current: first))
    precondition(cache.admit(cloud: true, now: 603))
    print("PASS Stage 12A: 20000 modeled operations, byte/count caps, replacement, expiry, run/clock isolation, memory-warning gate and rate retention; random byte evictions \(budgetEvictions)")
  }
}
