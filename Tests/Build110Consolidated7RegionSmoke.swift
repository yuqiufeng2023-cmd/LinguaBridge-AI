import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// Real host/peer processes contend for the same stable lock inode.
@main struct Consolidated7RegionSmoke {
  static func configuration(_ time: Double = 100) -> RegionCaptureConfig {
    .init(id: UUID(), armedAt: time, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it")
  }
  static func child(_ arguments: [String]) throws {
    let folder = URL(fileURLWithPath: arguments[2], isDirectory: true)
    let channel = RegionCaptureChannel(directory: folder)
    if arguments[1] == "hold" {
      let path = folder.appendingPathComponent(RegionCaptureChannel.lockFilename).path
      let fd = path.withCString { open($0, O_RDWR | O_CLOEXEC) }
      precondition(fd >= 0 && flock(fd, LOCK_EX) == 0)
      try Data().write(to: folder.appendingPathComponent("ready"))
      // Parent terminates the holder; kernel must release the advisory lock.
      Thread.sleep(forTimeInterval: arguments.count > 3 ? (Double(arguments[3]) ?? 30) : 30)
      _ = close(fd); return
    }
    let config = try JSONDecoder().decode(RegionCaptureConfig.self, from: Data(contentsOf: folder.appendingPathComponent(arguments[3])))
    switch arguments[1] {
    case "arm":
      do { try channel.arm(config, requireAbsent: true) } catch { exit(10) }
    case "stop": try channel.stop(ifMatching: config)
    case "publish":
      for i in 0..<80 {
        try? channel.publish(.init(id: config.id, time: 101 + Double(i)/100, state: .running, text: "old"))
      }
    default: preconditionFailure("bad command")
    }
  }
  static func spawn(_ args: [String]) throws -> Process {
    let p = Process(); p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]); p.arguments = args
    try p.run(); return p
  }
  // P2-E: bounded frame gate, broadcast lifecycle sync, crop presets and
  // the formal four-state caption status. Pure-logic assertions only; real
  // PiP/broadcast behaviour still needs device verification.
  static func p2eAssertions() throws {
    // RegionFrameGate: capacity bound, drop-oldest, counting, FIFO order.
    var gate = RegionFrameGate<RegionFrameMeta>(capacity: 2)
    precondition(gate.capacity == 2 && gate.isEmpty && gate.droppedCount == 0)
    let f1 = RegionFrameMeta(sequence: 1, timestamp: 100, pts: 1)
    let f2 = RegionFrameMeta(sequence: 2, timestamp: 101, pts: 2)
    let f3 = RegionFrameMeta(sequence: 3, timestamp: 102, pts: 3)
    let f4 = RegionFrameMeta(sequence: 4, timestamp: 103, pts: 4)
    precondition(gate.offer(f1) == .accepted && gate.offer(f2) == .accepted)
    precondition(gate.count == 2 && gate.peek == f1)
    precondition(gate.offer(f3) == .acceptedDroppingOldest(f1))
    precondition(gate.droppedCount == 1 && gate.count == 2 && gate.peek == f2)
    precondition(gate.next() == f2 && gate.next() == f3 && gate.next() == nil)
    precondition(gate.isEmpty && gate.droppedCount == 1)
    // nextNewest drains superseded frames and counts them as drops.
    _ = gate.offer(f1); _ = gate.offer(f2)
    precondition(gate.nextNewest() == f2 && gate.droppedCount == 2 && gate.isEmpty)
    precondition(gate.nextNewest() == nil)
    // clear() discards frames but keeps droppedCount readable; reset zeroes.
    _ = gate.offer(f3); _ = gate.offer(f4); _ = gate.offer(f1)
    precondition(gate.droppedCount == 3)
    gate.clear()
    precondition(gate.isEmpty && gate.droppedCount == 3)
    gate.reset()
    precondition(gate.isEmpty && gate.droppedCount == 0)
    // Capacity is clamped to at least 1; default capacity is 2.
    var single = RegionFrameGate<Int>(capacity: 0)
    precondition(single.capacity == 1)
    _ = single.offer(10)
    precondition(single.offer(11) == .acceptedDroppingOldest(10) && single.next() == 11)
    precondition(RegionFrameGate<Int>().capacity == 2)

    // Broadcast lifecycle transitions.
    precondition(RegionBroadcastTransition.isLegal(from: nil, to: .running))
    precondition(RegionBroadcastTransition.isLegal(from: nil, to: .finished))
    precondition(!RegionBroadcastTransition.isLegal(from: nil, to: .paused))
    precondition(RegionBroadcastTransition.isLegal(from: .running, to: .paused))
    precondition(RegionBroadcastTransition.isLegal(from: .paused, to: .running))
    precondition(RegionBroadcastTransition.isLegal(from: .running, to: .finished))
    precondition(RegionBroadcastTransition.isLegal(from: .paused, to: .finished))
    precondition(RegionBroadcastTransition.isLegal(from: .running, to: .running))
    precondition(RegionBroadcastTransition.isLegal(from: .finished, to: .finished))
    precondition(!RegionBroadcastTransition.isLegal(from: .finished, to: .running))
    precondition(!RegionBroadcastTransition.isLegal(from: .finished, to: .paused))
    precondition(RegionBroadcastState.from(snapshotState: .paused) == .paused)
    precondition(RegionBroadcastState.from(snapshotState: .stopped) == .finished)
    precondition(RegionBroadcastState.from(snapshotState: .running) == .running)
    precondition(RegionBroadcastState.from(snapshotState: .unavailable) == .running)

    // Tracker: started -> paused -> resumed -> finished, stale/illegal rejected.
    var tracker = RegionBroadcastStateTracker()
    let session = UUID()
    func status(_ state: RegionBroadcastState, _ time: Double, id: UUID = session) -> RegionBroadcastStatus {
      .init(sessionID: id, state: state, time: time)
    }
    precondition(tracker.apply(status(.paused, 100)) == .none && tracker.state == nil)
    precondition(tracker.apply(status(.running, 100)) == .started)
    precondition(tracker.apply(status(.running, 100)) == .none) // identical republish
    precondition(tracker.apply(status(.paused, 101)) == .paused)
    precondition(tracker.apply(status(.running, 100.5)) == .none) // stale time
    precondition(tracker.apply(status(.running, 102)) == .resumed)
    precondition(tracker.apply(status(.running, 103, id: UUID())) == .none) // other session
    precondition(tracker.apply(status(.finished, 104)) == .finished)
    precondition(tracker.apply(status(.running, 105)) == .none) // finished cannot resume
    precondition(tracker.state == .finished)
    tracker.reset()
    precondition(tracker.state == nil && tracker.apply(status(.running, 200)) == .started)

    // Channel roundtrip: legal writes land, illegal/stale writes are refused.
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: folder) }
    let channel = RegionCaptureChannel(directory: folder)
    let config = configuration(500)
    try channel.arm(config, requireAbsent: true)
    precondition(channel.broadcastStatus(for: config) == nil)
    let pausedFirst = try channel.publishBroadcastStatus(.init(sessionID: config.id, state: .paused, time: 501), for: config)
    precondition(!pausedFirst)
    let runningWrite = try channel.publishBroadcastStatus(.init(sessionID: config.id, state: .running, time: 501), for: config)
    precondition(runningWrite)
    let pausedWrite = try channel.publishBroadcastStatus(.init(sessionID: config.id, state: .paused, time: 502), for: config)
    precondition(pausedWrite)
    precondition(channel.broadcastStatus(for: config)?.state == .paused)
    let staleWrite = try channel.publishBroadcastStatus(.init(sessionID: config.id, state: .running, time: 501.5), for: config)
    precondition(!staleWrite)
    let resumedWrite = try channel.publishBroadcastStatus(.init(sessionID: config.id, state: .running, time: 503), for: config)
    precondition(resumedWrite)
    let finishedWrite = try channel.publishBroadcastStatus(.init(sessionID: config.id, state: .finished, time: 504), for: config)
    precondition(finishedWrite)
    let reviveWrite = try channel.publishBroadcastStatus(.init(sessionID: config.id, state: .running, time: 505), for: config)
    precondition(!reviveWrite)
    precondition(channel.broadcastStatus(for: config)?.state == .finished)
    precondition(channel.broadcastStatus(for: configuration(500)) == nil)
    try channel.stop(ifMatching: config)
    precondition(channel.broadcastStatus(for: config) == nil)

    // Crop presets: fullscreen is the unit square, halves partition it
    // without overlap, everything is clamped into 0...1 and distinct.
    let full = RegionCropPreset.presetRect(.fullScreen)
    precondition(full == CGRect(x: 0, y: 0, width: 1, height: 1))
    let top = RegionCropPreset.presetRect(.topHalf)
    let bottom = RegionCropPreset.presetRect(.bottomHalf)
    precondition(top.maxY == bottom.minY && top.intersection(bottom).height == 0)
    precondition(top.height + bottom.height == 1)
    let rects = RegionCropPreset.allCases.map { RegionCropPreset.presetRect($0) }
    for rect in rects {
      precondition(rect.minX >= 0 && rect.minY >= 0 && rect.maxX <= 1 && rect.maxY <= 1)
      precondition(rect.width > 0 && rect.height > 0)
    }
    precondition(Set(rects.map { "\($0.minX),\($0.minY),\($0.width),\($0.height)" }).count == rects.count)
    let subtitle = RegionCropPreset.presetRect(.bottomSubtitle)
    precondition(subtitle.minY >= 0.5 && subtitle.maxY <= 1 && subtitle.width == 0.90)
    let clampedWide = RegionCropPreset.clamped(CGRect(x: -0.5, y: 0.2, width: 2, height: 2))
    precondition(clampedWide.minX == 0 && abs(clampedWide.minY - 0.2) < 1e-9 && clampedWide.maxX == 1 && clampedWide.maxY == 1)
    precondition(RegionCropPreset.clamped(CGRect(x: Double.nan, y: 0, width: 0.5, height: 0.5)) == CGRect(x: 0, y: 0, width: 0.5, height: 0.5))
    precondition(RegionCropPreset.fullScreen.label == "全屏")

    // Four-state caption status mapping.
    precondition(RegionCrossAppCaptionState.derive(active: false, playing: true, sessionExists: false, ended: false, broadcast: nil) == .notStarted)
    precondition(RegionCrossAppCaptionState.derive(active: true, playing: true, sessionExists: true, ended: false, broadcast: .running) == .running)
    precondition(RegionCrossAppCaptionState.derive(active: false, playing: true, sessionExists: true, ended: false, broadcast: .running) == .running)
    precondition(RegionCrossAppCaptionState.derive(active: true, playing: false, sessionExists: true, ended: false, broadcast: .running) == .paused)
    precondition(RegionCrossAppCaptionState.derive(active: true, playing: true, sessionExists: true, ended: false, broadcast: .paused) == .paused)
    precondition(RegionCrossAppCaptionState.derive(active: false, playing: true, sessionExists: false, ended: false, broadcast: .finished) == .ended)
    precondition(RegionCrossAppCaptionState.derive(active: false, playing: true, sessionExists: false, ended: true, broadcast: nil) == .ended)
    precondition(RegionCrossAppCaptionState.notStarted.label == "未启动")
    precondition(RegionCrossAppCaptionState.running.label == "运行中")
    precondition(RegionCrossAppCaptionState.paused.label == "已暂停")
    precondition(RegionCrossAppCaptionState.ended.label == "已结束")
    print("PASS P2-E: frame gate, broadcast lifecycle, crop presets, caption states")
  }
  static func main() throws {
    if CommandLine.arguments.count > 1 { try child(CommandLine.arguments); return }
    try p2eAssertions()
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: folder) }
    let channel = RegionCaptureChannel(directory: folder)
    precondition(RegionCaptureChannel.sharedContainer(configured: nil, lookup: { $0 == RegionCaptureChannel.defaultGroup ? folder : nil }) == folder)
    for group in ["", "$(REGION_CAPTURE_GROUP)", "group.", "group.bad space", "other.group"] {
      precondition(RegionCaptureChannel.sharedContainer(configured: group, lookup: { _ in folder }) == nil)
    }
    precondition(RegionCaptureChannel.sharedContainer(configured: "group.example.valid", lookup: { _ in nil }) == nil)
    precondition(RegionCaptureChannel.sharedContainer(configured: "group.example.valid", lookup: { _ in folder.appendingPathComponent("missing") }) == nil)
    // Distinct processes race to arm. Only one may win.
    for _ in 0..<12 {
      let a = configuration(), b = configuration()
      try JSONEncoder().encode(a).write(to: folder.appendingPathComponent("a"))
      try JSONEncoder().encode(b).write(to: folder.appendingPathComponent("b"))
      let p = try spawn(["arm",folder.path,"a"]), q = try spawn(["arm",folder.path,"b"])
      p.waitUntilExit(); q.waitUntilExit()
      precondition([p.terminationStatus,q.terminationStatus].sorted() == [0,10])
      let old = p.terminationStatus == 0 ? a : b
      precondition(channel.config() == old && channel.claim(old, now: 100))
      precondition(!fm.fileExists(atPath: channel.sessionDirectory(for: old.id).appendingPathComponent("configuration.pending").path))
      let rootConfig = folder.appendingPathComponent("region-config-v2.json")
      let publishedConfig = try JSONDecoder().decode(RegionCaptureConfig.self, from: Data(contentsOf: rootConfig))
      precondition(publishedConfig == old)
      let oldName = p.terminationStatus == 0 ? "a" : "b"
      let publisher = try spawn(["publish",folder.path,oldName])
      let stopper = try spawn(["stop",folder.path,oldName])
      let replacement = configuration(200)
      try channel.arm(replacement)
      publisher.waitUntilExit(); stopper.waitUntilExit()
      precondition(publisher.terminationStatus == 0 && stopper.terminationStatus == 0)
      precondition(channel.config() == replacement && channel.latest(for: replacement, now: 200) == nil)
      precondition(!fm.fileExists(atPath: channel.sessionDirectory(for: old.id).path))
      let fresh = RegionCaptureSnapshot(id: replacement.id, time: 200, state: .running, text: "new")
      let written = try channel.publishResult(fresh), repeated = try channel.publishResult(fresh)
      precondition(written && repeated) // identical accepted idempotently
      for invalid in [
        RegionCaptureSnapshot(id: old.id, time: 201, state: .running, text: "stale"),
        .init(id: replacement.id, time: 199, state: .running, text: "before arm"),
        .init(id: replacement.id, time: 201, state: .paused, text: "invalid"),
        .init(id: replacement.id, time: 201, state: .running,
          text: String(repeating: "x", count: RegionCaptureSnapshot.maxTextBytes + 1))
      ] {
        let rejected = try channel.publishResult(invalid)
        precondition(!rejected)
      }
      precondition(channel.latest(for: replacement, now: 200) == fresh)
      try channel.publishTerminal(for: replacement, time: 199, segmentID: nil)
      let terminal = channel.latest(for: replacement, now: 200)
      precondition(terminal?.state == .stopped && terminal?.text == "")
      try channel.publishTerminal(for: replacement, time: 201, segmentID: nil)
      precondition(channel.latest(for: replacement, now: 200) == terminal)
      do { try channel.publish(.init(id: replacement.id, time: 201, state: .running, text: "revived")); preconditionFailure("revived") } catch {}
      try channel.stop(ifMatching: replacement)
      precondition(channel.configurationIsAbsent)
    }
    let contended = configuration(300)
    try channel.arm(contended)
    precondition(channel.claimResult(contended, now: 299) == .invalid)
    precondition(channel.claimResult(contended, now: 300) == .claimed)
    precondition(channel.claimResult(contended, now: 300) == .alreadyClaimed)
    let holder = try spawn(["hold",folder.path])
    defer { if holder.isRunning { holder.terminate(); holder.waitUntilExit() } }
    let ready = folder.appendingPathComponent("ready")
    let deadline = ProcessInfo.processInfo.systemUptime + 5
    while !fm.fileExists(atPath: ready.path) && ProcessInfo.processInfo.systemUptime < deadline { Thread.sleep(forTimeInterval: 0.01) }
    precondition(fm.fileExists(atPath: ready.path))
    precondition(!channel.configurationIsAbsent) // contention cannot authorize PiP
    precondition(channel.claimResult(contended, now: 300) == .timedOut)
    let digest = String(repeating: "a", count: 64) // portable synthetic digest
    let lease = RegionFeedbackLease(sessionID: contended.id, rendererID: UUID(), created: 300, digest: digest)
    do { try channel.publishFeedback(lease, for: contended); preconditionFailure("feedback bypassed process lock") }
    catch RegionMailboxLockError.timedOut {}
    precondition(!channel.feedbackMatches(digest: digest, for: contended, uptime: 300))
    do { try channel.arm(configuration(), requireAbsent: true); preconditionFailure("bypassed process lock") }
    catch RegionMailboxLockError.timedOut {}
    // Real process contention: transient lock timeout is distinguishable from
    // damage, drops an unpublished frame and never overwrites the mailbox.
    var contention = RegionMailboxContentionBudget()
    do {
      _ = try channel.publishResult(.init(id: contended.id, time: 300, state: .running, text: "blocked"))
      preconditionFailure("publish bypassed lock")
    } catch RegionMailboxLockError.timedOut {
      precondition(!contention.shouldStop(at: 100))
    }
    precondition(channel.latest(for: contended, now: 300) == nil)
    holder.terminate(); holder.waitUntilExit()
    try channel.publish(.init(id: contended.id, time: 301, state: .running, text: "recovered"))
    contention.reset()
    try channel.publishFeedback(lease, for: contended)
    precondition(channel.feedbackMatches(digest: digest, for: contended, uptime: 300))
    precondition(channel.latest(for: contended, now: 301)?.text == "recovered")
    precondition(!contention.shouldStop(at: 200))
    precondition(!contention.shouldStop(at: 201.99))
    precondition(contention.shouldStop(at: 202))
    contention.reset()
    for _ in 0..<7 { precondition(!contention.shouldStop(at: 300)) }
    precondition(contention.shouldStop(at: 300))
    contention.reset()
    precondition(!contention.shouldStop(at: 400))
    precondition(!contention.shouldStop(at: 410)) // isolated timeout must not kill
    precondition(!contention.shouldStop(at: 411))
    precondition(contention.shouldStop(at: 412))
    contention.reset()
    precondition(contention.shouldStop(at: .nan))
    var retry = RegionPausedPublicationRetry()
    precondition(!retry.pending && !retry.isDue(at: 100))
    retry.deferRetry(at: 100)
    precondition(retry.pending && !retry.isDue(at: 100.49) && retry.isDue(at: 100.5))
    retry.deferRetry(at: 100.5)
    precondition(!retry.isDue(at: 100.99) && retry.isDue(at: 101))
    retry.clear()
    precondition(!retry.pending && !retry.isDue(at: 200))
    // Give terminal publication an extended, bounded opportunity to acquire
    // the same real cross-process lock; never override generation checks.
    try fm.removeItem(at: ready)
    let shortHolder = try spawn(["hold",folder.path,"0.35"])
    defer { if shortHolder.isRunning { shortHolder.terminate(); shortHolder.waitUntilExit() } }
    let shortDeadline = ProcessInfo.processInfo.systemUptime + 5
    while !fm.fileExists(atPath: ready.path) && ProcessInfo.processInfo.systemUptime < shortDeadline { Thread.sleep(forTimeInterval: 0.01) }
    precondition(fm.fileExists(atPath: ready.path))
    try channel.publishTerminal(for: contended, time: 302, segmentID: nil, lockWait: 1.0)
    shortHolder.waitUntilExit()
    let stopped = channel.latest(for: contended, now: 302)
    try channel.publishTerminal(for: contended, time: 303, segmentID: nil)
    precondition(stopped?.state == .stopped && channel.latest(for: contended, now: 303) == stopped)
    try channel.stop(ifMatching: contended)
    precondition(channel.configurationIsAbsent)
    try channel.arm(configuration(), requireAbsent: true); try channel.stop()
    let lockURL = folder.appendingPathComponent(RegionCaptureChannel.lockFilename)
    let invalidClaim = configuration(400)
    try channel.arm(invalidClaim)
    let badClaim = channel.sessionDirectory(for: invalidClaim.id).appendingPathComponent("claimed")
    try Data().write(to: badClaim)
    precondition(channel.claimResult(invalidClaim, now: 400) == .failed)
    try fm.removeItem(at: badClaim)
    try fm.createSymbolicLink(at: badClaim, withDestinationURL: folder)
    precondition(channel.claimResult(invalidClaim, now: 400) == .failed)
    try channel.stop()
    try fm.removeItem(at: lockURL); try fm.createSymbolicLink(at: lockURL, withDestinationURL: ready)
    precondition(!channel.configurationIsAbsent)
    precondition(channel.claimResult(invalidClaim, now: 400) == .failed)
    do { try channel.arm(configuration()); preconditionFailure("followed symlink") }
    catch RegionMailboxLockError.timedOut { preconditionFailure("unsafe lock must not be classified as contention") }
    catch {}
    try fm.removeItem(at: lockURL)
    // Gate invalidates a frame before lifecycle runs; no queued frames or reentry.
    let gate = RegionBroadcastCallbackGate()
    let entered = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
    let transition = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
      _ = gate.frame {
        entered.signal()
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while gate.frameIsCurrent && ProcessInfo.processInfo.systemUptime < deadline { Thread.sleep(forTimeInterval: 0.001) }
        precondition(!gate.frameIsCurrent)
        done.signal()
      }
    }
    precondition(entered.wait(timeout: .now()+5) == .success)
    DispatchQueue.global().async { _ = gate.lifecycle { transition.signal() } }
    precondition(done.wait(timeout: .now()+5) == .success)
    precondition(transition.wait(timeout: .now()+5) == .success)
    // Hold a real admitted frame, then register lifecycle callbacks in a
    // deterministic sequence. Queue arrival cannot overtake registration.
    let orderedGate = RegionBroadcastCallbackGate()
    let order = OrderMonitor()
    let started = DispatchSemaphore(value: 0), releaseFrame = DispatchSemaphore(value: 0)
    let finished = DispatchGroup()
    finished.enter()
    DispatchQueue.global().async {
      defer { finished.leave() }
      _ = orderedGate.frame {
        started.signal()
        precondition(releaseFrame.wait(timeout: .now()+5) == .success)
        precondition(!orderedGate.frameIsCurrent)
      }
    }
    precondition(started.wait(timeout: .now()+5) == .success)
    for i in 0..<4 {
      finished.enter()
      DispatchQueue.global().async {
        defer { finished.leave() }
        orderedGate.lifecycle { order.append(i) }
      }
      let deadline = ProcessInfo.processInfo.systemUptime + 5
      while orderedGate.pendingLifecycleCount != i+1 && ProcessInfo.processInfo.systemUptime < deadline {
        Thread.sleep(forTimeInterval: 0.001)
      }
      precondition(orderedGate.pendingLifecycleCount == i+1)
    }
    let rejectedFrame = orderedGate.frame { true }
    precondition(rejectedFrame == nil)
    releaseFrame.signal()
    precondition(finished.wait(timeout: .now()+5) == .success)
    precondition(order.values == [0,1,2,3])
    let recoveredFrame = orderedGate.frame { true }
    precondition(orderedGate.pendingLifecycleCount == 0 && recoveredFrame == true)
    // Execute hundreds of mutually exclusive frame/lifecycle bodies. A separate
    // lock tracks concurrent entry without masking a failure in the gate.
    let monitor = EntryMonitor()
    DispatchQueue.concurrentPerform(iterations: 500) { i in
      if i.isMultiple(of: 3) { gate.lifecycle { monitor.visit() } }
      else { _ = gate.frame { monitor.visit() } }
    }
    precondition(monitor.visits >= 167)
    print("PASS C7: shared-container negative paths, 12 dual-process arm/stop/publish races, lock timeout and process-death release, lock symlink denial, terminal idempotence, 500 callback contenders")
  }
}
private final class EntryMonitor: @unchecked Sendable {
  private let lock = NSLock(); private var inside = 0; private(set) var visits = 0
  func visit() {
    lock.lock(); inside += 1; precondition(inside == 1); visits += 1; lock.unlock()
    Thread.sleep(forTimeInterval: 0.0001)
    lock.lock(); inside -= 1; lock.unlock()
  }
}


private final class OrderMonitor: @unchecked Sendable {
  private let lock = NSLock()
  private var stored: [Int] = []
  func append(_ value: Int) { lock.lock(); defer { lock.unlock() }; stored.append(value) }
  var values: [Int] { lock.lock(); defer { lock.unlock() }; return stored }
}
