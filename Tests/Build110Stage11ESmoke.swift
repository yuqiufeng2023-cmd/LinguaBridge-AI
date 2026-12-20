import Foundation

@main struct Build110Stage11ESmoke {
  static func main() {
    let defaults = RegionVideoCaptionStyle(fontSize: .nan, opacity: .infinity)
    precondition(defaults.fontSize == 18 && defaults.opacity == 0.78)
    precondition(RegionVideoCaptionStyle(fontSize: -.infinity, opacity: .nan) == defaults)
    for i in -1000...1000 {
      let style = RegionVideoCaptionStyle(fontSize: Double(i), opacity: Double(i) / 100)
      precondition((14...34).contains(style.fontSize))
      precondition((0...1).contains(style.opacity))
      precondition(style.originalFontSize >= 12 && style.originalFontSize <= style.fontSize)
    }
    let epoch = RegionVideoPlaybackEpoch()
    var gate = RegionSubtitleGate(strictRevision: true)
    var frame = RegionVideoFrameEvidence()
    for i in 0..<20_000 {
      gate.reset(); frame.reset(); epoch.update(playing: false)
      epoch.discontinuity(); precondition(epoch.ticket() == nil)
      epoch.update(playing: true); let before = epoch.ticket()!
      let time = Double(i * 10)
      _ = frame.record(pts: 10, uptime: time)
      gate.observe("ciao"); gate.observe("ciao")
      let old = gate.nextRequest()!
      epoch.discontinuity()
      let after = epoch.ticket()!
      precondition(before != after && !epoch.permits(before) && epoch.permits(after))
      precondition(gate.videoCaption(authorized: epoch.permits(before), showOriginal: true, showTranslation: true).isEmpty)
      frame.reset(); gate.observe("")
      precondition(gate.needsCancellation)
      gate.observe("ciao"); gate.observe("ciao")
      precondition(gate.nextRequest() == nil)
      precondition(!gate.finish(old, output: "过期"))
      let current = gate.nextRequest()!
      precondition(current != old && gate.finish(current, output: "你好"))
      precondition(gate.videoCaption(authorized: epoch.permits(after), showOriginal: false, showTranslation: true).translated == "你好")
      epoch.update(playing: false); epoch.discontinuity()
      precondition(epoch.ticket() == nil && !epoch.permits(after))
      epoch.update(playing: true); precondition(!epoch.permits(after))
    }
    let shared = RegionVideoPlaybackEpoch(); shared.update(playing: true)
    let old = shared.ticket()!
    DispatchQueue.concurrentPerform(iterations: 10_000) { _ in shared.discontinuity() }
    precondition(!shared.permits(old) && shared.ticket() != nil)
    shared.update(playing: false)
    DispatchQueue.concurrentPerform(iterations: 10_000) { _ in shared.discontinuity() }
    precondition(shared.ticket() == nil)
    print("PASS Stage 11E: 2,001 style inputs, 20,000 seek/pause/resume and stale-translation cycles, 20,000 concurrent epoch rotations")
  }
}
