import Foundation

@main struct Build110Stage10ISmoke {
  static func main() throws {
    func work(_ n: Int, _ t: Double?, _ text: String = "E poi?", _ reverse: Bool = false) -> LockedSegmentWork {
      .init(number: n, content: .translate(text), reverse: reverse, committedAt: t)
    }
    let one = work(1, 100, "Ho visto Maria.")
    let two = work(2, 110, "Le ho detto che…")
    let three = work(3, 120, "No, aspetta, domani.")
    let four = work(4, 125, "E poi?")
    let first = TranslationContextPair(source: "Ho visto Maria.", target: "我见到了Maria。")
    let second = TranslationContextPair(source: "Le ho detto che…", target: "我告诉她说……")
    func populated() -> LockedTranslationContext {
      var c = LockedTranslationContext(); c.record(work: one, target: first.target); c.record(work: two, target: second.target); return c
    }
    var c = populated()
    let r = c.reference(for: three)
    precondition(r.source == second.source && r.target == second.target && r.earlier == first)
    let payload = try TranslationAPI.translationPayload("No, aspetta, domani.", previousSource: r.source, previousTranslation: r.target, earlierContext: r.earlier)
    let decoded = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as! [String:Any]
    precondition(decoded["text_to_translate"] as? String == "No, aspetta, domani.")
    precondition(decoded["previous_source_context"] as? String == second.source)
    precondition(decoded["previous_translation_context"] as? String == second.target)
    precondition(decoded["earlier_context"] as? [String:String] == ["source":first.source,"translation":first.target])
    c.record(work: three, target: "不，等等，明天。")
    precondition(c.reference(for: four).earlier == second)
    c = populated(); precondition(c.reference(for: work(3, 130)).earlier == first)
    c = populated(); let expired = c.reference(for: work(3, 130.001)); precondition(expired.earlier == nil && expired.source == second.source)
    c = populated(); precondition(c.reference(for: work(3, 140)).source == second.source)
    for next in [work(3, 140.001), work(3, 109), work(3, nil), work(3, .nan), work(3, .infinity), work(3, 120, "ciao", true), work(4, 120), work(Int.min, 120), .init(number: 3, content: .unavailable("failed"), committedAt: 120)] {
      c = populated(); let missing = c.reference(for: next)
      precondition(missing.source.isEmpty && missing.target.isEmpty && missing.earlier == nil)
      precondition(c.reference(for: three).source.isEmpty)
    }
    c = populated(); c.reset(); precondition(c.reference(for: three).earlier == nil)
    c = populated(); c.record(work: three, target: " "); precondition(c.reference(for: four).source.isEmpty)
    c = populated(); c.record(work: work(4, 120), target: "好"); precondition(c.reference(for: work(5, 121)).earlier == nil)
    c = populated(); c.record(work: work(3, 120, "你好", true), target: "Ciao"); precondition(c.reference(for: work(4, 121, "谢谢", true)).earlier == nil)
    // Multi-byte graphemes can exceed byte budget while within character budget.
    let big = String(repeating: "👩‍👩‍👧‍👦", count: 60)
    precondition(big.count <= 300 && big.utf8.count > 1024 && big.utf8.count < 2048)
    c = .init(); c.record(work: work(1, 100, big), target: big); c.record(work: work(2, 110, big), target: big)
    let bounded = c.reference(for: three); precondition(bounded.source == big && bounded.earlier == nil)
    func encodedOlder(_ prior: TranslationContextPair, _ source: String, _ target: String) throws -> Bool {
      let json = try TranslationAPI.translationPayload("保留…", previousSource: source, previousTranslation: target, earlierContext: prior)
      return (try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String:Any])["earlier_context"] != nil
    }
    let validOlder = try encodedOlder(first, second.source, second.target); precondition(validOlder)
    for pair in [(first,"",second.target),(first,second.source,""),(.init(source: " ",target: "好"),second.source,second.target),(.init(source: big,target: big),big,big), (first,String(repeating:"a",count:301),second.target)] {
      let present = try encodedOlder(pair.0,pair.1,pair.2); precondition(!present)
    }
    print("PASS 10I: two complete consecutive pairs, absolute window, direction, gaps, resets, byte bounds, structured source separation and fragment preservation")
  }
}
