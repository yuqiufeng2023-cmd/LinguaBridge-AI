import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
final class ModelPageFixture: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let url = request.url!, host = url.host!, query = url.query ?? ""
    let next = query.contains("pageToken=") || query.contains("after_id=")
    let goodGemini: [String: Any] = ["models": [["name":"models/model-a", "supportedGenerationMethods":["generateContent"]]], "nextPageToken":"next"]
    let goodClaude: [String: Any] = ["data":[["id":"one"]],"has_more":true,"last_id":"next"]
    let obj: [String: Any]
    switch host {
    case "gemini-bad-row.example": obj = next ? ["models":42] : goodGemini
    case "gemini-bad-token.example": obj = next ? ["models":[],"nextPageToken":42] : goodGemini
    case "gemini-bad-methods.example": obj = ["models":[["name":"models/model-a","supportedGenerationMethods":"generateContent"]]]
    case "gemini-bad-name.example": obj = ["models":[["name":"models/","supportedGenerationMethods":["generateContent"]]]]
    case "gemini-large-token.example": obj = ["models":[],"nextPageToken":String(repeating:"a",count:8193)]
    case "gemini-missing-page.example": obj = next ? [:] : goodGemini
    case "gemini-ok.example": obj = next ? ["models":[["name":"models/model-b","supportedGenerationMethods":["generateContent"]]]] : goodGemini
    case "gemini-empty.example": obj = [:]
    case "claude-bad-row.example": obj = next ? ["data":false,"has_more":false] : goodClaude
    case "claude-bad-flag.example": obj = next ? ["data":[],"has_more":1] : goodClaude
    case "claude-missing-flag.example": obj = next ? ["data":[]] : goodClaude
    case "claude-bad-cursor.example": obj = ["data":[],"has_more":true,"last_id":"\n"]
    case "claude-ok.example": obj = next ? ["data":[["id":"two"]],"has_more":false] : goodClaude
    case "claude-compatible.example": obj = ["data":[["id":"custom"]]]
    case "chat-bad-row.example": obj = ["data": [["id":"one"],["id":99]]]
    case "chat-bad-array.example": obj = ["data": "not an array"]
    case "chat-partial.example": obj = ["data":[["id":"one"]],"has_more":true]
    default: obj = ["data":[["id":"one"],["id":"one"],["id":"two"]]]
    }
    client?.urlProtocol(self, didReceive:HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"application/json"])!,cacheStoragePolicy:.notAllowed)
    client?.urlProtocol(self,didLoad:try! JSONSerialization.data(withJSONObject:obj)); client?.urlProtocolDidFinishLoading(self)
  }
}
@main struct ModelListSmoke {
  static func main() async throws {
    let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [ModelPageFixture.self]
    let session = URLSession(configuration:cfg); defer { session.invalidateAndCancel() }
    func models(_ mode: Provider.Mode,_ host: String) async throws -> [String] {
      try await TranslationAPI(provider:Provider(name:"fixture",base:"https://\(host).example/v1",model:"m",mode:mode),key:"fixture-secret",session:session).models()
    }
    if CommandLine.arguments.contains("--baseline") {
      for (m,h) in [(Provider.Mode.gemini,"gemini-bad-row"),(.claude,"claude-missing-flag"),(.chat,"chat-bad-row")] {
        print("OLD accepted malformed page: \(h): \(try await models(m,h))")
      }
      return
    }
    var count = 0
    for (m,h) in [(Provider.Mode.gemini,"gemini-bad-row"),(.gemini,"gemini-bad-token"),(.gemini,"gemini-bad-methods"),(.gemini,"gemini-bad-name"),(.gemini,"gemini-large-token"),(.gemini,"gemini-missing-page"),(.claude,"claude-bad-row"),(.claude,"claude-bad-flag"),(.claude,"claude-missing-flag"),(.claude,"claude-bad-cursor"),(.chat,"chat-bad-row"),(.chat,"chat-bad-array"),(.chat,"chat-partial")] {
      do { _ = try await models(m,h); fatalError("accepted \(h)") } catch { precondition(error is AppError); count += 1 }
    }
    for (m,h,wanted) in [(Provider.Mode.gemini,"gemini-ok",["model-a","model-b"]),(.gemini,"gemini-empty",[]),(.claude,"claude-ok",["one","two"]),(.claude,"claude-compatible",["custom"]),(.chat,"chat-ok",["one","two"])] {
      let result = try await models(m,h); precondition(result == wanted, "\(h): \(result)"); count += 1
    }
    var ids = ["old"], bytes = 3
    do { try TranslationAPI.appendModelIDs(["new",String(repeating:"a",count:1025)],to:&ids,bytes:&bytes); fatalError("invalid page accepted") } catch { precondition(ids == ["old"] && bytes == 3); count += 1 }
    print("PASS consolidated model list: \(count) production fixture and transactional assertions")
  }
}
