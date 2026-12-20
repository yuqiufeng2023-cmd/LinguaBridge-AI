import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
@main struct Stage9BSmoke {
  static func main() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: folder) }
    let channel = RegionCaptureChannel(directory: folder)
    let config = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it")
    try channel.arm(config)
    precondition(channel.claim(config, now: 100))
    let url = channel.sessionDirectory(for: config.id).appendingPathComponent("latest.json")
    func frame(_ t: Double, _ text: String = "Ciao", state: RegionCaptureSnapshot.State = .running) -> RegionCaptureSnapshot {
      .init(id: config.id, time: t, state: state, text: text)
    }
    func reject(_ item: RegionCaptureSnapshot) {
      do { try channel.publish(item); preconditionFailure("unexpected write") } catch {}
    }
    for i in 0..<2000 {
      let t = 101 + Double(i)
      let value = frame(t, "cue \(i)")
      try channel.publish(value)
      try channel.publish(value)
      reject(frame(t, "conflict"))
      reject(frame(t - 0.25, "late"))
      precondition(channel.latest(for: config, now: t) == value)
    }
    let terminal = frame(2200, "", state: .stopped)
    try channel.publish(terminal); try channel.publish(terminal)
    reject(frame(2201)); reject(frame(2199))
    precondition(channel.latest(for: config, now: 2201) == terminal)
    // Malformed, huge, empty, nonregular and symlink mailboxes cannot be
    // read or replaced as if they were a legitimate earlier publication.
    for data in [Data(), Data("bad json".utf8), Data(repeating: 65, count: 32769)] {
      try data.write(to: url, options: .atomic)
      precondition(channel.latest(for: config, now: 2202) == nil)
      reject(frame(2202))
    }
    try fm.removeItem(at: url)
    let target = folder.appendingPathComponent("external.json")
    try JSONEncoder().encode(frame(2202)).write(to: target)
    try fm.createSymbolicLink(at: url, withDestinationURL: target)
    precondition(channel.latest(for: config, now: 2202) == nil)
    reject(frame(2202))
    try fm.removeItem(at: url)
    precondition(url.path.withCString { mkfifo($0, 0o600) } == 0)
    precondition(channel.latest(for: config, now: 2202) == nil)
    reject(frame(2202))
    try fm.removeItem(at: url)
    try fm.createDirectory(at: url, withIntermediateDirectories: false)
    precondition(channel.latest(for: config, now: 2202) == nil)
    reject(frame(2202))
    try channel.stop(ifMatching: config)
    precondition(channel.configurationIsAbsent && fm.fileExists(atPath: target.path))
    let next = RegionCaptureConfig(id: UUID(), armedAt: 2300, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it")
    try channel.arm(next)
    try channel.publish(frame(2301))
    precondition(channel.latest(for: next, now: 2301) == nil)
    try channel.stop()
    print("PASS Stage 9B: 2000 atomic replacements, 2000 duplicate writes, 4000 conflicting/late writes, terminal stickiness, malformed/oversize/empty/FIFO/directory/symlink rejection, generation isolation")
  }
}
