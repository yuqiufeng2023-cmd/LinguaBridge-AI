import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// End-to-end mock HTTP responses: no live service or credential.
final class Stage14DProtocol: URLProtocol {
  static var fixtures: [String: [String: Any]] = [:]
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let body = Self.fixtures[request.url!.host!]!
    let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"application/json"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}
@main struct Stage14DTest {
  static func main() async throws {
    typealias Fixture = (Provider.Mode, [String: Any], String?)
    let text = ["type":"output_text", "text":"你好"]
    let message: [String: Any] = ["type":"message", "status":"completed", "content":[text]]
    let chat: [String: Any] = ["index":0,"finish_reason":"stop","message":["content":"你好"]]
    let gpart = ["text":"你好"]
    let claudeText = ["type":"text","text":"你好"]
    let cases: [Fixture] = [
      (.responses,["status":"completed","output":[message]],"你好"),
      (.responses,["output":[["content":[text]]]],"你好"),
      (.responses,["output_text":"你好"],"你好"),
      (.responses,["status":"completed","output":[["type":"reasoning"],message]],"你好"),
      (.responses,["status":NSNull(),"output":[message]],nil),
      (.responses,["status":1,"output":[message]],nil),
      (.responses,["output":[["type":"message","status":"incomplete","content":[text]]]],nil),
      (.responses,["output":[message,["type":"web_search_call"]]],nil),
      (.responses,["output":[["content":[text,["type":"refusal","refusal":"no"]]]]],nil),
      (.responses,["output":"broken","output_text":"你好"],nil),
      (.responses,["output":[],"output_text":"你好"],nil),
      (.responses,["output":[["content":[text,["type":"output_text","text":4]]]]],nil),
      (.chat,["choices":[chat]],"你好"),
      (.localChat,["choices":[["message":["content":"你好"]]]],"你好"),
      (.chat,["choices":[["finish_reason":"EOS","message":["content":"你好"]]]],"你好"),
      (.chat,["choices":[chat,chat]],nil),
      (.chat,["choices":[["index":1,"message":["content":"你好"]]]],nil),
      (.chat,["choices":[["finish_reason":NSNull(),"message":["content":"你好"]]]],nil),
      (.localChat,["choices":[["finish_reason":4,"message":["content":"你好"]]]],nil),
      (.chat,["choices":[["finish_reason":"length","message":["content":"你好"]]]],nil),
      (.claude,["stop_reason":"end_turn","content":[claudeText]],"你好"),
      (.claude,["content":[["type":"thinking","thinking":"hidden"],claudeText]],"你好"),
      (.claude,["stop_reason":"end_turn","content":[["type":"redacted_thinking","data":"hidden"],claudeText]],"你好"),
      (.claude,["stop_reason":false,"content":[claudeText]],nil),
      (.claude,["stop_reason":"end_turn","content":[claudeText,["type":"tool_use","id":"x"]]],nil),
      (.claude,["content":[claudeText,["type":"text","text":7]]],nil),
      (.gemini,["candidates":[["finishReason":"STOP","content":["parts":[gpart]]]]],"你好"),
      (.gemini,["candidates":[["content":["parts":[["text":"hidden","thought":true],gpart]]]]],"你好"),
      (.gemini,["candidates":[["content":["parts":[gpart,["functionCall":["name":"x"]]]]]]],nil),
      (.gemini,["candidates":[["content":["parts":[["text":"你好","functionCall":["name":"x"]]]]]]],nil),
      (.gemini,["candidates":[["content":["parts":[gpart,["inlineData":["data":"a"]]]]]]],nil),
      (.gemini,["candidates":[["finishReason":1,"content":["parts":[gpart]]]]],nil),
      (.gemini,["candidates":[["finishReason":"MAX_TOKENS","content":["parts":[gpart]]]]],nil),
      (.gemini,["candidates":[["index":1,"content":["parts":[gpart]]]]],nil),
      (.gemini,["candidates":[["content":["parts":[gpart]]],["content":["parts":[gpart]]]]],nil)
    ]
    Stage14DProtocol.fixtures = Dictionary(uniqueKeysWithValues: cases.enumerated().map { ("fixture\($0.offset).\($0.element.0 == .localChat ? "local" : "example")",$0.element.1) })
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Stage14DProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    var good = 0, rejected = 0
    for (i, fixture) in cases.enumerated() {
      let api = TranslationAPI(provider: .init(name:"Test",base:"https://fixture\(i).\(fixture.0 == .localChat ? "local" : "example")/v1",model:"test-model",mode:fixture.0), key:"test-key", session:session)
      do {
        let output = try await api.translate("ciao",from:"it",to:"zh")
        precondition(fixture.2 == output,"unexpected accepted fixture \(i)")
        good += 1
      } catch {
        precondition(fixture.2 == nil,"valid fixture \(i) rejected: \(error)")
        precondition((error as? AppError)?.recovery == .singleFailure,"unexpected replay classification \(i)")
        rejected += 1
      }
    }
    print("PASS Stage14D: \(good) compatible responses accepted, \(rejected) invalid/mixed responses rejected")
  }
}
