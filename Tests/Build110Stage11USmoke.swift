import Foundation

@main struct Build110Stage11USmoke {
  typealias Window = RegionPixelWindow
  typealias Gate = RegionContentGate

  // Independently project each source pixel forward, then compare the set of
  // selected pixels against the inverse mapping used by the extension.
  static func geometry() {
    var count = 0
    let w = 9, h = 6
    for o: UInt32 in 1...8 {
      let (width, height) = o <= 4 ? (w, h) : (h, w)
      let extent = CGRect(x: 0, y: 0, width: width, height: height)
      for left in 0..<(width - 1) {
        for right in (left + 2)...width {
          for top in 0..<(height - 1) {
            for bottom in (top + 2)...height {
              let crop = CGRect(x: left, y: height - bottom, width: right - left, height: bottom - top)
              let window = Window(width: w, height: h, orientation: o, extent: extent, crop: crop)!
              for y in 0..<h {
                for x in 0..<w {
                  let u = w - 1 - x, v = h - 1 - y
                  let pixel = [(x,y),(u,y),(u,v),(x,v),(y,x),(v,x),(v,u),(y,u)][Int(o) - 1]
                  let selected = (left..<right).contains(pixel.0) && (top..<bottom).contains(pixel.1)
                  precondition(selected == (window.x.contains(x) && window.y.contains(y)))
                  count += 1
                }
              }
            }
          }
        }
      }
    }
    let extent = CGRect(x: 0, y: 0, width: w, height: h)
    for o: UInt32 in [0, 5, 9, .max] {
      precondition(Window(width: w, height: h, orientation: o, extent: extent, crop: extent) == nil)
    }
    for bad in [CGRect.null, .infinite, CGRect(x: -1, y: 0, width: 3, height: 4),
                CGRect(x: 0, y: 0, width: CGFloat.nan, height: 3), CGRect(x: 0, y: 0, width: 2, height: 1)] {
      precondition(Window(width: w, height: h, orientation: 1, extent: extent, crop: bad) == nil)
    }
    precondition(Window(width: Int.max, height: h, orientation: 1, extent: extent, crop: extent) == nil)
    let crop = CGRect(x: 1.25, y: 1.5, width: 5.5, height: 3.25)
    let a = Window(width: w, height: h, orientation: 1, extent: extent, crop: crop)!
    precondition(a.x == 1..<7 && a.y == 1..<5)
    precondition(a.chroma.x == 0..<4 && a.chroma.y == 0..<3)
    precondition(a.chroma.width == 5 && a.chroma.height == 3)
    for plane in [a.bgra, a.luma, a.chroma] {
      let stride = plane.width * plane.bytesPerPixel + 7
      let storage = (0..<(stride * plane.height)).map { UInt8(truncatingIfNeeded: $0) }
      var expected = [UInt8]()
      for y in plane.y {
        for x in plane.x {
          for i in 0..<plane.bytesPerPixel { expected.append(storage[y * stride + x * plane.bytesPerPixel + i]) }
        }
      }
      var seen = [UInt8]()
      storage.withUnsafeBytes { bytes in
        let base = bytes.baseAddress
        precondition(plane.visit(base: base, stride: stride, width: plane.width, height: plane.height) {
          seen.append(contentsOf: $0)
        })
        precondition(seen == expected && seen.count == plane.byteCount)
        for bad in [Int.min, 0, stride - 8, 65537, Int.max] {
          precondition(!plane.visit(base: base, stride: bad, width: plane.width, height: plane.height) { _ in preconditionFailure() })
        }
        precondition(!plane.visit(base: nil, stride: stride, width: plane.width, height: plane.height) { _ in preconditionFailure() })
        precondition(!plane.visit(base: base, stride: stride, width: plane.width + 1, height: plane.height) { _ in preconditionFailure() })
      }
    }
    print("PASS 11U geometry: \(count) pixel decisions, 8 EXIF orientations, fractional edges, odd chroma, padded rows, invalid layouts")
  }

