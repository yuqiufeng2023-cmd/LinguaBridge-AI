import Foundation

@main struct Build110Stage11VSmoke {
  typealias Gate = RegionContentGate
  static let run = RegionCaptureRun(sessionID: UUID(), segmentID: UUID())
  static let feedback = String(repeating: "a", count: 64)
  static let extent = CGRect(x: 0, y: 0, width: 10, height: 7)
  static let window = RegionPixelWindow(width: 10, height: 7, orientation: 1, extent: extent, crop: extent)!

  static func sample(_ time: Double) -> Gate.Sample {
    .init(run: run, time: time + 100, uptime: time, pts: time)
  }

  static func signature(_ value: Int, format: UInt32 = 1) -> Gate.Signature {
    .init(window: window, format: format, digest: Data(repeating: UInt8(truncatingIfNeeded: value), count: 32))
  }

  // Input is already stable, just as at the point where real OCR can seed.
  static func step(_ gate: inout Gate, at t: Double, value: Int) -> (read: Bool, skipped: Bool) {
    var touched = false
    func read() -> Gate.Signature { touched = true; return signature(value) }
    let frame = sample(t)
    let match = gate.consume(frame, signature: read())
    if let match {
      precondition(match == feedback && touched && !gate.hasAnchor)
    } else {
      gate.record(frame, signature: read(), matchingTime: frame.time - 0.5, feedbackDigest: feedback)
    }
    return (touched, match != nil)
  }

  static func longRun() {
    var gate = Gate(), reads = 0
    var first: [Int] = []
    for i in 0..<172_800 {
      let result = step(&gate, at: Double(i) / 2, value: i)
      precondition(!result.skipped)
      if result.read {
        if first.count < 11 { first.append(i) }
        reads += 1
      }
    }
    precondition(first == [0,1,2,4,5,8,9,13,14,18,19])
    precondition(reads == 7 + (172_800 - 13) / 5 * 2 + min(2, (172_800 - 13) % 5))
    // Returning to still images must eventually yield one skip, followed
    // by real OCR. A subsequent miss must start over at the first tier.
    for i in 0..<6 {
      let t = 86_400 + Double(i) / 2
      if step(&gate, at: t, value: 100).skipped {
        precondition(step(&gate, at: t + 0.5, value: 100) == (true, false))
        precondition(step(&gate, at: t + 1, value: 101) == (true, false))
        precondition(step(&gate, at: t + 1.5, value: 102) == (true, false))
        precondition(step(&gate, at: t + 2, value: 103) == (false, false))
        print("PASS 11V motion policy: 172800 admitted samples, \(reads) digest-bearing samples, 0 OCR skips, hold cap, recovery and tier reset")
        return
      }
    }
    preconditionFailure("motion hold never recovered")
  }

  static func boundaries() {
    var gate = Gate()
    func hold() {
      gate.reset()
      for i in 0...2 { precondition(step(&gate, at: Double(i) / 2, value: i) == (true, false)) }
      precondition(!gate.hasAnchor)
    }
    hold()
    for t in [1.5, 1.999] { precondition(step(&gate, at: t, value: 2) == (false, false)) }
    precondition(step(&gate, at: 2, value: 2) == (true, false))
    precondition(step(&gate, at: 2.5, value: 2) == (true, true))
    hold()
    gate.reset()
    precondition(step(&gate, at: 1.5, value: 2) == (true, false))
    let other = RegionCaptureRun(sessionID: run.sessionID, segmentID: UUID())
    let replacement = RegionCaptureRun(sessionID: UUID(), segmentID: run.segmentID)
    let discontinuities: [Gate.Sample] = [
      sample(4), sample(0.9), sample(1), sample(.nan),
      .init(run: other, time: 101.5, uptime: 1.5, pts: 1.5),
      .init(run: replacement, time: 101.5, uptime: 1.5, pts: 1.5),
      .init(run: run, time: 101, uptime: 1.5, pts: 1.5),
      .init(run: run, time: 101.5, uptime: 1, pts: 1.5),
      .init(run: run, time: 101.5, uptime: 1.5, pts: 0),
      .init(run: run, time: 101.5, uptime: 1.5, pts: 1.751)
    ]
    func forbidden() -> Gate.Signature? { preconditionFailure("ineligible comparison read pixels") }
    for event in discontinuities {
      hold()
      precondition(gate.consume(event, signature: forbidden()) == nil)
      precondition(step(&gate, at: 1.5, value: 2) == (true, false))
      gate.reset()
      _ = step(&gate, at: 1, value: 1)
      precondition(gate.consume(event, signature: forbidden()) == nil && !gate.hasAnchor)
    }
    let invalid = Gate.Signature(window: window, format: 1, digest: Data(count: 31))
    for failure: Gate.Signature? in [nil, invalid, signature(3, format: 2)] {
      gate.reset()
      _ = step(&gate, at: 0, value: 0)
      _ = step(&gate, at: 0.5, value: 1)
      precondition(gate.consume(sample(1), signature: failure) == nil)
      precondition(step(&gate, at: 1.5, value: 2) == (true, false))
      precondition(step(&gate, at: 2, value: 2) == (true, true))
    }
    print("PASS 11V boundaries: lazy reads, exact deadline, 10 time/run discontinuities, bad digest, missing pixels, changed format")
  }

  static func memoryLayout() {
    var cases = 0
    for top in 0...5 {
      for height in 2...(7 - top) {
        for left in 0...2 {
          let crop = CGRect(x: left, y: 7 - top - height, width: 10 - left, height: height)
          let w = RegionPixelWindow(width: 10, height: 7, orientation: 1, extent: extent, crop: crop)!
          for plane in [w.bgra, w.luma, w.chroma] {
            for pad in [0, 1, 16] {
              let stride = plane.width * plane.bytesPerPixel + pad
              let storage = (0..<(stride * plane.height)).map { UInt8(truncatingIfNeeded: $0) }
              var bytes = [UInt8](), calls = 0, reference = [UInt8]()
              storage.withUnsafeBytes { src in
                precondition(plane.visit(base: src.baseAddress, stride: stride, width: plane.width, height: plane.height) {
                  bytes.append(contentsOf: $0); calls += 1
                })
              }
              for row in plane.y {
                let start = row * stride + plane.x.lowerBound * plane.bytesPerPixel
                reference += storage[start..<(start + plane.x.count * plane.bytesPerPixel)]
              }
              let compact = pad == 0 && plane.x.count == plane.width
              precondition(calls == (compact ? 1 : plane.y.count) && bytes == reference)
              cases += 1
            }
          }
        }
      }
    }
    for i in 0..<256 {
      let bytes = (0..<32).map { UInt8(truncatingIfNeeded: i + $0 * 13) }
      precondition(RegionFeedbackLease.hex(bytes) == bytes.map { String(format: "%02x", $0) }.joined())
    }
    print("PASS 11V memory: \(cases) plane layouts, exact bytes and update counts, 256 feedback digest encoding comparisons")
  }

  static func main() { longRun(); boundaries(); memoryLayout() }
}
