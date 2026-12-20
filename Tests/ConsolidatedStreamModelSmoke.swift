import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
final class C9ModelFixture: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type":"application/json"]) else { return }
    let rows: [[String: Any]] = [
      ["id":"text-model", "architecture":["input_modalities":["text"],"output_modalities":["text"]]],
      ["id":"image-model", "architecture":["input_modalities":["text"],"output_modalities":["image"]]],
      ["id":"audio-model", "architecture":["input_modalities":["audio"],"output_modalities":["text"]]],
      ["id":"legacy-model"]
    ]
    do {
      let data = try JSONSerialization.data(withJSONObject: ["data": rows])
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
    } catch { client?.urlProtocol(self, didFailWithError: error) }
  }
}
@main struct ConsolidatedStreamModelSmoke {
  static func event(_ text: String) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: ["choices": [["index": 0, "delta": ["content": text]]]]), as: UTF8.self)
  }
  static func main() async throws {
    var count = 0
    func check(_ condition: Bool, _ why: String) { if !condition { FileHandle.standardError.write(Data((why + "\n").utf8)); exit(1) }; count += 1 }
    let examples = [
      ("aé", ["prefix-ae", "\u{301}"]), ("é", ["prefix-e", "\u{301}"]),
      ("SECRET-é-rest", ["prefix-SECRET-e", "\u{301}", "-rest"]),
      ("SECRET-e\u{300}\u{315}-rest", ["prefix-SECRET-e\u{315}", "\u{300}", "-rest"]),
      ("KEY-🇮🇹-end", ["prefix-KEY-🇮", "🇹", "-end"]),
      ("KEY-👩‍👩‍👧‍👦-end", ["prefix-KEY-👩‍", "👩‍👧‍", "👦-end"]),
      ("中secret", ["意大利中se", "cret"]), ("Key", ["prefix-K", "ey"])
    ]
    for (key, chunks) in examples {
      var accumulator = TranslationStreamAccumulator(mode: .chat, key: key)
      var cumulative = ""
      for (i, chunk) in chunks.enumerated() {
        cumulative += chunk
        var rejected = false
        do { try accumulator.accept(event(chunk)) } catch { rejected = true }
        if cumulative.contains(key) { check(rejected, "complete secret accepted \(key)"); break }
        check(!rejected, "unexpected stream rejection \(key)")
        if i < chunks.count - 1 {
          let safe = TranslationStreamAccumulator.safePreview(cumulative, keys: [key])
          check(safe == (key == "中secret" ? "意大利" : "prefix-"), "partial key shown \(key): \(safe)")
        }
      }
    }
    // Every scalar cut of known credentials must remain withheld, even
    // when the prefix is not a complete Swift Character yet.
    for key in ["SECRET-é-rest", "key-🇮🇹-end", "key-👩‍👩‍👧‍👦-end", "密钥-è-终", "key-각-end", "key-e\u{300}\u{315}-end"] {
      let decomposed = Array(key.decomposedStringWithCanonicalMapping.unicodeScalars)
      for cut in 1..<decomposed.count {
        let prefix = String(String.UnicodeScalarView(decomposed.prefix(cut)))
        check(TranslationStreamAccumulator.safePreview("public!" + prefix, keys: [key]) == "public!", "scalar split preview")
      }
    }
    let alphabet = ["a", "b", "中", "é", "e", "\u{301}", "\u{315}", "\u{300}", "🇮", "🇹", "👩", "‍", "\r", "\n", "K", "K"]
    var seed: UInt64 = 1234567
    func next(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1; return Int((seed >> 32) % UInt64(n)) }
    func random(_ n: Int) -> String { (0..<n).map { _ in alphabet[next(alphabet.count)] }.joined() }
    for _ in 0..<1200 {
      let key = random(next(8) + 1)
      let full = random(next(20)) + (next(2) == 0 ? key : random(5)) + random(next(10))
      let scalars = Array(full.unicodeScalars)
      var cursor = 0, accepted = ""
      var accumulator = TranslationStreamAccumulator(mode: .chat, key: key)
      while cursor < scalars.count {
        let end = min(scalars.count, cursor + next(4) + 1)
        let chunk = String(String.UnicodeScalarView(scalars[cursor..<end]))
        let payload = try event(chunk)
        let object = try JSONSerialization.jsonObject(with: Data(payload.utf8))
        let expected = (accepted + chunk).contains(key) || TranslationAPI.containsCredential(object, key: key)
        var rejected = false
        do { try accumulator.accept(payload) } catch { rejected = true }
        check(rejected == expected, "append differential mismatch key=\(key.debugDescription) accepted=\(accepted.debugDescription) chunk=\(chunk.debugDescription) expected=\(expected) rejected=\(rejected)")
        if rejected { break }; accepted += chunk; cursor = end
      }
    }
    let start = ProcessInfo.processInfo.systemUptime
    var stream = TranslationStreamAccumulator(mode: .chat, key: "SECRET-e\u{301}-end")
    let delta = try event(String(repeating: "中", count: 40))
    for _ in 0..<2000 { try stream.accept(delta) }
    check(stream.text.utf8.count == 240_000, "large mixed stream")
    print("Mixed-stream benchmark (240000 bytes/2000 events): \(ProcessInfo.processInfo.systemUptime-start)s")
    func provider(_ model: String, _ mode: Provider.Mode = .responses, _ base: String = "https://api.openai.com/v1") -> Provider {
      var p = Provider(name: "fixture", base: base, model: model, mode: mode); p.temperature = 0.3; return p
    }
    let original: [String: Any] = ["temperature": 0.5, "top_p": 0.9, "top_k": 4]
    for model in ["o1-preview", "o3-mini", "o4-mini-2025-04-16", "gpt-5", "gpt-5-mini", "gpt-5.3-codex", "gpt-5.5-pro", "gpt-6.2-sol", " gpt-5 "] {
      let p = provider(model); let body = try TranslationAPI(provider: p, key: "fixture").configuredBody(original)
      check(!p.allowsCustomTemperature && ["temperature", "top_p", "top_k"].allSatisfy { body[$0] == nil }, "reasoning model sampling \(model)")
    }
    for model in ["gpt-4o", "gpt-5-chat-latest", "gpt-5.2-chat-latest", "custom-model"] {
      let p = provider(model); let body = try TranslationAPI(provider: p, key: "fixture").configuredBody(original)
      check(p.allowsCustomTemperature && body["temperature"] as? Double == 0.3, "ordinary model \(model)")
    }
    for model in ["gpt-5.1", "gpt-5.2", "gpt-5.4-mini", "gpt-5.5"] {
      for mode in [Provider.Mode.responses, .chat] {
        let p = provider(model, mode); let api = TranslationAPI(provider: p, key: "fixture")
        let body = try api.configuredBody(original)
        check(body["temperature"] as? Double == 0.3 && body["top_k"] == nil, "none sampling")
        check(mode == .responses ? (body["reasoning"] as? [String: String])?["effort"] == "none" : body["reasoning_effort"] as? String == "none", "explicit none")
        var explicit = original
        if mode == .responses { explicit["reasoning"] = ["effort": "high"] } else { explicit["reasoning_effort"] = "high" }
        let high = try api.configuredBody(explicit)
        check(high["temperature"] == nil && high["top_p"] == nil && high["top_k"] == nil, "preserve reasoning")
        check(mode == .responses ? (high["reasoning"] as? [String: String])?["effort"] == "high" : high["reasoning_effort"] as? String == "high", "effort unchanged")
      }
    }
    let custom = provider("o3-mini", .chat, "https://custom.example/v1")
    let customBody = try TranslationAPI(provider: custom, key: "fixture").configuredBody(original)
    check(customBody["temperature"] as? Double == 0.3, "custom endpoint unaffected")
    for model in [" gemini-4-carbon ", " gemini-4-argon ", " models/gemini-4-argon "] {
      let p = provider(model, .gemini, "https://generativelanguage.googleapis.com/v1beta")
      let api = TranslationAPI(provider: p, key: "fixture")
      let body = try api.configuredBody(["generationConfig": ["temperature": 0.2, "topP": 0.9, "topK": 3]])
      let config = body["generationConfig"] as? [String: Any]
      let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
      // Argon is preserved verbatim (no silent rewrite to carbon) and takes
      // the generic Gemini parameter path; carbon keeps its family tuning.
      check(p.migratedModelID(model) == trimmed, "model preserved")
      if trimmed.contains("carbon") {
        check(config?["temperature"] == nil && config?["topP"] == nil && config?["topK"] == nil && (config?["thinkingConfig"] as? [String: String])?["thinkingLevel"] == "LOW", "Gemini config")
        check(api.positionedGeminiConfig(model: model)["responseJsonSchema"] != nil, "positioned config")
        check(p.modelMigrationNotice == nil, "carbon no advisory")
      } else {
        check(config?["temperature"] as? Double == 0.3 && config?["topP"] as? Double == 0.9 && (config?["topK"] as? NSNumber)?.intValue == 3 && config?["thinkingConfig"] == nil, "argon generic config")
        check(api.positionedGeminiConfig(model: model)["responseJsonSchema"] == nil, "argon positioned config")
        check(p.modelMigrationNotice?.contains("下线") == true, "argon advisory")
      }
    }
    let ds = provider(" deepseek-chat ", .chat, "https://api.deepseek.com/v1")
    check(ds.migratedModelID(ds.model) == "deepseek-flash", "preserve migration")
    let dsBody = try TranslationAPI(provider: ds, key: "fixture").configuredBody(["model": ds.model])
    check((dsBody["thinking"] as? [String: String])?["type"] == "disabled", "preserve DeepSeek thinking")
    check(provider(" gpt-4o ").modelMigrationNotice == nil, "trim not retirement")
    let caps: [[String: Any]] = [["architecture": ["input_modalities": ["text"], "output_modalities": ["text", "image"]]], ["architecture": ["output_modalities": ["image"]]], ["architecture": ["input_modalities": ["audio"], "output_modalities": ["text"]]], [:]]
    for (i, cap) in caps.enumerated() { let yes = try TranslationAPI.openRouterSupportsText(cap); check(yes == (i == 0 || i == 3), "modality") }
    do { _ = try TranslationAPI.openRouterSupportsText(["architecture": ["output_modalities": "text"]]); fatalError("bad metadata accepted") } catch { check(error is AppError, "bad metadata") }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [C9ModelFixture.self]
    let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
    let openRouter = provider("text-model", .chat, "https://openrouter.ai/api/v1")
    let officialModels = try await TranslationAPI(provider: openRouter, key: "fixture-secret", session: session).models()
    check(officialModels == ["legacy-model", "text-model"], "official modality HTTP route")
    let customGateway = provider("text-model", .chat, "https://custom.example/v1")
    let customModels = try await TranslationAPI(provider: customGateway, key: "fixture-secret", session: session).models()
    check(customModels == ["audio-model", "image-model", "legacy-model", "text-model"], "custom model listing unaffected")
    print("PASS C9: \(count) assertions (stream differential + model policy)")
  }
}
