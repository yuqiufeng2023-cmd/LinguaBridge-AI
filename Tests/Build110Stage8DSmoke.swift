import Foundation
@main struct Stage8DSmoke {
  static func main() {
    let run = UUID(), gen = UUID()
    var relay = RegionCaptionRelay()
    func offer(_ frame: Double, _ wall: Double, _ mono: Double, output: String = "你好") {
      relay.update(sessionID: run, generation: gen, expectedSource: "Ciao", currentSource: "Ciao", translation: output, frameTime: frame, now: wall, uptime: mono, foreground: true)
    }
    func visible(_ wall: Double, _ mono: Double) -> Bool {
      relay.visible(sessionID: run, generation: gen, now: wall, uptime: mono, foreground: true) != nil
    }
    offer(100, 103, 10)
    precondition(visible(103, 10) && visible(104, 11))
    // Wall clock rollback cannot give a late frame four additional seconds.
    precondition(!visible(100, 11.001))
    offer(100, 100, 12); precondition(relay.caption == nil)
    offer(100, 100, 13); precondition(relay.caption == nil)
    offer(101, 101, 14); precondition(visible(101, 14))
    relay.clear()
    offer(101, 101, 15); precondition(relay.caption == nil)
    offer(101, 101, 16, output: "您好"); precondition(relay.caption == nil)
    offer(100, 101, 17); precondition(relay.caption == nil)
    offer(102, 102, 18); precondition(visible(102, 18))
    offer(102, 102, 19, output: "您好"); precondition(relay.caption == nil)
    offer(102, 102, 20); precondition(relay.caption == nil)
    relay.reset(); offer(100, 100, 21); precondition(visible(100, 21))
    print("PASS: Stage 8D no stale frame resurrection, residual monotonic lease, duplicate mutation rejection, reset recovery")
  }
}