  static func policy() throws {
    var c = RegionCaptureConfig(id: UUID(), armedAt: 0, x: 0, y: 0, width: 1, height: 1,
      landscape: true, language: "it")
    let legacy = try JSONEncoder().encode(c)
    precondition(!String(decoding: legacy, as: UTF8.self).contains("contentDeduplication"))
    let decoded = try JSONDecoder().decode(RegionCaptureConfig.self, from: legacy)
    precondition(!Gate.enabled(decoded, plan: .automatic))
    c.contentDeduplication = true
    precondition(Gate.enabled(c, plan: .automatic) && !Gate.enabled(c, plan: .accurate("it")))
    c.diagnosticsOnly = true
    precondition(!Gate.enabled(c, plan: .automatic))
    c.ocrDiagnostic = true
    precondition(!Gate.enabled(c, plan: .fast("it")))
    c.fixtureDiagnostic = true
    precondition(!Gate.enabled(c, plan: .fast("it")))
    c.fixtureDiagnostic = nil; c.appleDynamicDiagnostic = true
    precondition(Gate.enabled(c, plan: .bilingual(.fast, source: "it", target: "zh-Hans")))
    precondition(!Gate.enabled(c, plan: .bilingual(.accurate, source: "it", target: "zh-Hans")))
    let run = RegionCaptureRun(sessionID: c.id, segmentID: UUID())
    let extent = CGRect(x: 0, y: 0, width: 128, height: 64)
    func signature(_ o: UInt32 = 1, format: UInt32 = 0, value: UInt8 = 0) -> Gate.Signature {
      .init(window: Window(width: 128, height: 64, orientation: o, extent: extent, crop: extent)!,
        format: format, digest: Data(repeating: value, count: 32))
    }
    let sig = signature(), digest = String(repeating: "a", count: 64)
    func frame(_ t: Double) -> Gate.Sample { .init(run: run, time: t, uptime: t, pts: t) }
    var gate = Gate()
    func seed() { gate.record(frame(2), signature: sig, matchingTime: 1.5, feedbackDigest: digest) }
    for bad: Double? in [nil, .nan, -.infinity, -0.5, 2, 3] {
      gate.record(frame(2), signature: sig, matchingTime: bad, feedbackDigest: digest)
      precondition(!gate.hasAnchor)
    }
    for delta in [Double.nan, .infinity, -1, 0, 0.75001, 3] {
      for sample in [Gate.Sample(run: run, time: 2 + delta, uptime: 2.5, pts: 2.5),
                     Gate.Sample(run: run, time: 2.5, uptime: 2 + delta, pts: 2.5),
                     Gate.Sample(run: run, time: 2.5, uptime: 2.5, pts: 2 + delta)] {
        seed()
        precondition(gate.consume(sample, signature: sig) == nil && !gate.hasAnchor)
      }
    }
    for changed: Gate.Signature? in [nil, signature(3), signature(format: 1), signature(value: 1)] {
      seed()
      precondition(gate.consume(frame(2.5), signature: changed) == nil && !gate.hasAnchor)
    }
    for different in [RegionCaptureRun(sessionID: UUID(), segmentID: run.segmentID),
                      RegionCaptureRun(sessionID: run.sessionID, segmentID: UUID())] {
      seed()
      precondition(gate.consume(.init(run: different, time: 2.5, uptime: 2.5, pts: 2.5), signature: sig) == nil)
    }
    seed(); gate.reset()
    precondition(gate.consume(frame(2.5), signature: sig) == nil)
    seed()
    precondition(gate.consume(frame(2.75), signature: sig) == digest && !gate.hasAnchor)
    var stability = RegionFrameStability()
    var calls = 0, skipped = 0
    for i in 0..<172800 {
      let sample = frame(Double(i) / 2)
      if gate.consume(sample, signature: sig) != nil {
        precondition(i > 1 && i.isMultiple(of: 2))
        skipped += 1
      } else {
        let match = stability.observe(text: "Buongiorno", time: sample.time, pts: sample.pts)
        precondition((match == nil) == (i == 0))
        gate.record(sample, signature: sig, matchingTime: match, feedbackDigest: digest)
        calls += 1
      }
    }
    precondition(calls == 86401 && skipped == 86399)
    print("PASS 11U simulated static fast stream: 172800 admitted samples, \(calls) OCR decisions, \(skipped) single skips, no synthetic stability")
  }

  static func main() throws { geometry(); try policy() }
}
