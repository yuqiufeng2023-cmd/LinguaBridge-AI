import Foundation
@main struct Stage8HSmoke {
  static func main() {
    var relay = RegionCaptionRelay()
    let run = UUID(), gen = UUID()
    var t: Double = 100
    func offer(_ source: String, _ output: String, session: UUID = run, generation: UUID = gen) {
      t += 1
      relay.update(sessionID: session, generation: generation, expectedSource: source,
        currentSource: source, translation: output, frameTime: t, now: t, uptime: t, foreground: true)
    }
    let long = String(repeating: "中", count: 150)
    let clipped = RegionPiPCaption.displayText(long)
    offer("Ciao", long)
    precondition(relay.rejectsFeedback(long, uptime: t) && relay.rejectsFeedback(clipped, uptime: t))
    precondition(relay.rejectsFeedback(String(clipped.dropLast()), uptime: t))
    precondition(relay.rejectsFeedback(String(clipped.dropLast()) + "...", uptime: t))
    precondition(!relay.rejectsFeedback("中中", uptime: t) && !relay.rejectsFeedback(clipped + " extra", uptime: t))
    offer("Buongiorno", "早上好")
    precondition(relay.rejectsFeedback(clipped, uptime: t) && relay.rejectsFeedback("早上好", uptime: t))
    relay.clear()
    precondition(relay.rejectsFeedback(clipped, uptime: t))
    offer(clipped, "bad feedback")
    precondition(relay.caption == nil && !relay.rejectsFeedback("bad feedback", uptime: t))
    for i in 0..<RegionCaptionRelay.feedbackCapacity { offer("source \(i)", "译文 \(i)") }
    precondition(relay.feedbackCount == RegionCaptionRelay.feedbackCapacity && !relay.rejectsFeedback(clipped, uptime: t))
    offer("unique", "译文 0")
    precondition(relay.feedbackCount == RegionCaptionRelay.feedbackCapacity)
    offer("another", "new")
    precondition(relay.rejectsFeedback("译文 0", uptime: t) && !relay.rejectsFeedback("译文 1", uptime: t))
    let replacement = UUID()
    offer("new", "fresh", generation: replacement)
    precondition(relay.caption?.text == "new" && relay.rejectsFeedback("new", uptime: t))
    relay.reset()
    offer("new", "fresh", generation: replacement)
    precondition(relay.caption?.text == "fresh" && !relay.rejectsFeedback("new", uptime: t) && relay.feedbackCount == 1)
    offer("late callback", "stale", generation: gen)
    precondition(relay.caption?.text == "fresh" && !relay.rejectsFeedback("stale", uptime: t))
    offer("fresh", "another run", session: UUID())
    precondition(relay.caption?.text == "fresh" && relay.feedbackCount == 1)
    relay.reset(); precondition(relay.feedbackCount == 0)
    for i in 0..<86400 {
      offer("input \(i)", "output \(i)")
      precondition(relay.feedbackCount <= RegionCaptionRelay.feedbackCapacity && relay.rejectsFeedback("output \(i)", uptime: t))
    }
    print("PASS: Stage 8H exact recent full/clipped output feedback, bounded LRU, clear/reset and identity isolation, 86400 simulated updates")
  }
}
