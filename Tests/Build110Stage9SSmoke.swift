import Foundation

@main struct Build110Stage9SSmoke {
  static func main() async {
    var watch = RegionVideoOperationWatch()
    precondition(!watch.expired(uptime: .nan))
    precondition(watch.begin(.frame, uptime: .nan) == nil)
    for i in 0..<20_000 {
      let t = Double(i * 30 + 1)
      let a = watch.begin(.frame, uptime: t)!
      precondition(watch.begin(.ocr, uptime: t) == nil)
      precondition(watch.permits(a, uptime: t + 9.99))
      precondition(!watch.expired(uptime: t + 9.99))
      precondition(watch.expired(uptime: t + 10))
      precondition(!watch.permits(a, uptime: t + 10))
      precondition(watch.expired(uptime: t - 1))
      precondition(watch.expired(uptime: .infinity))
      watch.reset()
      let b = watch.begin(.ocr, uptime: t + 11)!
      watch.finish(a)
      precondition(watch.current == b)
      precondition(!watch.permits(a, uptime: t + 11))
      precondition(watch.permits(b, uptime: t + 11))
      watch.finish(b)
      precondition(watch.current == nil)
    }
    var evidence = RegionVideoFrameEvidence()
    var gate = RegionSubtitleGate(strictRevision: true)
    for i in 0..<1000 {
      let t = Double(i * 30 + 1)
      evidence.reset(); gate.reset()
      precondition(evidence.record(pts: t, uptime: t) == .newFrame)
      gate.observe("ciao")
      precondition(evidence.record(pts: t + 0.5, uptime: t + 0.5) == .newFrame)
      gate.observe("ciao")
      let pending = gate.nextRequest()!
      let ticket = watch.begin(.ocr, uptime: t + 0.5)!
      // Independent evidence expiry revokes the caption even before timeout.
      precondition(!evidence.permits(playbackTime: t + 3, uptime: t + 3, playing: true))
      evidence.reset(); gate.observe("")
      precondition(gate.needsCancellation)
      precondition(!gate.finish(pending, output: "旧译文"))
      precondition(watch.permits(ticket, uptime: t + 3))
      precondition(watch.expired(uptime: t + 10.5))
      watch.finish(ticket)
    }
    print("PASS Stage 9S: 20000 deadline/identity cycles; 1000 stale caption sequences; expiry, invalid clock, reset and late completion")
  }
}
