import Foundation

private final class Counter: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  func increment() { lock.lock(); count += 1; lock.unlock() }
  var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}

@main struct Build110Stage16I4Fix11BSmoke {
  static func main() async throws {
    var count = 0
    func check(_ ok: Bool, _ label: String) throws {
      guard ok else { throw AppError(message: "FAIL: \(label)") }
      count += 1
    }
    let clock = ContinuousClock()
    let failure = NativeDeadlineReply<Int>(), errors = Counter()
    _ = failure.finish(.failure(AppError(message: "native failure")))
    do { _ = try await failure.wait(until: clock.now.advanced(by: .seconds(1)), message: "timeout", onAbandon: { errors.increment() }); throw AppError(message: "unexpected success") }
    catch { try check(error.localizedDescription == "native failure", "native error preserved") }
    try check(errors.value == 0, "completed native error is not abandonment")
    let success = NativeDeadlineReply<Int>(), completed = Counter()
    _ = success.finish(.success(42))
    let value = try await success.wait(until: clock.now.advanced(by: .seconds(1)), message: "timeout", onAbandon: { completed.increment() })
    try check(value == 42 && completed.value == 0, "success is not abandonment")
    let expired = NativeDeadlineReply<Int>(), late = Counter()
    _ = expired.finish(.success(3))
    do { _ = try await expired.wait(until: clock.now.advanced(by: .milliseconds(-1)), message: "expired", onAbandon: { late.increment() }); throw AppError(message: "unexpected success") }
    catch { try check(error.localizedDescription == "expired", "expired buffered result rejected") }
    try check(late.value == 0, "already completed native operation is not cancelled")
    for _ in 0..<20 {
      let reply = NativeDeadlineReply<Int>(), abandon = Counter()
      do { _ = try await reply.wait(until: clock.now.advanced(by: .milliseconds(2)), message: "timeout", onAbandon: { abandon.increment() }); throw AppError(message: "unexpected success") }
      catch { try check(error.localizedDescription == "timeout", "timeout returned") }
      try check(abandon.value == 1, "timeout abandonment called exactly once before waking caller")
      try check(!reply.finish(.success(9)), "late native success rejected")
    }
    for _ in 0..<100 {
      let reply = NativeDeadlineReply<Int>(), abandon = Counter()
      let waiting = Task { try await reply.wait(until: clock.now.advanced(by: .seconds(2)), message: "timeout", onAbandon: { abandon.increment() }) }
      waiting.cancel()
      do { _ = try await waiting.value; throw AppError(message: "unexpected success") }
      catch { try check(error is CancellationError, "cancelled task returns cancellation") }
      try check(abandon.value == 1, "cancel abandonment called once")
      try check(!reply.finish(.success(9)), "late callback after cancel rejected")
    }
    for _ in 0..<100 {
      let reply = NativeDeadlineReply<Int>(), abandon = Counter()
      let waiting = Task { try await reply.wait(until: clock.now.advanced(by: .seconds(2)), message: "timeout", onAbandon: { abandon.increment() }) }
      let native = Task.detached { reply.finish(.success(7)) }
      waiting.cancel()
      let won = await native.value
      do { _ = try await waiting.value } catch { try check(error is CancellationError, "racing cancel preserves cancellation") }
      try check(abandon.value == (won ? 0 : 1), "native completion and abandonment are mutually exclusive")
    }
    print("PASS Fix11B \(count) assertions (portable reply lifecycle)")
  }
}
