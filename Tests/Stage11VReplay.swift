import Foundation

enum ProbeStats {
  static var reads = 0
  static var results = 1
}

// Executed twice when a separate 11U checkout is supplied. Both runs use
// exactly the same synthetic frame clock, plane layout and Vision answers.
@main struct MotionReplay {
  static func main() throws {
    let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let stage = CommandLine.arguments[2]
    let baseline = stage == "11U"
    let channel = RegionCaptureChannel(directory: directory)
    let fixture = UUID(uuidString: "12345678-ABCD-4000-8000-0123456789AB")!
    let digest = RegionFeedbackLease.nativeDigest(sessionID: fixture, text: " 你 好 \n Caffe\u{300} ")
    precondition(digest == "4e088804b12df6ac6e40a8605dfe7d66dc31a126160f0dc1e702580f75e12455")
    try candidateLimit(channel: channel, baseline: baseline)

    for dynamic in [false, true] {
      let mode = dynamic ? "dynamic NV12" : "ordinary BGRA"
      var config = RegionCaptureConfig(id: UUID(), armedAt: ReplayClock.now,
        x: 0.25, y: 0.25, width: 0.5, height: 0.5, landscape: true, language: "it-IT")
      if dynamic {
        config.diagnosticsOnly = true; config.ocrDiagnostic = true
        config.appleDynamicDiagnostic = true; config.appleDynamicTarget = "zh-CN"
      }
      config.contentDeduplication = true
      try channel.arm(config)
      let handler = SampleHandler()
      handler.broadcastStarted(withSetupInfo: nil)
      let buffer = CVPixelBuffer(dynamic ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange : kCVPixelFormatType_32BGRA)
      let pixel = dynamic ? (32 + 6) * buffer.stride + 25 : 12 * buffer.stride + 24 * 4
      VNImageRequestHandler.text = "Buongiorno"
      VNImageRequestHandler.calls = 0

      @discardableResult func frame(_ value: Int? = nil, delay: Double = 0.5,
                                    expectOCR: Bool = true, line: UInt = #line) -> RegionCaptureSnapshot {
        if let value { buffer.set(pixel, UInt8(truncatingIfNeeded: value)) }
        let calls = VNImageRequestHandler.calls
        ReplayClock.now += delay
        handler.processSampleBuffer(.init(pts: ReplayClock.now, buffer: buffer), with: .video)
        precondition(!handler.failed && !buffer.locked, line: line)
        precondition(VNImageRequestHandler.calls == calls + (expectOCR ? 1 : 0),
          "\(stage) \(mode) unexpected OCR count at \(ReplayClock.now)", line: line)
        let result = channel.latest(for: config, now: ReplayClock.now)!
        if expectOCR { precondition(result.time == ReplayClock.now, line: line) }
        return result
      }

      // 128 s of continuous motion. Count actual read locks, not a second
      // implementation of the gate. The change is in one Cr or B byte only.
      var previous = frame(1)
      var lockTicks = [Int]()
      for tick in 2...256 {
        let locks = buffer.locks
        let current = frame(tick)
        if buffer.locks > locks { lockTicks.append(tick) }
        precondition(current.text == "Buongiorno" && current.previousMatchingTime == previous.time)
        if tick > 2 { precondition(current.cueID == previous.cueID) }
        previous = current
      }
      let motionLocks = buffer.locks, motionCalls = VNImageRequestHandler.calls
      precondition(motionCalls == 256 && lockTicks.count == motionLocks)
      if baseline {
        precondition(motionLocks == 255)
      } else {
        let repeatedProbes = stride(from: 15, through: 255, by: 5).flatMap { [$0, $0 + 1] }
        precondition(lockTicks == [2, 3, 4, 6, 7, 10, 11] + repeatedProbes, "Unexpected read locks: \(lockTicks)")
      }

      // The final motion tick starts the longest suppression window. Recovery
      // must use a real observation and never turn a skip into a heartbeat.
      let stoppedMoving = ReplayClock.now
      if !baseline {
        for _ in 1...4 { previous = frame() }
      }
      precondition(frame(expectOCR: false) == previous)
      let recovery = ReplayClock.now - stoppedMoving
      let fresh = frame()
      precondition(fresh.previousMatchingTime == previous.time && fresh.cueID == previous.cueID)
      precondition(frame(expectOCR: false) == fresh)

      // Enter a 1.5-second suppression window. New text must still be
      // confirmed, and a pause must reset suppression before it would expire.
      for i in 1...5 { frame(i) }
      let beforeChange = frame(6)
      let locksAtChange = buffer.locks
      VNImageRequestHandler.text = "Grazie mille"
      let first = frame(7)
      precondition(first.previousMatchingTime == nil && (!dynamic || first.text.isEmpty))
      if !baseline { precondition(buffer.locks == locksAtChange) }
      let changed = frame(8)
      if !baseline { precondition(buffer.locks == locksAtChange) }
      precondition(changed.text == "Grazie mille" && changed.previousMatchingTime == first.time)
      precondition(changed.cueID != beforeChange.cueID)
      ReplayClock.now += 0.0625
      handler.broadcastPaused()
      ReplayClock.now += 0.0625
      handler.broadcastResumed()
      let resumed = frame()
      precondition(resumed.previousMatchingTime == nil && resumed.segmentID != changed.segmentID)
      let confirmed = frame()
      precondition(frame(expectOCR: false) == confirmed)

      // An interruption must not extend stability or authorization.
      frame(6); frame(7); frame(8)
      let gap = frame(delay: 10)
      precondition(gap.previousMatchingTime == nil && gap.cueID != confirmed.cueID)
      let afterGap = frame()
      precondition(afterGap.previousMatchingTime == gap.time)

      // A stale feedback lease cannot block a safe skip. A fresh lease must
      // reject the same text even when the previous image hasn't changed.
      let digest = RegionFeedbackLease.nativeDigest(sessionID: config.id, text: "Grazie mille")!
      let owner = UUID()
      func publishLease(age: Double) throws {
        try channel.publishFeedback(.init(sessionID: config.id, rendererID: owner,
          created: ReplayClock.now - age, digest: digest), for: config)
      }
      try publishLease(age: RegionFeedbackLease.lifetime)
      precondition(frame(expectOCR: false) == afterGap)
      frame()
      try publishLease(age: 0)
      precondition(frame(expectOCR: false).state == .overlayDetected)
      try channel.revokeFeedback(for: config, rendererID: owner)
      // Echo rejection must still run inside suppression, this time via OCR.
      frame(20); frame(21); frame(22); frame(23)
      let locksAtLease = buffer.locks
      try publishLease(age: 0)
      precondition(frame(24).state == .overlayDetected)
      if !baseline { precondition(buffer.locks == locksAtLease) }
      ReplayClock.now += 0.125
      handler.broadcastFinished()
      precondition(!handler.failed && !buffer.locked)
      print("PASS \(stage) mock \(mode): 256 motion frames, \(motionCalls) Vision calls, \(motionLocks) pixel locks, first static skip after \(recovery) s; change, pause, gap and feedback")
    }
    try mixed(channel: channel, stage: stage)
    try channel.stop()
  }

