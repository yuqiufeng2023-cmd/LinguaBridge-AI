import Foundation
@main struct Stage8BSmoke {
 static func main() throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
  defer { try? FileManager.default.removeItem(at: folder) }
  let channel = RegionCaptureChannel(directory: folder)
  let config = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "auto", diagnosticsOnly: true)
  let normal = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "auto")
  precondition(config.isDiagnostic && !normal.isDiagnostic)
  precondition(config.visionROI(pixelWidth: 1920, pixelHeight: 1080) == nil)
  precondition(normal.visionROI(pixelWidth: 1920, pixelHeight: 1080) != nil)
  precondition(!RegionPiPProbe.allows(expected: config, actual: nil))
  precondition(!RegionPiPProbe.allows(expected: config, actual: normal))
  precondition(!RegionPiPProbe.allows(expected: normal, actual: normal))
  try channel.arm(config)
  precondition(RegionPiPProbe.allows(expected: config, actual: channel.config()))
  func label(_ now: Double) -> String? { RegionPiPProbe.label(expected: config, actual: channel.config(), snapshot: channel.latest(for: config, now: now), now: now) }
  precondition(label(100) == "等待广播帧 / 暂无新鲜帧")
  let start = RegionCaptureSnapshot(id: config.id, time: 101, state: .running, text: "")
  try channel.publish(start)
  precondition(label(101) == "广播已启动，等待视频帧")
  let frame = RegionCaptureSnapshot(id: config.id, time: 102, state: .running, text: "", diagnosticFrame: true)
  try channel.publish(frame)
  precondition(label(102) == "已收到广播视频帧")
  for illegal in [RegionCaptureSnapshot(id: config.id, time: 103, state: .running, text: "private text"), RegionCaptureSnapshot(id: config.id, time: 103, state: .paused, text: "", diagnosticFrame: true), RegionCaptureSnapshot(id: config.id, time: 103, state: .running, text: "", previousMatchingTime: 102)] {
   try channel.publish(illegal); precondition(channel.latest(for: config, now: 103) == frame)
  }
  precondition(label(106.001) == "等待广播帧 / 暂无新鲜帧")
  try channel.publish(.init(id: config.id, time: 108, state: .paused, text: ""))
  precondition(label(108) == "系统广播已暂停")
  try channel.publish(.init(id: config.id, time: 109, state: .stopped, text: ""))
  precondition(label(109) == "系统广播已结束")
  for i in 0..<10000 {
   let now = 110 + Double(i) * 0.5
   let sample = RegionCaptureSnapshot(id: config.id, time: now, state: .running, text: "", diagnosticFrame: true)
   precondition(RegionPiPProbe.label(expected: config, actual: config, snapshot: sample, now: now) == "已收到广播视频帧")
   precondition(RegionPiPProbe.label(expected: config, actual: config, snapshot: sample, now: now + 5) == "等待广播帧 / 暂无新鲜帧")
  }
  // Replacing a diagnostic configuration must invalidate the old PiP and cleanup must not remove the replacement.
  try channel.arm(normal)
  precondition(label(110) == nil)
  try channel.stop(ifMatching: config); precondition(channel.config() == normal)
  let wrongMode = RegionCaptureSnapshot(id: normal.id, time: 111, state: .running, text: "", diagnosticFrame: true)
  try channel.publish(wrongMode); precondition(channel.latest(for: normal, now: 111) == nil)
  let actual = RegionCaptureSnapshot(id: normal.id, time: 112, state: .running, text: "Ciao")
  try channel.publish(actual); precondition(channel.latest(for: normal, now: 112) == actual)
  try channel.stop(ifMatching: normal); precondition(channel.configurationIsAbsent)
  print("PASS: diagnostic-only config, frame vs lifecycle, stale/paused/stopped, no text, wrong mode rejection, 10000 simulated frames, replacement-safe cleanup")
 }
}
