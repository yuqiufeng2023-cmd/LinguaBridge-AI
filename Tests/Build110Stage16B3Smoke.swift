import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main struct Stage16B3Smoke {
  static func main() async throws {
    var count = 0
    func check(_ condition: Bool, _ label: String) { precondition(condition, label); count += 1 }
    func json(_ value: [String:Any]) throws -> String {
      String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
    }
    func delta(_ value: String) throws -> String { try json(["choices":[["delta":["content":value]]]]) }
    func finish(_ s: inout TranslationStreamAccumulator) throws -> String {
      try s.accept(json(["choices":[["delta":[:],"finish_reason":"stop"]]])); try s.accept("[DONE]"); return try s.result()
    }
    let p = Provider(name:"Fixture",base:"https://api.openai.com/v1",model:"gpt-4o",mode:.chat)
    let local = Provider(name:"Local",base:"http://192.168.1.1/v1",model:"local",mode:.localChat)
    let normal = TranslationAPI(provider:p,key:"fixture-token")
    let spoken = normal.forSpokenSegment()
    check(normal.requestTimeout(bodyBytes:nil) == 45,"models")
    check(normal.requestTimeout(bodyBytes:16384) == 90,"short request")
    check(normal.requestTimeout(bodyBytes:16385) == 180,"long request")
    check(normal.session.configuration.timeoutIntervalForResource == 180,"standard resource")
    check(spoken.requestTimeout(bodyBytes:1) == 30,"spoken request")
    check(spoken.session.configuration.timeoutIntervalForResource == 30,"spoken resource")
    check(spoken.session !== normal.session,"dedicated native session")
    check(normal.forSpokenSegment().session === spoken.session,"reuse bounded session")
    check(spoken.session.configuration.httpShouldSetCookies == false,"cookies disabled")
    check(spoken.session.configuration.urlCredentialStorage == nil,"credential storage disabled")
    check(TranslationAPI(provider:local,key:"").requestTimeout(bodyBytes:1) == 180,"local long model")
    let fixture = URLSession(configuration:.ephemeral); defer { fixture.invalidateAndCancel() }
    check(TranslationAPI(provider:p,key:"fixture-token",session:fixture).forSpokenSegment().session === fixture,"injected transport retained")
    check(TranslationRecovery.network(.timedOut) == .singleFailure,"timeout never auto replay")
    for key in ["fixture-token", "密钥测试", "café-token", "K-token"] {
      let chars = Array(key)
      for i in 1..<chars.count {
        var s = TranslationStreamAccumulator(mode:.chat,key:key)
        try s.accept(delta("start " + String(chars[..<i])))
        do { try s.accept(delta(String(chars[i...]))); fatalError("split credential accepted") }
        catch { check(!s.text.contains(key),"rejected split without publishing") }
      }
    }
    var unicode = TranslationStreamAccumulator(mode:.chat,key:"fixture-café")
    try unicode.accept(delta("译文 fixture-cafe"))
    do { try unicode.accept(delta("\u{301}")); fatalError("canonical secret accepted") } catch { count += 1 }
    var mixed = TranslationStreamAccumulator(mode:.chat,key:"fixture-token")
    try mixed.accept(delta("你好, caffè ")); try mixed.accept(delta("it is safe"))
    let mixedResult = try finish(&mixed); check(mixedResult == "你好, caffè it is safe","Unicode preserved")
    var long = TranslationStreamAccumulator(mode:.chat,key:"fixture-token")
    let unit = try delta("abcdefghij")
    for _ in 0..<20_000 { try long.accept(unit) }
    let longResult = try finish(&long); check(longResult.utf8.count == 200_000,"many small ASCII deltas")
    var boundary = TranslationStreamAccumulator(mode:.chat,key:"")
    for _ in 0..<4 { try boundary.accept(delta(String(repeating:"a",count:128_000))) }
    check(boundary.text.utf8.count == TranslationStreamAccumulator.outputByteLimit,"exact limit")
    do { try boundary.accept(delta("x")); fatalError("limit accepted") } catch { count += 1 }
    var responses = TranslationStreamAccumulator(mode:.responses,key:"fixture-token")
    let final:[String:Any] = ["type":"response.completed","response":["status":"completed","output":[["type":"message","content":[["type":"output_text","text":"fixture"],["type":"output_text","text":"token"]]]]]]
    try responses.accept(json(final)); let responseResult = try responses.result(); check(responseResult == "fixture\ntoken","completed replacement")
    var gemini = TranslationStreamAccumulator(mode:.gemini,key:"fixture-token")
    try gemini.accept(json(["candidates":[["content":["parts":[["thought":true,"thoughtSignature":"sig"],["text":"你好"]]],"finishReason":"STOP"]]]))
    let g = try gemini.result(); check(g == "你好","thought metadata not translated")
    var hostile = TranslationStreamAccumulator(mode:.gemini,key:"fixture-token")
    do { try hostile.accept(json(["candidates":[["content":["parts":[["thought":true,"functionCall":["name":"x"]]]]]]])); fatalError("tool block accepted") } catch { count += 1 }
    var gp = Provider(name:"Gemini",base:"https://generativelanguage.googleapis.com/v1beta",model:"gemini-4-hydrogen",mode:.gemini)
    let google = TranslationAPI(provider:gp,key:"fixture-token")
    let config = google.positionedGeminiConfig(model:gp.model)
    let schema = config["responseJsonSchema"] as? [String:Any]
    check(schema?["type"] as? String == "array","positioned schema")
    let item = schema?["items"] as? [String:Any]
    check(item?["required"] as? [String] == ["id","translation"],"required fields")
    let body = try google.configuredBody(["generationConfig":config])
    let generation = body["generationConfig"] as? [String:Any]
    check(generation?["responseJsonSchema"] != nil && generation?["thinkingConfig"] != nil,"schema survives settings")
    check(google.positionedGeminiConfig(model:"unknown-model")["responseJsonSchema"] == nil,"unknown model unchanged")
    gp.base = "https://example.com/v1beta"
    check(TranslationAPI(provider:gp,key:"fixture-token").positionedGeminiConfig(model:gp.model)["responseJsonSchema"] == nil,"custom gateway unchanged")
    print("PASS Stage16B3: \(count) assertions; 20,000 small deltas")
  }
}
