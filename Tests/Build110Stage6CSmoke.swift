import Foundation
@main struct Stage6CSmoke {
 static func main() throws {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
  defer { try? FileManager.default.removeItem(at: dir) }
  let c = RegionCaptureChannel(directory: dir)
  let a = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0.1, y: 0.75, width: 0.8, height: 0.2, landscape: true, language: "it-IT")
  precondition(a.valid && a.canStart(at: 220) && !a.canStart(at: 221) && !a.canStart(at: 99))
  let r = a.visionROI(pixelWidth: 1920, pixelHeight: 1080)!
  precondition(abs(r.minY - 0.05) < 0.00001 && r.width == 0.8 && a.visionROI(pixelWidth: 1080, pixelHeight: 1920) == nil)
  let bad = RegionCaptureConfig(id: UUID(), armedAt: 100, x: .nan, y: 0, width: 1, height: 1, landscape: true, language: "it-IT")
  precondition(!bad.valid)
  try c.arm(a)
  for n in 0..<1000 {
   let value = RegionCaptureSnapshot(id: a.id, time: Double(100+n), state: .running, text: "字幕 \(n)")
   try c.publish(value)
   precondition(c.latest(for: a, now: Double(100+n)) == value)
  }
  precondition(c.latest(for: a, now: 1104) == nil)
  let b = RegionCaptureConfig(id: UUID(), armedAt: 1200, x: 0, y: 0, width: 1, height: 1, landscape: false, language: "en-US")
  try c.arm(b)
  precondition(c.latest(for: b, now: 1200) == nil)
  try c.publish(.init(id: a.id, time: 1200, state: .running, text: "old"))
  precondition(c.latest(for: b, now: 1200) == nil)
  try c.publish(.init(id: b.id, time: 1200, state: .paused, text: ""))
  precondition(c.latest(for: b, now: 1200)?.state == .paused)
  try c.publish(.init(id: b.id, time: 1201, state: .paused, text: "invalid"))
  try c.publish(.init(id: b.id, time: 1201, state: .running, text: String(repeating: "x", count: 4097)))
  precondition(c.latest(for: b, now: 1201)?.state == .paused)
  try c.stop(); precondition(c.config() == nil && c.latest(for: b, now: 1201) == nil)
  try c.publish(.init(id: b.id, time: 1201, state: .running, text: "late"))
  precondition((try! FileManager.default.contentsOfDirectory(atPath: dir.path)).filter { $0 != RegionCaptureChannel.lockFilename }.isEmpty)
  print("PASS: orientation and normalized ROI, invalid config, 120s arming window (not session duration), 1000 atomic latest-value replacements, stale generation and timestamp rejection, bounded text, pause and stop cleanup")
 }
}
