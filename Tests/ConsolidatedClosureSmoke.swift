import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@main struct ConsolidatedClosureSmoke {
  static func main() throws {
    var count = 0
    func check(_ condition: Bool, _ why: String) { guard condition else { print("FAIL: \(why)"); exit(1) }; count += 1 }
    let stop = #"{"choices":[{"index":0,"delta":{"content":"ciao"},"finish_reason":"stop"}]}"#
    let allowed = [#"{"choices":[{"index":0,"delta":{}}]}"#, #"{"choices":[{"index":0,"delta":{"content":""},"finish_reason":null,"logprobs":null}]}"#, #"{"choices":[{"index":0,"delta":{"content":null}}]}"#, #"{"choices":[],"usage":{"total_tokens":10}}"#]
    let denied = [#"{"choices":[{"index":1,"delta":{}}]}"#, #"{"choices":[{"index":false,"delta":{}}]}"#, #"{"choices":[{"index":0,"delta":{"content":"x"}}]}"#, #"{"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}"#, #"{"choices":[{"index":0,"delta":{"role":"assistant"}}]}"#, #"{"choices":[{"index":0,"delta":{"refusal":"no"}}]}"#, #"{"choices":[{"index":0,"delta":{"tool_calls":[{}]}}]}"#, #"{"choices":[{"index":0,"delta":{},"logprobs":{"x":1}}]}"#, #"{"choices":[{"index":0,"delta":{},"finish_reason":2}]}"#, #"{"choices":[{"index":0,"delta":{"content":"SECRET"}}]}"#]
    for mode in [Provider.Mode.chat, .localChat] {
      var acc = TranslationStreamAccumulator(mode: mode, key: "SECRET")
      try acc.accept(stop)
      for event in allowed { try acc.accept(event); check(acc.text == "ciao", "empty tail must not mutate text") }
      try acc.accept("[DONE]"); let result = try acc.result(); check(result == "ciao", "complete result")
      for event in denied {
        var bad = TranslationStreamAccumulator(mode: mode, key: "SECRET"); try bad.accept(stop)
        do { try bad.accept(event); check(false, "unsafe tail accepted") } catch { count += 1 }
      }
      do { try acc.accept(allowed[0]); check(false, "tail after DONE accepted") } catch { count += 1 }
    }
    // Differential decoder test across UTF-8, CRLF and chunk boundaries.
    let wire = Array((": keepalive\r\ndata: 你好 😀\r\ndata: second\r\n\r\ndata: " + String(repeating: "x", count: 8193) + "\n\ndata: [DONE]\n\n").utf8)
    var oldDecoder = TranslationSSEDecoder(), expected = [String]()
    for byte in wire { if let payload = try oldDecoder.push(byte) { expected.append(payload) } }
    try oldDecoder.verifyEnd()
    for size in [1, 2, 3, 5, 127, 4096] {
      var staged = TranslationSSEDecoder(), actual = [String](), bytes = [UInt8]()
      for byte in wire {
        bytes.append(byte)
        if byte == 10 || bytes.count == size {
          if let payload = try staged.pushLineChunk(bytes) { actual.append(payload) }
          bytes.removeAll(keepingCapacity: true)
        }
      }
      check(bytes.isEmpty, "fixture complete")
      try staged.verifyEnd()
      check(actual == expected, "chunk and byte parser equivalence")
    }
    var incomplete = TranslationSSEDecoder()
    _ = try incomplete.pushLineChunk(Array("data: unfinished".utf8))
    do { try incomplete.verifyEnd(); check(false, "truncated chunk accepted") } catch { count += 1 }
    var malformed = TranslationSSEDecoder()
    let malformedChunks: [[UInt8]] = [[], [10, 10], Array(repeating: 65, count: 4097), [255, 10]]
    for bytes in malformedChunks {
      do { _ = try malformed.pushLineChunk(bytes); check(false, "malformed chunk accepted") } catch { count += 1 }
    }
    var bounded = TranslationSSEDecoder()
    for _ in 0..<128 { _ = try bounded.pushLineChunk(Array(repeating: 65, count: 4096)) }
    do { _ = try bounded.pushLineChunk([65]); check(false, "line cap bypass") } catch { count += 1 }
    let term = "Prato => 唯一测试词"
    func includes(_ source: String) -> Bool {
      TranslationPreferences.prompt(base: "", text: source, scene: .general, glossary: term, from: "Italian", to: "Simplified Chinese").contains("唯一测试词")
    }
    check(includes("a Prato.") && includes("PRATO"), "term boundary accepted")
    for source in ["comprato", "xPrato", "Prato2", "Prato_"] { check(!includes(source), "term inside identifier rejected") }
    for i in 0..<150 {
      let word = "fixture\(i)"
      check(TranslationPreferences.prompt(base: "", text: word, scene: .general, glossary: word + " => 测试词", from: "Italian", to: "Simplified Chinese").contains("测试词"), "regex cache eviction path")
    }
    check(includes("Prato"), "matching after eviction")
    let statusIssue = CredentialLookupIssue.systemStatus(-34018)
    check(statusIssue.message.contains("-34018") && statusIssue.error.diagnosticCode == "LB-credential", "safe OSStatus")
    check(CredentialLookupIssue.scopeMismatch.message != CredentialLookupIssue.invalidItem.message, "classified key errors")
    let glossary = "ciao => 你好\nCIAO => 再见\narrivederci => 你好\ninvalid=bad"
    let review = TranslationPreferences.reviewGlossary(glossary)
    check(review.validCount == 3 && review.ignoredCount == 1, "glossary count")
    check(Set(review.conflicts) == Set(["ciao", "你好"]), "bidirectional conflict")
    check(TranslationPreferences.builtInGlossary(.general).isEmpty, "general has no builtins")
    check(TranslationPreferences.builtInGlossary(.publicServices).contains { $0.source == "questura" }, "readonly builtin")
    let valid = "ciao => 你好\nquestura => 警察局"
    let imported = try TranslationPreferences.importedGlossary(Data(valid.utf8)); check(imported == valid, "roundtrip")
    for data in [Data(), Data([0xff]), Data(glossary.utf8), Data(String(repeating: "a", count: 4001).utf8), Data((0..<41).map { "k\($0) => v\($0)" }.joined(separator:"\n").utf8)] {
      do { _ = try TranslationPreferences.importedGlossary(data); check(false, "invalid import accepted") } catch { count += 1 }
    }
    for (status, code) in [(401,TranslationErrorCode.authentication),(403,.authentication),(402,.quota),(429,.rateLimit),(400,.request),(503,.server),(0,.invalidResponse)] { check(TranslationErrorCode.http(status) == code, "HTTP category") }
    check(TranslationErrorCode.network(.timedOut) == .timeout, "timeout")
    check(TranslationErrorCode.network(.serverCertificateUntrusted) == .tls, "TLS")
    check(AppError(message: "private SECRET", code: .credential).diagnosticCode == "LB-credential", "diagnostic must not include message")
    check(LockedFactReview.findings(source: "100 euro", target: "200欧元", from: "it-IT", to: "zh-CN").contains(.amount), "fact regex preserved")
    check(LockedFactReview.findings(source: String(repeating: "a", count: 9000), target: "x", from: "it-IT", to: "zh-CN").isEmpty, "fact cap")
    print("PASS C12: \(count) checks")
  }
}
