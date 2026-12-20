import Foundation

enum ProbeStats { static var reads = 0; static var results = 1 }
@main struct BoundedReplay {
  static func main() throws {
    let channel = RegionCaptureChannel(directory: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
    for mode in ["ordinary", "dynamic", "fixture", "status"] {
      var config = RegionCaptureConfig(id: UUID(), armedAt: ReplayClock.now,
        x: 0.25, y: 0.25, width: 0.5, height: 0.5, landscape: true, language: mode == "fixture" ? "it" : "it-IT")
      if mode != "ordinary" {
        config.diagnosticsOnly = true; config.ocrDiagnostic = true
        if mode == "dynamic" { config.appleDynamicDiagnostic = true; config.appleDynamicTarget = "zh-CN" }
        if mode == "fixture" { config.fixtureDiagnostic = true }
      }
      try channel.arm(config)
      let handler = SampleHandler(); handler.broadcastStarted(withSetupInfo: nil)
      let buffer = CVPixelBuffer(kCVPixelFormatType_32BGRA)
      func frame(_ text: String, _ count: Int) -> RegionCaptureSnapshot {
        VNImageRequestHandler.text = text; ProbeStats.results = count; ProbeStats.reads = 0
        ReplayClock.now += 0.5
        handler.processSampleBuffer(.init(pts: ReplayClock.now, buffer: buffer), with: .video)
        precondition(!handler.failed && !buffer.locked)
        return channel.latest(for: config, now: ReplayClock.now)!
      }
      _ = frame("Buongiorno", 1)
      let stable = frame("Buongiorno", 1)
      if mode == "ordinary" || mode == "dynamic" { precondition(stable.text == "Buongiorno" && stable.previousMatchingTime != nil) }
      let overflow = frame(String(repeating: "中", count: 100_000), 40)
      precondition(ProbeStats.reads == (mode == "status" ? 0 : 1))
      precondition(overflow.text.isEmpty && overflow.previousMatchingTime == nil && overflow.cueID == nil && overflow.fixtureCue == nil)
      precondition(overflow.state == (mode == "ordinary" ? .unavailable : .running))
      let first = frame("Buongiorno", 1)
      precondition(first.previousMatchingTime == nil)
      let second = frame("Buongiorno", 1)
      if mode == "ordinary" || mode == "dynamic" { precondition(second.text == "Buongiorno" && second.previousMatchingTime == first.time && second.cueID != stable.cueID) }
      if mode == "fixture" { precondition(second.fixtureCue != nil) }
      let exact = frame(String(repeating: "a", count: 4096), 1)
      if mode == "ordinary" { precondition(exact.text.utf8.count == 4096 && exact.state == .running) }
      let over = frame(String(repeating: "a", count: 2048), 2)
      precondition(over.text.isEmpty && ProbeStats.reads == (mode == "status" ? 0 : 2))
      ReplayClock.now += 0.125; handler.broadcastFinished(); precondition(!handler.failed)
    }
    print("PASS 11W actual handler / mock Vision: four modes, oversized Unicode, exact/over budget, old cue revocation, two-frame recovery")
  }
}
