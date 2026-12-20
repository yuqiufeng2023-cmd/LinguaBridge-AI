import Foundation

@main struct Stage8LSmoke {
  static func main() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: dir) }
    let channel = RegionCaptureChannel(directory: dir)
    let legacy = dir.appendingPathComponent("region-config.json")
    let current = dir.appendingPathComponent("region-config-v2.json")
    let legacyMailbox = dir.appendingPathComponent("region-latest.json")
    let a = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it")
    let b = RegionCaptureConfig(id: UUID(), armedAt: 101, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it")
    try JSONEncoder().encode(a).write(to: legacy)
    try Data("old".utf8).write(to: legacyMailbox)
    precondition(channel.config() == nil && !channel.configurationIsAbsent)
    precondition(!channel.claim(a, now: 100))
    try channel.arm(b)
    precondition(!fm.fileExists(atPath: legacy.path) && !fm.fileExists(atPath: legacyMailbox.path))
    precondition(fm.fileExists(atPath: current.path) && channel.config() == b)
    precondition(channel.claim(b, now: 101))
    let snapshot = RegionCaptureSnapshot(id: b.id, time: 102, state: .running, text: "ciao")
    try channel.publish(snapshot)
    precondition(channel.latest(for: b, now: 102) == snapshot)
    // Mixed-generation conflict must deny access, including PiP eligibility.
    try JSONEncoder().encode(a).write(to: legacy)
    precondition(channel.config() == nil && channel.latest(for: b, now: 102) == nil)
    precondition(!channel.configurationIsAbsent)
    try channel.stop(ifMatching: b) // no ownership proof: must not delete either config
    precondition(fm.fileExists(atPath: current.path) && fm.fileExists(atPath: legacy.path))
    try channel.stop() // explicit orphan cleanup
    precondition(channel.configurationIsAbsent)
    precondition(try! fm.contentsOfDirectory(atPath: dir.path).filter { $0 != RegionCaptureChannel.lockFilename }.isEmpty)
    try Data("corrupt".utf8).write(to: current)
    precondition(channel.config() == nil && !channel.configurationIsAbsent)
    try channel.stop()
    precondition(channel.configurationIsAbsent)
    print("PASS Stage 8L: legacy migration, incompatible filename isolation, mixed-generation fail-closed read, explicit orphan cleanup, corrupt v2 cleanup")
  }
}
