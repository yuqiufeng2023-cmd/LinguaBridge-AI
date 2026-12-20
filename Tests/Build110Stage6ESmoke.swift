import Foundation
@main struct Stage6ESmoke {
  static func main() throws {
    for value in ["LBPIP6E", "lbpip6e", "LB PIP 6E", "L.B.P.I.P.6.E", "字幕\nLBPIP6E\n你好"] {
      precondition(RegionOverlayGuard.containsMarker(value), value)
    }
    for value in ["Ciao, mondo", "中文字幕", "LBPIP6", "LBPIP7E", "", String(repeating: "A", count: 4097)] {
      precondition(!RegionOverlayGuard.containsMarker(value), value)
    }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let channel = RegionCaptureChannel(directory: dir)
    let config = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it-IT")
    try channel.arm(config)
    var consumer = RegionCaptureConsumer()
    func feed(_ text: String, _ time: Double) throws -> RegionCaptureSnapshot {
      try channel.publish(.init(id: config.id, time: time, state: .running, text: text))
      return channel.latest(for: config, now: time)!
    }
    for i in 0..<1000 {
      let sample = try feed("LB PIP 6E\n你好", Double(100+i))
      precondition(sample.state == .overlayDetected && sample.text.isEmpty)
      consumer.observe(text: nil, time: nil)
      precondition(consumer.nextRequest() == nil)
    }
    let a = try feed("Ciao", 1100); let b = try feed("Ciao", 1101)
    consumer.observe(text: a.text, time: a.time); consumer.observe(text: b.text, time: b.time)
    let old = consumer.nextRequest()!
    let overlay = try feed("LBPIP6E\n你好", 1102); precondition(overlay.state == .overlayDetected)
    consumer.observe(text: nil, time: nil)
    precondition(!consumer.finish(old, output: "你好") && consumer.gate.translation.isEmpty)
    let legacy = RegionCaptureSnapshot(id: config.id, time: 1103, state: .running, text: "lbpip6e\nlegacy")
    try JSONEncoder().encode(legacy).write(to: channel.sessionDirectory(for: config.id).appendingPathComponent("latest.json"), options: .atomic)
    precondition(channel.latest(for: config, now: 1103)?.state == .overlayDetected)
    let normal = try feed("Buongiorno", 1104)
    precondition(normal.state == .running && normal.text == "Buongiorno")
    try channel.stop()
    precondition(channel.config() == nil && channel.latest(for: config, now: 1104) == nil)
    try channel.publish(.init(id: config.id, time: 1105, state: .running, text: "LBPIP6E"))
    precondition((try! FileManager.default.contentsOfDirectory(atPath: dir.path)).filter { $0 != RegionCaptureChannel.lockFilename }.isEmpty)
    print("PASS: marker variants, 1000 blocked overlay snapshots, normal OCR, late response rejection, raw mailbox marker defense, stop and late-write rejection")
  }
}
