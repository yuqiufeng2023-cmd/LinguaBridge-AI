import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// No real API calls: URLProtocol intercepts every request.
final class Fix12EFixture: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    guard let url = request.url else { return }
    let path = url.lastPathComponent
    let status: Int
    let text: String
    var headers = ["Content-Type":"application/json"]
    switch path {
    case "milliseconds": status = 429; text = #"{"error":{"code":"rate_limit_exceeded"}}"#; headers["retry-after-ms"] = "3000"
    case "conflict": status = 503; text = #"{"error":{"code":"server_is_overloaded"}}"#; headers["Retry-After"] = "3"; headers["retry-after-ms"] = "100"
    case "valid": status = 503; text = #"{"error":{"code":"server_is_overloaded"}}"#; headers["retry-after-ms"] = "1000"
    case "html": status = 503; text = "<html>Bad gateway</html>"; headers["Content-Type"] = "text/html"
    case "empty": status = 503; text = ""
    case "malformed": status = 503; text = #"{"error":{"code":"server_is_overloaded""#
    case "quota": status = 429; text = #"{"error":{"code":"rate_limit_exceeded","type":"insufficient_quota"}}"#; headers["retry-after-ms"] = "0"
    case "ok": status = 200; text = #"{"message":"ok"}"#
    default: fatalError("unexpected fixture route")
    }
    client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url,statusCode:status,httpVersion:"HTTP/1.1",headerFields:headers)!, cacheStoragePolicy:.notAllowed)
    client?.urlProtocol(self, didLoad: Data(text.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
}
@main struct Fix12ESmoke {
  // Extract only Sendable values from the non-Sendable JSON dictionary so
  // nothing crosses an actor boundary under strict concurrency.
  static func requestOutcome(_ api: TranslationAPI, _ route: String) async throws -> String? {
    let result = try await api.request(route, body: [:])
    return result["message"] as? String
  }
  static func main() async throws {
    var count = 0
    func check(_ actual: TranslationRecovery, _ expected: TranslationRecovery, _ label: String) {
      guard actual == expected else { print("FAIL \(label): \(actual) expected \(expected)"); exit(1) }
      count += 1
    }
    let providers: [Provider] = [
      .init(name:"OpenAI",base:"https://api.openai.com/v1",model:"fixture",mode:.chat),
      .init(name:"Gemini",base:"https://generativelanguage.googleapis.com/v1beta",model:"fixture",mode:.gemini),
      .init(name:"DeepSeek",base:"https://api.deepseek.com/v1",model:"fixture",mode:.chat),
      .init(name:"Claude",base:"https://api.anthropic.com/v1",model:"fixture",mode:.claude),
      .init(name:"Proxy",base:"https://fixture.invalid/v1",model:"fixture",mode:.chat)
    ]
    let now = Date(timeIntervalSince1970:0)
    for p in providers {
      func classify(_ status:Int,_ error:[String:Any]?,_ headers:[String:String] = [:]) -> TranslationRecovery {
        TranslationRecovery.response(HTTPURLResponse(url:URL(string:p.base)!,statusCode:status,httpVersion:nil,headerFields:headers),remoteError:error,provider:p,now:now)
      }
      for status in [429,503] {
        let error = ["code":status == 429 ? "rate_limit_exceeded" : "server_is_overloaded"]
        for (value, wanted) in [("0",TranslationRecovery.retry),("1",.retry),("999",.retry),("1000",.retry),(" 1000 ",.retry),("0001",.retry),("1001",.pause),("3000",.pause),("-1",.pause),("+1",.pause),("1.5",.pause),("NaN",.pause),("inf",.pause),("1e3",.pause),("1, 2",.pause),("",.pause),(String(repeating:"9",count:100),.pause),("１０００",.pause)] {
          check(classify(status,error,["retry-after-ms":value]),wanted,"\(p.name) \(status) ms \(value)")
        }
        for (seconds,milliseconds,wanted) in [("0","3000",TranslationRecovery.pause),("3","0",.pause),("1","1000",.retry),("bad","0",.pause),("0","bad",.pause),("Thu, 01 Jan 1970 00:00:02 GMT","0",.pause),("Thu, 01 Jan 1970 00:00:01 GMT","1000",.retry)] {
          check(classify(status,error,["Retry-After":seconds,"retry-after-ms":milliseconds]),wanted,"combined hints")
        }
        for (value,wanted) in [("true",TranslationRecovery.retry),(" TRUE ",.retry),("false",.pause),(" FALSE ",.pause),("true, false",.pause),("",.pause),("unknown",.pause)] {
          check(classify(status,error,["x-should-retry":value]),wanted,"veto")
        }
        check(classify(status,["code":"rate_limit_exceeded","type":"insufficient_quota"],["x-should-retry":"true","retry-after-ms":"0"]),.pause,"quota overrides hints")
      }
      for error: [String:Any]? in [nil,[:],["code":""],["type":"  "],["message":"busy"],["code":503]] {
        check(classify(503,error),.singleFailure,"missing machine-readable rejection")
      }
      check(classify(503,["status":"UNAVAILABLE"]),.retry,"structured overload")
      check(classify(503,nil,["retry-after-ms":"9000"]),.pause,"ambiguous overload with long wait")
      for status in [408,409,500,502,504] { check(classify(status,["code":"rate_limit_exceeded"],["x-should-retry":"true"]),.singleFailure,"no broad replay") }
      check(classify(402,nil,["x-should-retry":"true"]),.pause,"balance")
    }
    let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [Fix12EFixture.self]
    let session = URLSession(configuration:cfg); defer { session.invalidateAndCancel() }
    let api = TranslationAPI(provider:providers[0],key:"fixture-never-sent",session:session)
    for (route,wanted) in [("milliseconds",TranslationRecovery.pause),("conflict",.pause),("valid",.retry),("html",.singleFailure),("empty",.singleFailure),("malformed",.singleFailure),("quota",.pause)] {
      do { _ = try await requestOutcome(api,route); fatalError("error accepted") }
      catch let error as AppError { check(error.recovery,wanted,"production HTTP \(route)") }
    }
    let message = try await requestOutcome(api,"ok"); precondition(message == "ok"); count += 1
    print("PASS Fix12E: \(count) classifier and intercepted HTTP assertions")
  }
}
