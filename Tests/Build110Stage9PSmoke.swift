import Foundation

@main struct Build110Stage9PSmoke {
  @MainActor static func main() async throws {
    var gate = RegionSubtitleGate(strictRevision: true)
    func stable(_ text: String) { gate.observe(text); gate.observe(text) }
    stable("A"); let a = gate.nextRequest()!
    stable(" A "); precondition(!gate.needsCancellation && gate.isCurrent(a))
    stable("B"); stable("A")
    precondition(gate.needsCancellation && !gate.isCurrent(a) && gate.nextRequest() == nil)
    precondition(!gate.finish(a, output: "stale") && gate.cacheCount == 0)
    let next = gate.nextRequest()!; precondition(gate.finish(next, output: "valid"))
    stable("B"); stable("A"); precondition(gate.translation == "valid" && gate.nextRequest() == nil)
    for i in 0..<20_000 {
      stable("cue \(i)"); let old = gate.nextRequest()!
      gate.observe(""); stable("cue \(i)")
      precondition(gate.needsCancellation && gate.nextRequest() == nil)
      gate.fail(old)
      let fresh = gate.nextRequest()!
      gate.fail(old); precondition(gate.isCurrent(fresh))
      precondition(gate.finish(fresh, output: "valid \(i)") && gate.cacheCount <= 128)
    }
    var c = RegionCaptureConsumer(requireCueID: true)
    let first = UUID(), second = UUID()
    c.observe(text: "A", time: 1, cueID: first)
    c.observe(text: "A", time: 1.5, cueID: first)
    let old = c.nextRequest()!
    c.observe(text: "A", time: 2, cueID: first)
    precondition(!c.needsCancellation)
    // Same text, new producer identity, even when the intermediate cue is lost.
    c.observe(text: "A", time: 3, previousMatchingTime: 2.5, cueID: second)
    precondition(c.needsCancellation && c.nextRequest() == nil)
    c.fail(old); let fresh = c.nextRequest()!
    c.fail(old); precondition(c.permits(fresh, cueID: second))
    c.observe(text: nil, time: nil)
    precondition(c.needsCancellation && !c.finish(fresh, output: "stale") && c.gate.cacheCount == 0)
    // A cooperative cancellation fixture: physical worker still holds the gate
    // until its defer executes, then a newly stable subtitle becomes eligible.
    gate.reset(); stable("slow"); let slow = gate.nextRequest()!
    var entered = false, exited = false
    let worker = Task { @MainActor in
      defer { gate.fail(slow); exited = true }
      entered = true
      do { try await Task.sleep(nanoseconds: 10_000_000_000); fatalError("not cancelled") }
      catch { precondition(Task.isCancelled) }
    }
    while !entered { await Task.yield() }
    stable("new"); precondition(gate.needsCancellation)
    worker.cancel()
    precondition(!exited && gate.nextRequest() == nil)
    await worker.value
    precondition(exited && gate.nextRequest()?.source == "new")
    print("PASS Stage 9P: 20000 strict revision cycles, cache and stale cleanup, capture identity, cooperative cancellation and drain")
  }
}
