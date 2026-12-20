import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@main struct Fix2Smoke {
  static func main() throws {
    var count = 0
    func check(_ condition: Bool, _ label: String) { precondition(condition, label); count += 1 }
    func parse(_ backend: LiveBackend, _ event: [String: Any], expected: String? = "it", ids: LiveEventIDs? = nil) throws -> [LiveEvent] {
      try backend.events(JSONSerialization.data(withJSONObject: event), deduplicating: ids, expectedTarget: expected)
    }
    func failed(_ events: [LiveEvent]) -> Bool {
      guard case .failure = events.first else { return false }; return events.count == 1
    }
    func ack(_ language: Any, type: Any = "translation", eventType: String = "session.updated") -> [String: Any] {
      ["type": eventType, "session": ["type": type, "audio": ["output": ["language": language]]]]
    }
    for language in ["es", "pt", "fr", "ja", "ru", "zh", "de", "ko", "hi", "id", "vi", "it", "en", "zh-CN", "zh-TW", "pt-BR"] {
      try LiveBackend.openAI.validateTarget(locale: language, model: "gpt-realtime-translate"); count += 1
    }
    for language in ["ar", "th", "uk", "nl", "pl", "", "auto"] {
      do { try LiveBackend.openAI.validateTarget(locale: language, model: "gpt-realtime-translate"); fatalError("unsupported target accepted") } catch { count += 1 }
      try LiveBackend.gemini.validateTarget(locale: language, model: "gemini-4-live-translate"); count += 1
      try LiveBackend.openAI.validateTarget(locale: language, model: "future-model"); count += 1
    }
    check(try parse(.openAI, ack("it")) == [.ready], "correct language")
    check(try parse(.openAI, ack("IT")) == [.ready], "case")
    check(try parse(.openAI, ack("zh"), expected: "zh") == [.ready], "Chinese base code")
    check(try parse(.openAI, ack("it", eventType: "session.created")).isEmpty, "created is not ready")
    for language: Any in ["en", "it-IT", " it", "", 1, true, NSNull(), ["it"]] {
      check(failed(try parse(.openAI, ack(language))), "invalid language echo")
    }
    for type: Any in ["transcription", "realtime", "", NSNull(), true] {
      check(failed(try parse(.openAI, ack("it", type: type))), "wrong session type")
    }
    for event: [String: Any] in [["type":"session.updated"], ["type":"session.updated", "session":[:]], ["type":"session.updated", "session":["type":"translation","audio":["output":[:]]]]] {
      check(failed(try parse(.openAI, event)), "missing ack fields")
    }
    check(failed(try parse(.openAI, ack("it"), expected:nil)), "missing expected configuration")
    var repeated = ack("it"); repeated["event_id"] = "one"; let ids = LiveEventIDs()
    check(try parse(.openAI, repeated, ids:ids) == [.ready], "first ack")
    check(try parse(.openAI, repeated, ids:ids).isEmpty, "dedup ack")
    var wrong = ack("en"); wrong["event_id"] = "two"
    check(failed(try parse(.openAI, wrong, ids:ids)), "later wrong ack rejected")
    for (duration, seconds) in [("0s",0.0),("50s",50),("0.001s",0.001),("10.123456789s",10.123456789)] {
      check(try parse(.gemini,["goAway":["timeLeft":duration]]) == [.goAway(seconds)], "valid goAway")
    }
    for duration: Any in ["", "50", "-1s", "+1s", "1e3s", "NaNs", "1.s", ".1s", "1.1234567890s", "1.2.3s", "315576000001s", 50, true, NSNull()] {
      check(failed(try parse(.gemini,["goAway":["timeLeft":duration]])), "invalid goAway duration")
    }
    for value: Any in [[:], NSNull(), true, "50s"] { check(failed(try parse(.gemini,["goAway":value])), "invalid goAway object") }
    check(!LiveNativeInboundPolicy.accepts(.goAway(50), ready:false), "pre-ready goAway")
    check(LiveNativeInboundPolicy.accepts(.goAway(50), ready:true), "ready goAway")
    func delay(_ enabled:Bool = true, _ ready:Bool = true, _ finishing:Bool = false, _ attempts:Int = 0, _ remaining:Double = 100, _ reconnecting:Bool = false, _ error: Error = LiveServerRetirement(seconds:50)) -> Double? {
      LiveRetryPolicy.delay(enabled:enabled,ready:ready,finishing:finishing,attempts:attempts,remaining:remaining,error:error,reconnecting:reconnecting)
    }
    check(delay() == 2, "first retirement retry")
    check(delay(true,true,false,1) == 4, "second retirement retry")
    check(delay(false) == nil, "opt-out")
    check(delay(true,false) == nil, "not ready")
    check(delay(true,true,true) == nil, "finishing")
    check(delay(true,true,false,2) == nil, "retry limit")
    check(delay(true,true,false,0,17) == nil, "remaining budget")
    check(delay(true,false,false,1,100,true) == nil, "retirement cannot retry pre-ready")
    check(delay(true,true,false,0,100,false,LiveServerRetirement(seconds:.nan)) == nil, "invalid notice")
    check(delay(true,true,false,0,100,false,URLError(.networkConnectionLost)) == 2, "existing retry retained")
    check(delay(true,true,false,0,100,false,URLError(.userAuthenticationRequired)) == nil, "auth failure not retried")
    print("PASS: \(count) Fix2 protocol assertions")
  }
}
