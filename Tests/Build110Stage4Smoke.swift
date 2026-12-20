import Foundation
@main struct Build110Stage4Smoke {
  static func main() throws {
    let source = MediaSubtitleCue(startMS: 1000, endMS: 4000, original: "Buongiorno singore 12", translated: "您好")
    func candidate(_ text: String, _ confidence: Double?, start: Int = 1000, end: Int = 4000) -> MediaRecognitionCandidate {
      .init(cue: .init(startMS: start, endMS: end, original: text, translated: ""), confidence: confidence)
    }
    func candidate(_ confidence: Double?, start: Int = 1000, end: Int = 4000) -> MediaRecognitionCandidate { candidate("Buongiorno signore 12", confidence, start: start, end: end) }
    let first = MediaRecognitionCandidate(cue: source, confidence: 0.6)
    precondition(!MediaRecognitionMode.speed.needsReview([first]))
    precondition(MediaRecognitionMode.balanced.needsReview([first]))
    precondition(!MediaRecognitionMode.balanced.needsReview([candidate(0.9)]))
    precondition(MediaRecognitionMode.accuracy.needsReview([candidate(0.9)]))
    precondition(MediaRecognitionReview.proposals(first: [first], second: [candidate(0.95)]) == [source.id: "Buongiorno signore 12"])
    for value in [Double.nan, .infinity, -.infinity, -1, 0, 1.01] {
      precondition(candidate(value).confidence == nil)
      precondition(MediaRecognitionReview.proposals(first: [first], second: [candidate(value)]).isEmpty)
    }
    for second in [candidate("Buongiorno signore 13", 0.95), candidate("", 0.99), candidate("Completely unrelated sentence 12", 0.99), candidate(0.7), candidate(0.99, start: 1301), candidate(0.99, start: 2000, end: 4299), candidate(0.99, start: Int.min), candidate(0.99, end: Int.max)] {
      precondition(MediaRecognitionReview.proposals(first: [first], second: [second]).isEmpty)
    }
    precondition(MediaRecognitionReview.proposals(first: [first], second: []).isEmpty)
    // 4000 combinations of valid and invalid confidence scores and alignment.
    let scores: [Double?] = [nil, -1, 0, 0.2, 0.6, 0.7, 0.75, 0.84, 0.85, 0.9, 0.95, 1, 1.1, .nan, .infinity, 0.01, 0.8, 0.88, 0.99, 0.5]
    var count = 0
    for a in scores { for b in scores { for offset in [-500, -301, -300, -100, 0, 100, 300, 301, 500, 3000] {
      let x = MediaRecognitionCandidate(cue: source, confidence: a)
      let y = candidate(b, start: 1000 + offset, end: 4000 + offset)
      let expected = x.confidence.map { p in y.confidence.map { q in q >= 0.85 && q - p >= 0.10 && abs(offset) <= 300 } ?? false } ?? false
      let proposals = MediaRecognitionReview.proposals(first: [x], second: [y])
      precondition((proposals[source.id] != nil) == expected)
      count += 1
    } } }
    precondition(count == 4000)
    // Full 4000-cue limit, identity, alignment and ordering.
    let a = (0..<4000).map { i in MediaRecognitionCandidate(cue: .init(startMS: i * 1000, endMS: i * 1000 + 900, original: "Buongiorno singore 12", translated: "您好"), confidence: 0.6) }
    let b = a.map { x in candidate(0.95, start: x.cue.startMS, end: x.cue.endMS) }
    let result = MediaRecognitionReview.proposals(first: a, second: b)
    precondition(result.count == 4000 && a.allSatisfy { result[$0.cue.id] == "Buongiorno signore 12" })
    precondition(MediaRecognitionReview.proposals(first: a, second: Array(b.reversed())).isEmpty)
    print("PASS: three recognition modes, 4000 confidence/alignment cases, 4000-cue merge, invalid scores/timelines, numbers, excessive edits, stable IDs")
  }
}
