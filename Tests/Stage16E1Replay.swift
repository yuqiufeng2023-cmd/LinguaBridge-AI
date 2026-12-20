import Foundation
@main struct Stage16E1Replay {
  static func main() throws {
    let channel = RegionCaptureChannel(directory: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
    let buffer = CVPixelBuffer(kCVPixelFormatType_32BGRA)
    var count = 0
    func check(_ condition: @autoclosure () -> Bool, line: UInt = #line) { precondition(condition(), line: line); count += 1 }
    for paused in [false, true] {
      ReplayClock.now += 1
      let c = RegionCaptureConfig(id: UUID(), armedAt: ReplayClock.now, x: 0.25, y: 0.25, width: 0.5, height: 0.5, landscape: true, language: "it-IT")
      try channel.arm(c)
      let handler = SampleHandler(); handler.broadcastStarted(withSetupInfo: nil); check(!handler.failed)
      ReplayClock.now += 1
      VNImageRequestHandler.text = "Ciao"
      handler.processSampleBuffer(.init(pts: ReplayClock.now, buffer: buffer), with: .video)
      check(!handler.failed); check(channel.latest(for: c, now: ReplayClock.now)?.text == "Ciao")
      if paused { ReplayClock.now += 1; handler.broadcastPaused(); check(!handler.failed) }
      let before = VNImageRequestHandler.calls
      ReplayClock.now += 121
      if paused { handler.broadcastResumed() }
      else { handler.processSampleBuffer(.init(pts: ReplayClock.now, buffer: buffer), with: .video) }
      check(handler.failed); check(VNImageRequestHandler.calls == before)
      let final = channel.latest(for: c, now: ReplayClock.now)
      check(final?.state == .stopped && final?.text == "")
      ReplayClock.now += 1
      handler.processSampleBuffer(.init(pts: ReplayClock.now, buffer: buffer), with: .video)
      check(VNImageRequestHandler.calls == before)
      try channel.stop()
    }
    ReplayClock.now += 1
    let c = RegionCaptureConfig(id: UUID(), armedAt: ReplayClock.now, x: 0.25, y: 0.25, width: 0.5, height: 0.5, landscape: true, language: "it-IT")
    try channel.arm(c)
    let handler = SampleHandler(); handler.broadcastStarted(withSetupInfo: nil); check(!handler.failed)
    let before = VNImageRequestHandler.calls
    buffer.width = 8192; buffer.height = 8192
    ReplayClock.now += 1
    handler.processSampleBuffer(.init(pts: ReplayClock.now, buffer: buffer), with: .video)
    check(VNImageRequestHandler.calls == before)
    check(channel.latest(for: c, now: ReplayClock.now)?.state == .unavailable)
    buffer.width = 64; buffer.height = 32
    ReplayClock.now += 1
    handler.processSampleBuffer(.init(pts: ReplayClock.now, buffer: buffer), with: .video)
    check(VNImageRequestHandler.calls == before + 1)
    handler.broadcastFinished(); try channel.stop()
    print("PASS Stage16E1 handler/mock Vision: \(count) assertions (late frame and long pause)")
  }
}
