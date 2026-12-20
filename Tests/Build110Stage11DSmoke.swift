import Foundation
@main struct Build110Stage11DSmoke {
  static func main() {
    var gate = RegionSubtitleGate(strictRevision: true)
    let empty = RegionVideoCaption.empty
    func caption(_ authorized: Bool = true, _ original: Bool = true, _ translated: Bool = true) -> RegionVideoCaption {
      gate.videoCaption(authorized: authorized, showOriginal: original, showTranslation: translated)
    }
    precondition(caption() == empty)
    for i in 0..<20_000 {
      gate.reset()
      let text = "ciao \(i)"
      gate.observe(text); precondition(caption() == empty)
      gate.observe(text); precondition(caption().original == text && caption().translated.isEmpty)
      precondition(caption(true, false, true).isEmpty)
      let request = gate.nextRequest()!
      for _ in 0..<5 {
        precondition(caption(false).isEmpty)
        precondition(gate.outstanding == request && gate.nextRequest() == nil)
      }
      precondition(gate.finish(request, output: "你好"))
      precondition(caption() == RegionVideoCaption(original: text, translated: "你好"))
      precondition(caption(true, false, true) == RegionVideoCaption(original: "", translated: "你好"))
      precondition(caption(true, true, false) == RegionVideoCaption(original: text, translated: ""))
      precondition(caption(true, false, false).isEmpty && caption(false).isEmpty)
      gate.observe(""); precondition(caption().isEmpty)
      gate.observe(text); precondition(caption().isEmpty)
      gate.observe(text); precondition(caption().translated == "你好" && gate.nextRequest() == nil)
      gate.observe("new"); precondition(caption().isEmpty)
      gate.observe("new"); let stale = gate.nextRequest()!
      gate.observe("other"); precondition(!gate.finish(stale, output: "过期"))
      precondition(caption().isEmpty)
    }
    let epoch = RegionVideoPlaybackEpoch()
    var evidence = RegionVideoFrameEvidence()
    gate.reset(); gate.observe("ciao"); gate.observe("ciao")
    let req = gate.nextRequest()!; precondition(gate.finish(req, output: "你好"))
    epoch.update(playing: true); let ticket = epoch.ticket()
    precondition(evidence.record(pts: 10, uptime: 100) == .newFrame)
    func authorized(_ now: Double, _ pts: Double, _ playing: Bool) -> Bool {
      epoch.permits(ticket) && evidence.permits(playbackTime: pts, uptime: now, playing: playing)
    }
    precondition(!caption(authorized(100.5, 10.5, true)).isEmpty)
    precondition(caption(authorized(102.01, 10.5, true)).isEmpty)
    precondition(caption(authorized(100.5, 12, true)).isEmpty)
    precondition(caption(authorized(100.5, 10.5, false)).isEmpty)
    epoch.update(playing: false); epoch.update(playing: true)
    precondition(caption(authorized(100.5, 10.5, true)).isEmpty)
    print("PASS Stage 11D: 20,000 caption cycles; display modes, read-only rendering, cache reuse, source change, stale response, playback evidence and epoch revocation")
  }
}
