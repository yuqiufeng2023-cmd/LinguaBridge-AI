import Foundation

private final class WeakObservation<T: AnyObject> {
  weak var value: T?
  init(_ value: T?) { self.value = value }
}
@main struct Build110Stage12CSmoke {
  typealias P = RegionPiPPreviewPages
  typealias D = RegionDynamicPageState
  final class Raster { let text: String; init(_ text: String) { self.text = text } }
  static func oldSplit(_ text: String, totalLimit: Int = RegionPiPPreviewPages.maxCharacters, fits: (String) -> Bool) -> [String]? {
    guard (1...RegionDynamicAppleText.maximumTargetCharacters).contains(totalLimit),
      !text.isEmpty, text.utf8.count <= RegionPiPCaptionLayout.maxUTF8Bytes,
      text.count <= totalLimit else { return nil }
    if fits(text) { return [text] }
    let chars = Array(text)
    var result: [String] = []
    var start = 0
    while start < chars.count {
      guard result.count < RegionPiPPreviewPages.maximumPages else { return nil }
      let rest = String(chars[start...])
      if fits(rest) { result.append(rest); break }
      var low = 1, high = chars.count - start - 1, best = 0
      // Bound the number of UIKit measurements; each chosen page is checked.
      while low <= high {
        let n = low + (high - low) / 2
        if fits(String(chars[start..<(start + n)])) { best = n; low = n + 1 }
        else { high = n - 1 }
      }
      guard best > 0 else { return nil }
      let floor = max(1, best * 3 / 5)
      let sentence: Set<Character> = ["。", "！", "？", "；", ".", "!", "?", ";", "\n"]
      let phrase: Set<Character> = ["，", "、", "：", ",", ":"]
      let candidates = Array(stride(from: best, through: floor, by: -1))
      // Do not prefer a punctuation break inside a decimal/number token.
      func safePunctuation(_ n: Int, _ set: Set<Character>) -> Bool {
        let at = start + n - 1
        guard set.contains(chars[at]) else { return false }
        if at > 0, at + 1 < chars.count, chars[at - 1].isNumber, chars[at + 1].isNumber { return false }
        return true
      }
      let choices = candidates.filter { safePunctuation($0, sentence) } +
        candidates.filter { safePunctuation($0, phrase) } +
        candidates.filter { chars[start + $0 - 1].isWhitespace } + [best]
      guard let n = choices.first(where: { fits(String(chars[start..<(start + $0)])) }) else { return nil }
      result.append(String(chars[start..<(start + n)])); start += n
    }
    guard result.joined() == text, result.allSatisfy({ !$0.isEmpty && !$0.allSatisfy(\.isWhitespace) }) else { return nil }
    return result
  }
  static func main() {
    let samples = ["明天上午十点。我们去市中心，然后一起吃午饭。", "Buongiorno! Domani andiamo in centro, poi a casa.", "A👨‍👩‍👧‍👦e\u{301}🇮🇹中文。", "Totale 12.50 euro; domani alle 10:30.", "甲乙丙丁戊己庚辛壬癸", "a b c d e f g h i j", "   ", "中文；Mario，回家。"]
    var oldCalls = 0, newCalls = 0, improved = 0
    for i in 0..<20_000 {
      let text = String(String(repeating: samples[i % samples.count], count: 1 + (i / 8) % 8).prefix(i % 2 == 0 ? 120 : 240))
      let limit = i % 2 == 0 ? 120 : 240
      let cap = 1 + (i / 32) % 150
      // Mix monotone and nonmonotone deterministic measurements, including
      // a simulated word-wrap discontinuity. Compare to frozen 12B algorithm.
      let fits: (String) -> Bool = { s in s.count <= cap && (i % 7 != 0 || s.count % 5 != 3) }
      var a = 0, b = 0
      let old = oldSplit(text, totalLimit: limit) { a += 1; return fits($0) }
      let new = P.split(text, totalLimit: limit) { b += 1; return fits($0) }
      precondition(old == new && b <= a, "split mismatch at \(i): \(a)/\(b)")
      if b < a { improved += 1 }; oldCalls += a; newCalls += b
    }
    precondition(improved > 0 && newCalls < oldCalls)
    print("PASS 20,000 paging comparisons: old measurements \(oldCalls), new \(newCalls), improved cases \(improved)")
    for i in 0..<2_000 {
      let run = RegionCaptureRun(sessionID: UUID(), segmentID: UUID())
      let cue = RegionDynamicAppleCaption(cue: .init(run: run, cueID: UUID(), source: "Andiamo a casa"), text: "甲乙丙丁戊己")
      var pages = D(); var raster = RegionDynamicRasterCache<Raster>()
      precondition(raster.select(cue)); pages.select(cue, font: 32) { $0.count <= 2 }
      pages.didEnqueue(0, at: 10, enqueuedAt: 10)
      pages.didEnqueue(1, at: 20, enqueuedAt: 20)
      let second = pages.proposed(at: 21)!
      precondition(second.0 == 1 && second.1 == "丙丁")
      let oldImage = WeakObservation<Raster>(raster.image(text: second.1) { Raster($0) })
      precondition(oldImage.value != nil)
      raster.invalidateImage() // memory warning retains selection and page clock
      precondition(oldImage.value == nil && raster.caption == cue)
      precondition(!raster.select(cue))
      pages.select(cue, font: 32) { _ in fatalError("unnecessary replan") }
      precondition(pages.proposed(at: 21)?.0 == 1 && pages.proposed(at: 23)?.0 == 2)
      precondition(pages.permits(cue, index: second.0, text: second.1, at: 21))
      precondition(raster.image(text: second.1) { Raster($0) }?.text == second.1)
      if i % 2 == 0 {
        let other = RegionDynamicAppleCaption(cue: .init(run: run, cueID: UUID(), source: "Ciao"), text: cue.text)
        precondition(raster.select(other)); pages.clear(); pages.select(other, font: 32) { $0.count <= 2 }
        precondition(pages.proposed(at: 30)?.0 == 0 && !pages.permits(cue, index: 1, text: second.1, at: 30))
      } else {
        precondition(raster.select(nil)); pages.clear()
        precondition(pages.proposed(at: 30) == nil && raster.caption == nil)
      }
      var live = RegionLiveRasterCache<Raster>()
      precondition(live.select("有效字幕"))
      let liveImage = WeakObservation<Raster>(live.image { Raster($0) })
      precondition(liveImage.value != nil); live.invalidateImage()
      precondition(liveImage.value == nil && !live.select("有效字幕"))
      precondition(live.image { Raster($0) }?.text == "有效字幕")
      live.clear(); precondition(live.image { Raster($0) }?.text == "")
    }
    print("PASS 2,000 memory-pressure lifecycles: release pixels, retain page position/dwell, recreate same image, revoke changed/expired cue, live cache")
  }
}
