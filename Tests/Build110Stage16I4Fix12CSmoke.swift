import Foundation
@main struct Fix12CSmoke {
  static func main() {
    var count = 0
    func check(_ condition: @autoclosure () -> Bool, _ label: String) {
      precondition(condition(), label); count += 1
    }
    for input in [8_000.0, 16_000, 24_000, 44_100, 48_000, 96_000, 192_000, 384_000] {
      for output in [16_000.0, 24_000, 48_000] {
        for frames: UInt32 in [1, 128, 480, 1024, 4096, 8192] {
          let expected = UInt32(ceil(Double(frames) * output / input)) + 32
          check(LiveAudioGeometry.conversionCapacity(frames: frames, inputRate: input, outputRate: output) == expected, "normal capacity unchanged")
        }
      }
    }
    for bad in [Double.nan, .infinity, -.infinity, 0, -1, 0.00001, 7_999, 384_001, Double.greatestFiniteMagnitude] {
      check(LiveAudioGeometry.conversionCapacity(frames: 1024, inputRate: bad, outputRate: 24_000) == nil, "invalid input")
      check(LiveAudioGeometry.conversionCapacity(frames: 1024, inputRate: 48_000, outputRate: bad) == nil, "invalid output")
    }
    for frames: UInt32 in [0, 384_001, UInt32.max] {
      check(LiveAudioGeometry.conversionCapacity(frames: frames, inputRate: 48_000, outputRate: 24_000) == nil, "invalid frames")
    }
    check(LiveAudioGeometry.conversionCapacity(frames: 384_000, inputRate: 8_000, outputRate: 48_000) == nil, "scaled cap")
    check(LiveAudioGeometry.conversionCapacity(frames: 384_000, inputRate: 48_000, outputRate: 48_000) == 384_032, "exact cap")
    for bad in [Double.nan, .infinity, -.infinity] {
      check(MediaPlaybackClock.seekPosition(milliseconds: bad, durationMS: 1000) == nil, "invalid seek")
      check(MediaPlaybackClock.confirmedPosition(seconds: bad, ready: true, durationMS: 1000) == nil, "invalid clock")
    }
    for ms in 0...1000 {
      check(MediaPlaybackClock.seekPosition(milliseconds: Double(ms), durationMS: 1000) == ms, "normal seek")
    }
    check(MediaPlaybackClock.seekPosition(milliseconds: -1, durationMS: 1000) == 0, "negative seek")
    check(MediaPlaybackClock.seekPosition(milliseconds: .greatestFiniteMagnitude, durationMS: 1000) == 1000, "large seek")
    check(MediaPlaybackClock.seekPosition(milliseconds: Double(Int.max), durationMS: Int.max) == Int.max, "integer boundary")
    check(MediaPlaybackClock.seekPosition(milliseconds: 12.9, durationMS: 1000) == 12, "fractional seek")
    check(MediaPlaybackClock.seekPosition(milliseconds: 0, durationMS: 0) == nil, "missing duration")
    check(MediaPlaybackClock.confirmedPosition(seconds: 10, ready: false, durationMS: 1000) == nil, "unready clock")
    check(MediaPlaybackClock.confirmedPosition(seconds: .greatestFiniteMagnitude, ready: true, durationMS: 1000) == nil, "overflowing clock")
    print("PASS \(count) portable assertions")
  }
}
