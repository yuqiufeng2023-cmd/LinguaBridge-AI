import Foundation
@main struct TypographyReplay {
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
      let first = frame("L’acqua", normal)
      precondition(first.previousMatchingTime == nil && (dynamic ? first.text.isEmpty : first.text == "L'acqua"))
      let confirmed = frame("L'acqua", fast)
      precondition(confirmed.text == "L'acqua" && confirmed.previousMatchingTime == first.time && confirmed.cueID != nil)
      for i in 0..<8 {
        let same = frame(i % 2 == 0 ? "L’acqua" : "L'acqua", normal)
        precondition(same.cueID == confirmed.cueID && same.text == confirmed.text && same.previousMatchingTime != nil)
      }
      let question = frame("L’acqua?", normal)
      precondition(question.previousMatchingTime == nil && question.cueID != confirmed.cueID)
      precondition(dynamic ? question.text.isEmpty : question.text == "L'acqua?")
      let stableQuestion = frame("L'acqua?", fast)
      precondition(stableQuestion.previousMatchingTime == question.time && stableQuestion.text == "L'acqua?")
      let renderer = UUID()
      let digest = RegionFeedbackLease.nativeDigest(sessionID: config.id, text: "L’acqua?")!
      try channel.publishFeedback(.init(sessionID: config.id, rendererID: renderer, created: ReplayClock.now, digest: digest), for: config)
      let feedback = frame("L'acqua?", normal)
      precondition(feedback.state == .overlayDetected && feedback.cueID == nil && feedback.text.isEmpty)
      try channel.revokeFeedback(for: config, rendererID: renderer)
      let recover = frame("L’acqua?", normal)
      precondition(recover.previousMatchingTime == nil)
      let restored = frame("L'acqua?", fast)
      precondition(restored.previousMatchingTime == recover.time && restored.cueID != stableQuestion.cueID)
      ReplayClock.now += 0.125; handler.broadcastFinished(); precondition(!handler.failed)
      print("PASS 11Y handler/mock Vision: apostrophe alternation, question boundary, feedback, two-frame recovery: \(mode)")
    }
  }
}
