import Foundation
@main struct Build110Stage11ISmoke {
  static func main() {
    typealias P = RegionVideoOCRPixels
    typealias R = RegionVideoOCRReuse
    precondition(P.byteCount(width: 1024, height: 1024) == P.byteLimit)
    precondition(P.byteCount(width: 1025, height: 1024) == nil)
    for dimension in [Int.min, -1, 0, 1921, Int.max] {
      precondition(P.byteCount(width: dimension, height: 1) == nil)
      precondition(P.byteCount(width: 1, height: dimension) == nil)
    }
    let identical = P(width: 2, height: 1, bytes: Data(repeating: 0, count: 8))!
    let otherGeometry = P(width: 1, height: 2, bytes: identical.bytes)!
    precondition(P(width: 2, height: 1, bytes: Data(repeating: 0, count: 7)) == nil)
    for i in 0..<20_000 {
      var reuse = R()
      let epoch = UUID()
      var evidence = RegionVideoFrameEvidence()
      precondition(evidence.record(pts: 10, uptime: 20) == .newFrame)
      reuse.record(identical, epoch: epoch, pts: 10, uptime: 20)
      precondition(reuse.shouldSkip(identical, epoch: epoch, previousPTS: evidence.pts, pts: 10.5, uptime: 20.5, stableAndFresh: true))
      // The skipped frame must not renew evidence, confirm text, or seed another skip.
      precondition(evidence.pts == 10)
      precondition(!evidence.permits(playbackTime: 11, uptime: 22.01, playing: true))
      precondition(!reuse.shouldSkip(identical, epoch: epoch, previousPTS: 10, pts: 11, uptime: 21, stableAndFresh: true))
      var changedBytes = identical.bytes; changedBytes[i % changedBytes.count] = 1
      let changed = P(width: 2, height: 1, bytes: changedBytes)!
      for variant in [changed, otherGeometry] {
        reuse.record(identical, epoch: epoch, pts: 10, uptime: 20)
        precondition(!reuse.shouldSkip(variant, epoch: epoch, previousPTS: 10, pts: 10.5, uptime: 20.5, stableAndFresh: true))
      }
      reuse.record(identical, epoch: epoch, pts: 10, uptime: 20)
      precondition(!reuse.shouldSkip(identical, epoch: UUID(), previousPTS: 10, pts: 10.5, uptime: 20.5, stableAndFresh: true))
      reuse.record(identical, epoch: epoch, pts: 10, uptime: 20)
      precondition(!reuse.shouldSkip(identical, epoch: epoch, previousPTS: nil, pts: 10.5, uptime: 20.5, stableAndFresh: true))
      reuse.record(identical, epoch: epoch, pts: 10, uptime: 20)
      precondition(!reuse.shouldSkip(identical, epoch: epoch, previousPTS: 10, pts: 10.5, uptime: 20.5, stableAndFresh: false))
      reuse.record(identical, epoch: epoch, pts: 10, uptime: 20)
      precondition(!reuse.shouldSkip(nil, epoch: epoch, previousPTS: 10, pts: 10.5, uptime: 20.5, stableAndFresh: true))
      reuse.record(identical, epoch: epoch, pts: 10, uptime: 20)
      reuse.reset()
      precondition(!reuse.shouldSkip(identical, epoch: epoch, previousPTS: 10, pts: 10.5, uptime: 20.5, stableAndFresh: true))
    }
    let epoch = UUID()
    for (pts, now) in [(10.0,20.5),(9.0,20.5),(11.001,20.5),(10.5,21.251),(10.5,19.99),(.nan,20.5),(10.5,.infinity)] {
      var reuse = R(); reuse.record(identical, epoch: epoch, pts: 10, uptime: 20)
      precondition(!reuse.shouldSkip(identical, epoch: epoch, previousPTS: 10, pts: pts, uptime: now, stableAndFresh: true))
    }
    // Exact match at limits is allowed, and a distinct actual OCR re-arms it.
    var reuse = R(); reuse.record(identical, epoch: epoch, pts: 10, uptime: 20)
    precondition(reuse.shouldSkip(identical, epoch: epoch, previousPTS: 10, pts: 11, uptime: 21.25, stableAndFresh: true))
    reuse.record(identical, epoch: epoch, pts: 11, uptime: 21.25)
    precondition(reuse.shouldSkip(identical, epoch: epoch, previousPTS: 11, pts: 11.5, uptime: 21.75, stableAndFresh: true))
    print("PASS Stage 11I: 20,000 bounded exact-raster skip/force-OCR/change/epoch/freshness cycles, invalid dimensions, byte count and clock boundaries")
  }
}
