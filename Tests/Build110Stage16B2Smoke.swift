import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Direct production API + injected HTTP fixtures; no real service or iOS transport.
final class B2Fixture: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let url = request.url!
    let status: Int
    let object: [String: Any]
    if url.path.hasSuffix("/models") {
      status = 200; object = ["data": ["gpt-live-transcribe", "text-embedding-3-small", "future-text", "gpt-4o"].map { ["id": $0] }]
    } else if url.host == "api.anthropic.com" {
      status = 529; object = ["error": ["type": "overloaded_error"]]
    } else {
      status = 200; object = ["choices": [["index": 0, "finish_reason": "stop", "message": ["content": [["type":"text", "text":"你"], ["type":"text", "text":"好"]]]]]]
    }
    client?.urlProtocol(self, didReceive: HTTPURLResponse(url:url,statusCode:status,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"application/json"])!, cacheStoragePolicy:.notAllowed)
    client?.urlProtocol(self, didLoad:try! JSONSerialization.data(withJSONObject:object))
    client?.urlProtocolDidFinishLoading(self)
  }
}
@main struct B2Smoke {
  static func main() async throws {
    var count = 0
    func check(_ v: Bool, _ why: String) { precondition(v, why); count += 1 }
    let claude = Provider(name:"Claude",base:"https://api.anthropic.com/v1",model:"claude-opus-4-7",mode:.claude)
    let gemini = Provider(name:"Gemini",base:"https://generativelanguage.googleapis.com/v1beta",model:"gemini-4-carbon",mode:.gemini)
    let openAI = Provider(name:"OpenAI",base:"https://api.openai.com/v1",model:"future-text",mode:.chat)
    let proxy = Provider(name:"Proxy",base:"https://proxy.example/v1",model:"future-text",mode:.claude)
    let now = Date(timeIntervalSince1970:0)
    func classify(_ status:Int,_ error:[String:Any]?,_ p:Provider, _ headers:[String:String] = [:]) -> TranslationRecovery {
      TranslationRecovery.response(HTTPURLResponse(url:URL(string:p.base)!,statusCode:status,httpVersion:nil,headerFields:headers),remoteError:error,provider:p,now:now)
    }
    check(classify(429,["code":"rate_limit_exceeded"],openAI) == .retry,"explicit rate")
    check(classify(429,["code":"slow_down"],openAI) == .retry,"slow down")
    for code in ["insufficient_quota","api_key_spend_limit_exceeded","credit_balance_exhausted","billing_not_active","usage_limit_exceeded"] {
      check(classify(429,["code":"rate_limit_exceeded","type":code],openAI) == .pause,"account precedence")
    }
    check(classify(429,["status":"RESOURCE_EXHAUSTED"],gemini) == .pause,"ambiguous Gemini quota")
    check(classify(429,["type":"rate_limit_error"],claude,["x-should-retry":"true"]) == .pause,"ambiguous Claude spend cap")
    check(classify(429,["type":"rate_limit_error","details":["error_code":"ramp_limit_exceeded"]],claude) == .retry,"explicit ramp")
    check(classify(529,["type":"overloaded_error"],claude) == .retry,"official overload")
    check(classify(529,["type":"overloaded_error"],proxy) == .singleFailure,"proxy not trusted")
    check(classify(529,nil,claude) == .singleFailure,"unconfirmed overload")
    check(classify(503,nil,gemini,["x-should-retry":"false"]) == .pause,"server veto")
    for status in [408,409,500,502,504] { check(classify(status,nil,openAI) == .singleFailure,"ambiguous POST not replayed") }
    for (header,wanted) in [("0",TranslationRecovery.retry),("1",.retry),("2",.pause),("1.5",.pause),("Thu, 01 Jan 1970 00:00:01 GMT",.retry),("Thu, 01 Jan 1970 00:00:02 GMT",.pause),("bad",.pause)] {
      check(classify(503,["status":"UNAVAILABLE"],gemini,["Retry-After":header]) == wanted,"retry header \(header)")
    }
    check(classify(503,nil,gemini) == .singleFailure,"missing structured overload cannot replay")
    check(TranslationRecovery.network(.timedOut) == .singleFailure,"ambiguous timeout")
    check(TranslationRecovery.network(.networkConnectionLost) == .singleFailure,"ambiguous disconnect")
    let parts = [["type":"text","text":"你"],["type":"text","text":"好"]]
    let text = try TranslationAPI.chatText(parts); check(text == "你好","ordered parts")
    let plain = try TranslationAPI.chatText("ok"); check(plain == "ok","string")
    let missing = try TranslationAPI.chatText(NSNull()); check(missing == nil,"null delta")
    for bad:Any in [[ ["type":"refusal","refusal":"x"] ], [["type":"text","text":"x","tool_calls":[]]], [["type":"image","text":"x"]], 12, [["type":"text","text":String(repeating:"a",count:512001)]]] {
      do { _ = try TranslationAPI.chatText(bad); fatalError("bad content accepted") } catch { count += 1 }
    }
    var stream = TranslationStreamAccumulator(mode:.chat,key:"fixture-secret")
    func payload(_ object:[String:Any]) throws -> String { String(decoding:try JSONSerialization.data(withJSONObject:object),as:UTF8.self) }
    try stream.accept(payload(["choices":[["delta":["content":parts]]]]))
    try stream.accept(payload(["choices":[["delta":[:],"finish_reason":"stop"]]]))
    try stream.accept("[DONE]"); let result = try stream.result(); check(result == "你好","stream ordered parts")
    var leak = TranslationStreamAccumulator(mode:.chat,key:"fixture-secret")
    do { try leak.accept(payload(["choices":[["delta":["content":[["type":"text","text":"fixture-"],["type":"text","text":"secret"]]]]]])); fatalError("parts leak") } catch { count += 1 }
    for id in ["gpt-live-transcribe","gpt-realtime-translate","text-embedding-3-small","whisper-1","gpt-image-2","omni-moderation-latest"] { check(Provider.openAITextModelIssue(id) != nil,"specialty model") }
    check(Provider.openAITextModelIssue("future-text") == nil,"unknown model retained")
    var custom = proxy; custom.mode = .chat; custom.model = "gpt-realtime-custom"; check(custom.textModelIssue == nil,"custom model retained")
    check(TranslationAPI.claudeStopMessage("refusal").contains("拒绝"),"refusal message")
    check(TranslationAPI.claudeStopMessage("model_context_window_exceeded").contains("上下文"),"context message")
    let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [B2Fixture.self]
    let session = URLSession(configuration:cfg); defer { session.invalidateAndCancel() }
    let api = TranslationAPI(provider:openAI,key:"fixture-secret",session:session)
    let models = try await api.models(); check(models == ["future-text","gpt-4o"],"official list filter")
    let output = try await api.translate("ciao",from:"Italian",to:"Chinese"); check(output == "你好","real production parser over fixture")
    do { _ = try await TranslationAPI(provider:claude,key:"fixture-secret",session:session).translate("ciao",from:"Italian",to:"Chinese"); fatalError("529 accepted") } catch { check((error as? AppError)?.recovery == .retry,"production HTTP 529") }
    print("PASS Stage16B2: \(count) direct production API / fixture assertions")
  }
}
