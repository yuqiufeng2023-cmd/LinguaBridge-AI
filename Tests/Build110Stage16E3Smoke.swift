import Foundation
@main struct Build110Stage16E3Smoke {
  static func main() {
    typealias S = RegionPiPCaptionStyle
    var count = 0
    func check(_ ok: Bool) { precondition(ok); count += 1 }
    let styles = S.Size.allCases.flatMap { size in S.Theme.allCases.map { S(size: size, theme: $0) } }
    for first in styles { for second in styles { for hint in [20, 28, 36, 44, 48, 56] {
      var state = first
      var cache = RegionLiveRasterCache<String>()
      _ = cache.select("Ciao 你好")
      let before = cache.image { _ in "old" }
      let expected = first.theme != second.theme || first.maximum(renderHint: hint) != second.maximum(renderHint: hint)
      let changed = state.replace(with: second, renderHint: hint)
      check(changed == expected)
      check(state == second)
      if changed { cache.invalidateImage() }
      check(before == "old" && cache.image { text in text == "Ciao 你好" ? "new" : nil } == (changed ? "new" : "old"))
      check(!state.replace(with: second, renderHint: hint))
      _ = cache.select(nil)
      check(cache.image { $0.isEmpty ? "blank" : nil } == "blank")
    }}}
    print("PASS Stage 16E3: \(count) style transition and raster invalidation assertions")
  }
}
