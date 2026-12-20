import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
final class GoogleFixture: URLProtocol {
  static var calls = 0
  static var count = 2
  static var requestCount = 2
  static var lastSource: String?
  static var lastTarget: String?
  static var leak = false
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    Self.calls += 1
    precondition(request.url?.host == "translation.googleapis.com" && request.url?.path == "/language/translate/v2" && request.url?.query == nil)
    precondition(request.value(forHTTPHeaderField: "x-goog-api-key") == "mock-google-secret" && request.value(forHTTPHeaderField: "Authorization") == nil)
    precondition(request.httpMethod == "POST")
    // Darwin URLProtocol may hide the body. The separate portable request builder is covered by Linux.
    if let raw = request.httpBody, let body = try? JSONSerialization.jsonObject(with: raw) as? [String:Any] {
      Self.lastSource = body["source"] as? String; Self.lastTarget = body["target"] as? String
      precondition(body["format"] as? String == "text" && body["model"] as? String == "nmt" && body["messages"] == nil && body["temperature"] == nil)
      precondition((body["q"] as? [String])?.count == Self.requestCount)
    }
    let rows = Array(repeating:["translatedText": Self.leak ? "mock-google-secret" : "L&#39;acqua &amp; pane"], count: Self.count)
    let data = try! JSONSerialization.data(withJSONObject: ["data":["translations":rows]])
    client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"application/json"])!, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
  }
}
@main struct Build110Smoke {
  static func mustThrow(_ work: () throws -> Void) {
    do { try work(); fatalError("expected failure") } catch {}
  }
  static func main() async throws {
    let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [GoogleFixture.self]
    let session = URLSession(configuration: cfg); defer { session.invalidateAndCancel() }
    let p = Provider.googleTranslatePreset
    precondition(TranslationAPI.canAuthenticate(p, key: "mock-google-secret"))
    for base in ["https://evil.example/language/translate", "https://translation.googleapis.com.evil.example/language/translate", "http://translation.googleapis.com/language/translate", "https://translation.googleapis.com:444/language/translate", "https://translation.googleapis.com/language/translate/v2", "https://translation.googleapis.com/language/translate?key=abc"] {
      var invalid = p; invalid.base = base; precondition(!TranslationAPI.canAuthenticate(invalid, key: "mock-google-secret"))
    }
    let api = TranslationAPI(provider: p, key: "mock-google-secret", session: session)
    let positioned = #"[{"id":9,"text":"水"},{"id":3,"text":"面包"}]"#
    let raw = try await api.translate(positioned, from: "Simplified Chinese", to: "Italian", positioned: true)
    let rows = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as! [[String:Any]]
    precondition(rows.count == 2 && rows[0]["id"] as? Int == 9 && rows[1]["id"] as? Int == 3 && rows[0]["translation"] as? String == "L'acqua & pane")
    precondition(GoogleFixture.calls == 1)
    GoogleFixture.count = 1; GoogleFixture.requestCount = 1
    let plain = try await api.translate("你好", from: "the automatically detected source language", to: "Italian")
    precondition(plain == "L'acqua & pane")
    #if !canImport(Darwin)
      precondition(GoogleFixture.lastSource == nil && GoogleFixture.lastTarget == "it")
    #endif
    // Exactly the same normalized model rule for editor/capability/request.
    for model in ["nmt", " nmt ", "\tnmt\n"] {
      var candidate = p; candidate.model = model
      precondition(candidate.supportsGoogleNMT && candidate.textModelIssue == nil)
      let before = GoogleFixture.calls
      let result = try await TranslationAPI(provider: candidate, key: "mock-google-secret", session: session)
        .translate("你好", from: "Chinese", to: "Italian")
      precondition(result == "L'acqua & pane" && GoogleFixture.calls == before + 1)
    }
    for model in ["", " ", "NMT", "base", "nmt-other", "nmt nmt"] {
      var candidate = p; candidate.model = model
      precondition(!candidate.supportsGoogleNMT && candidate.textModelIssue != nil)
      let before = GoogleFixture.calls
      do {
        _ = try await TranslationAPI(provider: candidate, key: "mock-google-secret", session: session)
          .translate("你好", from: "Chinese", to: "Italian")
        fatalError("accepted unsupported Google model")
      } catch { precondition(GoogleFixture.calls == before) }
    }
    var otherMode = p; otherMode.mode = .chat
    precondition(!otherMode.supportsGoogleNMT)

    GoogleFixture.requestCount = 2
    do { _ = try await api.translate(positioned, from: "Chinese", to: "Italian", positioned: true); fatalError("accepted missing row") } catch {}
    GoogleFixture.requestCount = 1; GoogleFixture.leak = true
    do { _ = try await api.translate("你好", from: "Chinese", to: "Italian"); fatalError("accepted secret") } catch { precondition(!error.localizedDescription.contains("mock-google-secret")) }
    precondition(TranslationAPI.googleDecodeEntities("&amp;lt; &#x4e2d; &#39;") == "&lt; 中 '")
    precondition(TranslationAPI.googleLanguage("Traditional Chinese") == "zh-TW")
    print("PASS: Google official endpoint/header, source auto detection, positioned ID mapping, response row count, entity decoding, credential rejection (mock HTTP)")
    let cues = [MediaSubtitleCue(startMS: 1250, endMS: 3250, original:"Ciao\n\n<amico>", translated:"你好 & 朋友"), MediaSubtitleCue(startMS: 4000, endMS: 6100, original:"{\\i1} Test", translated:"测试")]
    let srt = try MediaSubtitle.export(cues, durationMS: 8000, format: .srt, language: .bilingual)
    precondition(srt.contains("00:00:01,250 --> 00:00:03,250\nCiao\n&lt;amico&gt;\n你好 &amp; 朋友") && srt.contains("\n\n2\n00:00:04,000"))
    let vtt = try MediaSubtitle.export(cues, durationMS: 8000, format: .vtt, language: .translation)
    precondition(vtt.hasPrefix("WEBVTT\n\n1\n00:00:01.250") && !vtt.contains("Ciao"))
    let ass = try MediaSubtitle.export(cues, durationMS: 8000, format: .ass, language: .original)
    precondition(ass.contains("Dialogue: 0,0:00:01.25,0:00:03.25") && ass.contains("｛＼i1｝") && !ass.contains("{\\i1}"))
    let txt = try MediaSubtitle.export(cues, durationMS: 8000, format: .txt, language: .translation)
    precondition(txt == "00:00:01.250 – 00:00:03.250\n你好 & 朋友\n\n00:00:04.000 – 00:00:06.100\n测试\n")
    let txtBilingual = try MediaSubtitle.export(cues, durationMS: 8000, format: .txt, language: .bilingual)
    precondition(txtBilingual.contains("00:00:01.250 – 00:00:03.250\nCiao\n<amico>\n你好 & 朋友"))
    var invalid = cues; invalid[1].startMS = 3000
    mustThrow { _ = try MediaSubtitle.export(invalid, durationMS: 8000, format: .srt, language: .original) }
    invalid = cues; invalid[1].endMS = 9000
    mustThrow { try MediaSubtitle.validate(invalid, durationMS: 8000) }
    invalid = cues; invalid[1].id = invalid[0].id
    mustThrow { try MediaSubtitle.validate(invalid, durationMS: 8000) }
    invalid = cues; invalid[0].translated = "\n\n"
    mustThrow { _ = try MediaSubtitle.export(invalid, durationMS: 8000, format: .vtt, language: .bilingual) }
    precondition(try! MediaSubtitle.export(invalid, durationMS: 8000, format: .srt, language: .original).contains("Ciao"))
    mustThrow { _ = try MediaSubtitle.export([], durationMS: 8000, format: .srt, language: .original) }
    print("PASS: SRT/VTT/ASS/TXT, bilingual ordering, timestamp accuracy, text sanitation, duplicate ID/overlap/bounds/incomplete export rejection")
    let code = try LockedTranscriptionProtocol.pairCode("zh-CN", "it-IT")
    precondition(code == "zh-cn,it")
    mustThrow { _ = try LockedTranscriptionProtocol.pairCode("zh-CN", "zh-TW") }
    let setup = LockedTranscriptionProtocol.setup(code: code, noise: .off, keywords: ["Prato", "bad<keyword", "  "])
    let json = String(decoding: try JSONSerialization.data(withJSONObject: setup), as: UTF8.self)
    precondition(json.contains("zh-cn") && json.contains("Prato") && !json.contains("bad<keyword"))
    let good = #"{"type":"session.updated","session":{"type":"transcription","audio":{"input":{"format":{"type":"audio/pcm","rate":24000},"transcription":{"model":"gpt-live-transcribe","languages":["it","zh-cn"]},"turn_detection":null}}}}"#
    precondition(try! LockedTranscriptionProtocol.events(Data(good.utf8), code: code, ids: LiveEventIDs()) == [.ready])
    let bad = good.replacingOccurrences(of: "\"it\",\"zh-cn\"", with: "\"zh-cn\"")
    mustThrow { _ = try LockedTranscriptionProtocol.events(Data(bad.utf8), code: code, ids: LiveEventIDs()) }
    print("PASS: dual-language session payload and strict server acknowledgement; same-language variants rejected, invalid keywords omitted")
  }
}
