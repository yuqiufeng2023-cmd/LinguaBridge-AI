// Appended to the real controller; platform AVFAudio declarations are mocked.
extension LiveController {
  @MainActor static func smokeEarlyHandoff() async throws {
    var checks = 0
    func check(_ condition: @autoclosure () -> Bool, _ label: String) {
      precondition(condition(), label); checks += 1
    }
    for rate in [16_000.0, 24_000.0] {
      let max = Int(rate * 2 * LiveHandoffBudget.seconds)
      let b = LiveHandoffBudget(sampleRate: rate, now: 100)!
      check(b.admit(max, now: 100), "exact byte limit")
      check(b.open(now: 103.99), "ready before deadline")
      check(b.admit(max, now: 200), "ordinary post-ready data is no longer staged")
      check(!b.open(now: 200), "no second opening")
      check(b.admit(2, now: 201), "duplicate ready does not poison open gate")
      b.cancel(); check(!b.admit(2), "cancel after ready")
      let overflow = LiveHandoffBudget(sampleRate: rate, now: 100)!
      check(!overflow.admit(max+2, now: 101), "byte overflow")
      check(!overflow.open(now: 101), "overflow cannot open")
      let expired = LiveHandoffBudget(sampleRate: rate, now: 100)!
      check(!expired.open(now: 104), "deadline inclusive")
      check(!expired.admit(2, now: 104), "expired stays failed")
      let chunks = LiveHandoffBudget(sampleRate: rate, now: 100)!
      for _ in 0..<LiveHandoffBudget.chunkLimit { check(chunks.admit(2, now: 101), "bounded chunk") }
      check(!chunks.admit(2, now: 101), "chunk overflow")
      check(!chunks.open(now: 101), "chunk overflow cannot open")
      for bad in [0, -2, 1, Int.max] {
        let invalid = LiveHandoffBudget(sampleRate: rate, now: 100)!
        check(!invalid.admit(bad, now: 101), "invalid count")
      }
      let canceled = LiveHandoffBudget(sampleRate: rate, now: 100)!
      canceled.cancel(); check(!canceled.open(now: 101), "no opening after cancel")
    }
    check(LiveHandoffBudget(sampleRate: .infinity) == nil, "invalid sample rate")
    check(LiveHandoffBudget(sampleRate: 0) == nil, "zero sample rate")
    // Test the production preparation/take path with a real AsyncStream,
    // but no vendor connection and no native microphone.
    let c = LiveController()
    c.active = true; c.resourceSafety.audioOwner = MediaWorkerGate.shared.acquire()!
    let owner = c.resourceSafety.audioOwner!, id = c.generation
    try c.prepareHandoffCapture(id: id)
    check(c.bufferingHandoff && c.installed && c.engine.isRunning, "local engine active")
    check(c.sendTask == nil && !c.ready && c.socket == nil, "no socket consumer before readiness")
    do { try c.prepareHandoffCapture(id: id); preconditionFailure("duplicate tap") }
    catch { checks += 1 }
    do { _ = try c.takeHandoffCapture(id: UUID()); preconditionFailure("old generation") }
    catch { checks += 1 }
    check(c.bufferingHandoff, "stale event cannot consume")
    let originalEngine = c.engine
    for n in 1...3 { _ = c.continuation!.yield(Data([UInt8(n),0])) }
    let stream = try c.takeHandoffCapture(id: id)!
    check(!c.bufferingHandoff && c.preparedCapture == nil && c.engine === originalEngine, "reuse same capture")
    var iterator = stream.makeAsyncIterator()
    for n in 1...3 { let item = await iterator.next(); check(item == Data([UInt8(n),0]), "FIFO order") }
    check(MediaWorkerGate.shared.owns(owner), "same owner")
    c.stop()
    check(!MediaWorkerGate.shared.isBusy && !c.active && c.handoffBudget == nil, "teardown")
    for reason in 0...3 {
      let d = LiveController(); d.active = true
      d.resourceSafety.audioOwner = MediaWorkerGate.shared.acquire()!
      try d.prepareHandoffCapture(id: d.generation)
      switch reason {
      case 0: d.finish()
      case 1: d.audioRouteLost()
      case 2: d.mediaServicesReset()
      default: d.transportFailed(URLError(.timedOut), fallback: "timeout")
      }
      check(!d.active && !d.mayStartNext && d.sendTask == nil && d.preparedCapture == nil && d.handoffBudget == nil, "no replay or restart on failure")
      check(d.status.contains("未补传") && !MediaWorkerGate.shared.isBusy, "discard and release")
    }
    print("PASS Stage16D3B: \(checks) assertions (budget + production controller / platform mocks)")
  }
}
@main struct EarlyHandoffSmoke { @MainActor static func main() async throws { try await LiveController.smokeEarlyHandoff() } }
