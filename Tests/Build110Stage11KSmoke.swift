import Foundation
@main struct Build110Stage11KSmoke {
  final class Raster { let text: String; init(_ text: String) { self.text = text } }
  static func main() {
    typealias L = RegionPiPCaptionLayout
    for w in [-1,0,1,160,320,321,640,16384,16385,Int.max] {
      for h in [-1,0,1,90,180,181,360,16384,16385,Int.max] {
        let expected = (1...16384).contains(w) && (1...16384).contains(h) ? (w <= 320 || h <= 180 ? 56 : 44) : nil
        precondition(L.preferredMaximum(width: w, height: h) == expected)
      }
    }
    let strings = ["Ciao, come stai?", "你好，今天我们去哪里？", "👨‍👩‍👧‍👦 café e\u{301}", "一段\n多行文字", "https://example.com/averylongunbrokentoken", "مرحبا بالعالم"]
    for i in 0..<20_000 {
      let text = strings[i % strings.count]
      let preferred = i % 100 - 10
      let ceiling = min(56, max(20, preferred))
      let threshold = 18 + i % 47
      let wordFits = i % 3 != 0
      var attempts = [L.Choice]()
      let actual = L.choose(text: text, preferred: preferred) { choice in
        attempts.append(choice)
        return choice.size <= threshold && (wordFits || choice.wrapping == .characters)
      }
      let expectedSize = ([Int](stride(from: ceiling, through: 20, by: -2)) + [20]).first { $0 <= threshold }
      precondition(actual?.size == expectedSize)
      if let actual { precondition(actual.wrapping == (wordFits ? .words : .characters)) }
      precondition(attempts.count <= 40 && attempts.allSatisfy { (20...56).contains($0.size) })
      precondition(Set(attempts.map { "\($0.size)-\($0.wrapping)" }).count == attempts.count)
    }
    var calls = 0
    precondition(L.choose(text: String(repeating: "a", count: 4097), preferred: 56) { _ in calls += 1; return true } == nil && calls == 0)
    precondition(L.choose(text: String(repeating: "a", count: 4096), preferred: Int.max) { _ in true }?.size == 56)
    precondition(L.choose(text: String(repeating: "中", count: 1366), preferred: 44) { _ in true } == nil)
    precondition(L.choose(text: "x", preferred: Int.min) { _ in true }?.size == 20)
    precondition(L.choose(text: "x", preferred: 21) { $0.size == 20 }?.size == 20)
    precondition(L.choose(text: "x", preferred: 44) { _ in false } == nil)
    var cache = RegionLiveRasterCache<Raster>()
    precondition(cache.select("完整字幕"))
    let first = cache.image { Raster($0) }!
    cache.invalidateImage()
    precondition(!cache.select("完整字幕"))
    let second = cache.image { Raster($0) }!
    precondition(first !== second && second.text == first.text)
    precondition(cache.image { _ in fatalError("unchanged raster should be reused") } === second)
    cache.clear(); precondition(cache.image { Raster($0) }?.text == "")
    var dynamic = RegionDynamicRasterCache<Raster>()
    let wait = dynamic.image { Raster($0) }!
    dynamic.invalidateImage()
    let next = dynamic.image { Raster($0) }!
    precondition(wait !== next && wait.text == next.text && dynamic.caption == nil)
    let run = RegionCaptureRun(sessionID: UUID(), segmentID: UUID())
    let cue = RegionDynamicAppleCaption(cue: .init(run: run, cueID: UUID(), source: "Buongiorno"), text: "早上好")
    precondition(dynamic.select(cue))
    let before = dynamic.image { Raster($0) }!
    dynamic.invalidateImage()
    precondition(dynamic.caption == cue && !dynamic.select(cue))
    let after = dynamic.image { Raster($0) }!
    precondition(before !== after && after.text == cue.text)
    let replacement = RegionDynamicAppleCaption(cue: .init(run: run, cueID: UUID(), source: "Ciao"), text: "早上好")
    precondition(dynamic.select(replacement) && dynamic.image { Raster($0) } !== after)
    dynamic.clear(); precondition(dynamic.caption == nil)
    print("PASS Stage 11K: 100 render-size hints, 20,000 bounded layout selections, UTF-8 budget, font extremes, overflow and cache image invalidation")
  }
}
