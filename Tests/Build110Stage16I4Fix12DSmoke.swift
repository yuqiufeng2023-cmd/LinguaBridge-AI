import Foundation

@main struct Build110Stage16I4Fix12DSmoke {
  static func main() throws {
    var checks = 0
    func check(_ condition: Bool) { precondition(condition); checks += 1 }
    let loss = LiveCaptureLoss()
    check(loss.recordCaptured(Int.max - 1)); check(!loss.recordCaptured(2))
    check(!loss.recordCaptured(-1)); check(loss.accounting.captured == Int.max - 1)
    check(loss.recordTransmitted(Int.max)); check(!loss.recordTransmitted(1))
    check(!loss.recordTransmitted(-1)); check(loss.accounting.transmitted == Int.max)
    let frames = LiveCaptureLoss()
    check(frames.observeInput(sampleTime: 0, frames: Int.max, sampleRate: 48_000))
    check(!frames.observeInput(sampleTime: Int64.max, frames: 1, sampleRate: 48_000))
    check(frames.accounting.inputFrames == Int.max)
    let timestamps = LiveCaptureLoss()
    check(!timestamps.observeInput(sampleTime: Int64.max, frames: 1, sampleRate: 48_000))
    for i in 0..<1000 {
      let a = LiveCaptureLoss()
      check(a.recordCaptured(i * 480)); check(a.recordTransmitted(i * 480))
      check(a.accounting.captured == a.accounting.transmitted)
    }
    for (a,b) in [(0,0), (10,9), (-1,10), (Int.min,Int.max), (0,Int.max), (0,12_001)] {
      do {
        _ = try LiveVideoWindow(startMS: a, endMS: b).ownedWord(start: 0, duration: 0.1, extraction: 0..<15_000)
        preconditionFailure("accepted invalid window")
      } catch MediaSubtitleError.invalidTimeline { checks += 1 }
    }
    for a in [0, 1000, 12_000, Int.max - 12_000] {
      let w = LiveVideoWindow(startMS: a, endMS: a + 12_000)
      let r = w.recognitionRange(total: w.endMS)
      let offset = Double(a - r.lowerBound) / 1000
      let word = try w.ownedWord(start: offset + 0.2, duration: 0.3, extraction: r)
      check(word?.start == 0.2); check(word?.duration == 0.3)
    }
    for i in 1...8 { check(RegionBroadcastRasterBudget.orientationCode(Double(i)) == UInt32(i)) }
    for value in [Double.nan, .infinity, -.infinity, -1, 0, 9, 1.5, 4294967297, -4294967295, Double.greatestFiniteMagnitude] {
      check(RegionBroadcastRasterBudget.orientationCode(value) == nil)
    }
    print("PASS Fix12D: \(checks) assertions (checked capture counters, word ranges, orientation metadata)")
  }
}
