import Foundation
@main struct Build110Stage11MSmoke {
  static func main() {
    typealias P = RegionPiPPreviewPages
    let samples = ["明天上午十点。我们去市中心，然后一起吃午饭。", "Buongiorno! Domani andiamo in centro, poi a casa.", "A👨‍👩‍👧‍👦e\u{301}🇮🇹中文。", "Totale 12.50 euro; domani alle 10:30.", "甲乙丙丁戊己庚辛壬癸", "a b c d e f g h i j"]
    var success = 0, rejected = 0
    for i in 0..<20_000 {
      let text = String(String(repeating: samples[i % samples.count], count: 1 + (i / 6) % 4).prefix(120))
      let capacity = 1 + (i / 24) % 120
      let fit: (String) -> Bool = { $0.count <= capacity }
      if let pages = P.split(text, fits: fit) {
        precondition(pages.joined() == text && pages.count <= P.maximumPages)
        precondition(pages.allSatisfy { fit($0) && !$0.allSatisfy(\.isWhitespace) })
        if fit(text) { precondition(pages == [text]) }
        success += 1
      } else { rejected += 1 }
      var state = P()
      state.select(text, font: 32, fits: fit)
      precondition(state.pages.joined() == text && state.index == 0)
      precondition(state.proposedIndex(at: 100) == 0)
      state.didEnqueue(0, at: 100, enqueuedAt: 100.1)
      precondition(state.proposedIndex(at: 100.2) == 0)
      let next = state.proposedIndex(at: 1_000)
      precondition(next == min(1, state.pages.count - 1))
      state.didEnqueue(next, at: 1_000, enqueuedAt: 1_000.1)
      precondition(state.index == next && state.proposedIndex(at: 1_000.2) == next)
      state.suspend()
      precondition(state.proposedIndex(at: 2_000) == next)
      state.didEnqueue(next, at: 2_000, enqueuedAt: 2_000.1)
      precondition(state.proposedIndex(at: .nan) == next)
      state.select(text, font: 32) { _ in fatalError("unchanged selection rebuilt") }
      state.select("新句", font: 32) { _ in true }
      precondition(state.pages == ["新句"] && state.index == 0)
      state.clear(); precondition(state.pages.isEmpty)
    }
    let sentence = "甲乙丙丁。戊己庚辛壬癸"
    precondition(P.split(sentence) { $0.count <= 7 }?.first == "甲乙丙丁。")
    let decimal = "aaaa12.50bbbb"
    precondition(P.split(decimal) { $0.count <= 9 }?.first == "aaaa12.50")
    precondition(P.split("", fits: { _ in true }) == nil)
    precondition(P.split(String(repeating: "甲", count: 121), fits: { _ in true }) == nil)
    precondition(P.split(String(repeating: "a", count: 120), fits: { $0.count < 2 }) == nil)
    precondition(P.split("👨‍👩‍👧‍👦🇮🇹e\u{301}中", fits: { $0.count <= 1 })?.count == 4)
    var state = P(); state.select("一二三四五六", font: 32) { $0.count <= 2 }
    state.didEnqueue(0, at: 10, enqueuedAt: 10.1)
    state.didEnqueue(2, at: 99, enqueuedAt: 99.1); precondition(state.index == 0)
    for i in 1...2 { let t = 10.0 + Double(i) * 10; state.didEnqueue(i, at: t, enqueuedAt: t + 0.1) }
    precondition(state.index == 2 && state.proposedIndex(at: 999) == 2)
    state.select("一二三四五六", font: 28) { $0.count <= 3 }; precondition(state.index == 0 && state.pages.count == 2)
    print("PASS Stage 11M: 20,000 simulated split/timing scenarios (\(success) plans, \(rejected) conservative fallbacks); graphemes, punctuation, decimal preference, pause, no loop, no skipped page, replan and bounds")
  }
}
