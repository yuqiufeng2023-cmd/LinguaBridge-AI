import Foundation

@main struct Build110Stage9RSmoke {
  static func main() async {
    var recovery = RegionVideoRecovery()
    precondition(!recovery.recovering)
    precondition(recovery.retryDelay(recoverable: false) == nil)
    precondition(recovery.retryDelay(recoverable: true) == 450_000_000)
    precondition(!recovery.acceptedFrame())
    recovery.interruptEvidence() // Pause, invalid frame, or discontinuity.
    precondition(!recovery.acceptedFrame())
    precondition(recovery.retryDelay(recoverable: true) == 900_000_000)
    precondition(recovery.retryDelay(recoverable: true) == 1_800_000_000)
    for _ in 0..<1000 { // No success or duplicate evidence may refill budget.
      precondition(recovery.retryDelay(recoverable: true) == nil)
    }
    precondition(recovery.failures == 3)
    // A real recovery is two accepted distinct fresh frames; duplicates do not
    // call acceptedFrame in the production loop.
    for _ in 0..<20_000 {
      var budget = RegionVideoRecovery()
      precondition(budget.retryDelay(recoverable: true) == 450_000_000)
      precondition(!budget.acceptedFrame())
      precondition(budget.acceptedFrame())
      precondition(!budget.recovering)
      precondition(budget.retryDelay(recoverable: true) == 450_000_000)
      precondition(budget.retryDelay(recoverable: false) == nil)
    }
    // Exercise production evidence and revision gate through a failure.
    var frame = RegionVideoFrameEvidence()
    var gate = RegionSubtitleGate(strictRevision: true)
    for i in 0..<1000 {
      let t = Double(i * 4 + 1)
      frame.reset(); gate.reset(); recovery = RegionVideoRecovery()
      precondition(frame.record(pts: t, uptime: t) == .newFrame)
      gate.observe("ciao")
      precondition(frame.record(pts: t + 0.5, uptime: t + 0.5) == .newFrame)
      gate.observe("ciao")
      let pending = gate.nextRequest()!
      frame.reset(); gate.observe("")
      precondition(recovery.retryDelay(recoverable: true) != nil)
      precondition(gate.needsCancellation && !frame.permits(playbackTime: t + 0.5, uptime: t + 0.5, playing: true))
      precondition(!gate.finish(pending, output: "过期"))
      precondition(frame.record(pts: t + 1, uptime: t + 1) == .newFrame)
      gate.observe("ciao"); precondition(!recovery.acceptedFrame())
      precondition(frame.record(pts: t + 1, uptime: t + 1.1) == .duplicate)
      precondition(gate.nextRequest() == nil && recovery.recovering)
      precondition(frame.record(pts: t + 1.5, uptime: t + 1.5) == .newFrame)
      gate.observe("ciao"); precondition(recovery.acceptedFrame())
      precondition(gate.translation.isEmpty)
      let fresh = gate.nextRequest()!
      precondition(gate.finish(fresh, output: "你好"))
    }
    let sleeper = Task { () -> Bool in
      do { try await Task.sleep(nanoseconds: RegionVideoRecovery.retryDelays[2]); return false }
      catch { return Task.isCancelled }
    }
    sleeper.cancel()
    let cancelled = await sleeper.value
    precondition(cancelled)
    print("PASS Stage 9R: capped backoff, permanent errors, fresh-frame recovery, 20000 recovery cycles, 1000 stale reply sequences, cancelled sleep")
  }
}
