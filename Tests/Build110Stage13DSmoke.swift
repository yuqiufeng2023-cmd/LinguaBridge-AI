import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// All HTTP responses are local fixtures; no real service or credential.
final class Stage13DTransport: URLProtocol {
  static var bodies = [[String: Any]]()
  static let lock = NSLock()
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    var data = request.httpBody ?? Data()
    if let stream = request.httpBodyStream, data.isEmpty {
      stream.open(); defer { stream.close() }
      var buffer = [UInt8](repeating: 0, count: 4096)
      while true {
        let n = stream.read(&buffer, maxLength: buffer.count)
        precondition(n >= 0)
        if n == 0 { break }
        data.append(contentsOf: buffer.prefix(n)); precondition(data.count < 65536)
      }
    }
    let body = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    let messages = body["messages"] as! [[String: String]]
    let payload = try! JSONSerialization.jsonObject(with: Data(messages.last!["content"]!.utf8)) as! [String: Any]
    Self.lock.lock(); Self.bodies.append(payload); Self.lock.unlock()
    let reply = try! JSONSerialization.data(withJSONObject: ["choices": [["finish_reason": "stop", "message": ["content": "fixture translation"]]]])
    client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"application/json"])!, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: reply); client?.urlProtocolDidFinishLoading(self)
  }
  static func take() -> [[String: Any]] { lock.lock(); defer { lock.unlock() }; let snapshot = bodies; bodies.removeAll(); return snapshot }
}

@main struct Build110Stage13DSmoke {
  static func main() async throws {
    func work(_ n: Int, _ text: String, reverse: Bool = false, at: Double? = nil) -> LockedSegmentWork {
      .init(number: n, content: .translate(text), reverse: reverse, committedAt: at ?? Double(n))
    }
    let prior = work(1, "Ho visto Maria.")
    let next = work(2, "Le ho parlato.")
    let older = TranslationContextPair(source: "Ho visto Maria.", target: "我见到了Maria。")
    func populated() -> LockedTranslationContext {
      var c = LockedTranslationContext(); c.record(work: prior, target: older.target); c.record(work: next, target: "我和她谈过。")
      return c
    }
    let yes = ["Cambiamo discorso", " CAMBIAMO  ARGOMENTO: il lavoro", "Passiamo a un altro argomento, grazie", "换个话题。", "換個話題：工作", "换一个话题", "換一個話題！", "我们换个话题，工作", "我們換個話題：工作"]
    let no = ["Non cambiamo discorso", "Ha detto cambiamo argomento", "\"Cambiamo discorso\"", "Cambiamo argomentox", "不要换个话题", "他说换个话题", "换个话题吗", "Le ho parlato", "No, aspetta, domani.", "A proposito di Maria", "不是这个，是那个"]
    for source in yes {
      precondition(LockedTranslationContext.startsNewTopic(source), source)
      for direction in [false, true] {
        let boundary = work(3, source, reverse: direction)
        var c = populated()
        let empty = c.reference(for: boundary)
        precondition(empty.source.isEmpty && empty.target.isEmpty && empty.earlier == nil)
        c.record(work: boundary, target: "新话题")
        let ref = c.reference(for: work(4, "E poi?", reverse: direction))
        precondition(ref.source == source && ref.target == "新话题" && ref.earlier == nil)
        // Defensive record even if the caller did not request a reference.
        c = populated(); c.record(work: boundary, target: "新话题")
        precondition(c.reference(for: work(4, "E poi?", reverse: direction)).earlier == nil)
      }
    }
    for source in no {
      precondition(!LockedTranslationContext.startsNewTopic(source), source)
      var c = populated()
      let ref = c.reference(for: work(3, source))
      precondition(ref.source == "Le ho parlato." && ref.earlier == older)
    }
    func payload(_ source: String, _ target: String, spoken: Bool, prior: TranslationContextPair? = older) throws -> [String: Any] {
      let encoded = try TranslationAPI.translationPayload("current", previousSource: source, previousTranslation: target, earlierContext: prior, spokenSegment: spoken)
      return try JSONSerialization.jsonObject(with: Data(encoded.utf8)) as! [String: Any]
    }
    let complete = try payload("Le ho parlato.", "我和她谈过。", spoken: true)
    precondition(complete["text_to_translate"] as? String == "current" && complete["previous_source_context"] as? String == "Le ho parlato." && complete["earlier_context"] != nil)
    let huge = "x" + String(repeating: "\u{0301}", count: 1100)
    for invalid in ["", " \n", String(repeating: "字", count: 601), huge] {
      for (a,b) in [(invalid,"OK"),("OK",invalid)] {
        let p = try payload(a,b,spoken:true)
        precondition(p.count == 1 && p["text_to_translate"] as? String == "current")
      }
    }
    let boundary300 = String(repeating: "字", count: 300)
    let accepted = try payload(boundary300,"OK",spoken:true)
    precondition(accepted["previous_source_context"] as? String == boundary300)
    let legacy = try payload(String(repeating: "a", count: 301),"OK",spoken:false)
    precondition((legacy["previous_source_context"] as? String)?.count == 300 && legacy["earlier_context"] == nil)
    let provider = Provider(name: "fixture", base: "https://example.invalid/v1", model: "fixture", mode: .chat, maxOutputTokens: 256)
    let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [Stage13DTransport.self]
    let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
    let api = TranslationAPI(provider: provider, key: "fake", session: session)
    let long = String(repeating: "a", count: 128) + String(repeating: "b", count: 128) + String(repeating: "c", count: 32)
    for spoken in [true,false] {
      _ = try await api.translate(long, from: "Italian", to: "Simplified Chinese", contextSource: "Le ho parlato.", contextTranslation: "我和她谈过。", earlierContext: older, spokenSegment: spoken)
      let requests = Stage13DTransport.take()
      precondition(requests.count == 3 && requests[0]["previous_source_context"] as? String == "Le ho parlato." && requests[0]["earlier_context"] != nil)
      precondition(requests.compactMap { $0["text_to_translate"] as? String }.joined() == long)
      for item in requests.dropFirst() {
        precondition(item["earlier_context"] == nil)
        if spoken { precondition(item.count == 1) }
        else { precondition(item["previous_translation_context"] as? String == "fixture translation") }
      }
    }
    let guide = TranslationAPI.spokenPairGuidance(from: "Italian", to: "Simplified Chinese")
    precondition(guide.contains("conflicting earlier") && guide.contains("polite Lei") && guide.contains("never silently update"))
    print("PASS 13D: 9 explicit topic markers, 11 non-markers, both directions, complete-pair boundaries, 6 local HTTP requests, unchanged non-spoken multipart behavior")
  }
}
