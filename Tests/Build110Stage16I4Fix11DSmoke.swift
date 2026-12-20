import Foundation

@main @MainActor struct Build110Stage16I4Fix11DSmoke {
  static var checks = 0
  static func check(_ condition: Bool, _ why: String) { precondition(condition, why); checks += 1 }
  @MainActor final class Pending {
    var continuation: CheckedContinuation<Int, Never>?
    var ended = false
    func wait() async -> Int { await withCheckedContinuation { continuation = $0 } }
    func complete(_ value: Int) { continuation?.resume(returning: value); continuation = nil }
  }
  static func until(_ condition: @MainActor () -> Bool) async throws {
    let deadline = ContinuousClock().now.advanced(by: .seconds(3))
    while !condition() && ContinuousClock().now < deadline { try await Task.sleep(for: .milliseconds(5)) }
    check(condition(), "condition timeout")
  }
  static func main() async throws {
    let playback = NativeProviderWait.playbackMetadata, audio = MediaWorkerGate(), other = NativeProviderWait()
    let a = Pending(), b = Pending()
    let first = Task { @MainActor in try await playback.run(timeout: .seconds(20)) {
      let value = await a.wait(); a.ended = true; return value
    } }
    try await until { a.continuation != nil }
    let owner = audio.acquire(); check(owner != nil, "metadata must not own audio")
    do { _ = try await playback.run { 0 }; fatalError("two foreground jobs") } catch { checks += 1 }
    first.cancel()
    do { _ = try await first.value; fatalError("canceled result") } catch { check(error is CancellationError, "cancel") }
    check(!a.ended, "underlying task still running")
    let second = Task { @MainActor in try await playback.run(timeout: .milliseconds(250)) {
      let value = await b.wait(); b.ended = true; return value
    } }
    try await until { b.continuation != nil }
    let independent = try await other.run { 41 }; check(independent == 41, "other domain independent")
    do { _ = try await second.value; fatalError("timeout missing") } catch { check(error is AppError, "timeout") }
    check(!b.ended, "timeout retains worker")
    do { _ = try await playback.run { 0 }; fatalError("third worker") } catch { checks += 1 }
    check(audio.owns(owner!), "metadata never releases audio")
    audio.release(owner!)
    a.complete(101); b.complete(102)
    try await until { a.ended && b.ended }
    var next: Int?
    let deadline = ContinuousClock().now.advanced(by: .seconds(3))
    while next == nil && ContinuousClock().now < deadline {
      do { next = try await playback.run { 42 } } catch { try await Task.sleep(for: .milliseconds(5)) }
    }
    check(next == 42, "fresh result after old completion")
    for seconds in [-1, Double.nan, Double.infinity, -Double.infinity, Double.greatestFiniteMagnitude] {
      check(MediaPlaybackClock.confirmedPosition(seconds: seconds, ready: true, durationMS: 12000) == nil, "invalid time")
    }
    for milliseconds in [0, 1, 1500, 11999, 12000, 20000] {
      let seconds = Double(milliseconds) / 1000
      check(MediaPlaybackClock.confirmedPosition(seconds: seconds, ready: false, durationMS: 12000) == nil, "unready cannot certify")
      check(MediaPlaybackClock.confirmedPosition(seconds: seconds, ready: true, durationMS: 12000) == min(milliseconds, 12000), "valid checkpoint")
    }
    check(MediaPlaybackClock.confirmedPosition(seconds: 0, ready: true, durationMS: 0) == nil, "invalid duration")
    check(MediaPlaybackClock.displayMS(seconds: 12, ready: true, durationMS: 12000) == nil, "no terminal caption")
    let final = LiveVideoWindow(startMS: 10000, endMS: 12000)
    check(final.resumePosition(observed: 11999, reachedNativeEnd: false) == 11999, "no premature final cue")
    check(final.resumePosition(observed: 11999, reachedNativeEnd: true) == 12000, "native terminal evidence")
    print("PASS \(checks) assertions: shared metadata admission, cancellation, recovery, confirmed playback checkpoints")
  }
}
