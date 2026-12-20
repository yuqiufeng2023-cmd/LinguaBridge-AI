import Foundation
@main struct Stage16E1Smoke {
  static func main() throws {
    var count = 0
    func check(_ condition: @autoclosure () -> Bool, line: UInt = #line) { precondition(condition(), line: line); count += 1 }
    let c = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it")
    check(RegionBroadcastAuthorizationLease(config: c, wall: 221, uptime: 1) == nil)
    check(RegionBroadcastAuthorizationLease(config: c, wall: 100, uptime: .nan) == nil)
    check(RegionBroadcastAuthorizationLease(config: c, wall: 99, uptime: 1) == nil)
    var lease = RegionBroadcastAuthorizationLease(config: c, wall: 100, uptime: 0)!
    for i in 1...86400 { check(lease.validate(wall: 100 + Double(i), uptime: Double(i), video: true)) }
    check(lease.validate(wall: 86620, uptime: 86520))
    check(!lease.validate(wall: 86620.01, uptime: 86520.01, video: true))
    check(lease.ended)
    check(!lease.validate(wall: 86500, uptime: 86400, video: true))
    lease = RegionBroadcastAuthorizationLease(config: c, wall: 100, uptime: 0)!
    check(lease.validate(wall: 150, uptime: 50))
    check(lease.validate(wall: 200, uptime: 100))
    check(!lease.validate(wall: 221, uptime: 121)) // validation is not renewal
    lease = RegionBroadcastAuthorizationLease(config: c, wall: 100, uptime: 10)!
    check(lease.validate(wall: 101, uptime: 11, video: true))
    check(!lease.validate(wall: 100, uptime: 12, video: true))
    lease = RegionBroadcastAuthorizationLease(config: c, wall: 100, uptime: 10)!
    check(!lease.validate(wall: 101, uptime: 9, video: true))
    lease = RegionBroadcastAuthorizationLease(config: c, wall: 100, uptime: 10)!
    check(!lease.validate(wall: .infinity, uptime: 11))
    lease = RegionBroadcastAuthorizationLease(config: c, wall: 100, uptime: 10)!
    check(!lease.validate(wall: 101, uptime: .nan))
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let channel = RegionCaptureChannel(directory: dir)
    try channel.arm(c); check(channel.claim(c, now: 100)); check(!channel.claim(c, now: 100))
    let seg = UUID()
    let old = RegionCaptureSnapshot(id: c.id, time: 101, state: .running, text: "Ciao", segmentID: seg)
    try channel.publish(old); check(channel.latest(for: c, now: 101) == old)
    check(channel.latest(for: c, now: 105.001) == nil)
    let terminal = RegionCaptureSnapshot(id: c.id, time: 222, state: .stopped, text: "", segmentID: seg)
    try channel.publish(terminal); check(channel.latest(for: c, now: 222) == terminal)
    do { try channel.publish(.init(id: c.id, time: 223, state: .running, text: "no", segmentID: seg)); preconditionFailure("terminal revived") } catch { count += 1 }
    try channel.stop(); check(channel.configurationIsAbsent); check(!FileManager.default.fileExists(atPath: channel.sessionDirectory(for: c.id).path))
    print("PASS Stage16E1: \(count) assertions (including 86400 continuous callback renewals)")
  }
}
