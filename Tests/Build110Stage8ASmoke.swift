import Foundation
@main struct Stage8ASmoke {
 static func main() throws {
  var tracker = RegionFrameStability()
  precondition(tracker.observe(text: " Ciao  mondo ", time: 100, pts: 1) == nil)
  precondition(tracker.observe(text: "Ciao\nmondo", time: 100.5, pts: 1.5) == 100)
  precondition(tracker.observe(text: "Ciao mondo", time: 101, pts: 1.5) == nil)
  precondition(tracker.observe(text: "Ciao mondo", time: 101.5, pts: 2) == nil)
  precondition(tracker.observe(text: "Ciao mondo", time: 104, pts: 4.5) == nil)
  precondition(tracker.observe(text: "Ciao mondo", time: 104.5, pts: 5) == 104)
  precondition(tracker.observe(text: "LB PIP 6E", time: 105, pts: 5.5) == nil)
  precondition(tracker.observe(text: "Ciao mondo", time: 105.5, pts: 6) == nil)
  precondition(tracker.observe(text: "Ciao mondo", time: 106, pts: .nan) == nil)
  precondition(tracker.observe(text: "Ciao mondo", time: 107, pts: 7) == nil)
  tracker.reset()
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
  defer { try? FileManager.default.removeItem(at: folder) }
  let channel = RegionCaptureChannel(directory: folder)
  let config = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it-IT")
  precondition(channel.configurationIsAbsent)
  try channel.arm(config)
  precondition(!channel.configurationIsAbsent)
  let sample = RegionCaptureSnapshot(id: config.id, time: 102, state: .running, text: "Ciao mondo", previousMatchingTime: 101)
  try channel.publish(sample)
  precondition(channel.latest(for: config, now: 106) == sample)
  precondition(channel.latest(for: config, now: 106.001) == nil)
  var consumer = RegionCaptureConsumer()
  consumer.observe(text: sample.text, time: sample.time, previousMatchingTime: sample.previousMatchingTime)
  let req = consumer.nextRequest()!
  consumer.observe(text: nil, time: nil)
  precondition(!consumer.finish(req, output: "你好"))
  for _ in 0..<1000 { consumer.observe(text: sample.text, time: sample.time, previousMatchingTime: sample.previousMatchingTime); precondition(consumer.nextRequest() == nil) }
  for previous in [99, 100, 103, 105, Double.nan] {
   let invalid = RegionCaptureSnapshot(id: config.id, time: 105, state: .running, text: "Invalid", previousMatchingTime: previous)
   precondition(invalid.hasStableEvidence(armedAt: config.armedAt) == (previous == 103))
  }
  try channel.publish(.init(id: config.id, time: 105, state: .running, text: "Invalid", previousMatchingTime: 99))
  precondition(channel.latest(for: config, now: 105) == sample)
  try channel.publish(.init(id: config.id, time: 106, state: .paused, text: "", previousMatchingTime: 105))
  precondition(channel.latest(for: config, now: 106) == sample)
  let legacy = RegionCaptureSnapshot(id: config.id, time: 107, state: .running, text: "Nuovo")
  try channel.publish(legacy)
  let decoded = channel.latest(for: config, now: 107)!
  precondition(decoded.previousMatchingTime == nil)
  consumer.reset(); consumer.observe(text: decoded.text, time: decoded.time)
  precondition(consumer.nextRequest() == nil)
  consumer.observe(text: "Nuovo", time: 108)
  precondition(consumer.nextRequest() != nil)
  consumer.reset(); consumer.observe(text: "Gap", time: 109); consumer.observe(text: "Gap", time: 112)
  precondition(consumer.nextRequest() == nil)
  consumer.observe(text: "Gap", time: 113); precondition(consumer.nextRequest() != nil)
  tracker.reset()
  for n in 0..<172800 {
   let time = 200 + Double(n) / 2
   let match = tracker.observe(text: "cue \(n/2)", time: time, pts: time)
   precondition(match == (n % 2 == 0 ? nil : time - 0.5))
  }
  try channel.stop(); precondition(channel.configurationIsAbsent)
  try Data("corrupt".utf8).write(to: folder.appendingPathComponent("region-config.json"))
  precondition(channel.config() == nil && !channel.configurationIsAbsent)
  try channel.stop(); precondition(channel.configurationIsAbsent)
  print("PASS: distinct PTS, normalized stable evidence, reset, invalid/gapped frames, mailbox freshness, legacy fallback, stale callback, duplicate polling, 172800 frames / 24h simulated")
 }
}
