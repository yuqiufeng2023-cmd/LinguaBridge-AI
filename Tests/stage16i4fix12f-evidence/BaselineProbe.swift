import Foundation
@main struct BaselineProbe {
  static func main() throws {
    let p = Provider(name: "Claude", base: "https://example.org/v1", model: "m", mode: .claude)
    let receipt = UsageReceipt.parse(provider: p, json: ["usage": ["input_tokens": 50, "cache_read_input_tokens": 100, "cache_creation_input_tokens": 20, "output_tokens": 10]])
    print("Claude reported input: \(receipt.input ?? -1); expected 170")
    precondition(receipt.input == 50)
    var s = TranslationStreamAccumulator(mode: .claude, key: "")
    try s.accept(#"{"type":"content_block_delta","delta":{"type":"text_delta","text":"Ciao"}}"#)
    try s.accept(#"{"type":"content_block_delta","delta":{"type":"text_delta","text":42}}"#)
    try s.accept(#"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#)
    try s.accept(#"{"type":"message_stop"}"#)
    print("Malformed text delta accepted; final result: \(try s.result())")
    let each = receipt.estimate(inputRate: 1e308, outputRate: 1e308)!
    let many = Array(repeating: each, count: 2000).reduce(0,+)
    print("Finite individual estimates can sum to \(many)")
    // Use larger valid token counts for an overflow witness.
    let large = UsageReceipt.parse(provider: p, json: ["usage": ["input_tokens": 1_000_000, "output_tokens": 0]])
    let e = large.estimate(inputRate: 1e308, outputRate: 0)!
    precondition(e.isFinite && !(e + e).isFinite)
    print("PASS: overflow reproduced with two valid receipts")
  }
}
