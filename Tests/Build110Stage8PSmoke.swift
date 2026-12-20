import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Real API serialization through a mock URLProtocol; no network or credentials.
final class Stage8PProtocol: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    var data = request.httpBody ?? Data()
    if data.isEmpty, let stream = request.httpBodyStream {
      stream.open(); defer { stream.close() }
      var b = [UInt8](repeating: 0, count: 4096)
      while true { let n = stream.read(&b, maxLength: b.count); if n <= 0 { break }; data.append(contentsOf: b.prefix(n)) }
    }
    let body = String(decoding: data, as: UTF8.self)
    precondition(body.contains("professional terminology") && body.contains("Stage8P-old-term") && !body.contains("Stage8P-new-term"), "request must use captured preferences")
    let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"application/json"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data("{\"choices\":[{\"message\":{\"content\":\"translated\"}}]}".utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}
@main struct Stage8PSmoke {
  static func main() async throws {
    let suite = "Stage8P-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("business", forKey: TranslationPreferences.sceneKey)
    defaults.set("ciao=>Stage8P-old-term", forKey: TranslationPreferences.glossaryKey)
    let prefs = TranslationPreferences.Snapshot(defaults: defaults)
    defaults.set("medical", forKey: TranslationPreferences.sceneKey)
    defaults.set("ciao=>Stage8P-new-term", forKey: TranslationPreferences.glossaryKey)
    let changed = TranslationPreferences.Snapshot(defaults: defaults)
    precondition(prefs != changed && prefs.configured(base:"", text:"ciao").contains("Stage8P-old-term"))
    let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [Stage8PProtocol.self]
    let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
    let p = Provider(name:"test", base:"https://stage8p.example/v1", model:"test", mode:.chat)
    let result = try await TranslationAPI(provider:p, key:"fake-stage8p-key", session:session).translate("ciao", from:"Italian", to:"Chinese", preferenceSnapshot:prefs)
    precondition(result == "translated")
    func scope(_ engine: FeatureTranslationEngine = .cloud(p), source: String = "it-IT", target: String = "zh-CN", credential: UInt8 = 1, local: Bool = true, custom: String = "", preferences: TranslationPreferences.Snapshot = prefs) -> LiveMediaCacheScope {
      .init(sourceID:source, targetID:target, engine:engine, credentialDigest:Data([credential]), localSpeech:local, custom:custom, preferences:preferences)
    }
    let a = LiveVideoTranslationCache.Key(text:"ciao", previousSource:"", previousTranslation:"")
    let b = LiveVideoTranslationCache.Key(text:"ciao", previousSource:"prima", previousTranslation:"之前")
    var cache = LiveVideoSessionCache<LiveMediaCacheScope>()
    let base = scope(); let first = cache.begin(base)
    cache.put(a,"你好",run:first); cache.put(b,"再见",run:first)
    cache.put(a," \n",run:first); precondition(cache.get(a,run:first) == "你好")
    cache.endRun(); precondition(cache.get(a,run:first) == nil)
    cache.put(a,"late",run:first)
    let second = cache.begin(base); precondition(first != second && cache.get(a,run:second) == "你好" && cache.get(b,run:second) == "再见")
    cache.put(a,"late",run:first); precondition(cache.get(a,run:second) == "你好")
    var model = p; model.model = "changed"
    var endpoint = p; endpoint.base = "https://different.example/v1"
    var temp = p; temp.temperature = 0.3
    var account = p; account.id = UUID()
    let changes = [scope(.apple),scope(.cloud(model)),scope(.cloud(endpoint)),scope(.cloud(temp)),scope(.cloud(account)),scope(source:"en-US"),scope(target:"fr-FR"),scope(credential:2),scope(local:false),scope(custom:"different"),scope(preferences:changed)]
    for different in changes {
      let old = cache.begin(base); cache.put(a,"old",run:old)
      let next = cache.begin(different); precondition(cache.count == 0 && cache.get(a,run:next) == nil)
      cache.put(a,"late",run:old); precondition(cache.count == 0)
      cache.put(a,"new",run:next)
      let back = cache.begin(base); precondition(cache.get(a,run:back) == nil)
    }
    let current = cache.begin(base)
    for i in 0..<5000 {
      let k = LiveVideoTranslationCache.Key(text:"text\(i)", previousSource:String(repeating:"p", count:i%2048), previousTranslation:"")
      cache.put(k,"译文\(i)",run:current)
      precondition(cache.count <= 128 && cache.bytes <= 128_000 && cache.get(k,run:current) == "译文\(i)")
    }
    cache.reset(); precondition(cache.count == 0 && cache.bytes == 0)
    cache.put(a,"late",run:current); precondition(cache.count == 0)
    let newFile = cache.begin(base); precondition(cache.get(a,run:newFile) == nil)
    print("PASS Stage 8P: exact context, pause/retry reuse, stale-token rejection, 11 configuration isolation cases, 5000 bounded writes, file reset, captured scene/glossary in real API mock")
  }
}
