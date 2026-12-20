import Foundation
@main struct Stage7ASmoke {
  static func main() throws {
    for invalid in [0.0, -1, .nan, .infinity, Double(Int.max)] { precondition(LiveVideoWindow.duration(invalid) == nil) }
    precondition(LiveVideoWindow.duration(0.0001) == 1)
    let total = LiveVideoWindow.duration(12 * 3600.123)!
    // P2-B: 12h exceeds one 2-hour segment but stays under the 7-day sanity
    // bound, so batch processing would run it as several segments.
    precondition(total > MediaSubtitle.segmentDurationMS)
    precondition(total <= MediaSubtitle.maximumDurationMS)
    let segments = MediaSubtitle.segmentRanges(durationMS: total)
    precondition(segments.count == 7 && segments.first?.lowerBound == 0 && segments.last?.upperBound == total)
    precondition(zip(segments, segments.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
    precondition(LiveVideoWindow.clock(36_000_123) == "10:00:00.123")
    precondition(LiveVideoWindow.next(at: -1, total: total) == nil)
    precondition(LiveVideoWindow.next(at: total, total: total) == nil)
    precondition(LiveVideoWindow.next(at: Int.max - 1, total: Int.max)?.endMS == Int.max)
    var cursor = 0, count = 0
    while let window = LiveVideoWindow.next(at: cursor, total: total) {
      precondition(window.startMS == cursor && window.endMS > cursor && window.endMS <= total)
      precondition(window.endMS - cursor <= LiveVideoWindow.spanMS)
      let cue = MediaSubtitleCue(startMS: cursor, endMS: window.endMS, original: "Ciao", translated: "你好")
      try window.validate([cue]); precondition(window.caption(at: cursor, cues: [cue]) == cue)
      precondition(window.caption(at: window.endMS, cues: [cue]) == nil)
      precondition(window.caption(at: cursor - 1, cues: [cue]) == nil)
      cursor = window.endMS; count += 1
    }
    precondition(cursor == total && count > 3600)
    let w = LiveVideoWindow.next(at: 7_200_001, total: total)!
    let a = MediaSubtitleCue(startMS: w.startMS, endMS: w.startMS + 100, original: "Ciao", translated: "你好")
    let b = MediaSubtitleCue(startMS: a.endMS, endMS: a.endMS + 100, original: "Grazie", translated: "谢谢")
    try w.validate([a,b]); try w.validate([]) // explicit uncaptioned window
    precondition(w.caption(at: a.endMS, cues: [a,b]) == b)
    precondition(w.caption(at: b.endMS, cues: [a,b]) == nil)
    func rejects(_ cues: [MediaSubtitleCue]) {
      do { try w.validate(cues); fatalError("invalid cues accepted") } catch {}
    }
    rejects([b,a]); rejects([a,a]); var bad = a; bad.translated = "  "; rejects([bad]); bad = a; bad.endMS = w.endMS + 1; rejects([bad]); bad = a; bad.original = String(repeating: "x", count: 128_001); rejects([bad])
    print("PASS: Stage 7A \(count) contiguous playback windows over 12h, long clock, seek and terminal bounds, caption boundaries, overlap/empty/size rejection")
  }
}