  // Distinguish fewer pixel locks from fewer Vision calls. A motion hold
  // can cost additional real recognitions when motion turns into a still.
  static func mixed(channel: RegionCaptureChannel, stage: String) throws {
    let config = RegionCaptureConfig(id: UUID(), armedAt: ReplayClock.now,
      x: 0.25, y: 0.25, width: 0.5, height: 0.5, landscape: true, language: "it",
      diagnosticsOnly: true, ocrDiagnostic: true, appleDynamicDiagnostic: true,
      contentDeduplication: true)
    try channel.arm(config)
    let handler = SampleHandler()
    handler.broadcastStarted(withSetupInfo: nil)
    let buffer = CVPixelBuffer(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
    VNImageRequestHandler.calls = 0
    var last: RegionCaptureSnapshot?
    var skipped = false
    for tick in 0..<360 {
      // Six cycles of ten seconds moving and twenty seconds static.
      // Alternate one word during motion. Dynamic mode must only publish
      // the new text on its second actual observation in each cycle.
      let phase = tick % 60
      if phase < 20 { buffer.set(12 * buffer.stride + 24, UInt8(phase)) }
      if phase == 0 { VNImageRequestHandler.text = "Buona sera" }
      if phase == 8 { VNImageRequestHandler.text = "Buona notte" }
      ReplayClock.now += 0.5
      let before = VNImageRequestHandler.calls
      handler.processSampleBuffer(.init(pts: ReplayClock.now, buffer: buffer), with: .video)
      precondition(!handler.failed && !buffer.locked)
      let value = channel.latest(for: config, now: ReplayClock.now)!
      if before == VNImageRequestHandler.calls {
        precondition(phase >= 20 && !skipped && value == last)
        skipped = true
      } else {
        precondition(value.time == ReplayClock.now && VNImageRequestHandler.calls == before + 1)
        if phase == 0 || phase == 8 {
          precondition(value.text.isEmpty && value.previousMatchingTime == nil)
        } else {
          precondition(value.text == VNImageRequestHandler.text && value.previousMatchingTime == last?.time)
        }
        skipped = false
      }
      last = value
    }
    ReplayClock.now += 0.125
    handler.broadcastFinished()
    precondition(!handler.failed)
    precondition(VNImageRequestHandler.calls == 240)
    print("PASS \(stage) mixed 360 NV12 frames, 12 cues confirmed at second observation: \(buffer.locks) locks, \(VNImageRequestHandler.calls) Vision calls")
  }

  static func candidateLimit(channel: RegionCaptureChannel, baseline: Bool) throws {
    for mode in ["dynamic", "fixture", "ordinary"] {
      let diagnostic = mode != "ordinary"
      var config = RegionCaptureConfig(id: UUID(), armedAt: ReplayClock.now,
        x: 0.25, y: 0.25, width: 0.5, height: 0.5, landscape: true, language: "it")
      config.diagnosticsOnly = diagnostic ? true : nil
      config.ocrDiagnostic = diagnostic ? true : nil
      config.fixtureDiagnostic = mode == "fixture" ? true : nil
      config.appleDynamicDiagnostic = mode == "dynamic" ? true : nil
      try channel.arm(config)
      let handler = SampleHandler()
      handler.broadcastStarted(withSetupInfo: nil)
      let buffer = CVPixelBuffer(kCVPixelFormatType_32BGRA)
      VNImageRequestHandler.text = "Buongiorno"
      for count in [0, 1, 40, 41, 1000] {
        ProbeStats.results = count
        ProbeStats.reads = 0
        ReplayClock.now += 0.5
        handler.processSampleBuffer(.init(pts: ReplayClock.now, buffer: buffer), with: .video)
        let expected = diagnostic && !baseline && count > 40 ? 0 : min(40, count)
        precondition(ProbeStats.reads == expected && !handler.failed)
        let result = channel.latest(for: config, now: ReplayClock.now)!
        if diagnostic && count > 40 {
          precondition(result.text.isEmpty && result.fixtureCue == nil && result.diagnosticOCRCompleted == true)
        }
        if !diagnostic { precondition(result.text.split(separator: "\n").count == expected) }
      }
      ReplayClock.now += 0.125
      handler.broadcastFinished()
      precondition(!handler.failed)
    }
    ProbeStats.results = 1
    print("PASS feedback SHA-256 Unicode vector; candidate access counts and mailbox for 0/1/40/41/1000 observations, ordinary/dynamic/fixture")
  }
}
