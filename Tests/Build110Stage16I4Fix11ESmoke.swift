import Foundation
@main struct Fix11ESmoke {
  static func main() {
    var count = 0
    func check(_ condition: @autoclosure () -> Bool, _ name: String) {
      precondition(condition(), name); count += 1
    }
    var gate = RegionSubtitleGate(strictRevision: true)
    func stable(_ text: String) { gate.observe(text); gate.observe(text) }
    for i in 0..<1000 {
      gate.reset()
      let now = Double(i) * 10
      gate.observe("A")
      check(gate.nextVideoRequest(cloud: true, uptime: now) == nil, "unconfirmed cue")
      gate.observe("A")
      check(gate.nextVideoRequest(cloud: true, uptime: .nan) == nil, "invalid clock")
      check(gate.nextVideoRequest(cloud: true, uptime: -.infinity) == nil, "invalid clock")
      let a = gate.nextVideoRequest(cloud: true, uptime: now)!
      check(gate.nextVideoRequest(cloud: true, uptime: now + 5) == nil, "one outstanding")
      check(gate.finish(a, output: "甲"), "first translation")
      stable("B")
      check(gate.nextVideoRequest(cloud: true, uptime: now + 0.25) == nil, "rate limit")
      check(gate.outstanding == nil, "no phantom work")
      stable("A")
      check(gate.translation == "甲", "cache not rate limited")
      check(gate.nextVideoRequest(cloud: true, uptime: now + 0.5) == nil, "cached cue not sent")
      gate.observe("")
      stable("C")
      check(gate.nextVideoRequest(cloud: true, uptime: now + 0.75) == nil, "seek does not refill")
      check(gate.nextVideoRequest(cloud: true, uptime: now - 1) == nil, "backward clock")
      let c = gate.nextVideoRequest(cloud: true, uptime: now + 1)!
      check(c.source == "C", "no queued obsolete cue")
      stable("D")
      check(!gate.finish(c, output: "obsolete"), "stale result rejected")
      check(gate.nextVideoRequest(cloud: true, uptime: now + 1.5) == nil, "cancel does not refill")
      let local = gate.nextVideoRequest(cloud: false, uptime: now + 1.5)!
      check(gate.finish(local, output: "丁"), "local translation not throttled")
      gate.reset(keepCache: true)
      stable("E")
      check(gate.nextVideoRequest(cloud: true, uptime: now + 1.75) == nil, "same session reset preserves rate")
      let e = gate.nextVideoRequest(cloud: true, uptime: now + 2)!
      check(gate.finish(e, output: "戊"), "boundary accepted")
      stable("D")
      check(gate.translation == "丁", "cache retained")
      gate.reset(); stable("A")
      check(gate.translation.isEmpty, "new session clears cache")
      check(gate.nextVideoRequest(cloud: true, uptime: now + 2) != nil, "new session starts clean")
    }
    print("PASS \(count) assertions (1000 cycles of production subtitle gate)")
  }
}
