import Foundation

@main struct Stage8KSmoke {
  static func main() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: dir) }
    let channel = RegionCaptureChannel(directory: dir)
    let otherFile = dir.appendingPathComponent("unrelated.txt")
    try Data("keep".utf8).write(to: otherFile)
    func config(_ t: Double, diagnostic: Bool = false) -> RegionCaptureConfig {
      .init(id: UUID(), armedAt: t, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it", diagnosticsOnly: diagnostic ? true : nil)
    }
    let a = config(100)
    try channel.arm(a)
    precondition(!channel.claim(a, now: 99))
    precondition(!channel.claim(a, now: 221))
    precondition(channel.claim(a, now: 100))
    precondition(!channel.claim(a, now: 101)) // simulated extension restart
    do { try channel.arm(a); preconditionFailure("same generation rearmed") } catch {}
    let oldURL = channel.sessionDirectory(for: a.id).appendingPathComponent("latest.json")
    try channel.publish(.init(id: a.id, time: 101, state: .running, text: "old"))
    let b = config(102)
    try channel.arm(b)
    precondition(!fm.fileExists(atPath: oldURL.deletingLastPathComponent().path))
    precondition(!channel.claim(a, now: 102))
    precondition(channel.claim(b, now: 102))
    let current = RegionCaptureSnapshot(id: b.id, time: 103, state: .running, text: "new")
    try channel.publish(current)
    // Simulate old writer reaching atomic rename after host revokes A.
    do { try JSONEncoder().encode(current).write(to: oldURL, options: .atomic); preconditionFailure("old writer resurrected directory") } catch {}
    try channel.publish(.init(id: a.id, time: 103, state: .running, text: "late"))
    try JSONEncoder().encode(RegionCaptureSnapshot(id: b.id, time: 103, state: .running, text: "legacy must be ignored")).write(to: dir.appendingPathComponent("region-latest.json"), options: .atomic)
    precondition(channel.latest(for: b, now: 103) == current)
    try channel.stop(ifMatching: a)
    precondition(channel.config() == b)
    try channel.stop(ifMatching: b)
    precondition(channel.configurationIsAbsent && !channel.claim(b, now: 104))
    precondition(try! fm.contentsOfDirectory(atPath: dir.path).filter { $0 != RegionCaptureChannel.lockFilename } == ["unrelated.txt"])
    // Concurrent claim attempts must have exactly one winner.
    for i in 0..<100 {
      let c = config(Double(200+i), diagnostic: i.isMultiple(of: 2))
      try channel.arm(c)
      let lock = NSLock(); var wins = 0
      DispatchQueue.concurrentPerform(iterations: 16) { _ in
        if channel.claim(c, now: c.armedAt) { lock.lock(); wins += 1; lock.unlock() }
      }
      precondition(wins == 1)
      try channel.stop(ifMatching: c)
      precondition(try! fm.contentsOfDirectory(atPath: dir.path).filter { $0 != RegionCaptureChannel.lockFilename } == ["unrelated.txt"])
    }
    // Corrupt orphan configuration is removable; obsolete mailbox ignored.
    try Data("broken".utf8).write(to: dir.appendingPathComponent("region-config.json"))
    let orphan = channel.sessionDirectory(for: UUID())
    try fm.createDirectory(at: orphan, withIntermediateDirectories: false)
    try channel.stop()
    precondition(channel.configurationIsAbsent && !fm.fileExists(atPath: orphan.path))
    precondition(fm.fileExists(atPath: otherFile.path))
    print("PASS Stage 8K: exclusive claims (1600 attempts), restart denial, isolated mailboxes, revoked late write, legacy cleanup, corrupt orphan cleanup, unrelated file preserved")
  }
}
