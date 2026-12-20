import Foundation

@main struct Build110Stage16F3Smoke {
  @MainActor static func main() async {
    var checks = 0
    func check(_ condition: Bool, _ label: String) { precondition(condition, label); checks += 1 }
    for cancelFirst in [false, true] {
      for terminalAt in [0, 1, 2, 5, 10, 100] {
        let gate = MediaWorkerGate()
        let owner = gate.acquire()!
        var polls = 0, parentEnded = false
        let worker = Task { @MainActor in
          defer { gate.release(owner); parentEnded = true }
          if cancelFirst { withUnsafeCurrentTask { $0?.cancel() } }
          await MediaNativeDrain.waitUntilTerminal(isTerminal: { polls >= terminalAt }, pause: {
            check(!Task.isCancelled, "cleanup independent of parent cancellation")
            check(gate.owns(owner) && gate.acquire() == nil, "gate remains held until terminal")
            check(!parentEnded, "parent cannot exit early")
            polls += 1
            await Task.yield()
          })
          check(polls == terminalAt, "exact terminal boundary")
          check(Task.isCancelled == cancelFirst, "parent cancellation preserved")
        }
        await worker.value
        check(parentEnded && !gate.isBusy, "lease freed only after terminal")
        let next = gate.acquire()!
        gate.release(owner)
        check(gate.owns(next), "stale release cannot free next task")
        gate.release(next)
      }
    }
    let gate = MediaWorkerGate(); let owner = gate.acquire()!
    var entered = false, terminal = false, ended = false
    let parent = Task { @MainActor in
      defer { gate.release(owner); ended = true }
      await MediaNativeDrain.waitUntilTerminal(isTerminal: { terminal }, pause: {
        entered = true
        await Task.yield()
      })
      check(Task.isCancelled, "late cancellation preserved")
    }
    while !entered { await Task.yield() }
    parent.cancel()
    for _ in 0..<20 {
      await Task.yield()
      check(!ended && gate.acquire() == nil, "late cancellation cannot release native lease")
    }
    terminal = true
    await parent.value
    check(ended && !gate.isBusy, "late cancellation drains")
    print("PASS Stage16F3 \(checks) assertions (simulated native states)")
  }
}
