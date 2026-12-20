import Foundation
@main struct Stage8CSmoke {
  static func main() throws {
    let run = UUID(), generation = UUID(), other = UUID()
    var relay = RegionCaptionRelay()
    func update(_ source: String = "Ciao", _ current: String = " Ciao ", _ output: String = "你好", frame: Double = 100, now: Double = 100, uptime: Double = 10, foreground: Bool = true, session: UUID = run, gen: UUID = generation) {
      relay.update(sessionID: session, generation: gen, expectedSource: source, currentSource: current, translation: output, frameTime: frame, now: now, uptime: uptime, foreground: foreground)
    }
    func visible(now: Double = 100, uptime: Double = 10, session: UUID = run, gen: UUID = generation, foreground: Bool = true) -> RegionCaptionRelay.Caption? {
      relay.visible(sessionID: session, generation: gen, now: now, uptime: uptime, foreground: foreground)
    }
    update(); precondition(visible()?.text == "你好")
    precondition(visible(session: other) == nil && visible(gen: other) == nil && visible(foreground: false) == nil)
    precondition(visible(now: 104, uptime: 14) != nil && visible(now: 104.001) == nil && visible(uptime: 14.001) == nil)
    for _ in 0..<1000 { update(now: 103, uptime: 13) }
    precondition(visible(now: 103, uptime: 14.001) == nil)
    precondition(relay.rejectsFeedback(" 你好 ", uptime: 10) && !relay.rejectsFeedback("你好世界", uptime: 10))
    update("你好", "你好", "Ciao"); precondition(relay.caption == nil)
    relay.reset(); precondition(!relay.rejectsFeedback("你好", uptime: 10))
    for invalid in [Double.nan, .infinity, -1, 105] { update(frame: invalid); precondition(relay.caption == nil) }
    update(now: 99); precondition(relay.caption == nil)
    update(uptime: .nan); precondition(relay.caption == nil)
    update("Ciao", "Nuovo"); precondition(relay.caption == nil)
    update("Ciao", "Ciao", "   "); precondition(relay.caption == nil)
    update("Ciao", "Ciao", String(repeating: "中", count: 1500)); precondition(relay.caption == nil)
    update(foreground: false); precondition(relay.caption == nil)
    update(); update(frame: 99, now: 100, uptime: 11); precondition(relay.caption == nil)
    relay.reset()
    for i in 0..<172800 {
      let t = Double(i)/2
      update("source \(i)", "source \(i)", "字幕 \(i)", frame: 100+t, now: 100+t, uptime: 10+t)
      precondition(visible(now: 100+t, uptime: 10+t)?.text == "字幕 \(i)")
    }
    relay.clear(); precondition(relay.caption == nil && relay.rejectsFeedback("字幕 172799", uptime: 10 + 172799.0 / 2))
    relay.reset(); update(session: other, gen: other)
    precondition(visible() == nil && visible(session: other, gen: other) != nil)
    var consumer = RegionCaptureConsumer()
    consumer.observe(text: "Ciao", time: 1); consumer.observe(text: "Ciao", time: 2)
    let abandoned = consumer.nextRequest()!
    consumer.fail(abandoned)
    let retry = consumer.nextRequest()!
    precondition(retry != abandoned && !consumer.finish(abandoned, output: "旧译文"))
    precondition(consumer.finish(retry, output: "你好"))
    print("PASS: Stage 8C host-only caption relay, generation isolation, dual-clock freshness, 1000 duplicate polls, feedback equality, invalid input, 172800 updates / 24h simulated")
  }
}
