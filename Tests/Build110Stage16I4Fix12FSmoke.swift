import Foundation
@main struct Fix12FSmoke {
  static func main() throws {
    var checks = 0
    func check(_ condition: @autoclosure () -> Bool, _ label: String) { precondition(condition(), label); checks += 1 }
    func rejects(_ mode: Provider.Mode, _ payload: String) {
      var s = TranslationStreamAccumulator(mode: mode, key: "")
      do { try s.accept(payload); fatalError("accepted malformed event: \(payload)") } catch { checks += 1 }
    }
    let c = Provider(name: "Claude", base: "https://example.org/v1", model: "m", mode: .claude)
    let o = Provider(name: "OpenAI", base: "https://example.org/v1", model: "m", mode: .chat)
    let g = Provider(name: "Gemini", base: "https://example.org/v1", model: "m", mode: .gemini)
    func receipt(_ p: Provider, _ u: [String: Any]) -> UsageReceipt { .parse(provider: p, json: ["usage": u]) }
    let r = receipt(c, ["input_tokens":50,"cache_creation_input_tokens":20,"cache_read_input_tokens":100,"output_tokens":10])
    check(r.input == 170 && r.output == 10, "Claude cache accounting")
    for i in 0..<100 {
      check(receipt(c,["input_tokens":i,"cache_creation_input_tokens":i*2,"cache_read_input_tokens":i*3]).input == i*6, "cache sum")
    }
    for bad: Any in [true, -1, 0.5, "1", Int.max] { check(receipt(c,["input_tokens":1,"cache_read_input_tokens":bad]).input == nil, "invalid cache") }
    check(receipt(c,["input_tokens":UsageReceipt.maximumTokenCount,"cache_read_input_tokens":1]).input == nil,"cache cap")
    check(receipt(c,["input_tokens":12,"cache_creation_input_tokens":NSNull()]).input == 12,"null cache")
    check(receipt(o,["prompt_tokens":100,"cache_read_input_tokens":80]).input == 100,"no double count OpenAI")
    check(receipt(g,["promptTokenCount":100,"cachedContentTokenCount":80,"candidatesTokenCount":10,"thoughtsTokenCount":5]).input == 100,"no double count Gemini")
    let large = receipt(c,["input_tokens":1_000_000,"output_tokens":0])
    check(UsageReceipt.aggregateEstimate([large,large],inputRate:1e308,outputRate:0) == nil,"aggregate overflow")
    check(UsageReceipt.aggregateEstimate([large,r],inputRate:Double.greatestFiniteMagnitude,outputRate:Double.greatestFiniteMagnitude) == nil,"overflow not silently omitted")
    check(UsageReceipt.aggregateEstimate([r,r],inputRate:2,outputRate:10).map{abs($0 - 0.00088) < 1e-12} == true,"normal cost")
    check(UsageReceipt.aggregateEstimate([receipt(c,[:])],inputRate:1,outputRate:1) == nil,"unknown cost")
    check(UsageReceipt.aggregateEstimate([r,receipt(c,[:])],inputRate:2,outputRate:10) == r.estimate(inputRate:2,outputRate:10),"incomplete skipped")
    for raw in [#"{"type":"response.output_text.delta","delta":42}"#, #"{"type":"response.output_text.delta"}"#] { rejects(.responses,raw) }
    for raw in [#"{"choices":{}}"#, #"{"choices":[{"index":"0","delta":{"content":"x"}}]}"#, #"{"choices":[{"index":false,"delta":{"content":"x"}}]}"#, #"{"choices":[{"delta":42}]}"#, #"{"choices":[{"delta":{},"finish_reason":42}]}"#] { rejects(.chat,raw) }
    for raw in [#"{"type":"content_block_delta","delta":{"type":"text_delta","text":42}}"#, #"{"type":"content_block_start","content_block":{"type":"text"}}"#, #"{"type":"content_block_delta","delta":[]}"#, #"{"type":"message_delta","delta":{"stop_reason":42}}"#] { rejects(.claude,raw) }
    for raw in [#"{"candidates":{}}"#, #"{"candidates":[{"index":false}]}"#, #"{"candidates":[{"content":{"parts":{}}}]}"#, #"{"candidates":[{"content":42}]}"#, #"{"candidates":[{"finishReason":false}]}"#] { rejects(.gemini,raw) }
    var chat = TranslationStreamAccumulator(mode:.chat,key:"")
    try chat.accept(#"{"choices":[{"index":0,"delta":{"content":"Ciao"},"finish_reason":null}]}"#)
    try chat.accept(#"{"choices":[{"delta":{},"finish_reason":"stop"}]}"#)
    try chat.accept(#"{"choices":[],"usage":{"prompt_tokens":10,"completion_tokens":1}}"#)
    try chat.accept("[DONE]"); let text = try chat.result(); check(text == "Ciao","valid chat")
    check(UsageReceipt.parse(provider:o,json:chat.usageEnvelope).input == 10,"usage-only chunk")
    var claude = TranslationStreamAccumulator(mode:.claude,key:"")
    try claude.accept(#"{"type":"message_start","message":{"usage":{"input_tokens":50,"cache_creation_input_tokens":20,"cache_read_input_tokens":100,"output_tokens":1}}}"#)
    try claude.accept(#"{"type":"content_block_start","content_block":{"type":"text","text":""}}"#)
    try claude.accept(#"{"type":"content_block_delta","delta":{"type":"text_delta","text":"Ciao"}}"#)
    try claude.accept(#"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":10}}"#)
    do { try claude.accept(#"{"type":"content_block_delta","delta":{"type":"text_delta","text":"late"}}"#); fatalError("late text accepted") } catch { checks += 1 }
    try claude.accept(#"{"type":"message_stop"}"#)
    let final = try claude.result(); check(final == "Ciao","valid Claude")
    let u = UsageReceipt.parse(provider:c,json:claude.usageEnvelope); check(u.input == 170 && u.output == 10,"cumulative usage not added twice")
    print("PASS: \(checks) assertions: malformed SSE, cache accounting, finite aggregate estimates")
  }
}
