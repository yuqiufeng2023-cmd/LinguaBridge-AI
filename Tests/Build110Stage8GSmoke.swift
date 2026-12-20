import Foundation
@main struct Stage8GSmoke {
  static func main() {
    let run = UUID(), gen = UUID(), other = UUID()
    var relay = RegionCaptionRelay(), renderer = RegionForegroundCaptionRenderer()
    func offer(_ t: Double, _ up: Double, _ text: String = "你好") {
      relay.update(sessionID: run, generation: gen, expectedSource: "Ciao", currentSource: "Ciao",
                   translation: text, frameTime: t, now: t, uptime: up, foreground: true)
    }
    func update(_ owner: UUID, _ t: Double, _ up: Double, foreground: Bool = true,
                authorized: Bool = true, session: UUID? = nil, generation: UUID? = nil) {
      renderer.update(owner: owner, relay: relay, sessionID: session ?? run, generation: generation ?? gen,
                      now: t, uptime: up, foreground: foreground, authorized: authorized)
    }
    precondition(renderer.begin(sessionID: run, generation: gen, foreground: false, authorized: true) == nil)
    precondition(renderer.begin(sessionID: run, generation: gen, foreground: true, authorized: false) == nil)
    let first = renderer.begin(sessionID: run, generation: gen, foreground: true, authorized: true)!
    offer(100, 10); update(first, 100, 10); precondition(renderer.text == "你好")
    update(first, 104, 14); precondition(renderer.text == nil)
    update(first, 104, 14); precondition(renderer.text == nil)
    offer(105, 15); update(first, 105, 15); precondition(renderer.text == "你好")
    let second = renderer.begin(sessionID: run, generation: gen, foreground: true, authorized: true)!
    precondition(first != second && renderer.text == nil)
    update(first, 105, 15); precondition(renderer.text == nil)
    update(second, 105, 15); precondition(renderer.text == "你好")
    renderer.suppressDisplay(owner: first); precondition(renderer.owner == second && renderer.text == "你好")
    renderer.suppressDisplay(owner: second); precondition(renderer.owner == second && renderer.text == nil)
    update(second, 105, 15); precondition(renderer.owner == second && renderer.text == "你好")
    renderer.close(owner: first); precondition(renderer.owner == second && renderer.text == "你好")
    update(first, 106, 16, foreground: false); precondition(renderer.owner == second && renderer.text == "你好")
    relay.clear(); update(second, 106, 16); precondition(renderer.text == nil)
    offer(107, 17); update(second, 107, 17); precondition(renderer.text == "你好")
    update(second, 107, 17, session: other); precondition(renderer.owner == nil && renderer.text == nil)
    update(second, 107, 17); precondition(renderer.text == nil)
    for variant in 0..<4 {
      let owner = renderer.begin(sessionID: run, generation: gen, foreground: true, authorized: true)!
      update(owner, 107, 17); precondition(renderer.text == "你好")
      switch variant {
      case 0: update(owner, 107, 17, foreground: false)
      case 1: update(owner, 107, 17, authorized: false)
      case 2: update(owner, 107, 17, generation: other)
      default: renderer.close(owner: owner)
      }
      precondition(renderer.owner == nil && renderer.text == nil)
      update(owner, 107, 17); precondition(renderer.text == nil)
    }
    let last = renderer.begin(sessionID: run, generation: gen, foreground: true, authorized: true)!
    relay.reset()
    for i in 0..<86_400 {
      let t = 1000 + Double(i), u = 100 + Double(i)
      offer(t, u, i.isMultiple(of: 2) ? "甲" : "乙"); update(last, t, u)
      precondition(renderer.text == (i.isMultiple(of: 2) ? "甲" : "乙"))
    }
    renderer.invalidate(); precondition(renderer.text == nil && renderer.owner == nil)
    print("PASS: Stage 8G foreground renderer ownership, stale callbacks, clear, expiry, authorization and 24h simulated updates")
  }
}
