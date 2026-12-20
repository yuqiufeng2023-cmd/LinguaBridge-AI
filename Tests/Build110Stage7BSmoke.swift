import Foundation
@main struct Stage7BSmoke {
  static func main() throws {
    let total = 43_201_001
    var cursor = 0, windows = 0
    while let window = LiveVideoWindow.next(at: cursor, total: total) {
      let range = window.recognitionRange(total: total)
      precondition(range.lowerBound >= 0 && range.upperBound <= total && range.count <= 15_000)
      precondition(range.lowerBound <= window.startMS && range.upperBound >= window.endMS)
      if window.endMS < total, let next = LiveVideoWindow.next(at: window.endMS, total: total) {
        let nextRange = next.recognitionRange(total: total)
        // Simulate a recognizer returning the same timestamp for the same word in both excerpts.
        for offset in [-1.0, -0.5, -0.125, 0.0, 0.5, 1.0] {
          let start = Double(window.endMS) / 1000 + offset
          if start + 0.25 >= Double(total)/1000 { continue }
          let a = try window.ownedWord(start: start - Double(range.lowerBound)/1000, duration: 0.25, extraction: range)
          let b = try next.ownedWord(start: start - Double(nextRange.lowerBound)/1000, duration: 0.25, extraction: nextRange)
          precondition((a != nil) != (b != nil))
          for t in [a,b].compactMap({$0}) { precondition(t.start >= 0 && t.duration > 0) }
        }
      }
      cursor = window.endMS; windows += 1
    }
    let w = LiveVideoWindow.next(at: 12_000, total: 36_000)!
    let r = w.recognitionRange(total: 36_000)
    let cross = try w.ownedWord(start: 1.4, duration: 0.5, extraction: r)
    precondition(cross != nil && cross!.start == 0)
    for invalid in [Double.nan, .infinity, -1, 200] {
      do { _ = try w.ownedWord(start: invalid, duration: 0.2, extraction: r); fatalError("bad time accepted") } catch {}
    }
    for peak: Float in [0,0.0000005,0.000001] { precondition(LiveVideoWindow.isDigitalSilence(peak: peak, decodedFrames: 480_000, sampleRate: 48_000, expectedSeconds: 10)) }
    for peak: Float in [0.000002,0.01,.nan,.infinity,-1] { precondition(!LiveVideoWindow.isDigitalSilence(peak: peak, decodedFrames: 480_000, sampleRate: 48_000, expectedSeconds: 10)) }
    precondition(!LiveVideoWindow.isDigitalSilence(peak: 0, decodedFrames: 0, sampleRate: 48_000, expectedSeconds: 10))
    precondition(!LiveVideoWindow.isDigitalSilence(peak: 0, decodedFrames: 240_000, sampleRate: 48_000, expectedSeconds: 10))
    var cache = LiveVideoTranslationCache()
    let a = LiveVideoTranslationCache.Key(text:"ciao", previousSource:"", previousTranslation:"")
    let b = LiveVideoTranslationCache.Key(text:"ciao", previousSource:"other", previousTranslation:"其他")
    cache.put(a,"你好"); cache.put(b,"再见"); precondition(cache.get(a) == "你好" && cache.get(b) == "再见")
    cache.put(a," "); precondition(cache.get(a) == "你好")
    for i in 0..<5000 {
      let key = LiveVideoTranslationCache.Key(text:String(i), previousSource:String(repeating:"a", count:i%2048), previousTranslation:"")
      cache.put(key,"翻译\(i)")
      precondition(cache.count <= 128 && cache.bytes <= 128_000 && cache.get(key) == "翻译\(i)")
    }
    precondition(cache.get(a) == nil)
    cache.put(a,String(repeating:"x",count:128_001)); precondition(cache.get(a) == nil)
    let p = MediaSubtitleCue(startMS: 1000, endMS: 2000, original:"a", translated:"b")
    var n = MediaSubtitleCue(startMS: 5000, endMS: 6000, original:"c", translated:"")
    precondition(LiveVideoTranslationCache.context(previous:p,next:n) == p)
    n.startMS = 5001; precondition(LiveVideoTranslationCache.context(previous:p,next:n) == nil)
    n.startMS = 1500; precondition(LiveVideoTranslationCache.context(previous:p,next:n) == nil)
    print("PASS: Stage 7B \(windows) padded windows, midpoint ownership and clipping, invalid timestamp rejection, strict silence policy, 5000 cache writes and context isolation")
  }
}
