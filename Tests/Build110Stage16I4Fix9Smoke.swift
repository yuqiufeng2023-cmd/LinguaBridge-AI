import Foundation
@main struct Build110Stage16I4Fix9Smoke {
  @MainActor static func main() async throws {
    var count = 0
    func check(_ ok: Bool, _ why: String) { precondition(ok, why); count += 1 }
    let admission = OCRWorkAdmission()
    for _ in 0..<500 {
      let a = admission.reserve()!
      check(admission.reserve() == nil, "normal memory-heavy OCR is serial")
      admission.abandon(a, nativeCancel: true)
      let b = admission.reserve()!
      check(admission.lane(for: a) != admission.lane(for: b), "recovery cannot queue behind stuck OCR")
      admission.release(a)
      check(admission.lane(for: a) != nil, "cancel call still owns lane")
      admission.abandon(b, nativeCancel: true)
      check(admission.reserve() == nil, "both retired: hard cap")
      admission.nativeCancelFinished(a)
      let c = admission.reserve()!
      check(admission.lane(for: c) != admission.lane(for: b), "recovered lane reusable")
      admission.nativeCancelFinished(a); admission.release(a)
      check(admission.lane(for: c) != nil, "stale release isolated")
      admission.nativeCancelFinished(b)
      check(admission.lane(for: b) != nil, "native work still running")
      admission.release(b); admission.release(c)
    }
    let queues = (0..<2).map { DispatchQueue(label: "test.ocr.\($0)") }
    let first = admission.reserve()!, started = DispatchSemaphore(value: 0), unblock = DispatchSemaphore(value: 0), drained = DispatchSemaphore(value: 0)
    queues[admission.lane(for: first)!].async { started.signal(); unblock.wait(); admission.release(first); drained.signal() }
    check(started.wait(timeout: .now()+2) == .success, "primary lane running")
    admission.abandon(first)
    let second = admission.reserve()!, completed = DispatchSemaphore(value: 0)
    queues[admission.lane(for: second)!].async { admission.release(second); completed.signal() }
    check(completed.wait(timeout: .now()+2) == .success, "recovery lane completes while primary blocked")
    check(admission.lane(for: first) != nil, "blocked worker retained")
    unblock.signal(); check(drained.wait(timeout: .now()+2) == .success, "primary drained")
    check(admission.lane(for: first) == nil, "primary released only after work")
    let p = SpeechStallPolicy.self
    check(p.action(now: 19.9, progress: 0, lastSignal: 19, signalDuration: 4, continuous: true, recoveryUsed: false) == .none, "no premature intervention")
    check(p.action(now: 20, progress: 0, lastSignal: 20, signalDuration: 4, continuous: true, recoveryUsed: false) == .warn, "20s warn")
    check(p.action(now: 35, progress: 0, lastSignal: 35, signalDuration: 4, continuous: true, recoveryUsed: false) == .rotate, "one bounded automatic recovery")
    check(p.action(now: 35, progress: 0, lastSignal: 35, signalDuration: 4, continuous: true, recoveryUsed: true) == .stop, "second stall stops")
    check(p.action(now: 35, progress: 0, lastSignal: 35, signalDuration: 4, continuous: false, recoveryUsed: false) == .stop, "manual recording does not auto-submit")
    check(p.action(now: 50, progress: 0, lastSignal: 2, signalDuration: 4, continuous: true, recoveryUsed: false) == .warn, "quiet after old sound no auto cut")
    check(p.action(now: 50, progress: 0, lastSignal: nil, signalDuration: 4, continuous: true, recoveryUsed: false) == .none, "unknown audio not proof")
    check(p.action(now: 50, progress: 40, lastSignal: 49, signalDuration: 4, continuous: true, recoveryUsed: true) == .none, "new progress resets clock")
    check(p.action(now: 40, progress: 0, lastSignal: 40, signalDuration: 0.02, continuous: true, recoveryUsed: false) == .warn, "brief sound after quiet cannot trigger recovery")
    check(p.action(now: 40, progress: 0, lastSignal: 40, signalDuration: .nan, continuous: false, recoveryUsed: false) == .warn, "invalid signal duration cannot stop recording")
    let gate = MediaWorkerGate(); let root = gate.acquire()!
    var attempts = 0, auth = 0
    let result: Int = try await MediaSpeechRetry.run(onDevice: true, authorize: { auth += 1 }) {
      attempts += 1
      let child = gate.acquireChild(of: root)!
      defer { gate.release(child) }
      if attempts == 1 { throw MediaSpeechAttemptTimeout() }
      return 42
    }
    check(result == 42 && attempts == 2 && auth == 2, "local timeout retries once after native release")
    check(gate.canAcquireChild(of: root), "no lease leak after retry")
    attempts = 0
    do {
      let _: Int = try await MediaSpeechRetry.run(onDevice: false, authorize: {}) { attempts += 1; throw MediaSpeechAttemptTimeout() }
      preconditionFailure("cloud replay")
    } catch { check(attempts == 1 && error is MediaSpeechAttemptTimeout, "no automatic cloud replay") }
    attempts = 0; auth = 0
    do {
      let _: Int = try await MediaSpeechRetry.run(onDevice: true, authorize: { auth += 1; if auth == 2 { throw CancellationError() } }) { attempts += 1; throw MediaSpeechAttemptTimeout() }
      preconditionFailure("auth revoked")
    } catch { check(attempts == 1 && error is CancellationError, "authorization rechecked") }
    attempts = 0
    do {
      let _: Int = try await MediaSpeechRetry.run(onDevice: true, authorize: {}) { attempts += 1; throw MediaSpeechAttemptTimeout() }
      preconditionFailure("unbounded retry")
    } catch { check(attempts == 2 && error is MediaSpeechAttemptTimeout, "retry cap") }
    attempts = 0
    do {
      let _: Int = try await MediaSpeechRetry.run(onDevice: true, authorize: {}) { attempts += 1; throw AppError(message: "native still draining") }
      preconditionFailure("unsafe retry")
    } catch { check(attempts == 1, "unconfirmed termination is not retryable") }
    gate.release(root)
    print("PASS Fix9 \(count) assertions (bounded isolation, real dispatch lanes, speech recovery policy, local retry)")
  }
}
