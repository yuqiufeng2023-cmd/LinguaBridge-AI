import Foundation
@main struct Build110Stage9QSmoke {
  static func main() {
    var evidence = RegionVideoFrameEvidence()
    var gate = RegionSubtitleGate(strictRevision: true)
    func feed(_ text: String, _ pts: Double, _ now: Double) {
      switch evidence.record(pts: pts, uptime: now) {
      case .duplicate: break
      case .invalid: gate.observe("")
      case .newSequence: gate.observe(""); gate.observe(text)
      case .newFrame: gate.observe(text)
      }
    }
    feed("ciao", 1, 10)
    for i in 1...1000 {
      feed("ciao", 1, 10 + Double(i)/1000)
      precondition(gate.nextRequest() == nil)
    }
    precondition(evidence.permits(playbackTime: 1.5, uptime: 11, playing: true))
    feed("ciao", 1.5, 11.1)
    let pending = gate.nextRequest()!
    precondition(!evidence.permits(playbackTime: 1.5, uptime: 11.2, playing: false))
    precondition(!evidence.permits(playbackTime: 3.1, uptime: 11.2, playing: true))
    precondition(!evidence.permits(playbackTime: 1.5, uptime: 13.2, playing: true))
    feed("ciao", 1.5, 13.2)
    precondition(gate.needsCancellation && !gate.finish(pending, output: "旧译文"))
    feed("ciao", 1.5, 13.3)
    precondition(gate.nextRequest() == nil)
    feed("ciao", 2, 13.8)
    let resumed = gate.nextRequest()!
    precondition(gate.finish(resumed, output: "你好"))
    feed("ciao", 8, 14)
    precondition(gate.translation.isEmpty)
    feed("ciao", 8.5, 14.5)
    precondition(gate.translation == "你好")
    feed("non ciao", 8.6, 14.6)
    precondition(gate.translation.isEmpty && gate.nextRequest() == nil)
    feed("non ciao", 8.7, 14.7)
    let different = gate.nextRequest()!
    feed("ciao", 8.0, 14.8)
    precondition(gate.needsCancellation && !gate.finish(different, output: "stale"))
    precondition(evidence.classify(pts: .nan, uptime: 16) == .invalid)
    precondition(evidence.classify(pts: 1, uptime: .infinity) == .invalid)
    precondition(evidence.classify(pts: -1, uptime: 16) == .invalid)
    evidence.reset(); gate.reset()
    for i in 0..<20_000 {
      let t = Double(i)*4 + 20
      let cue = "cue \(i)"
      feed(cue, t, t)
      precondition(gate.nextRequest() == nil)
      feed(cue, t, t+0.1)
      precondition(gate.nextRequest() == nil)
      feed(cue, t+0.5, t+0.5)
      let req = gate.nextRequest()!
      precondition(gate.finish(req, output: "译文 \(i)"))
      precondition(gate.cacheCount <= 128)
    }
    print("PASS Stage 9Q: 1000 duplicate frames, pause/freshness/time jumps/rollback, exact cue isolation, 20000 sequence cycles")
  }
}
