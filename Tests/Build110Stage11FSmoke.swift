import Foundation

@main struct Build110Stage11FSmoke {
  static func main() {
    typealias C = RegionVideoScanCadence
    func delay(_ elapsed: Double, candidate: Bool = true, playing: Bool = true, recovering: Bool = false) -> UInt64 {
      C.delay(started: 0, finished: elapsed, awaitingConfirmation: candidate, playing: playing, recovering: recovering)
    }
    precondition(delay(0) == C.standard)
    precondition(delay(0.1) == 350_000_000)
    precondition(delay(0.25) == 200_000_000)
    precondition(delay(0.3) == C.minimumRest && delay(20) == C.minimumRest)
    for invalid in [Double.nan, .infinity, -.infinity, -1] { precondition(delay(invalid) == C.standard) }
    precondition(C.delay(started: -1, finished: 1, awaitingConfirmation: true, playing: true, recovering: false) == C.standard)
    for i in 0...20_000 {
      let elapsed = Double(i) / 10_000
      let rest = delay(elapsed)
      precondition((C.minimumRest...C.standard).contains(rest))
      precondition(elapsed + Double(rest) / 1e9 >= 0.449999999)
      precondition(delay(elapsed, candidate: false) == C.standard)
      precondition(delay(elapsed, playing: false) == C.standard)
      precondition(delay(elapsed, recovering: true) == C.standard)
    }
    var gate = RegionSubtitleGate(strictRevision: true)
    var evidence = RegionVideoFrameEvidence()
    let epoch = RegionVideoPlaybackEpoch()
    for i in 0..<20_000 {
      gate.reset(); evidence.reset(); epoch.update(playing: true)
      let before = epoch.ticket()!
      let t = Double(i * 5)
      precondition(!gate.awaitingConfirmation)
      precondition(evidence.record(pts: 1, uptime: t) == .newFrame)
      gate.observe("ciao")
      precondition(gate.awaitingConfirmation && gate.nextRequest() == nil)
      precondition(gate.videoCaption(authorized: true, showOriginal: true, showTranslation: true).isEmpty)
      precondition(evidence.classify(pts: 1, uptime: t + 0.1) == .duplicate)
      precondition(gate.nextRequest() == nil)
      precondition(evidence.record(pts: 1.45, uptime: t + 0.45) == .newFrame)
      gate.observe("ciao")
      precondition(!gate.awaitingConfirmation)
      let old = gate.nextRequest()!
      epoch.discontinuity()
      let after = epoch.ticket()!
      precondition(!epoch.permits(before) && epoch.permits(after))
      gate.observe("")
      precondition(!gate.awaitingConfirmation && gate.needsCancellation)
      gate.observe("buongiorno")
      precondition(gate.awaitingConfirmation && gate.nextRequest() == nil)
      gate.observe("buongiorno")
      precondition(!gate.awaitingConfirmation && gate.nextRequest() == nil)
      precondition(!gate.finish(old, output: "过期"))
      let new = gate.nextRequest()!
      precondition(gate.finish(new, output: "早上好"))
      precondition(gate.videoCaption(authorized: epoch.permits(after), showOriginal: false, showTranslation: true).translated == "早上好")
      epoch.update(playing: false)
      precondition(!epoch.permits(after))
    }
    print("PASS Stage 11F: 20,001 cadence inputs, invalid clocks, pause/recovery/stable cadence, 20,000 two-frame and seek isolation cycles")
  }
}
