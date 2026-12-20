import Foundation

@main struct Build110Stage10DSmoke {
  static func main() throws {
    func work(_ n: Int, _ t: Double?, _ reverse: Bool = false, _ text: String = "Non sono 35,80 euro, Mario.") -> LockedSegmentWork {
      .init(number: n, content: .translate(text), reverse: reverse, committedAt: t)
    }
    let original = "Non sono 35,80 euro, Mario."
    let translated = "马里奥，不是35.80欧元。"
    for _ in 0..<2000 {
      var c = LockedTranslationContext()
      let first = work(1, 100)
      for next in [work(2, 100), work(2, 130)] {
        c.record(work: first, target: translated)
        let ref = c.reference(for: next)
        precondition(ref.source == original && ref.target == translated)
        let payload = try TranslationAPI.translationPayload("E invece?", previousSource: ref.source, previousTranslation: ref.target)
        let decoded = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as! [String:String]
        precondition(decoded["text_to_translate"] == "E invece?" && decoded["previous_source_context"] == original && decoded["previous_translation_context"] == translated)
      }
      for next in [work(2, 130.001), work(2, 99), work(2, .nan), work(2, nil), work(2, .infinity), work(2, 101, true), work(3, 101), work(1, 101), work(Int.min, 101), .init(number: 2, content: .unavailable("failed"), committedAt: 101)] {
        c.record(work: first, target: translated)
        let ref = c.reference(for: next)
        precondition(ref.source.isEmpty && ref.target.isEmpty)
        precondition(c.reference(for: work(2, 101)).source.isEmpty)
      }
    }
    var c = LockedTranslationContext()
    let second = work(2, 101)
    for invalid in ["", " \n", String(repeating: "字", count: 601), "x" + String(repeating: "\u{0301}", count: 1100)] {
      c.record(work: work(1, 100, false, invalid), target: translated)
      precondition(c.reference(for: second).source.isEmpty)
      c.record(work: work(1, 100), target: invalid)
      precondition(c.reference(for: second).target.isEmpty)
    }
    for invalidTime: Double? in [nil, -.infinity, -1, .nan] {
      c.record(work: work(1, invalidTime), target: translated)
      precondition(c.reference(for: second).source.isEmpty)
    }
    c.record(work: work(1, 100), target: translated); c.reset()
    precondition(c.reference(for: second).source.isEmpty)
    print("PASS 10D: 24,000 context admission cases, JSON separation, timing, adjacency, direction, complete pair and UTF-8 bounds, invalidation")
  }
}
