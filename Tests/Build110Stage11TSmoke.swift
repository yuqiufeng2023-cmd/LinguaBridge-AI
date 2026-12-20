import Foundation
@main struct Build110Stage11TSmoke {
  static func main() {
    typealias Gate = RegionCaptureFrameGate
    for interval in [0.5, 1.0] {
      var gate = Gate()
      precondition(gate.admit(at: 0, pts: 10, paused: false, minimumInterval: interval) == .process)
      gate.finish(at: 0.125)
      precondition(gate.admit(at: interval, pts: 10, paused: false, minimumInterval: interval) == .validateOnly)
      precondition(gate.admit(at: interval + 0.001, pts: 10, paused: false, minimumInterval: interval) == .skip)
      precondition(gate.admit(at: interval + 0.002, pts: 11, paused: false, minimumInterval: interval) == .process)
      gate.finish(at: interval + 2)
      precondition(gate.admit(at: interval + 2.249, pts: 12, paused: false, minimumInterval: interval) == .skip)
      precondition(gate.admit(at: interval + 2.25, pts: 12, paused: false, minimumInterval: interval) == .process)
      precondition(gate.admit(at: interval + 4, pts: .nan, paused: false, minimumInterval: interval) == .unavailable)
      precondition(gate.admit(at: interval + 6, pts: 5, paused: false, minimumInterval: interval) == .unavailable)
      precondition(gate.admit(at: interval + 8, pts: 5, paused: false, minimumInterval: interval) == .validateOnly)
      precondition(gate.admit(at: interval + 8.001, pts: 6, paused: false, minimumInterval: interval) == .process)
      gate.reset()
      precondition(gate.admit(at: 0, pts: .nan, paused: true, minimumInterval: interval) == .validateOnly)
      precondition(gate.admit(at: 0.01, pts: .nan, paused: true, minimumInterval: interval) == .skip)
      gate.reset()
      precondition(gate.admit(at: 0, pts: 6, paused: false, minimumInterval: interval) == .process)
      precondition(gate.admit(at: .nan, pts: 7, paused: false, minimumInterval: interval) == .skip)
      precondition(gate.admit(at: 10, pts: 7, paused: false, minimumInterval: .nan) == .skip)
      gate.reset()
      var frames = 0, checks = 0
      for tick in 0..<345_600 {
        switch gate.admit(at: Double(tick) / 4, pts: 1, paused: false, minimumInterval: interval) {
        case .process: frames += 1; gate.finish(at: Double(tick) / 4 + 0.125)
        case .validateOnly: checks += 1
        case .skip: break
        case .unavailable: preconditionFailure()
        }
      }
      precondition(frames == 1 && checks == Int(86400 / interval) - 1)
      precondition(gate.admit(at: 86400, pts: 2, paused: false, minimumInterval: interval) == .process)
    }
    for i in 0..<20_000 {
      let interval = i.isMultiple(of: 2) ? 0.5 : 1.0
      var gate = Gate()
      precondition(gate.admit(at: 0, pts: 0, paused: false, minimumInterval: interval) == .process)
      gate.finish(at: 0.125)
      precondition(gate.admit(at: interval, pts: 0, paused: false, minimumInterval: interval) == .validateOnly)
      precondition(gate.admit(at: interval + 0.001, pts: 1, paused: false, minimumInterval: interval) == .process)
      precondition(gate.admit(at: interval + 0.002, pts: 2, paused: false, minimumInterval: interval) == .skip)
    }
    var cache = RegionSubtitleGate()
    func fill(_ text: String) {
      cache.observe(text); cache.observe(text)
      if let request = cache.nextRequest() { precondition(cache.finish(request, output: "译" + text)) }
    }
    for i in 0..<128 { fill("cue\(i)") }
    fill("cue0")
    for _ in 0..<50_000 { cache.observe("cue0"); precondition(cache.translation == "译cue0" && cache.nextRequest() == nil) }
    fill("new")
    precondition(cache.cacheCount == 128)
    cache.observe("cue0"); cache.observe("cue0"); precondition(cache.nextRequest() == nil)
    cache.observe("cue1"); cache.observe("cue1"); precondition(cache.nextRequest()?.source == "cue1")
    print("PASS Stage 11T: 691200 callbacks, 20000 fresh-frame scenarios, invalid/backward PTS, pause/reset, cooldown, 50000 cache hits and LRU eviction")
  }
}
