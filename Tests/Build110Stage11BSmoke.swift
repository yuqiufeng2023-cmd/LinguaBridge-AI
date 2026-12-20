import Foundation

@main struct Build110Stage11BSmoke {
  static func main() {
    let epoch = RegionVideoPlaybackEpoch()
    precondition(epoch.ticket() == nil && !epoch.permits(nil))
    for i in 0..<20_000 {
      epoch.update(playing: true)
      let old = epoch.ticket()!
      epoch.update(playing: true)
      precondition(epoch.permits(old))
      epoch.update(playing: false)
      precondition(epoch.ticket() == nil && !epoch.permits(old))
      epoch.update(playing: false)
      epoch.update(playing: true)
      let fresh = epoch.ticket()!
      precondition(fresh != old && !epoch.permits(old) && epoch.permits(fresh))
      var frames = RegionVideoFrameEvidence()
      var gate = RegionSubtitleGate(strictRevision: true)
      let t = Double(i * 5 + 1)
      precondition(frames.record(pts: t, uptime: t) == .newFrame)
      gate.observe("ciao")
      precondition(frames.record(pts: t + 0.5, uptime: t + 0.5) == .newFrame)
      gate.observe("ciao")
      let pending = gate.nextRequest()!
      precondition(frames.permits(playbackTime: t + 0.5, uptime: t + 0.6, playing: true))
      precondition(!epoch.permits(old))
      frames.reset(); gate.observe("")
      precondition(gate.needsCancellation && !gate.finish(pending, output: "过期"))
      precondition(frames.record(pts: t + 0.6, uptime: t + 0.6) == .newFrame)
      gate.observe("ciao"); precondition(gate.nextRequest() == nil)
      precondition(frames.record(pts: t + 0.9, uptime: t + 0.9) == .newFrame)
      gate.observe("ciao")
      let next = gate.nextRequest()!
      precondition(epoch.permits(fresh) && gate.finish(next, output: "你好"))
      epoch.update(playing: false)
      precondition(!epoch.permits(fresh))
    }
    DispatchQueue.concurrentPerform(iterations: 20_000) { i in
      epoch.update(playing: i.isMultiple(of: 2)); _ = epoch.permits(epoch.ticket())
    }
    epoch.update(playing: false)
    precondition(epoch.ticket() == nil && !epoch.permits(nil))
    print("PASS Stage 11B: 20,000 rapid pause/resume and stale result cycles; 20,000 concurrent epoch accesses; two fresh observations after interruption")
  }
}
