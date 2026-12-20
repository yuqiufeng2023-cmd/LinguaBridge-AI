import Foundation
@main struct Stage9ASmoke {
  static func main() {
    typealias F = RegionOverlayFingerprint
    precondition(F.key("你好\n世界") == F.key("你 好世界"))
    precondition(F.key("こん にち は") == F.key("こんにちは"))
    precondition(F.key("e\u{301}") == F.key("é"))
    precondition(F.key("New York") != F.key("NewYork"))
    precondition(F.key("안녕 하세요") != F.key("안녕하세요"))
    precondition(F.key("中文，测试") != F.key("中文测试"))
    precondition(F.key("中文! hello") != F.key("中文!hello"))
    precondition(F.key(String(repeating: "中", count: 1500)).isEmpty)
    var relay = RegionCaptionRelay()
    let session = UUID(), generation = UUID()
    func offer(_ source: String, _ output: String, _ t: Double, frame: Double? = nil, gen: UUID = generation) {
      relay.update(sessionID: session, generation: gen, expectedSource: source, currentSource: source,
        translation: output, frameTime: frame ?? t, now: t, uptime: t, foreground: true)
    }
    offer("Ciao", "你好世界", 100)
    precondition(relay.rejectsFeedback("你 好\n世界", uptime: 100))
    precondition(!relay.rejectsFeedback("你好", uptime: 100))
    precondition(!relay.rejectsFeedback("你好世界 extra", uptime: 100))
    precondition(relay.rejectsFeedback("你好世界", uptime: 115))
    precondition(!relay.rejectsFeedback("你好世界", uptime: 115.001))
    precondition(relay.rejectsFeedback("你好世界", uptime: .nan))
    precondition(relay.rejectsFeedback("你好世界", uptime: 99))
    // Same-frame repeats do not renew the echo lease.
    for _ in 0..<1000 { offer("Ciao", "你好世界", 103, frame: 100) }
    precondition(!relay.rejectsFeedback("你好世界", uptime: 115.001))
    offer("你好世界", "Ciao", 116)
    precondition(relay.caption?.text == "Ciao")
    precondition(relay.feedbackCount == 1)
    offer("alt", "stale", 117, gen: UUID())
    precondition(!relay.rejectsFeedback("stale", uptime: 117))
    relay.reset()
    let long = String(repeating: "中", count: 150)
    offer("source", long, 120)
    let clipped = String(repeating: "中 ", count: 119).trimmingCharacters(in: .whitespaces)
    for variant in [clipped, clipped + "…", clipped + "..."] {
      precondition(relay.rejectsFeedback(variant, uptime: 120))
    }
    precondition(!relay.rejectsFeedback(String(repeating: "中", count: 118), uptime: 120))
    relay.clear(); precondition(relay.rejectsFeedback(clipped, uptime: 121))
    relay.reset(); precondition(!relay.rejectsFeedback(clipped, uptime: 121))
    for i in 0..<20000 {
      let t = 200 + Double(i) * 0.5
      offer("source \(i)", "译文 \(i)", t)
      precondition(relay.feedbackCount <= 8 && relay.rejectsFeedback("译 文 \(i)", uptime: t))
      precondition(!relay.rejectsFeedback("译 文 \(i) extra", uptime: t))
    }
    print("PASS Stage 9A: 20000 updates, 1000 duplicate polls, CJK reflow, full-key/clipped matches, exact boundaries, expiry, reset and generation isolation")
  }
}
