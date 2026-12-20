import Foundation

@main struct Build110Stage11ASmoke {
  final class Raster {
    let text: String
    init(_ text: String) { self.text = text }
  }
  static func main() {
    let run = RegionCaptureRun(sessionID: UUID(), segmentID: UUID())
    func caption(_ source: String, _ text: String) -> RegionDynamicAppleCaption {
      .init(cue: .init(run: run, cueID: UUID(), source: source), text: text)
    }
    var cache = RegionDynamicRasterCache<Raster>()
    var allocations = 0
    func draw(_ text: String) -> Raster? { allocations += 1; return Raster(text) }
    let a = caption("Buongiorno", "你好"), b = caption("Salve", "你好")
    precondition(cache.select(a))
    weak var old: Raster?
    do { let r = cache.image(make: draw)!; old = r; precondition(r.text == a.text) }
    for _ in 0..<20_000 {
      precondition(!cache.select(a)); precondition(cache.image(make: draw) === old)
    }
    precondition(allocations == 1)
    precondition(cache.select(b) && old == nil)
    precondition(cache.image(make: draw)?.text == b.text && allocations == 2)
    let corrected = RegionDynamicAppleCaption(cue: b.cue, text: "您好")
    precondition(cache.select(corrected)); precondition(cache.image(make: draw)?.text == "您好")
    precondition(cache.select(nil)); precondition(cache.image(make: draw)?.text == "等待有效字幕")
    precondition(!cache.select(nil)); precondition(cache.image(make: draw)?.text == "等待有效字幕")
    precondition(allocations == 4)
    cache.clear(); precondition(cache.caption == nil)
    precondition(cache.image(make: { _ in nil }) == nil)
    precondition(cache.image(make: draw)?.text == "等待有效字幕" && allocations == 5)
    // Same cue on resume still rebuilds; no prior raster survives clear.
    precondition(cache.select(a)); precondition(cache.image(make: draw)?.text == a.text)
    cache.clear(); precondition(cache.select(a)); precondition(cache.image(make: draw)?.text == a.text)
    precondition(allocations == 7)
    print("PASS Stage 11A: 20,000 stable-frame cache hits, exact cue identity, same-cue text change, placeholder, failed allocation retry, pause/clear and release")
  }
}
