import Foundation

private final class ReplyBox: @unchecked Sendable {
  private let lock = NSLock()
  private var callback: (@Sendable (Bool) -> Void)?
  func set(_ value: @escaping @Sendable (Bool) -> Void) { lock.lock(); callback = value; lock.unlock() }
  func get() -> (@Sendable (Bool) -> Void)? { lock.lock(); defer { lock.unlock() }; return callback }
}

@main struct Build110Stage16I4Fix6Smoke {
  @MainActor static func main() async throws {
    var count = 0
    func check(_ ok: Bool, _ label: String) { precondition(ok, label); count += 1 }
    let clock = ContinuousClock()
    let immediate = NativeDeadlineReply<Int>()
    check(immediate.finish(.success(42)), "early callback accepted")
    check(!immediate.finish(.success(99)), "duplicate callback rejected")
    let immediateValue = try await immediate.wait(until: clock.now.advanced(by: .seconds(1)), message: "timeout")
    check(immediateValue == 42, "first callback wins")
    let delayed = NativeDeadlineReply<Int>()
    let delayedWorker = Task.detached { try await Task.sleep(for: .milliseconds(5)); delayed.finish(.success(12)) }
    let delayedValue = try await delayed.wait(until: clock.now.advanced(by: .seconds(1)), message: "timeout")
    check(delayedValue == 12, "asynchronous callback")
    _ = try await delayedWorker.value
    let stalled = NativeDeadlineReply<Int>()
    let start = clock.now
    do {
      _ = try await stalled.wait(until: start.advanced(by: .milliseconds(30)), message: "timeout")
      preconditionFailure("stalled callback returned success")
    } catch { check(error.localizedDescription == "timeout", "deadline surfaced") }
    check(start.duration(to: clock.now) < .seconds(2), "wait bounded")
    check(!stalled.finish(.success(77)), "late callback rejected")
    let cancelled = NativeDeadlineReply<Int>()
    let waiting = Task { try await cancelled.wait(until: clock.now.advanced(by: .seconds(30)), message: "timeout") }
    await Task.yield(); waiting.cancel()
    do { _ = try await waiting.value; preconditionFailure("cancel success") }
    catch { check(error is CancellationError, "cancel promptly") }
    check(!cancelled.finish(.success(1)), "callback after cancellation ignored")
    let expired = NativeDeadlineReply<Int>()
    expired.finish(.success(3))
    do { _ = try await expired.wait(until: clock.now.advanced(by: .milliseconds(-1)), message: "expired"); preconditionFailure("expired success") }
    catch { check(error.localizedDescription == "expired", "expired buffered result rejected") }
    for _ in 0..<100 {
      let reply = NativeDeadlineReply<Int>()
      let winners = await withTaskGroup(of: Bool.self, returning: Int.self) { group in
        for i in 0..<8 { group.addTask { reply.finish(.success(i)) } }
        var result = 0; for await won in group { if won { result += 1 } }; return result
      }
      check(winners == 1, "exactly one racing callback")
      let value = try await reply.wait(until: clock.now.advanced(by: .seconds(1)), message: "timeout")
      check((0..<8).contains(value), "valid winning result")
    }
    let permission = ReplyBox()
    let old = Task { try await NativePermissionDecision.request(timeout: .milliseconds(20)) { permission.set($0) } }
    do { _ = try await old.value; preconditionFailure("permission success") }
    catch { check(error.localizedDescription.contains("超时"), "missing permission callback returns") }
    permission.get()?(true)
    let denied = try await NativePermissionDecision.request { $0(false) }
    check(!denied, "permission denial preserved")
    let granted = try await NativePermissionDecision.request { $0(true); $0(false) }
    check(granted, "duplicate permission callback ignored")
    let pending = ReplyBox()
    let cancelPermission = Task { try await NativePermissionDecision.request { pending.set($0) } }
    while pending.get() == nil { await Task.yield() }
    cancelPermission.cancel()
    do { _ = try await cancelPermission.value; preconditionFailure("cancel permission success") }
    catch { check(error is CancellationError, "permission cancellation") }
    pending.get()?(true)
    // Native gate must outlive the waiting UI, including its scratch file.
    let gate = MediaWorkerGate(); let root = gate.acquire()!
    let child = gate.acquireChild(of: root)!
    check(!gate.canAcquireChild(of: root), "second recognition blocked")
    let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: parent) }
    var scratch: MediaRecognitionScratch? = try MediaRecognitionScratch.make(in: parent)
    let url = scratch!.url; try Data([1]).write(to: url)
    var terminal = false, cleaned = false
    let retirement = Task { @MainActor [lease = scratch!] in
      defer { gate.release(child); cleaned = true; withExtendedLifetime(lease) {} }
      await MediaNativeDrain.waitUntilTerminal(isTerminal: { terminal }, pause: { await Task.yield() })
    }
    scratch = nil; gate.release(root)
    for _ in 0..<20 {
      await Task.yield()
      check(gate.acquire() == nil, "UI exit does not release native ownership")
      check(FileManager.default.fileExists(atPath: url.path), "scratch retained during drain")
    }
    terminal = true; await retirement.value
    check(cleaned && !gate.isBusy, "native terminal releases token")
    check(!FileManager.default.fileExists(atPath: url.path), "scratch released after terminal")
    let fresh = gate.acquire()!; gate.release(child)
    check(gate.owns(fresh), "late retirement cannot release new owner"); gate.release(fresh)
    let admission = OCRWorkAdmission(); let first = admission.reserve()!; admission.abandon(first); let second = admission.reserve()!
    let ocr = NativeDeadlineReply<Int>()
    do { _ = try await ocr.wait(until: clock.now.advanced(by: .milliseconds(10)), message: "OCR timeout"); preconditionFailure("OCR success") }
    catch { check(error.localizedDescription == "OCR timeout", "OCR caller can exit") }
    check(admission.reserve() == nil, "OCR timeout retains native slot")
    admission.release(first); check(!ocr.finish(.success(10)), "late OCR reply ignored")
    admission.abandon(second); let next = admission.reserve()!; admission.release(second); admission.release(next)
    print("PASS Fix6 \(count) assertions (portable callbacks and simulated native ownership)")
  }
}
