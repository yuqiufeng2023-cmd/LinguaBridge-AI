import Foundation

@main struct Build110Stage10CSmoke {
  static func main() {
    typealias H = [(String, Double)]
    let fixtures: [(String, H, Bool?)] = [
      ("Grazie!", [("it", 0.64), ("es", 0.30)], true),
      ("SI\u{0300}!", [("it", 0.65), ("es", 0.20)], true),
      ("Scusi", [("it", 0.60), ("en", 0.41)], true),
      ("Buongiorno", [("it", 0.59), ("en", 0.20)], true),
      ("Buonasera", [("it", 0.60), ("en", 0.20)], true),
      ("Arrivederci", [("it", 0.60), ("en", 0.20)], true),
      ("grazie", [("it", 0.54), ("es", 0.20)], nil),
      ("grazie", [("it", 0.62), ("es", 0.51)], nil),
      ("grazie", [("es", 0.70), ("it", 0.20)], nil),
      ("grazie", [], nil),
      ("no", [("it", 0.60), ("en", 0.30)], nil),
      ("Mario", [("it", 0.60), ("en", 0.20)], nil),
      ("2026 € 35,80", [("it", 0.99)], nil),
      ("Ci vediamo alle 15:30, Mario.", [("it", 0.95), ("en", 0.03)], true),
      ("今天下午三点见 Mario", [("zh-Hans", 0.86), ("zh-Hant", 0.80), ("it", 0.12)], false),
      ("你好", [], false),
      ("𠀀你好", [], false),
      ("明日の予定", [("zh", 0.98)], nil),
      ("中文ﾃｽﾄ", [], nil),
      ("今天见面 안녕", [("zh", 0.95)], nil),
      ("今天见面", [("ja", 0.70), ("zh", 0.20)], nil),
      ("今天见面", [("en", 0.92)], nil),
      ("Mario Rossi", [("zh", 0.98)], nil),
      ("你好 Mario Rossi", [("it", 0.98)], nil),
      ("Mario Rossi", [("it", 0.80), ("en", 0.80)], nil),
      ("你好", [("zh", .nan)], nil),
      ("你好", [("zh", 1.01)], nil),
      (String(repeating: "你好", count: 250) + "test", [("zh", 0.98)], nil)
    ]
    var count = 0
    for _ in 0..<1000 {
      for (text, hypotheses, expected) in fixtures {
        let actual = LockedDirectionPolicy.direction(text, first: "zh-CN", second: "it-IT", hypotheses: hypotheses)
        precondition(actual == expected, "\(text): \(String(describing: actual)) expected \(String(describing: expected))")
        let reversed = LockedDirectionPolicy.direction(text, first: "it-IT", second: "zh-TW", hypotheses: hypotheses.reversed())
        precondition(reversed == expected.map { !$0 }, "reverse: \(text)")
        count += 2
      }
    }
    precondition(LockedDirectionPolicy.direction("Grazie", first: "it", second: "en", hypotheses: [("it", 0.60)]) == nil)
    precondition(LockedDirectionPolicy.direction("Bonjour à tous", first: "fr", second: "en", hypotheses: [("fr", 0.92), ("en", 0.04)]) == false)
    precondition(LockedDirectionPolicy.direction("你好", first: "zh-CN", second: "zh-TW", hypotheses: [("zh", 0.99)]) == nil)
    print("PASS 10C: \(fixtures.count) fixtures, \(count) direction checks in both orders; same-script pairs, ambiguity, names/numbers, mixed scripts and language variants")
  }
}
