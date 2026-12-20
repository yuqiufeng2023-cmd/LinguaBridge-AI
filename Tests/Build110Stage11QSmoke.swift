import Foundation
@main struct Build110Stage11QSmoke {
  static func main() {
    for enabled in [false, true] {
      for awaiting in [false, true] {
        for active in [false, true] {
          precondition(RegionForegroundPollPolicy.intervalNanoseconds(enabled: enabled, awaitingConfirmation: awaiting, workerActive: active) == (enabled && (awaiting || active) ? 150_000_000 : 300_000_000))
        }
      }
    }
    let a = UUID(), b = UUID(), c = UUID()
    precondition(!RegionForegroundPollPolicy.superseded(requestCue: a, latestCue: a))
    precondition(!RegionForegroundPollPolicy.superseded(requestCue: nil, latestCue: a))
    precondition(!RegionForegroundPollPolicy.superseded(requestCue: a, latestCue: nil))
    precondition(RegionForegroundPollPolicy.superseded(requestCue: a, latestCue: b))
    precondition(RegionForegroundPollPolicy.superseded(requestCue: a, latestCue: c))
    // Same text after A-B-A still has a fresh producer identity.
    var consumer = RegionCaptureConsumer(requireCueID: true)
    consumer.observe(text: "ciao", time: 1, cueID: a)
    consumer.observe(text: "ciao", time: 1, cueID: a)
    precondition(consumer.nextRequest() == nil)
    consumer.observe(text: "ciao", time: 1.5, cueID: a)
    let old = consumer.nextRequest()!
    consumer.observe(text: "buongiorno", time: 2, cueID: b)
    consumer.observe(text: "ciao", time: 2.5, cueID: c)
    consumer.observe(text: "ciao", time: 3, cueID: c)
    precondition(consumer.needsCancellation && consumer.nextRequest() == nil)
    precondition(!consumer.finish(old, output: "旧译文"))
    let next = consumer.nextRequest()!
    precondition(next.id != old.id && next.source == old.source)
    precondition(consumer.finish(next, output: "你好"))
    precondition(consumer.gate.translation == "你好")
    print("PASS Stage 11Q: 8 polling states, cue identity, duplicate frame rejection, A-B-A cancellation and fresh admission")
  }
}
