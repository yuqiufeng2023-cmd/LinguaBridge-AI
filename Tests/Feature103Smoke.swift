import Foundation

@main struct Feature103Smoke {
  static func json(_ data: [String: Any]) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys]), as: UTF8.self)
  }
  static func failure(_ body: () throws -> Void) {
    do { try body(); fatalError("Expected rejection") } catch { }
  }
  static func pcm(_ value: Int16, bytes: Int = 4800) -> Data {
    Data((0..<bytes/2).flatMap { i -> [UInt8] in
      let n = UInt16(bitPattern: i % 2 == 0 ? value : -value)
      return [UInt8(truncatingIfNeeded: n), UInt8(truncatingIfNeeded: n >> 8)]
    })
  }
  static func main() throws {
    var decoder = TranslationSSEDecoder(); var payloads = [String]()
    for byte in Data(": keepalive\r\nevent: message\r\ndata: {\"a\":1,\r\ndata: \"b\":2}\r\n\r\ndata: [DONE]\n\n".utf8) {
      if let event = try decoder.push(byte) { payloads.append(event) }
    }
    try decoder.verifyEnd(); precondition(payloads == ["{\"a\":1,\n\"b\":2}", "[DONE]"])
    var truncated = TranslationSSEDecoder()
    for byte in Data("data: unfinished\n".utf8) { _ = try truncated.push(byte) }
    failure { try truncated.verifyEnd() }
    var invalid = TranslationSSEDecoder(); _ = try invalid.push(255); failure { _ = try invalid.push(10) }
    func chunk(_ value: String, reason: String? = nil) throws -> String {
      var choice: [String: Any] = ["index": 0, "delta": ["content": value]]
      if let reason { choice["finish_reason"] = reason }
      return try json(["choices": [choice]])
    }
    var chat = TranslationStreamAccumulator(mode: .chat, key: "secret-key")
    try chat.accept(chunk("Buon")); try chat.accept(chunk("giorno", reason: "stop"))
    failure { _ = try chat.result() }; try chat.accept("[DONE]")
    precondition(tryResult(chat) == "Buongiorno")
    var blocked = TranslationStreamAccumulator(mode: .chat, key: "secret-key")
    failure { try blocked.accept(chunk("partial", reason: "length")) }
    var echo = TranslationStreamAccumulator(mode: .chat, key: "secret-key")
    try echo.accept(chunk("Safe secret-")); precondition(TranslationStreamAccumulator.safePreview(echo.text, keys: ["secret-key"]) == "Safe ")
    failure { try echo.accept(chunk("key")) }
    precondition(TranslationStreamAccumulator.safePreview("xabc", keys: ["abcdef", "abcxyz"]) == "x")
    var tool = TranslationStreamAccumulator(mode: .chat, key: "")
    failure { try tool.accept(json(["choices":[["delta":["tool_calls":[["id":"call"]]]]]])) }
    var responses = TranslationStreamAccumulator(mode: .responses, key: "secret-key")
    try responses.accept(json(["type":"response.output_text.delta","delta":"你"]))
    try responses.accept(json(["type":"response.completed","response":["status":"completed","output":[["type":"message","status":"completed","content":[["type":"output_text","text":"你好"]]]]]]))
    precondition(tryResult(responses) == "你好")
    var claude = TranslationStreamAccumulator(mode: .claude, key: "")
    try claude.accept(json(["type":"content_block_start","content_block":["type":"text","text":""]]))
    try claude.accept(json(["type":"content_block_delta","delta":["type":"text_delta","text":"Ciao"]]))
    try claude.accept(json(["type":"message_delta","delta":["stop_reason":"end_turn"]]))
    failure { _ = try claude.result() }; try claude.accept(json(["type":"message_stop"]))
    precondition(tryResult(claude) == "Ciao")
    var failedClaude = TranslationStreamAccumulator(mode: .claude, key: "")
    failure { try failedClaude.accept(json(["type":"error"])) }
    var gemini = TranslationStreamAccumulator(mode: .gemini, key: "")
    try gemini.accept(json(["candidates":[["content":["parts":[["text":"hidden","thought":true],["text":"谢谢"]]],"finishReason":"STOP"]]]))
    precondition(tryResult(gemini) == "谢谢")
    // Nonterminal enum values do not finish or invalidate a valid stream.
    var progressiveGemini = TranslationStreamAccumulator(mode: .gemini, key: "")
    try progressiveGemini.accept(json(["candidates":[["content":["parts":[["text":"Buon"]]],"finishReason":"FINISH_REASON_UNSPECIFIED"]]]))
    failure { _ = try progressiveGemini.result() }
    try progressiveGemini.accept(json(["candidates":[["content":["parts":[["text":"gior"]]],"finishReason":""]]]))
    failure { _ = try progressiveGemini.result() }
    try progressiveGemini.accept(json(["candidates":[["content":["parts":[["text":"no"]]],"finishReason":"STOP"]]]))
    precondition(tryResult(progressiveGemini) == "Buongiorno")
    for reason in ["MAX_TOKENS", "SAFETY", "OTHER", "UNKNOWN_FUTURE_REASON"] {
      var rejected = TranslationStreamAccumulator(mode: .gemini, key: "")
      failure { try rejected.accept(json(["candidates":[["finishReason":reason]]])) }
    }
    print("PASS: Gemini nonterminal enum and empty reason accepted without prematurely confirming, genuine failure reasons rejected")
    var rejectedGemini = TranslationStreamAccumulator(mode: .gemini, key: "")
    failure { try rejectedGemini.accept(json(["candidates":[["finishReason":"SAFETY"]]])) }
    print("PASS: all four SSE protocol terminal conditions, incomplete streams, CRLF/multiline events, credential splitting, tool/refusal and abnormal finishes")
    let terms = "居留证 => permesso di soggiorno\n无效\n居留证 => repeated\nPrato => 普拉托\nfoo => bar => baz"
    precondition(TranslationPreferences.pairs(terms).count == 2)
    let prompt = TranslationPreferences.prompt(base: String(repeating: "a", count: 3000), text: "我想办居留证", scene: .legal, glossary: terms)
    precondition(prompt.count <= 2000 && prompt.contains("permesso di soggiorno") && !prompt.contains("Prato") && prompt.contains("obligations"))
    let reverse = TranslationPreferences.prompt(base: "", text: "permesso di soggiorno", scene: .general, glossary: terms)
    precondition(reverse.contains("居留证"))
    precondition(Provider.geminiTextModelIssue(" models/Gemini-2.0-live ") != nil)
    print("PASS: bounded glossary, bidirectional term matching, scene instructions, normalized Gemini ID")
    precondition(LocalSpeechVAD.analysisFrame(Array(repeating: Int16.max, count: 480)) == Array(repeating: Int16.max, count: 160))
    precondition(LocalSpeechVAD.analysisFrame(Array(repeating: Int16.min, count: 480)) == Array(repeating: Int16.min, count: 160))
    precondition(LocalSpeechVAD.analysisFrame([1, 2]) == nil)
    var boundary = LockedAudioBoundary(), cut = 0, frames = 0
    for i in 1...20 {
      let voice = (6...10).contains(i)
      let data = pcm(voice ? 1600 : 500)
      if try boundary.append(data, activity: { samples in frames += 1; precondition(samples.count == 480); return voice }) { cut = i; break }
    }
    precondition(cut == 17 && boundary.bytes == 17 * 4800 && frames == 85)
    // High background adapts in fallback, and no bytes are discarded.
    var loud = LockedAudioBoundary(), firstCut = 0
    for i in 1...120 {
      let sample: Int16 = (25...36).contains(i) ? 2500 : 500
      if try loud.append(pcm(sample)) { firstCut = i; break }
    }
    precondition(firstCut > 0 && firstCut < 120 && loud.bytes == firstCut * 4800)
    print("PASS: WebRTC analysis-frame conversion, injected VAD decisions, loud-background energy fallback and PCM byte accounting (native engine not run)")
  }
  static func tryResult(_ stream: TranslationStreamAccumulator) -> String { try! stream.result() }
}
