import Foundation

@main struct Stage16G1Smoke {
  static func main() {
    var count = 0
    func check(_ actual: Bool, _ expected: Bool) { precondition(actual == expected); count += 1 }
    let sources: [String?] = [nil, "", "auto", "it-IT", "zh-CN", "en-US"]
    let targets = ["", "auto", "it-IT", "zh-CN", "en-US"]
    for src in sources { for dst in targets {
      for input in ["", " \n", "ciao", String(repeating: "a", count: 64_000), String(repeating: "a", count: 64_001), String(repeating: "中", count: 21_333), String(repeating: "中", count: 21_334)] {
        let expected = src != nil && src != "" && src != "auto" && dst != "" && dst != "auto" && src != dst && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && input.utf8.count <= 64_000
        check(AppleTextRoutePolicy.issue(text: input, from: src, to: dst) == nil, expected)
      }
    } }
    for n in -1...5 { for a in -1...5 {
      check(AppleTextRoutePolicy.validComparison(slotCount: n, appleCount: a), (2...3).contains(n) && (0...1).contains(a) && a <= n)
    } }
    let provider = Provider(name: "Example", base: "https://example.com/v1", model: "model", mode: .chat)
    let snapshot = TextTranslationSnapshot(input: "Ciao", sourceID: "it-IT", targetID: "zh-CN")
    for apple in [false,true] { for next in [false,true] { for flags in 0..<32 {
      let a = TextPageRequestContext(snapshot: snapshot, provider: provider, style: "natural", streaming: false, appleOffline: apple)
      let b = TextPageRequestContext(snapshot: snapshot, provider: provider, style: "natural", streaming: false, appleOffline: next)
      let available = flags & 1 != 0, active = flags & 2 != 0, enabled = flags & 4 != 0, busy = flags & 8 != 0, blocked = flags & 16 != 0
      check(a.permits(current: b, available: available), apple == next && available)
      check(a.canAutomaticallySubmit(current: b, available: available, active: active, enabled: enabled, busy: busy, blocked: blocked), apple == next && available && active && enabled && !busy && !blocked)
    } } }
    print("PASS Stage16G1: \(count) portable production policy assertions")
  }
}
