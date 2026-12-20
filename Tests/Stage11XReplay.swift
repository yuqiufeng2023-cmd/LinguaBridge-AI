import Foundation
@main struct ConfirmationReplay {
  static func main() throws {
    let channel = RegionCaptureChannel(directory: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
    for mode in ["ordinary", "dynamic", "cloud", "accurate", "dynamicAccurate", "fixture", "status", "frame"] {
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
      config.contentDeduplication = !diagnostic || dynamic ? true : nil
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
      let first = frame("Buongiorno", normal)
      let firstCalls = VNImageRequestHandler.calls
      let firstTick = ReplayClock.now
      precondition(first.previousMatchingTime == nil)
      if diagnostic && !dynamic {
        precondition(frame("Buongiorno", fast) == first && VNImageRequestHandler.calls == firstCalls)
        let second = frame("Buongiorno", normal - fast)
        precondition(second.time == ReplayClock.now && second.text.isEmpty)
        precondition(VNImageRequestHandler.calls == firstCalls + (mode == "frame" ? 0 : 1))
        if mode == "fixture" { precondition(second.fixtureCue == .greeting) }
      } else {
        precondition(frame("Buongiorno", fast - 0.125) == first)
        precondition(frame("Buongiorno", 0.125, pts: firstTick) == first && VNImageRequestHandler.calls == firstCalls)
        let stable = frame("Buongiorno", 0)
        precondition(stable.text == "Buongiorno" && stable.previousMatchingTime == first.time && VNImageRequestHandler.calls == firstCalls + 1)
        precondition(frame("Buongiorno", fast) == stable)
        buffer.set(12 * buffer.stride + 24 * 4, 1)
        let changed = frame("No", normal - fast)
        precondition(changed.previousMatchingTime == nil && changed.cueID != stable.cueID)
        precondition(dynamic ? changed.text.isEmpty : changed.text == "No")
        let second = frame("No", fast)
        precondition(second.previousMatchingTime == changed.time && second.text == "No" && second.cueID != stable.cueID)
        buffer.set(12 * buffer.stride + 24 * 4, 2)
        let blank = frame("", normal)
        precondition(blank.text.isEmpty && blank.cueID == nil)
        precondition(frame("Sì", fast) == blank)
        let candidate = frame("Sì", normal - fast)
        precondition(candidate.previousMatchingTime == nil)
        let error = frame(nil, fast)
        precondition(error.state == .unavailable && error.cueID == nil)
        precondition(frame("Sì", fast) == error)
        let recovered = frame("Sì", normal - fast)
        precondition(recovered.previousMatchingTime == nil)
        ReplayClock.now += 0.0625; handler.broadcastPaused(); ReplayClock.now += 0.0625; handler.broadcastResumed()
        let afterResume = frame("Sì", 0.125)
        precondition(afterResume.previousMatchingTime == nil && afterResume.segmentID != recovered.segmentID)
        let confirmed = frame("Sì", fast)
        precondition(confirmed.text == "Sì" && confirmed.previousMatchingTime == afterResume.time)
      }
      ReplayClock.now += 0.125; handler.broadcastFinished(); precondition(!handler.failed)
      print("PASS 11X actual handler mock replay: \(mode)")
    }
  }
}
