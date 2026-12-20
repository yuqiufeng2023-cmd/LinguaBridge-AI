import Foundation

@main struct Build110Stage8YSmoke {
  @MainActor static func main() {
    let gate = MediaWorkerGate()
    // Exercise all combinations of production policy, with actual ownership gate.
    for _ in 0..<1_000 {
      for starting in [false, true] {
        for active in [false, true] {
          for systemActive in [false, true] {
            for terminal in [false, true] {
              let token = gate.acquire()!
              let waits = RegionPiPRetirementPolicy.requiresAcknowledgement(starting: starting,
                active: active, systemActive: systemActive, terminalCallback: terminal)
              precondition(waits == (!terminal && (starting || active || systemActive)))
              if waits {
                // Simulate cancellation, an inactive system snapshot, and a late start.
                precondition(gate.acquire() == nil)
                precondition(RegionPiPRetirementPolicy.requiresAcknowledgement(starting: true,
                  active: false, systemActive: false, terminalCallback: false))
                precondition(gate.acquire() == nil)
              }
              // Simulate terminal acknowledgement or no native start request.
              gate.release(token)
              let next = gate.acquire()!
              gate.release(token)
              precondition(gate.owns(next))
              gate.release(next)
            }
          }
        }
      }
    }
    print("PASS Stage 8Y: 16000 policy/ownership cases; asynchronous retirement simulation")
  }
}
