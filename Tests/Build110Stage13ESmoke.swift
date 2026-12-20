import Foundation
@main struct Build110Stage13ESmoke {
  static func main() throws {
    var gate = TranslationPreviewGate()
    let key = "secret-123"
    func update(_ text: String, _ revision: UInt64, _ now: Double) -> String? {
      gate.update(text: text, revision: revision, keys: [key], now: now)
    }
    precondition(update("", 0, 0) == nil)
    for i in 1...1000 { precondition(update("", 0, Double(i) / 100_000) == nil) }
    precondition(update(" ", 1, 0.02) == nil)
    precondition(update(" s", 2, 0.03) == nil)
    precondition(update(" Buon", 3, 0.04) == " Buon")
    precondition(update(" Buong", 4, 0.05) == nil)
    precondition(update(" Buongiorno", 5, 0.08) == nil)
    precondition(update(" Buongiorno", 5, 0.20) == " Buongiorno")
    precondition(update(" Buongiorno s", 6, 0.40) == " Buongiorno ")
    precondition(update(" Buongiorno secret-", 7, 0.60) == nil)
    precondition(update(" Buongiorno secret-123", 8, 0.80) == "")
    precondition(update("Ciao", 9, 0.81) == "Ciao")
    // Fresh gate: no previous request state or timer can affect first text.
    var second = TranslationPreviewGate()
    precondition(second.update(text: "你好", revision: 1, keys: [key], now: 0.82) == "你好")
    // Simulate frequent arrivals; every published value must be distinct and
    // later than the previous one by at least 100ms. Raw data is not altered.
    var burst = TranslationPreviewGate(), text = "", last = "", lastTime = -1.0, publications = 0
    for i in 1...1000 {
      text += "好"
      let now = Double(i) / 1000
      if let visible = burst.update(text: text, revision: UInt64(i), keys: [], now: now) {
        precondition(visible == text && visible != last && now - lastTime >= 0.1)
        last = visible; lastTime = now; publications += 1
      }
    }
    precondition(publications >= 9 && publications <= 10 && text.count == 1000)
    // An event with a new revision that was throttled can be inspected later.
    precondition(burst.update(text: text, revision: 1000, keys: [], now: 1.2) == text)
    precondition(burst.update(text: text, revision: 1000, keys: [], now: 2) == nil)
    var accumulator = TranslationStreamAccumulator(mode: .chat, key: key)
    try accumulator.accept(#"{"choices":[{"index":0,"delta":{"role":"assistant"}}]}"#)
    precondition(accumulator.previewRevision == 0)
    try accumulator.accept(#"{"choices":[{"index":0,"delta":{"content":""}}]}"#)
    precondition(accumulator.previewRevision == 0)
    try accumulator.accept(#"{"choices":[{"index":0,"delta":{"content":"Ciao"}}]}"#)
    precondition(accumulator.previewRevision == 1)
    try accumulator.accept(#"{"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}"#)
    try accumulator.accept(#"{"usage":{"total_tokens":5},"choices":[]}"#)
    try accumulator.accept("[DONE]")
    precondition(accumulator.previewRevision == 1 && accumulator.finished)
    let final = try accumulator.result(); precondition(final == "Ciao")
    var responses = TranslationStreamAccumulator(mode: .responses, key: key)
    try responses.accept(#"{"type":"response.output_text.delta","delta":"Cia"}"#)
    try responses.accept(#"{"type":"response.completed","response":{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"Ciao"}]}]}}"#)
    precondition(responses.previewRevision == 2 && responses.finished)
    let corrected = try responses.result(); precondition(corrected == "Ciao")
    print("PASS: first safe visible preview bypasses metadata/whitespace; 1000 metadata events; credential withholding and clear; request isolation; 1000 burst deltas -> \(publications) preview publications; complete final and revisions preserved")
  }
}
