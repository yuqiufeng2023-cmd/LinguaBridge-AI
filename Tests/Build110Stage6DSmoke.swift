import Foundation
@main struct Stage6DSmoke {
  static func main() {
    var consumer = RegionCaptureConsumer()
    consumer.observe(text: " Ciao ", time: 1)
    for _ in 0..<1000 { consumer.observe(text: "Ciao", time: 1); precondition(consumer.nextRequest() == nil) }
    consumer.observe(text: "Ciao", time: 0.9); precondition(consumer.nextRequest() == nil)
    consumer.observe(text: "Ciao", time: 2); let a = consumer.nextRequest()!
    consumer.observe(text: "Nuovo", time: 3); consumer.observe(text: "Nuovo", time: 4)
    precondition(!consumer.finish(a, output: "你好")); precondition(consumer.gate.translation.isEmpty)
    let b = consumer.nextRequest()!
    consumer.observe(text: nil, time: nil)
    precondition(!consumer.finish(b, output: "新的")); precondition(consumer.gate.translation.isEmpty)
    consumer.observe(text: "Nuovo", time: 4); precondition(consumer.nextRequest() == nil)
    consumer.observe(text: "Nuovo", time: 5); precondition(consumer.gate.translation.isEmpty)
    consumer.observe(text: "Nuovo", time: 6); precondition(consumer.gate.translation == "新的")
    consumer.reset(); consumer.observe(text: "Nuovo", time: 7); consumer.observe(text: "Nuovo", time: 8)
    let c = consumer.nextRequest()!; consumer.reset()
    consumer.observe(text: "Nuovo", time: 9); consumer.observe(text: "Nuovo", time: 10)
    let d = consumer.nextRequest()!
    precondition(!consumer.finish(c, output: "old")); precondition(consumer.finish(d, output: "new"))
    consumer.reset(); consumer.observe(text: "bad", time: .nan); precondition(consumer.nextRequest() == nil)
    for n in 0..<5000 {
      let text = "subtitle \(n)"
      consumer.observe(text: text, time: Double(n*2+20)); consumer.observe(text: text, time: Double(n*2+21))
      let request = consumer.nextRequest()!; precondition(consumer.finish(request, output: "译文 \(n)"))
      precondition(consumer.gate.cacheCount <= 128)
    }
    print("PASS: 1000 duplicate mailbox reads, out-of-order frames, stale responses, pause/expiry, reset isolation, invalid timestamps, 5000 unique subtitles, bounded cache")
  }
}
