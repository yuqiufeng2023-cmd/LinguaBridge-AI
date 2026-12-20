import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
final class ClaudeDetailsFixture: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let url = request.url!, host = url.host!
    var obj: [String:Any] = ["content":[["type":"text","text":"ciao"]],"stop_reason":"end_turn"]
    let details = ["type":"refusal","category":"example","explanation":"untrusted server text"]
    switch host {
    case "contradiction.example": obj["stop_details"] = details
    case "missing.example": obj.removeValue(forKey:"stop_reason"); obj["stop_details"] = details
    case "wrongtype.example": obj["stop_details"] = true
    case "refused.example": obj["stop_reason"] = "refusal"; obj["stop_details"] = details
    case "null.example": obj["stop_details"] = NSNull()
    default: break
    }
    client?.urlProtocol(self,didReceive:HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"application/json"])!,cacheStoragePolicy:.notAllowed)
    client?.urlProtocol(self,didLoad:try! JSONSerialization.data(withJSONObject:obj)); client?.urlProtocolDidFinishLoading(self)
  }
}
@main struct ConsolidatedPreviewSmoke {
  static func oldPreview(_ text: String, keys: [String]) -> String {
    var hold = 0
    for secret in keys where !secret.isEmpty {
      if text.contains(secret) { return "" }
      let maximum = text.suffix(max(0, secret.count - 1)).count
      if maximum > 0 {
        for n in stride(from:maximum,through:1,by:-1) where text.hasSuffix(secret.prefix(n)) { hold = max(hold,n); break }
      }
    }
    return String(text.dropLast(hold))
  }
  static func stream(_ reason: String?, _ details: Any?) throws -> String {
    var a = TranslationStreamAccumulator(mode:.claude,key:"fixture-secret")
    try a.accept(#"{"type":"content_block_start","content_block":{"type":"text","text":"ciao"}}"#)
    var delta: [String:Any] = [:]; if let reason { delta["stop_reason"] = reason }; if let details { delta["stop_details"] = details }
    try a.accept(String(decoding: try JSONSerialization.data(withJSONObject:["type":"message_delta","delta":delta]),as:UTF8.self))
    if reason == nil { try a.accept(#"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#) }
    try a.accept(#"{"type":"message_stop"}"#); return try a.result()
  }
  static func main() async throws {
    if CommandLine.arguments.contains("--benchmark") {
      let text = String(repeating:"a",count:8191)+"c", key = String(repeating:"a",count:8191)+"b"
      let start = ProcessInfo.processInfo.systemUptime
      for _ in 0..<5 { precondition(TranslationStreamAccumulator.safePreview(text,keys:[key]) == text) }
      print("5 long-key mismatches seconds: \(ProcessInfo.processInfo.systemUptime-start)"); return
    }
    let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [ClaudeDetailsFixture.self]
    let session = URLSession(configuration:cfg); defer { session.invalidateAndCancel() }
    func request(_ host:String) async throws -> String { try await TranslationAPI(provider:.init(name:"fixture",base:"https://\(host).example/v1",model:"m",mode:.claude),key:"fixture-secret",session:session).translate("hello",from:"en",to:"it") }
    let detail = ["type":"refusal","category":"example","explanation":"untrusted server text"]
    if CommandLine.arguments.contains("--baseline") {
      print("OLD contradictory HTTP accepted: \(try await request("contradiction"))")
      print("OLD contradictory SSE accepted: \(try stream("end_turn",detail))")
      return
    }
    var count = 0
    let alphabet = ["a","b","é","e\u{301}","中","👩‍👩‍👧‍👦","🇮🇹","\r","\n","\u{301}","🇮","🇹"]
    var state: UInt64 = 1234567
    func next(_ n:Int) -> Int { state = state &* 6364136223846793005 &+ 1; return Int((state >> 32) % UInt64(n)) }
    func random(_ n:Int) -> String { (0..<n).map { _ in alphabet[next(alphabet.count)] }.joined() }
    for _ in 0..<3000 {
      let key = random(next(18)+1), other = random(next(12)+1)
      let text = random(next(40)) + String(key.prefix(next(key.count+1)))
      let keys = [key,other,""]
      let safe = TranslationStreamAccumulator.safePreview(text,keys:keys)
      precondition(oldPreview(text,keys:keys).hasPrefix(safe),"Unicode preview weaker than original oracle")
      count += 1
    }
    for _ in 0..<500 {
      let key = (0..<(128+next(80))).map { _ in next(2) == 0 ? "a" : "b" }.joined()
      let text = "prefix\r\n" + String(key.prefix(next(key.count+1))) + (next(2) == 0 ? "c" : "")
      precondition(TranslationStreamAccumulator.safePreview(text,keys:[key]) == oldPreview(text,keys:[key])); count += 1
    }
    for n in [2,3,8,64,512,8192] {
      let key = String(repeating:"a",count:n-1)+"b", text = String(repeating:"a",count:n-1)+"c"
      precondition(TranslationStreamAccumulator.safePreview(text,keys:[key]) == text); count += 1
      precondition(TranslationStreamAccumulator.safePreview("x"+String(key.dropLast()),keys:[key]) == "x"); count += 1
      precondition(TranslationStreamAccumulator.safePreview("x"+key,keys:[key]) == ""); count += 1
    }
    for host in ["contradiction","missing","wrongtype","refused"] {
      do { _ = try await request(host); fatalError("bad HTTP accepted") } catch { precondition(error is AppError); count += 1 }
    }
    for host in ["null","omitted"] { let result = try await request(host); precondition(result == "ciao"); count += 1 }
    for (reason,details) in [("end_turn" as String?,detail as Any),(nil,detail as Any),("end_turn",true as Any),("refusal",detail as Any)] {
      do { _ = try stream(reason,details); fatalError("bad SSE accepted") } catch { precondition(error is AppError); count += 1 }
    }
    for details in [nil,NSNull() as Any?] { let result = try stream("end_turn",details); precondition(result == "ciao"); count += 1 }
    print("PASS consolidated preview/Claude: \(count) assertions")
  }
}
