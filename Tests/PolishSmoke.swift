import Foundation

@main struct PolishSmoke {
  static func main() throws {
    let lines = [
      PositionedLine(id: 1, text: "ciao", x: 0.1, y: 0.2, width: 0.4, height: 0.1),
      PositionedLine(id: 2, text: "grazie", x: 0.2, y: 0.4, width: 0.5, height: 0.1),
    ]
    let payload = try PositionedTranslation.payload(lines)
    let encoded = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as! [[String: Any]]
    precondition(
      encoded.count == 2 && encoded[0]["x"] == nil && encoded[0]["text"] as? String == "ciao")
    let valid = "[{\"id\":2,\"translation\":\"谢谢\"},{\"id\":1,\"translation\":\"你好\"}]"
    let map = try PositionedTranslation.parse(valid, lines: lines)
    precondition(map[1] == "你好" && map[2] == "谢谢")
    let fenced = try PositionedTranslation.parse("```json\n" + valid + "\n```", lines: lines)
    precondition(fenced == map)
    for invalid in [
      "[]", "[{\"id\":1,\"translation\":\"x\"},{\"id\":1,\"translation\":\"y\"}]",
      "[{\"id\":1,\"translation\":\"x\"},{\"id\":3,\"translation\":\"y\"}]",
      "[{\"id\":1,\"translation\":\" \"},{\"id\":2,\"translation\":\"y\"}]",
    ] {
      do {
        _ = try PositionedTranslation.parse(invalid, lines: lines)
        fatalError("invalid accepted")
      } catch {}
    }
    do {
      _ = try PositionedTranslation.payload([])
      fatalError("empty accepted")
    } catch {}
    do {
      _ = try PositionedTranslation.payload(Array(repeating: lines[0], count: 41))
      fatalError("too many accepted")
    } catch {}
    do {
      _ = try PositionedTranslation.payload([lines[0], lines[0]])
      fatalError("duplicate accepted")
    } catch {}
    let phrases = SavedPhrase.starter
    precondition(phrases.count == 5 && phrases.allSatisfy(\.valid))
    precondition(SavedPhrase.filtered(phrases, query: "quanto").count == 1)
    precondition(SavedPhrase.filtered(phrases, query: "  ").count == 5)
    var invalid = phrases[0]
    invalid.to = invalid.from
    precondition(!invalid.valid)
    let data = try JSONEncoder().encode(phrases)
    let decoded = try JSONDecoder().decode([SavedPhrase].self, from: data)
    precondition(decoded == phrases)
    // Current supported-language inventory: exact aliases only, no empty
    // scanner or invented automatic fallback.
    precondition(CameraRecognitionLanguagePolicy.supported(["zh-CN","it-IT"], available: ["it-IT","zh-Hans"]) == ["zh-Hans","it-IT"])
    precondition(CameraRecognitionLanguagePolicy.supported(["zh-TW","zh-CN"], available: ["zh-Hans","zh-Hant"]) == ["zh-Hant","zh-Hans"])
    precondition(CameraRecognitionLanguagePolicy.supported(["ur-PK","ar-SA"], available: ["it-IT"]).isEmpty)
    precondition(CameraRecognitionLanguagePolicy.supported(["ur-PK","it-IT"], available: ["it-IT"]) == ["it-IT"])
    precondition(CameraRecognitionLanguagePolicy.supported(["zh-CN","zh-Hans","zh-CN"], available: ["zh-Hans"]) == ["zh-Hans"])
    precondition(CameraRecognitionLanguagePolicy.supported(["zh-TW"], available: ["zh-Hans"]).isEmpty)
    // Persistence denial must keep both the original list and the draft.
    var current = phrases
    var edited = phrases[0]; edited.title = "修订"
    var calls = 0
    func expectFailure(_ result: Result<Void, PhraseBookMutation.Failure>, _ expected: PhraseBookMutation.Failure) {
      switch result {
      case .failure(let value): precondition(value == expected)
      case .success: preconditionFailure("unexpected saved mutation")
      }
    }
    expectFailure(PhraseBookMutation.save(edited, expected: phrases[0], current: current) { next in
      calls += 1; precondition(next[0] == edited); return false
    }, .persistence)
    precondition(calls == 1 && current == phrases && edited.title == "修订")
    if case .failure = PhraseBookMutation.save(edited, expected: phrases[0], current: current, persist: {
      current = $0; return true
    }) { preconditionFailure("valid edit failed") }
    precondition(current[0] == edited && current.count == phrases.count)
    expectFailure(PhraseBookMutation.save(edited, expected: phrases[0], current: current) { _ in
      preconditionFailure("stale edit persisted")
    }, .conflict)
    expectFailure(PhraseBookMutation.delete(phrases[0], current: current) { _ in
      preconditionFailure("stale delete persisted")
    }, .conflict)
    expectFailure(PhraseBookMutation.delete(edited, current: current) { _ in false }, .persistence)
    precondition(current[0] == edited)
    if case .failure = PhraseBookMutation.delete(edited, current: current, persist: {
      current = $0; return true
    }) { preconditionFailure("valid delete failed") }
    precondition(current.count == phrases.count - 1)
    expectFailure(PhraseBookMutation.save(edited, expected: edited, current: current) { _ in
      preconditionFailure("deleted phrase resurrected")
    }, .conflict)
    let fresh = SavedPhrase(title: "new", original: "one", translated: "uno", from: "en-US", to: "it-IT")
    let full = (0..<300).map { i in SavedPhrase(title: "Phrase \(i)", original: "a", translated: "b", from: "it-IT", to: "zh-CN") }
    expectFailure(PhraseBookMutation.save(fresh, expected: nil, current: full) { _ in
      preconditionFailure("capacity bypass")
    }, .full)
    expectFailure(PhraseBookMutation.save(invalid, expected: nil, current: []) { _ in
      preconditionFailure("invalid draft persisted")
    }, .invalid)
    if case .failure = PhraseBookMutation.save(fresh, expected: nil, current: current, persist: {
      current = $0; return true
    }) { preconditionFailure("valid insert failed") }
    precondition(current.first == fresh && current.count == phrases.count)
    print("PASS positioned translation, camera language policy and phrase transaction fixtures")
  }
}
