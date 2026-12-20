import Foundation
@main struct Stage8FSmoke {
  static func main() {
    let run = UUID(), gen = UUID()
    var relay = RegionCaptionRelay()
    var consumer = RegionPiPCaptionConsumer(sessionID: run, generation: gen)
    func offer(_ frame: Double, _ now: Double, _ up: Double, _ text: String = "你好") {
      relay.update(sessionID: run, generation: gen, expectedSource: "Ciao", currentSource: "Ciao",
                   translation: text, frameTime: frame, now: now, uptime: up, foreground: true)
    }
    func poll(_ wall: Double, _ up: Double, foreground: Bool = true, authorized: Bool = true,
              session: UUID? = nil, generation: UUID? = nil) -> String? {
      consumer.poll(relay: relay, sessionID: session ?? run, generation: generation ?? gen,
                    now: wall, uptime: up, foreground: foreground, reviewAuthorized: authorized)
    }
    offer(100, 103, 10)
    precondition(poll(103, 10) == "你好")
    precondition(poll(103.5, 10.5) == "你好")
    precondition(poll(104, 11) == nil) // strict expiry, no lease refresh
    precondition(poll(104, 11) == nil)
    offer(105, 105, 12, "早上好"); precondition(poll(105, 12) == "早上好")
    consumer.clear(); precondition(poll(105, 12) == nil)
    offer(106, 106, 13); precondition(poll(106, 13) == "你好")
    let replay = relay
    relay.clear(); precondition(poll(106, 13) == nil)
    relay = replay; precondition(poll(106, 13) == nil)
    offer(107, 107, 14, String(repeating: "好", count: 300))
    let clipped = poll(107, 14)!
    precondition(clipped.count == 120 && clipped.hasSuffix("…"))
    offer(108, 108, 15, String(repeating: "好", count: 1000)); precondition(poll(108, 15) == nil)
    relay.reset(); offer(108, 108, 15, "替换文字"); precondition(poll(108, 15) == nil)
    offer(109, 109, 16); precondition(poll(109, 16) == "你好")
    precondition(poll(109, 16, authorized: false) == nil && consumer.ended)
    precondition(poll(109, 16) == nil)
    for variant in 0..<6 {
      consumer = RegionPiPCaptionConsumer(sessionID: run, generation: gen)
      precondition(poll(109, 16) == "你好")
      switch variant {
      case 0: precondition(poll(109, 16, foreground: false) == nil)
      case 1: precondition(poll(109, 16, session: UUID()) == nil)
      case 2: precondition(poll(109, 16, generation: UUID()) == nil)
      case 3: precondition(poll(108, 16) == nil)
      case 4: precondition(poll(109, 15) == nil)
      default: precondition(poll(.nan, 16) == nil)
      }
      precondition(consumer.ended && poll(109, 16) == nil)
    }
    // Long continuous sessions use only a latest display and constant metadata.
    consumer = RegionPiPCaptionConsumer(sessionID: run, generation: gen)
    relay.reset()
    for index in 0..<86_400 {
      let wall = 1000 + Double(index), up = 100 + Double(index)
      offer(wall, wall, up, index.isMultiple(of: 2) ? "甲" : "乙")
      precondition(poll(wall, up) == (index.isMultiple(of: 2) ? "甲" : "乙"))
    }
    print("PASS: Stage 8F bounded foreground caption consumer, no stale replay/lease renewal, session isolation, authorization and 24h simulated continuous input")
  }
}
