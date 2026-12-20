import Foundation
@main struct Build110Stage11JSmoke {
  final class Raster { let text: String; init(_ text: String) { self.text = text } }
  static func main() {
    var cache = RegionLiveRasterCache<Raster>()
    var draws = 0
    func draw(_ text: String) -> Raster? { draws += 1; return Raster(text) }
    precondition(cache.select("你好"))
    weak var old: Raster?
    do { let first = cache.image(make: draw)!; old = first }
    for _ in 0..<20_000 {
      precondition(!cache.select("你好")); precondition(cache.image(make: draw) === old)
    }
    precondition(draws == 1)
    precondition(cache.select("您好") && old == nil)
    precondition(cache.image(make: { _ in nil }) == nil)
    do { let next = cache.image(make: draw)!; old = next; precondition(next.text == "您好") }
    cache.clear(); precondition(old == nil)
    precondition(cache.select("您好")); precondition(cache.image(make: draw)?.text == "您好" && draws == 3)
    cache.clear(); precondition(cache.image(make: draw)?.text == "")
    for i in 0..<20_000 {
      let t = Double(i) * 12
      var gate = RegionPiPRenderRecovery()
      precondition(!gate.recordFailure(at: t)); precondition(!gate.recordFailure(at: t + 0.5))
      precondition(gate.recordFailure(at: t + 9.999)); precondition(gate.exhausted && gate.recordFailure(at: t + 100))
      var spaced = RegionPiPRenderRecovery()
      for offset in [0.0,5,10,15] { precondition(!spaced.recordFailure(at: t + offset)) }
      precondition(!spaced.exhausted)
    }
    for bad in [Double.nan, .infinity, -.infinity, -1] { var gate = RegionPiPRenderRecovery(); precondition(gate.recordFailure(at: bad)) }
    var rollback = RegionPiPRenderRecovery(); precondition(!rollback.recordFailure(at: 10)); precondition(rollback.recordFailure(at: 9))
    var same = RegionPiPRenderRecovery(); precondition(!same.recordFailure(at: 0)); precondition(!same.recordFailure(at: 0)); precondition(same.recordFailure(at: 0))
    print("PASS Stage 11J: 20,000 stable raster hits, cache release/change/retry, 20,000 fault-window and spaced recovery scenarios, invalid and rollback clocks")
  }
}
