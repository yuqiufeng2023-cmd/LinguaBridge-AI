import Foundation

@main struct Stage15CSmoke {
  static func main() {
    let provider = Provider(name: "Example", base: "https://example.com/v1", model: "a", mode: .chat)
    let base = ScreenshotRequestContext(snapshot: .init(input: "Ciao", sourceID: "it-IT", targetID: "zh-CN"), provider: provider, positioned: true)
    var count = 0
    for text in ["Ciao", "Ciao ", " ", "Buongiorno"] {
      for from in ["it-IT", "en-US"] {
        for to in ["zh-CN", "zh-TW"] {
          for model in ["a", "b"] {
            for positioned in [true, false] {
              for available in [true, false] {
                var p = provider; p.model = model
                let other = ScreenshotRequestContext(snapshot: .init(input: text, sourceID: from, targetID: to), provider: p, positioned: positioned)
                precondition(base.permits(current: other, available: available) == (available && text == "Ciao" && from == "it-IT" && to == "zh-CN" && model == "a" && positioned))
                count += 1
              }
            }
          }
        }
      }
    }
    for variant in 0..<6 {
      var p = provider
      switch variant {
      case 0: p.id = UUID()
      case 1: p.base = "https://other.example.com/v1"
      case 2: p.mode = .responses
      case 3: p.temperature = 0.1
      case 4: p.maxOutputTokens = 100
      default: p.name = "Other"
      }
      precondition(!base.permits(current: .init(snapshot: base.snapshot, provider: p, positioned: true), available: true)); count += 1
    }
    let empty = ScreenshotRequestContext(snapshot: .init(input: " \n", sourceID: "it-IT", targetID: "zh-CN"), provider: provider, positioned: false)
    precondition(!empty.permits(current: empty, available: true)); count += 1
    print("PASS Stage15C: \(count) screenshot request-context assertions")
  }
}
