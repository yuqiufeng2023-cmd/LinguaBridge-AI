import Foundation
@main struct Build110Stage9NSmoke {
 static func main() throws {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
  defer { try? FileManager.default.removeItem(at: dir) }
  let channel = RegionCaptureChannel(directory: dir)
  let config = RegionCaptureConfig(id: UUID(), armedAt: 1, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it")
  let run = RegionCaptureRun(sessionID: config.id, segmentID: UUID())
  try channel.arm(config)
  var producer = RegionFrameStability(), consumer = RegionCaptureConsumer(requireCueID: true)
  var time = 2.0
  func frame(_ text: String, disk: Bool = false, feed: Bool = true) throws {
   time += 0.5
   let prior = producer.observe(text: text, time: time, pts: time)
   let v = RegionCaptureSnapshot(id: config.id, time: time, state: .running, text: text, previousMatchingTime: prior, segmentID: run.segmentID, cueID: producer.cueID)
   if disk { try channel.publish(v) }
   if feed {
    let read = disk ? channel.latest(for: config, now: time)! : v
    consumer.observe(text: read.text, time: read.time, previousMatchingTime: read.previousMatchingTime, cueID: read.cueID)
   }
  }
  try frame("Ciao", disk: true); let first = producer.cueID!
  try frame(" Ciao ", disk: true); precondition(first == producer.cueID)
  let old = consumer.nextRequest()!, oldTime = time
  let owner = UUID(), digest = String(repeating: "a", count: 64)
  try channel.publishFeedback(.init(sessionID: config.id, rendererID: owner, created: 1, digest: digest), for: config)
  func permit() -> Bool { channel.permitsLiveDisplay(digest: digest, rendererID: owner, for: config, run: run, source: "Ciao", frameTime: oldTime, now: time, uptime: 2, cueID: first) }
  precondition(permit())
  try frame("B", disk: true, feed: false); try frame("Ciao", disk: true, feed: false); try frame("Ciao", disk: true, feed: false)
  precondition(first != producer.cueID && !permit() && !consumer.permits(old, cueID: producer.cueID))
  let latest = channel.latest(for: config, now: time)!
  consumer.observe(text: latest.text, time: latest.time, previousMatchingTime: latest.previousMatchingTime, cueID: latest.cueID)
  precondition(consumer.nextRequest() == nil && !consumer.finish(old, output: "stale"))
  precondition(consumer.gate.cacheCount == 0)
  let fresh = consumer.nextRequest()!; precondition(consumer.finish(fresh, output: "你好"))
  try frame("B"); try frame("Ciao"); precondition(consumer.gate.translation.isEmpty)
  try frame("Ciao"); precondition(consumer.gate.translation == "你好")
  consumer.observe(text: nil, time: nil); precondition(consumer.currentCueID == nil && consumer.gate.translation.isEmpty)
  consumer.observe(text: "legacy", time: time+1); consumer.observe(text: "legacy", time: time+2); precondition(consumer.nextRequest() == nil)
  var p = RegionFrameStability(); _ = p.observe(text: "a", time: 1, pts: 1); let a = p.cueID
  _ = p.observe(text: "a", time: 4, pts: 4); precondition(a != p.cueID)
  _ = p.observe(text: "a", time: 4, pts: 5); precondition(p.cueID == nil)
  consumer.reset(); producer.reset(); time = 100
  for i in 0..<10_000 {
   let text = "cue \(i)"
   try frame(text); try frame(text); let req = consumer.nextRequest()!
   try frame("B", feed: false); try frame(text, feed: false); try frame(text)
   precondition(!consumer.finish(req, output: "stale"))
   let next = consumer.nextRequest()!; precondition(consumer.finish(next, output: "fresh"))
   precondition(consumer.gate.cacheCount <= 128)
  }
  print("PASS Stage 9N: real mailbox invisible A-B-A, render identity, stale cache rejection, legacy/clock resets, 10000 cue transitions and bounded cache")
 }
}
