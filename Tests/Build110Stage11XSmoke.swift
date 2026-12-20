import Foundation
@main struct ConfirmationCadenceSmoke {
  static func main() {
    for (normal, fast) in [(0.5, 0.375), (1.0, 0.75)] {
      var s = RegionFrameStability(); var g = RegionCaptureFrameGate()
      func admit(_ now: Double, _ pts: Double, paused: Bool = false) -> RegionCaptureFrameGate.Admission {
        g.admit(at: now, pts: pts, paused: paused, minimumInterval: normal, confirmationPending: s.awaitingConfirmation)
      }
      precondition(admit(0, 100) == .process)
      precondition(s.observe(text: "Sì", time: 100, pts: 100) == nil && s.awaitingConfirmation)
      let firstCue = s.cueID
      g.finish(at: 0.125)
      precondition(admit(fast - 0.001, 101) == .skip)
      precondition(admit(fast, 100) == .skip)
      precondition(admit(fast, 99) == .skip)
      precondition(admit(fast, .nan) == .skip)
      precondition(admit(fast, 101, paused: true) == .skip)
      precondition(admit(fast, 100 + fast) == .process)
      precondition(s.observe(text: "Si\u{300}", time: 100 + fast, pts: 100 + fast) == 100)
      precondition(!s.awaitingConfirmation && s.cueID == firstCue)
      g.finish(at: fast)
      precondition(admit(2 * fast, 102) == .skip)
      precondition(admit(fast + normal, 100 + fast + normal) == .process)
      let start = fast + normal
      precondition(s.observe(text: "No", time: 100 + start, pts: 100 + start) == nil && s.awaitingConfirmation && s.cueID != firstCue)
      g.finish(at: start + fast)
      precondition(admit(start + fast + 0.249, 103) == .skip)
      precondition(admit(start + fast + 0.25, 100 + start + fast + 0.25) == .process)
      precondition(s.observe(text: "   ", time: 104, pts: 104) == nil && !s.awaitingConfirmation && s.cueID == nil)
      for raw in ["LBPIP6E", String(repeating: "a", count: 4097), ""] {
        _ = s.observe(text: "No", time: 105, pts: 105)
        precondition(s.awaitingConfirmation)
        precondition(s.observe(text: raw, time: 106, pts: 106) == nil && !s.awaitingConfirmation)
      }
      _ = s.observe(text: "No", time: 107, pts: 107)
      precondition(s.observe(text: "No", time: 107, pts: 107) == nil && !s.awaitingConfirmation)
      s.reset(); g.reset()
      var starts = [Double]()
      for i in 0..<10_000 {
        let t = Double(i) / 128
        if admit(t, t) == .process {
          if let prior = starts.last { precondition(t - prior >= fast) }
          starts.append(t)
          precondition(s.observe(text: "cue \(i)", time: t, pts: t) == nil)
          g.finish(at: t)
        }
      }
      precondition(starts.count > 1 && starts.count <= Int(78.125 / fast) + 1)
      print("PASS cadence \(normal) -> \(fast), \(starts.count) attempts / 10000 callbacks, cooldown, blank/error/reset, duplicate/invalid/paused")
    }
    precondition(RegionCaptureWorkGate.effectiveInterval(2, confirmationPending: true) == 2)
    precondition(RegionCaptureWorkGate.effectiveInterval(.nan, confirmationPending: true).isNaN)
  }
}
