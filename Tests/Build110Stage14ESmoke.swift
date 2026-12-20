import Foundation

@main struct Stage14ESmoke {
  static func main() {
    let p = Provider(name: "Example", base: "https://example.com/v1", model: "model-a", mode: .chat)
    let text = TextTranslationSnapshot(input: "Va bene", sourceID: "it-IT", targetID: "zh-CN")
    let baseline = TextPageRequestContext(snapshot: text, provider: p, style: "natural", streaming: false)
    var variants: [TextPageRequestContext] = [baseline]
    for input in ["Va bene", "Ciao", " ", "Va bene\n"] {
      for source in ["it-IT", "auto"] {
        for target in ["zh-CN", "zh-TW"] {
          for style in ["natural", "formal"] {
            for stream in [false, true] {
              for model in ["model-a", "model-b"] {
                var candidate = p; candidate.model = model
                variants.append(.init(snapshot: .init(input: input, sourceID: source, targetID: target), provider: candidate, style: style, streaming: stream))
              }
            }
          }
        }
      }
    }
    for change in 0..<5 {
      var candidate = p
      switch change {
      case 0: candidate.id = UUID()
      case 1: candidate.base = "https://other.example.com/v1"
      case 2: candidate.mode = .responses
      case 3: candidate.temperature = 0.1
      default: candidate.maxOutputTokens = 100
      }
      variants.append(.init(snapshot: text, provider: candidate, style: "natural", streaming: false))
    }
    var count = 0
    for current in variants {
      for mask in 0..<32 {
        let available = mask & 1 != 0, active = mask & 2 != 0, enabled = mask & 4 != 0, busy = mask & 8 != 0, blocked = mask & 16 != 0
        let expected = current == baseline && available
        precondition(baseline.permits(current: current, available: available) == expected)
        precondition(baseline.canAutomaticallySubmit(current: current, available: available, active: active, enabled: enabled, busy: busy, blocked: blocked) == (expected && active && enabled && !busy && !blocked))
        count += 1
      }
    }
    let empty = TextPageRequestContext(snapshot: .init(input: " \n", sourceID: "auto", targetID: "zh-CN"), provider: p, style: "natural", streaming: false)
    precondition(!empty.permits(current: empty, available: true))
    print("PASS Stage14E: \(count) request-context/availability combinations, \(count * 2 + 1) assertions")
  }
}
