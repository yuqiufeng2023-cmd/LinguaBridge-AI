import Foundation

@main struct Build110Stage8XSmoke {
  @MainActor static func main() async {
    let gate = MediaWorkerGate()
    let root = gate.acquire()!
    let child = gate.acquireChild(of: root)!
    precondition(gate.owns(root) && !gate.owns(child))
    precondition(gate.acquireChild(of: root) == nil)
    precondition(gate.acquireChild(of: UUID()) == nil)
    // Simulate scan or capture session ending before its cancelled request.
    let worker = Task { @MainActor in
      defer { gate.release(child) }
      let until = ContinuousClock.now.advanced(by: .milliseconds(50))
      while ContinuousClock.now < until { await Task.yield() }
    }
    worker.cancel(); gate.release(root); gate.release(root)
    precondition(!gate.owns(root) && gate.isBusy)
    precondition(gate.acquireChild(of: root) == nil)
    for _ in 0..<100 { precondition(gate.acquire() == nil) }
    await worker.value
    precondition(!gate.isBusy)
    for i in 0..<10_000 {
      let parent = gate.acquire()!
      let sub = gate.acquireChild(of: parent)!
      gate.release(root); gate.release(child)
      precondition(gate.isBusy && gate.owns(parent))
      if i.isMultiple(of: 2) {
        gate.release(parent); gate.release(parent)
        precondition(gate.acquire() == nil && gate.acquireChild(of: parent) == nil)
        gate.release(sub)
      } else {
        gate.release(sub); gate.release(sub)
        precondition(gate.acquire() == nil && gate.owns(parent))
        let next = gate.acquireChild(of: parent)!
        gate.release(sub)
        precondition(gate.acquireChild(of: parent) == nil)
        gate.release(parent)
        precondition(gate.acquire() == nil)
        gate.release(next)
      }
      precondition(!gate.isBusy)
    }
    print("PASS Stage 8X: cancellation drain across root/child, stale/duplicate releases, 10000 mixed release cycles")
  }
}
