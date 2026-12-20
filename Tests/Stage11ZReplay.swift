import Foundation
@main struct LayoutReplay {
  static func main() throws {
    let channel = RegionCaptureChannel(directory: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
    for mode in ["ordinary", "dynamic", "cloud", "accurate"] {
      let dynamic = ["dynamic", "cloud", "dynamicAccurate"].contains(mode)
      let accurate = ["accurate", "dynamicAccurate"].contains(mode)
      let diagnostic = dynamic || ["fixture", "status", "frame"].contains(mode)
      let normal = accurate ? 1.0 : 0.5
      let fast = accurate ? 0.75 : 0.375
      var config = RegionCaptureConfig(id: UUID(), armedAt: ReplayClock.now,
        x: 0.25, y: 0.25, width: 0.5, height: 0.5, landscape: true,
        language: mode == "fixture" ? "it" : (accurate ? "fr-FR" : "it-IT"))
      if diagnostic {
        config.diagnosticsOnly = true; config.ocrDiagnostic = mode != "frame" ? true : nil
        if dynamic { config.appleDynamicDiagnostic = true; config.appleDynamicTarget = "zh-CN" }
        if mode == "cloud" { config.cloudDynamicDiagnostic = true }
        if mode == "fixture" { config.fixtureDiagnostic = true }
      }
      config.contentDeduplication = false
      try channel.arm(config)
      let handler = SampleHandler(); handler.broadcastStarted(withSetupInfo: nil)
      let buffer = CVPixelBuffer(kCVPixelFormatType_32BGRA)
      VNImageRequestHandler.calls = 0
      func frame(_ text: String?, _ delta: Double, pts: Double? = nil, line: UInt = #line) -> RegionCaptureSnapshot {
        VNImageRequestHandler.text = text; ReplayClock.now += delta
        handler.processSampleBuffer(.init(pts: pts ?? ReplayClock.now, buffer: buffer), with: .video)
        precondition(!handler.failed && !buffer.locked, line: line)
        return channel.latest(for: config, now: ReplayClock.now)!
      }
      let first = frame("L'acqua è pronta", normal)
      let confirmed = frame("L'acqua\nè pronta", fast)
      precondition(confirmed.previousMatchingTime == first.time && confirmed.cueID != nil)
      precondition(RegionFrameStability.normalized(confirmed.text) == "L'acqua è pronta")
      let stable = frame("L'acqua è\tpronta", normal)
      precondition(stable.cueID == confirmed.cueID && stable.previousMatchingTime != nil)
      let expansion = "a " + String(repeating: "\u{1D15E}", count: dynamic ? 100 : 900)
      let overflow = frame(expansion, normal)
      precondition(overflow.text.isEmpty && overflow.cueID == nil && overflow.previousMatchingTime == nil)
      let recovered = frame("L'acqua è pronta", normal)
      precondition(recovered.previousMatchingTime == nil)
      let restored = frame("L'acqua\nè pronta", fast)
      precondition(restored.previousMatchingTime == recovered.time && restored.cueID != confirmed.cueID)
      let change = frame("L'acqua non è pronta", normal)
      precondition(change.previousMatchingTime == nil && change.cueID != restored.cueID)
      ReplayClock.now += 0.125; handler.broadcastFinished(); precondition(!handler.failed)
      print("PASS 11Z handler/mock Vision: line reflow, expansion rejection, recovery, semantic change: \(mode)")
    }
  }
}
