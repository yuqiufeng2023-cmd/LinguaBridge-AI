import Foundation
@main struct Fix4Smoke {
  static func main() {
    var checks = 0
    func check(_ condition: @autoclosure () -> Bool, _ label: String) {
      precondition(condition(), label); checks += 1
    }
    for rate in [16_000.0, 24_000.0, 48_000.0] {
      let b = LiveHandoffBudget(sampleRate: rate, now: 100, parallel: true)!
      let block = Int(rate / 50) * 2
      for i in 0..<2_950 { check(b.admit(block, now: 100 + Double(i)/50), "59s audio with realistic callback frequency") }
      check(b.open(now: 159.5), "open before absolute expiry")
      for _ in 0..<2_950 { b.consume(block) }
      for _ in 0..<200 { check(b.admit(block, now: 250), "4s ordinary queue after catch-up") }
      check(!b.admit(2, now: 250), "post-open bound after catch-up")
      let full = LiveHandoffBudget(sampleRate: rate, now: 100, parallel: true)!
      check(full.admit(Int(rate*120), now: 159), "exact staging cap")
      check(full.open(now: 159.9), "full backlog can open")
      check(!full.admit(2, now: 160), "open does not bypass byte cap")
      let expired = LiveHandoffBudget(sampleRate: rate, now: 100, parallel: true)!
      check(!expired.open(now: 160), "absolute expiry")
      let released = LiveHandoffBudget(sampleRate: rate, now: 100, parallel: true)!
      check(released.admit(Int(rate*20), now: 110), "10s backlog")
      check(released.open(now: 111), "10s backlog opened")
      released.consume(Int(rate*20))
      check(released.admit(Int(rate*8), now: 130), "return to short queue")
      check(!released.admit(2, now: 130), "short queue fails closed")
      let cancelled = LiveHandoffBudget(sampleRate: rate, now: 100, parallel: true)!
      check(cancelled.open(now: 101), "open empty")
      cancelled.cancel(); check(!cancelled.admit(2, now: 102), "cancel stays closed")
    }
    check(LiveHandoffBudget.setupSeconds(sessionRemaining: 100, earlyHandoff: true, stagedRemaining: 40) == 15, "inherited normal handshake")
    check(LiveHandoffBudget.setupSeconds(sessionRemaining: 100, earlyHandoff: true, stagedRemaining: 8) == 8, "remaining staged budget")
    check(LiveHandoffBudget.setupSeconds(sessionRemaining: 6, earlyHandoff: true, stagedRemaining: 20) == 6, "session cap")
    check(LiveHandoffBudget.setupSeconds(sessionRemaining: 100, earlyHandoff: true) == 4, "serial handoff unchanged")
    check(LiveHandoffBudget.setupSeconds(sessionRemaining: 100, earlyHandoff: false, stagedRemaining: 1) == 15, "normal handshake unchanged")
    check(LiveHandoffBudget.setupSeconds(sessionRemaining: 100, earlyHandoff: true, stagedRemaining: 0) == 0, "expired staging")
    check(LiveHandoffBudget.setupSeconds(sessionRemaining: .nan, earlyHandoff: false) == 0, "invalid budget")
    print("PASS Fix4: \(checks) assertions (portable production budget)")
  }
}
