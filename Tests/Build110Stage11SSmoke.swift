import Foundation
@main struct Build110Stage11SSmoke {
  static func main() {
    let now = ContinuousClock().now
    let run = UUID(), stale = UUID(), a = UUID(), b = UUID(), worker = UUID()
    let d = RegionForegroundRequestDeadline(generation: run, worker: worker, now: now, requestCue: a)
    let end = d.expires
    for i in 0..<20_000 {
      let ms = Int64((i * 197) % 25_001)
      let tick = now.advanced(by: .milliseconds(ms))
      for retiring in [false, true] {
        for latest: UUID? in [nil, a, b] {
          let expected: RegionForegroundRequestDeadline.TimeoutAction = ms < 15_000 ? .none : ms >= 20_000 ? .stop : retiring ? .waitForExit : latest == b ? .retire : .stop
          precondition(d.timeoutAction(generation: run, now: tick, retiring: retiring, validatedLatestCue: latest) == expected)
          precondition(d.timeoutAction(generation: stale, now: tick, retiring: retiring, validatedLatestCue: latest) == .none)
        }
      }
      precondition(d.permits(generation: run, now: tick) == (ms < 15_000))
    }
    precondition(d.timeoutAction(generation: run, now: end.advanced(by: .seconds(5)), retiring: true, validatedLatestCue: b) == .stop)
    precondition(d.timeoutAction(generation: run, now: end.advanced(by: .seconds(5)).advanced(by: .nanoseconds(-1)), retiring: true, validatedLatestCue: b) == .waitForExit)
    let missing = RegionForegroundRequestDeadline(generation: run, worker: worker, now: now)
    precondition(missing.timeoutAction(generation: run, now: end, retiring: false, validatedLatestCue: b) == .stop)
    for i in 0..<2000 {
      var consumer = RegionCaptureConsumer(requireCueID: true)
      let c = UUID()
      consumer.observe(text: "ciao", time: 1, cueID: a)
      consumer.observe(text: "ciao", time: 1.5, cueID: a)
      let old = consumer.nextRequest()!
      consumer.observe(text: "buongiorno", time: 2, cueID: b)
      consumer.observe(text: i.isMultiple(of: 2) ? "ciao" : "buonasera", time: 2.5, cueID: c)
      consumer.observe(text: i.isMultiple(of: 2) ? "ciao" : "buonasera", time: 3, cueID: c)
      precondition(consumer.needsCancellation && consumer.nextRequest() == nil)
      precondition(!consumer.permits(old, cueID: c))
      if i.isMultiple(of: 2) { precondition(!consumer.finish(old, output: "旧译文")) }
      else { consumer.fail(old) }
      precondition(consumer.gate.cacheCount == 0)
      let next = consumer.nextRequest()!
      precondition(next.id != old.id && consumer.finish(next, output: "新译文"))
      precondition(consumer.gate.translation == "新译文")
    }
    print("PASS Stage 11S: 240,000 timeout/generation decisions, 20,000 publication checks, exact drain cutoff, 2,000 replacement/exit scenarios")
  }
}
