import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Production API.swift compiled directly. Fixture only; no real API or iOS frameworks.
final class Stage16BProtocol: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    precondition(request.url?.host == "generativelanguage.googleapis.com")
    precondition(request.url?.path == "/v1beta/models/gemini-4-argon:generateContent")
    let body: [String: Any] = ["candidates": [["finishReason": "STOP", "content": ["parts": [["text": "你好"]]]]]]
    let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"application/json"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}
@main struct Stage16BSmoke {
  static func main() async throws {
    var assertions = 0
    func check(_ condition: Bool, _ label: String) { precondition(condition, label); assertions += 1 }
    let key = "secret-123456"
    check(TranslationAPI.responseSafety(["id":"a", "nested": [["text":"你好"]]], key: key) == .safe, "normal response")
    check(TranslationAPI.responseSafety(["nested": [["text":"echo " + key]]], key: key) == .credential, "nested credential")
    check(TranslationAPI.responseSafety(["prefix"+key: "hello"], key: key) == .credential, "field credential")
    var deep: Any = "ok"
    for _ in 0..<TranslationAPI.responseDepthLimit { deep = [deep] }
    check(TranslationAPI.responseSafety(deep, key: "") == .safe, "depth boundary")
    deep = [deep]
    check(TranslationAPI.responseSafety(deep, key: "") == .resourceLimit, "unauthenticated depth limit")
    check(TranslationAPI.responseSafety(deep, key: key) == .resourceLimit, "authenticated depth limit")
    check(TranslationAPI.responseSafety(Array(repeating: 0, count: TranslationAPI.responseNodeLimit - 1), key: "") == .safe, "node boundary")
    check(TranslationAPI.responseSafety(Array(repeating: 0, count: TranslationAPI.responseNodeLimit), key: "") == .resourceLimit, "node limit")
    let wide = Dictionary(uniqueKeysWithValues: (0..<50_000).map { (String($0), 0) })
    check(TranslationAPI.responseSafety(wide, key: "") == .resourceLimit, "object keys counted")
    do { try TranslationAPI.validateResponseSafety(deep, key: ""); fatalError("over-limit accepted") }
    catch { check((error as? AppError)?.recovery == .pause, "limit fail closed") }
    func chunk(_ text: String) throws -> String {
      String(decoding: try JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": text]]]]), as: UTF8.self)
    }
    for i in 1..<key.count {
      let prefix = String(key.prefix(i)), suffix = String(key.dropFirst(i))
      var stream = TranslationStreamAccumulator(mode: .chat, key: key)
      var gate = TranslationPreviewGate()
      try stream.accept(chunk("Safe " + prefix))
      check(gate.update(text: stream.text, revision: stream.previewRevision, keys: [key], now: 1) == "Safe ", "split prefix \(i)")
      do { try stream.accept(chunk(suffix)); fatalError("credential split escaped") }
      catch { check(error.localizedDescription.contains("密钥"), "split suffix \(i)") }
    }
    let local = Provider(name: "local", base: "https://server.local/v1", model: "m", mode: .localChat)
    for short in ["id", "ok", "123", "key", "1234567", "        "] {
      check(!TranslationAPI.canAuthenticate(local, key: short), "short token")
      do { _ = try await TranslationAPI(provider: local, key: short).models(); fatalError("short key accepted") }
      catch { check(error.localizedDescription.contains("8 个字符"), "explicit preflight error") }
    }
    check(TranslationAPI.canAuthenticate(local, key: ""), "no key local")
    check(TranslationAPI.canAuthenticate(local, key: key), "long token")
    for model in ["claude-opus-4-7", "claude-opus-4-8", "claude-sonnet-5", "claude-mythos-preview", "unknown-alias"] {
      var p = Provider(name:"Claude",base:"https://api.anthropic.com/v1",model:model,mode:.claude)
      p.temperature = 0.2
      let body = try TranslationAPI(provider:p,key:key).configuredBody(["model":model,"temperature":0.4,"top_p":0.9,"top_k":5])
      check(!p.allowsCustomTemperature && body["temperature"] == nil && body["top_p"] == nil && body["top_k"] == nil, "unsupported sampling \(model)")
    }
    for model in ["claude-sonnet-4-6", "claude-opus-4-20250514", "claude-3-5-sonnet-20241022"] {
      var p = Provider(name:"Claude",base:"https://api.anthropic.com/v1",model:model,mode:.claude)
      p.temperature = 0.2
      let body = try TranslationAPI(provider:p,key:key).configuredBody(["model":model])
      check(p.allowsCustomTemperature && body["temperature"] as? Double == 0.2, "legacy sampling \(model)")
    }
    var gemini = Provider(name:"Gemini",base:"https://generativelanguage.googleapis.com/v1beta",model:"gemini-4-argon",mode:.gemini)
    gemini.temperature = 0.2
    // Argon is no longer silently rewritten to carbon; the user's choice is
    // preserved and only surfaced through the non-blocking advisory.
    check(gemini.migratingRetiredModel().model == "gemini-4-argon" && gemini.migratedModelID(" models/gemini-4-argon ") == "models/gemini-4-argon", "argon preserved")
    check(gemini.modelMigrationNotice?.contains("下线") == true, "argon advisory")
    check(gemini.migratedFavorites(["gemini-4-argon", "gemini-4-carbon", "models/gemini-4-argon"]) == ["gemini-4-argon", "gemini-4-carbon", "models/gemini-4-argon"], "favorites preserved")
    let body = try TranslationAPI(provider:gemini,key:key).configuredBody(["generationConfig":["temperature":0.7,"topK":3]])
    let cfg = body["generationConfig"] as? [String:Any]
    check(cfg?["temperature"] as? Double == 0.2 && (cfg?["topK"] as? NSNumber)?.intValue == 3 && cfg?["thinkingConfig"] == nil, "argon generic parameters")
    var proxy = gemini; proxy.base = "https://proxy.example/v1beta"
    check(proxy.migratingRetiredModel().model == "gemini-4-argon", "no custom endpoint migration")
    let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [Stage16BProtocol.self]
    let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
    let result = try await TranslationAPI(provider:gemini,key:key,session:session).translate("ciao",from:"Italian",to:"Chinese")
    check(result == "你好", "actual routed request")
    var ids = [String](), bytes = 0
    try TranslationAPI.appendModelIDs(Array(repeating: "a", count: 10_000),to:&ids,bytes:&bytes)
    check(ids.count == 10_000 && bytes == 10_000, "model count boundary")
    do { try TranslationAPI.appendModelIDs(["a"],to:&ids,bytes:&bytes); fatalError("count accepted") }
    catch { check(error.localizedDescription.contains("数量"), "model count failure") }
    ids = []; bytes = 0
    try TranslationAPI.appendModelIDs(Array(repeating: String(repeating:"a",count:1024), count:1024),to:&ids,bytes:&bytes)
    check(bytes == 1_048_576, "model bytes boundary")
    do { try TranslationAPI.appendModelIDs(["a"],to:&ids,bytes:&bytes); fatalError("size accepted") }
    catch { check(error.localizedDescription.contains("大小"), "model size failure") }
    ids = []; bytes = 0
    do { try TranslationAPI.appendModelIDs([String(repeating:"a",count:1025)],to:&ids,bytes:&bytes); fatalError("long ID accepted") }
    catch { check(error.localizedDescription.contains("大小"), "single ID limit") }
    // Keyboard extension pure logic (KeyboardCore.swift, compiled alongside).
    check(KeyboardCore.cappedContext(String(repeating: "a", count: 600)).count == 500, "keyboard cap 500")
    check(KeyboardCore.cappedContext("abc") == "abc", "keyboard cap short")
    let combining = String(repeating: "e\u{301}", count: 600)
    let cappedCombining = KeyboardCore.cappedContext(combining)
    check(cappedCombining.count == 500 && cappedCombining.unicodeScalars.count == 1000, "keyboard cap combining grapheme")
    let flags = String(repeating: "🇮🇹", count: 501)
    check(KeyboardCore.cappedContext(flags).count == 500, "keyboard cap flag grapheme")
    check(KeyboardCore.cappedContext("abcdef", limit: 3) == "def", "keyboard cap suffix")
    // P1-07 replaced the suffix-based replacePlan with capture+binding:
    // before-cursor plans delete exactly the translated grapheme count,
    // and only while the full bound context still matches.
    let kbSnapshot = ContextSnapshot(documentID: "doc", selectedText: nil, beforeInput: "ciao🇮🇹")
    guard case .ready(let kbContext) = KeyboardCore.captureContext(
      snapshot: kbSnapshot, sourceID: "it-IT", targetID: "zh-CN",
      providerFingerprint: "fp", fullAccess: true, generation: 1) else { fatalError("keyboard capture") }
    check(kbContext.text == "ciao🇮🇹", "keyboard capture text")
    check(KeyboardCore.replacementPlan(binding: kbContext.binding, current: kbSnapshot,
      sourceID: "it-IT", targetID: "zh-CN", providerFingerprint: "fp",
      fullAccess: true, generation: 1, translation: "你好") == .deleteBeforeCursor(count: 5, translation: "你好"), "keyboard replace count")
    check(KeyboardCore.captureContext(
      snapshot: ContextSnapshot(documentID: "doc", selectedText: nil, beforeInput: ""),
      sourceID: "it-IT", targetID: "zh-CN", providerFingerprint: "fp",
      fullAccess: true, generation: 1) == .empty, "keyboard replace empty")
    var guardTokens = GenerationGuard()
    let first = guardTokens.next(); let second = guardTokens.next()
    check(!guardTokens.accepts(first) && guardTokens.accepts(second) && !guardTokens.accepts(0), "keyboard generation stale rejected")
    guardTokens.invalidate()
    check(!guardTokens.accepts(second), "keyboard generation invalidate")
    let kbChat = KeyboardProviderConfig(name: "DeepSeek", base: "https://api.deepseek.com/v1", model: "deepseek-flash", mode: .chat)
    check(KeyboardCore.credentialScope(base: kbChat.base, mode: .chat) == TranslationAPI.credentialScope(Provider(name: "DeepSeek", base: kbChat.base, model: kbChat.model, mode: .chat)), "keyboard scope matches main app")
    check(KeyboardProviderConfig.decode(json: "{\"name\":\"DeepSeek\",\"base\":\"https://api.deepseek.com/v1\",\"model\":\"deepseek-flash\",\"mode\":\"chat\"}") == kbChat, "keyboard config decode")
    check(KeyboardProviderConfig.decode(json: "not json") == nil, "keyboard config malformed")
    let kbBody = KeyboardCore.requestBody(config: kbChat, text: "ciao", from: "Italian", to: "Simplified Chinese")
    check(kbBody?["model"] as? String == "deepseek-flash", "keyboard chat model")
    let kbMessages = kbBody?["messages"] as? [[String: String]]
    check(kbMessages?.count == 2 && kbMessages?[0]["role"] == "system" && kbMessages?[1]["content"]?.contains("text_to_translate") == true, "keyboard chat messages")
    check(KeyboardCore.requestURL(config: kbChat)?.absoluteString == "https://api.deepseek.com/v1/chat/completions", "keyboard chat url")
    let kbRequest = KeyboardCore.makeRequest(config: kbChat, key: key, text: "ciao", from: "Italian", to: "Simplified Chinese")
    check(kbRequest?.value(forHTTPHeaderField: "Authorization") == "Bearer \(key)" && kbRequest?.timeoutInterval == 30, "keyboard chat auth")
    let kbResponses = KeyboardProviderConfig(name: "OpenAI", base: "https://api.openai.com/v1", model: "m", mode: .responses)
    let responsesBody = KeyboardCore.requestBody(config: kbResponses, text: "ciao", from: "Italian", to: "Simplified Chinese")
    check(responsesBody?["model"] as? String == "m" && responsesBody?["instructions"] != nil && responsesBody?["input"] != nil && (responsesBody?["store"] as? Bool) == false, "keyboard responses body")
    check(KeyboardCore.requestURL(config: kbResponses)?.path == "/v1/responses", "keyboard responses url")
    let kbClaude = KeyboardProviderConfig(name: "Claude", base: "https://api.anthropic.com/v1", model: "claude-x", mode: .claude)
    let claudeBody = KeyboardCore.requestBody(config: kbClaude, text: "ciao", from: "Italian", to: "Simplified Chinese")
    check((claudeBody?["max_tokens"] as? Int) == 8192 && claudeBody?["system"] != nil && claudeBody?["messages"] != nil, "keyboard claude body")
    let claudeRequest = KeyboardCore.makeRequest(config: kbClaude, key: key, text: "ciao", from: "Italian", to: "Simplified Chinese")
    check(claudeRequest?.value(forHTTPHeaderField: "x-api-key") == key && claudeRequest?.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01" && claudeRequest?.url?.path == "/v1/messages", "keyboard claude auth")
    let kbGemini = KeyboardProviderConfig(name: "Gemini", base: "https://generativelanguage.googleapis.com/v1beta", model: "models/gemini-x", mode: .gemini)
    let geminiBody = KeyboardCore.requestBody(config: kbGemini, text: "ciao", from: "Italian", to: "Simplified Chinese")
    check(geminiBody?["systemInstruction"] != nil && geminiBody?["contents"] != nil, "keyboard gemini body")
    let geminiRequest = KeyboardCore.makeRequest(config: kbGemini, key: key, text: "ciao", from: "Italian", to: "Simplified Chinese")
    check(geminiRequest?.value(forHTTPHeaderField: "x-goog-api-key") == key && geminiRequest?.url?.path == "/v1beta/models/gemini-x:generateContent", "keyboard gemini auth")
    check(KeyboardCore.makeRequest(config: KeyboardProviderConfig(name: "x", base: "http://api.example.com/v1", model: "m", mode: .chat), key: key, text: "ciao", from: "Italian", to: "Simplified Chinese") == nil, "keyboard https only")
    check(KeyboardCore.makeRequest(config: kbChat, key: "", text: "ciao", from: "Italian", to: "Simplified Chinese") == nil, "keyboard key required")
    // P2: Google Translate v2 is supported with the pinned HTTPS endpoint,
    // x-goog-api-key auth and NMT-only model, mirroring the main API.
    let kbGoogle = KeyboardProviderConfig(name: "G", base: "https://translation.googleapis.com/language/translate", model: "nmt", mode: .googleTranslate)
    let googleBody = KeyboardCore.requestBody(config: kbGoogle, text: "ciao", from: "Italian", to: "Simplified Chinese")
    check(googleBody?["q"] as? [String] == ["ciao"] && googleBody?["source"] as? String == "it" && googleBody?["target"] as? String == "zh-CN" && googleBody?["format"] as? String == "text" && googleBody?["model"] as? String == "nmt", "keyboard google body")
    let googleRequest = KeyboardCore.makeRequest(config: kbGoogle, key: key, text: "ciao", from: "Italian", to: "Simplified Chinese")
    check(googleRequest?.value(forHTTPHeaderField: "x-goog-api-key") == key && googleRequest?.value(forHTTPHeaderField: "Authorization") == nil && googleRequest?.url?.absoluteString == "https://translation.googleapis.com/language/translate/v2", "keyboard google auth")
    check(KeyboardCore.makeRequest(config: KeyboardProviderConfig(name: "G", base: "https://example.com/language/translate", model: "nmt", mode: .googleTranslate), key: key, text: "ciao", from: "Italian", to: "Simplified Chinese") == nil, "keyboard google host pinned")
    func kbData(_ object: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: object) }
    check(KeyboardCore.parseTranslation(mode: .googleTranslate, data: kbData(["data": ["translations": [["translatedText": "你好 &amp; ciao"]]]])) == "你好 & ciao", "keyboard parse google")
    check(KeyboardCore.parseTranslation(mode: .chat, data: kbData(["choices": [["message": ["content": "你好"], "finish_reason": "stop"]]])) == "你好", "keyboard parse chat")
    check(KeyboardCore.parseTranslation(mode: .chat, data: kbData(["choices": [["message": ["content": [["type": "text", "text": "你"], ["type": "text", "text": "好"]]]]]])) == "你好", "keyboard parse chat parts")
    check(KeyboardCore.parseTranslation(mode: .responses, data: kbData(["status": "completed", "output": [["type": "message", "status": "completed", "content": [["type": "output_text", "text": "你好"]]]]])) == "你好", "keyboard parse responses")
    check(KeyboardCore.parseTranslation(mode: .claude, data: kbData(["content": [["type": "thinking", "thinking": "hidden"], ["type": "text", "text": "你好"]], "stop_reason": "end_turn"])) == "你好", "keyboard parse claude")
    check(KeyboardCore.parseTranslation(mode: .gemini, data: kbData(["candidates": [["finishReason": "STOP", "content": ["parts": [["text": "hidden", "thought": true], ["text": "你好"]]]]]])) == "你好", "keyboard parse gemini")
    check(KeyboardCore.parseTranslation(mode: .chat, data: Data("not json".utf8)) == nil, "keyboard parse malformed")
    check(KeyboardCore.parseTranslation(mode: .chat, data: kbData(["choices": []])) == nil, "keyboard parse empty choices")
    check(KeyboardCore.parseTranslation(mode: .chat, data: kbData(["choices": [["message": ["content": "  "]]]])) == nil, "keyboard parse blank")
    check(KeyboardCore.parseTranslation(mode: .claude, data: kbData(["content": [["type": "text", "text": "partial"]], "stop_reason": "max_tokens"])) == nil, "keyboard parse claude truncated")
    check(KeyboardCore.parseTranslation(mode: .gemini, data: kbData(["candidates": [["finishReason": "SAFETY", "content": ["parts": [["text": "partial"]]]]]])) == nil, "keyboard parse gemini blocked")
    check(KeyboardCore.parseTranslation(mode: .responses, data: kbData(["status": "incomplete", "output": []])) == nil, "keyboard parse responses incomplete")
    print("PASS Stage16B: \(assertions) production API policy, mock HTTP and stream assertions")
  }
}
