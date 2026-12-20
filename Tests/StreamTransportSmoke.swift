import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
// Test-only adapter; production uses the Apple SDK's real streaming API.
extension URLSession {
  func fixtureBytes(for request: URLRequest) async throws -> (AsyncStream<UInt8>, URLResponse) {
    // Validate the original request before Foundation moves its body to a stream
    // or removes it from the URLProtocol copy (Darwin and Linux differ here).
    if let url = request.url, url.host?.lowercased() == "api.openai.com", url.path.hasSuffix("/chat/completions") {
      guard let data = request.httpBody,
            let body = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            (body["stream_options"] as? [String: Bool])?["include_usage"] == true else {
        throw NSError(domain: "StreamTransportSmoke", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "Missing original OpenAI streaming usage option"])
      }
    }
    let (data, response) = try await self.data(for: request)
    return (AsyncStream { continuation in
      for byte in data { continuation.yield(byte) }
      continuation.finish()
    }, response)
  }
}
final class StreamFixture: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let url = request.url!, path = url.path
    if ["rate.example", "quota.example", "header.example", "delay.example", "oversize.example", "plain-rate.example", "problem-rate.example", "no-mime-rate.example", "html-error.example", "plain-quota.example"].contains(url.host ?? "") {
      let host = url.host ?? ""
      let code = ["quota.example", "plain-quota.example"].contains(host) ? "insufficient_quota" : host == "header.example" ? "unknown" : "rate_limit_exceeded"
      var data = Data(("{\"error\":{\"code\":\"" + code + "\"}}").utf8)
      if host == "oversize.example" { data.append(Data(repeating: 32, count: 65536)) }
      var headers = ["Content-Type":"application/json", "Retry-After": host == "delay.example" ? "20" : "1"]
      if ["plain-rate.example", "plain-quota.example"].contains(host) { headers["Content-Type"] = "text/plain" }
      if host == "problem-rate.example" { headers["Content-Type"] = "application/problem+json" }
      if host == "no-mime-rate.example" { headers.removeValue(forKey: "Content-Type") }
      if host == "html-error.example" {
        headers["Content-Type"] = "text/html"
        data = Data("<html>rate_limit_exceeded</html>".utf8)
      }
      let response = HTTPURLResponse(url: url, statusCode: 429, httpVersion: "HTTP/1.1", headerFields: headers)!
      client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
      client?.urlProtocol(self,didLoad:data)
      client?.urlProtocolDidFinishLoading(self)
      return
    }
    precondition(request.value(forHTTPHeaderField: "Accept") == "text/event-stream")
    let events: [String]
    if path.hasSuffix("/responses") {
      precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
      events = [#"{"type":"response.created"}"#, #"{"type":"response.output_text.delta","delta":"Buon"}"#, #"{"type":"response.completed","response":{"status":"completed","output":[{"type":"message","status":"completed","content":[{"type":"output_text","text":"Buongiorno"}]}]}}"#]
    } else if path.hasSuffix("/chat/completions") {
      events = [#"{"choices":[{"index":0,"delta":{"role":"assistant"}}]}"#, #"{"choices":[{"index":0,"delta":{"content":"Buon"}}]}"#, #"{"choices":[{"index":0,"delta":{"content":"giorno"},"finish_reason":"stop"}]}"#, "[DONE]"]
    } else if path.hasSuffix("/messages") {
      precondition(request.value(forHTTPHeaderField: "x-api-key") == "test-key")
      events = [#"{"type":"content_block_start","content_block":{"type":"text","text":""}}"#, #"{"type":"content_block_delta","delta":{"type":"text_delta","text":"Buongiorno"}}"#, #"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#, #"{"type":"message_stop"}"#]
    } else if path.hasSuffix(":streamGenerateContent") {
      precondition(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(URLQueryItem(name:"alt",value:"sse")) == true)
      precondition(request.value(forHTTPHeaderField: "x-goog-api-key") == "test-key")
      events = [#"{"usageMetadata":{"promptTokenCount":12}}"#, #"{"candidates":[{"content":{"parts":[{"text":"Buon"}]},"finishReason":"FINISH_REASON_UNSPECIFIED"}]}"#, #"{"candidates":[{"content":{"parts":[{"text":"giorno"}]},"finishReason":"STOP"}]}"#]
    } else { fatalError("Unexpected or fallback route: \(path)") }
    let selected = url.host == "truncated.example" ? Array(events.prefix(1)) : events
    let body = selected.map { "data: \($0)\n\n" }.joined()
    let mime = url.host == "mime.example" ? "application/json" : "text/event-stream"
    let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":mime])!
    client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
    client?.urlProtocol(self,didLoad:Data(body.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
}
@main struct StreamTransportSmoke {
  @MainActor static func main() async throws {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.protocolClasses = [StreamFixture.self]
    let session = URLSession(configuration:cfg)
    defer { session.invalidateAndCancel() }
    for mode in [Provider.Mode.responses,.chat,.claude,.gemini] {
      let provider = Provider(name:"test",base:"https://fixture.example/v1",model:mode == .gemini ? "gemini-2.5-flash" : "test-model",mode:mode)
      let api = TranslationAPI(provider:provider,key:"test-key",session:session)
      var previews = [String]()
      let result = try await api.translate("你好",from:"简体中文",to:"意大利语",preview:{previews.append($0)})
      precondition(result == "Buongiorno" && previews.first?.hasPrefix("Buon") == true && previews.allSatisfy { !$0.isEmpty })
      precondition(zip(previews, previews.dropFirst()).allSatisfy { $0.0 != $0.1 })
    }
    for host in ["api.openai.com", "API.OPENAI.COM", "Api.OpenAI.Com"] {
      let provider = Provider(name:"test",base:"https://\(host)/v1",model:"test-model",mode:.chat)
      let api = TranslationAPI(provider:provider,key:"test-key",session:session)
      let result = try await api.translate("你好",from:"中文",to:"意大利语",preview:{_ in})
      precondition(result == "Buongiorno")
    }
    print("PASS: mixed-case official OpenAI host sends streaming usage request (fixture only)")
    for host in ["truncated.example","mime.example"] {
      let provider = Provider(name:"test",base:"https://\(host)/v1",model:"test-model",mode:.chat)
      let api = TranslationAPI(provider:provider,key:"test-key",session:session)
      do { _ = try await api.translate("你好",from:"中文",to:"意大利语",preview:{_ in}); fatalError("Expected failure") } catch {}
    }
    for (host, recovery) in [("rate.example", TranslationRecovery.retry), ("quota.example", .pause), ("header.example", .pause), ("delay.example", .pause), ("oversize.example", .pause), ("plain-rate.example", .retry), ("problem-rate.example", .retry), ("no-mime-rate.example", .retry), ("html-error.example", .pause), ("plain-quota.example", .pause)] {
      let provider = Provider(name:"test",base:"https://\(host)/v1",model:"test-model",mode:.chat)
      let api = TranslationAPI(provider:provider,key:"test-key",session:session)
      do { _ = try await api.translate("你好",from:"中文",to:"意大利语",preview:{_ in}); fatalError("Expected streaming 429") }
      catch let e as AppError { precondition(e.recovery == recovery, "Unexpected streaming recovery for \(host)") }
      do { _ = try await api.translate("你好",from:"中文",to:"意大利语"); fatalError("Expected non-streaming 429") }
      catch let e as AppError { precondition(e.recovery == recovery, "Unexpected non-streaming recovery for \(host)") }
    }
    let multipart = String(repeating: "你好世界", count: 15)
    precondition(try! TranslationAPI.chunks(multipart, maximumBytes: 128).count == 2)
    for (host, expected) in [("plain-quota.example", TranslationRecovery.pause), ("delay.example", .pause), ("rate.example", .singleFailure)] {
      var provider = Provider(name: "test", base: "https://\(host)/v1", model: "test-model", mode: .chat)
      provider.maxOutputTokens = 256
      let api = TranslationAPI(provider: provider, key: "test-key", session: session)
      for streaming in [false, true] {
        let preview: (@MainActor @Sendable (String) -> Void)?
        if streaming { preview = { @MainActor _ in } } else { preview = nil }
        do { _ = try await api.translate(multipart, from: "中文", to: "意大利语", preview: preview); fatalError("Expected multipart failure") }
        catch let e as AppError {
          precondition(e.recovery == expected && e.message.contains("第 1/2 段翻译失败"))
        }
      }
    }
    print("PASS: multipart streaming/non-streaming permanent recovery survives wrapper; transient errors remain singleFailure")
    print("PASS: streaming/non-streaming 429 explicit rate limit, quota, ambiguous header, long Retry-After, oversized body, mislabeled/missing MIME, HTML and mislabeled quota")
    print("PASS: four production SSE request routes, preview callbacks, explicit terminal result and MIME/truncation rejection (fixture transport; not native Apple bytes or live network)")
  }
}
