import Foundation
@main struct Stage6FSmoke {
  static func main() {
    let id = UUID()
    func make(_ current: String = " Ciao ", _ translation: String = "你好", _ age: Double = 0, _ now: Double = 10) -> RegionPiPCaption? {
      RegionPiPCaption.make(sessionID: id, expectedSource: "Ciao", currentSource: current, translation: translation, frameAge: age, uptime: now)
    }
    let value = make()!
    precondition(value.sessionID == id && value.visible(at: 10, foreground: true, captureStopped: true) == "你好")
    precondition(value.visible(at: 29.999, foreground: true, captureStopped: true) == "你好")
    for t in [9.0, 30, 31, .nan, .infinity] { precondition(value.visible(at: t, foreground: true, captureStopped: true) == nil) }
    precondition(value.visible(at: 11, foreground: false, captureStopped: true) == nil)
    precondition(value.visible(at: 11, foreground: true, captureStopped: false) == nil)
    precondition(make("Nuovo") == nil && make("Ciao", "   ") == nil)
    for age in [-1.0, 4.001, .nan, .infinity] { precondition(make("Ciao", "你好", age) == nil) }
    precondition(make("Ciao", "你好", 4) != nil)
    precondition(make("Ciao", "你好", 0, .nan) == nil)
    precondition(make("Ciao", String(repeating: "中", count: 1500)) == nil)
    let long = make("Ciao", String(repeating: "中", count: 400))!
    precondition(long.text.count == 120 && long.text.hasSuffix("…"))
    for i in 0..<1000 {
      let next = make("Ciao", "译文 \(i)")!
      precondition(next.id != value.id && next.visible(at: 30, foreground: true, captureStopped: true) == nil)
    }
    print("PASS: Stage 6F real caption handoff, source match, timestamp boundaries, foreground and capture gates, length bounds, 1000 independent handoffs")
  }
}
