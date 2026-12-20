import Foundation
@main struct Stage8TSmoke {
  @MainActor static func main() async throws {
    let gate = MediaWorkerGate()
    let token = gate.acquire()!
    precondition(gate.isBusy && gate.acquire() == nil)
    // Simulate cancellation-ignoring provider: cancellation alone must not release.
    let retiring = Task { @MainActor in
      defer { gate.release(token) }
      let until = ContinuousClock.now.advanced(by: .milliseconds(50))
      while ContinuousClock.now < until { await Task.yield() }
    }
    retiring.cancel()
    for _ in 0..<100 { precondition(gate.acquire() == nil) }
    await retiring.value
    let replacement = gate.acquire()!
    gate.release(token)
    precondition(gate.isBusy && gate.acquire() == nil)
    gate.release(replacement)
    for _ in 0..<10_000 {
      let owner = gate.acquire()!
      precondition(gate.acquire() == nil)
      gate.release(UUID()); precondition(gate.isBusy)
      gate.release(owner); precondition(!gate.isBusy)
    }
    var budget = MediaPayloadBudget(maxItems: 2, maxBytes: 8)
    try budget.add("你好"); try budget.add("ab")
    precondition(budget.bytes == 8 && budget.items == 2)
    do { try budget.add(""); fatalError("item limit bypassed") } catch is MediaSubtitleError {}
    var oversized = MediaPayloadBudget(maxItems: 4, maxBytes: 8)
    do { try oversized.add("你好啊"); fatalError("byte limit bypassed") } catch is MediaSubtitleError {}
    precondition(oversized.bytes == 0 && oversized.items == 0)
    try oversized.add("12345678")
    do { try oversized.add("a"); fatalError("byte limit bypassed") } catch is MediaSubtitleError {}
    precondition(oversized.items == 1 && oversized.bytes == 8)
    for _ in 0..<7201 {
      var window = MediaPayloadBudget(maxItems:512,maxBytes:128_000)
      for _ in 0..<256 { try window.add("ciao"); try window.add("你好") }
      precondition(window.items == 512 && window.bytes == 2560)
    }
    print("PASS Stage 8T: cancellation-retained gate, stale release, 10000 ownership cycles, UTF-8/item budgets and 7201 simulated window resets")
  }
}
