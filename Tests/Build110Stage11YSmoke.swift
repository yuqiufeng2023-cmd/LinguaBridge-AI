import Foundation
@main struct TypographySmoke {
  static func main() {
    let equivalent = [("l’acqua", "l'acqua"), ("d’accordo", "d'accordo"), ("c’è", "c'è"), ("don’t", "don't"), ("e\u{301}’a", "e\u{301}'a"), ("l’acqua\nd’accordo", "l'acqua\nd'accordo")]
    let distinct = [("Si", "Sì"), ("No", "No?"), ("No, grazie", "No grazie"), ("Non è", "È"), ("1,50", "1.50"), ("l’acqua", "lacqua"), ("po’", "po'"), ("‘ciao’", "‘ciao'"), ("1’2", "1'2"), ("中’a", "中'a"), ("a’中", "a'中"), ("a′b", "a'b"), ("a‘b", "a'b"), ("a ’ b", "a ' b"), ("a’×", "a'×"), ("a’÷", "a'÷"), ("a’\u{301}b", "a'\u{301}b")]
    for (a,b) in equivalent {
      precondition(RegionOCRTypography.canonical(a) == b)
      precondition(RegionOCRTypography.canonical(b) == b)
      precondition(RegionFeedbackLease.key(a) == RegionFeedbackLease.key(b))
      precondition(RegionDynamicAppleText.source(a) == RegionDynamicAppleText.source(b))
      var gate = RegionFrameStability()
      precondition(gate.observe(text: RegionOCRTypography.canonical(a), time: 1, pts: 1) == nil)
      let id = gate.cueID
      precondition(gate.observe(text: RegionOCRTypography.canonical(b), time: 1.5, pts: 1.5) == 1)
      precondition(id == gate.cueID)
    }
    for (a,b) in distinct {
      precondition(RegionOCRTypography.canonical(a) != RegionOCRTypography.canonical(b), "unexpected equivalence: \(a) vs \(b)")
      precondition(RegionFeedbackLease.key(a) != RegionFeedbackLease.key(b))
    }
    let oversized = String(repeating: "a’b", count: 1000)
    precondition(RegionOCRTypography.canonical(oversized) == oversized)
    precondition(RegionDynamicAppleText.source(oversized) == nil)
    let letters = Array("abcXYZàèéìòùöñç")
    let other = Array("0×÷中あ ’‘′?.,!-\n")
    var state: UInt64 = 1234567
    func next(_ count: Int) -> Int { state = state &* 6364136223846793005 &+ 1; return Int((state >> 32) % UInt64(count)) }
    for _ in 0..<20000 {
      let a = letters[next(letters.count)], b = letters[next(letters.count)], c = other[next(other.count)]
      let input = "\(a)’\(b) \(c)’\(a)"
      let expected = "\(a)'\(b) \(c)’\(a)"
      let output = RegionOCRTypography.canonical(input)
      precondition(output == expected)
      precondition(RegionOCRTypography.canonical(output) == output)
      precondition(output.utf8.count <= input.utf8.count)
    }
    let run = RegionCaptureRun(sessionID: UUID(), segmentID: UUID())
    let cue = RegionDynamicAppleCue(run: run, cueID: UUID(), source: RegionDynamicAppleText.source("l’acqua")!)
    var gate = RegionDynamicAppleGate(); var cache = RegionDynamicReusePolicy()
    precondition(gate.select(cue)); let work = gate.begin()!
    let same = RegionDynamicAppleCue(run: run, cueID: cue.cueID, source: RegionDynamicAppleText.source("l'acqua")!)
    precondition(!gate.select(same)); precondition(gate.authorizes(work, current: same))
    precondition(gate.finish(work, result: "水", current: same)); cache.remember(gate.caption!, now: 1)
    let new = RegionDynamicAppleCue(run: run, cueID: UUID(), source: same.source)
    precondition(gate.select(nil)); precondition(gate.visible(current: nil) == nil)
    precondition(gate.select(new)); precondition(cache.lookup(new, now: 2) == "水")
    precondition(gate.reuse("水", current: new)); precondition(gate.visible(current: new)?.cue == new)
    let different = RegionDynamicAppleCue(run: run, cueID: UUID(), source: "l'acqua?")
    precondition(gate.select(different)); precondition(gate.visible(current: different) == nil)
    precondition(cache.lookup(different, now: 3) == nil)
    print("PASS 11Y: 6 equivalent, 17 distinct, 20,000 generated typography cases, bounds, cue/cache lifecycle")
  }
}
