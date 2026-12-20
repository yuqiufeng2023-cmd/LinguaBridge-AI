import Foundation

@main struct Build110Stage11PSmoke {
  static func main() {
    let now = ContinuousClock().now
    let generation = UUID(), old = UUID(), worker = UUID()
    let deadline = RegionForegroundRequestDeadline(generation: generation, worker: worker, now: now)
    precondition(deadline.expires == now.advanced(by: .seconds(15)))
    precondition(deadline.permits(generation: generation, now: now))
    precondition(deadline.permits(generation: generation, now: deadline.expires.advanced(by: .nanoseconds(-1))))
    precondition(!deadline.permits(generation: generation, now: deadline.expires))
    precondition(deadline.expired(generation: generation, now: deadline.expires))
    precondition(!deadline.expired(generation: old, now: deadline.expires))
    precondition(!deadline.permits(generation: old, now: now))
    // Same run, different worker: the retiring worker cannot clear a new token.
    let replacement = RegionForegroundRequestDeadline(generation: generation, worker: UUID(), now: now)
    precondition(replacement != deadline)
    var active: RegionForegroundRequestDeadline? = replacement
    if active == deadline { active = nil }
    precondition(active == replacement)
    // Each request receives its own budget; elapsed playback/session time is irrelevant.
    let later = RegionForegroundRequestDeadline(generation: generation, worker: UUID(), now: now.advanced(by: .seconds(86_400)))
    precondition(later.permits(generation: generation, now: now.advanced(by: .seconds(86_414))))
    precondition(later.expired(generation: generation, now: now.advanced(by: .seconds(86_415))))
    // Deterministic simulated monotonic offsets on either side of the cutoff.
    for i in 0..<20_000 {
      let start = now.advanced(by: .milliseconds(Int64(i) * 317))
      let current = RegionForegroundRequestDeadline(generation: generation, worker: UUID(), now: start)
      let offset = Int64((i * 197) % 30_001)
      let sample = start.advanced(by: .milliseconds(offset))
      precondition(current.permits(generation: generation, now: sample) == (offset < 15_000))
      precondition(current.expired(generation: generation, now: sample) == (offset >= 15_000))
      precondition(!current.permits(generation: old, now: sample))
      precondition(!current.expired(generation: old, now: sample))
    }
    print("PASS Stage 11P: 20,000 simulated monotonic deadline samples; exact cutoff, generation isolation, worker token replacement, 24-hour later request")
  }
}
