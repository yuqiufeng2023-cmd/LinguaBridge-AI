import Foundation

// Cross-version policy experiment. Build separately with each actual gate.
// One read means a frame needed a digest. No image, OCR or device timings.
@main struct MotionMix {
  static func main() {
    typealias Gate = RegionContentGate
    let extent = CGRect(x: 0, y: 0, width: 10, height: 6)
    let window = RegionPixelWindow(width: 10, height: 6, orientation: 1, extent: extent, crop: extent)!
    let digest = String(repeating: "a", count: 64)
    let signatures: [Gate.Signature] = (0..<60).map { value in
      .init(window: window, format: 1, digest: Data(repeating: UInt8(value), count: 32))
    }
    var samples = 0, reads = 0, recognitions = 0, cases = 0
    for motion in 10...60 {
      for still in [8, 12, 16, 24, 32, 40, 60] {
        let run = RegionCaptureRun(sessionID: UUID(), segmentID: UUID())
        var gate = Gate(), lastText: Bool?, previousSkip = false
        var lastOCR: TimeInterval?
        cases += 1
        for tick in 0..<(6 * (motion + still)) {
          let phase = tick % (motion + still)
          let time = Double(tick) / 2
          let sample = Gate.Sample(run: run, time: time, uptime: time, pts: time)
          let text = phase >= 8
          var touched = false
          func read() -> Gate.Signature {
            touched = true
            return signatures[min(phase, motion - 1)]
          }
          // 11U takes an eager optional value. 11V may defer evaluation.
          let comparing = gate.hasAnchor
          let skip = gate.consume(sample, signature: comparing ? read() : nil) != nil
          if skip {
            precondition(!previousSkip && phase >= motion && text == lastText && !gate.hasAnchor)
          } else {
            recognitions += 1
            if lastText == text {
              gate.record(sample, signature: read(), matchingTime: lastOCR, feedbackDigest: digest)
            }
            lastText = text
            lastOCR = time
          }
          previousSkip = skip
          samples += 1
          if touched { reads += 1 }
        }
      }
    }
    let stage = CommandLine.arguments[1]
    precondition(cases == 357)
    if stage == "11U" {
      precondition(reads == 133365 && recognitions == 104346)
    } else {
      precondition(stage == "11V" && reads == 90504 && recognitions == 106026)
    }
    print("PASS \(stage) mixed policy sweep: \(cases) cases, \(samples) admitted, \(reads) digest-bearing samples, \(recognitions) OCR decisions")
  }
}
