#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Extract the exact production request/cancellation bridge. SwiftUI/Translation
# are unavailable on Linux; the worker's callback is driven manually.
cat > "$work/Bridge.swift" <<'SWIFT'
import Foundation
protocol ObservableObject {}
@propertyWrapper struct Published<Value> { var wrappedValue: Value }
struct AppError: Error { let message: String }
enum ApplePackProbe {
  enum Status { case installed, supported, unsupported, unknown }
  static func status(from: Locale.Language, to: Locale.Language) async throws -> Status {
    from == Locale.Language(identifier: "it-IT") ? .installed :
      (from == Locale.Language(identifier: "en-US") ? .supported : .unsupported)
  }
}
// iOS 26 direct-session stub: not ready by default, so the host bridge
// below remains the path under test; ready mode exercises the direct path.
@MainActor final class TranslationSession {
  struct Response { let targetText: String }
  static var ready = false
  var isReady: Bool { get async { Self.ready } }
  init(installedSource: Locale.Language, target: Locale.Language) {}
  func translate(_ text: String) async throws -> Response { Response(targetText: "直连译文") }
}
SWIFT
sed -n '/^private struct OfflineTranslationJob {/,/^}/p' LinguaBridge/OfflineTranslation.swift >> "$work/Bridge.swift"
sed -n '/^@MainActor final class ApplePackProbeGate</,/^private enum ApplePackState:/p' LinguaBridge/OfflineTranslation.swift | sed '$d' >> "$work/Bridge.swift"
sed -n '/^@MainActor final class AppleTranslationCallGate {/,/^}/p' LinguaBridge/OfflineTranslation.swift >> "$work/Bridge.swift"
sed -n '/^@MainActor final class AppleFeatureTranslator:/,/^@MainActor struct AppleFeatureTranslationHost:/p' LinguaBridge/OfflineTranslation.swift | sed '$d' >> "$work/Bridge.swift"
cat >> "$work/Bridge.swift" <<'SWIFT'
@MainActor final class SuspendedProbe {
  var replies: [CheckedContinuation<Int, Never>] = []
  func wait() async -> Int { await withCheckedContinuation { replies.append($0) } }
  func until(_ count: Int) async throws {
    let deadline = ContinuousClock().now.advanced(by: .seconds(2))
    while replies.count < count {
      if ContinuousClock().now >= deadline { throw AppError(message: "probe did not start") }
      await Task.yield()
    }
  }
  func release() { let saved = replies; replies = []; for reply in saved { reply.resume(returning: 999) } }
}
@main struct Smoke {
  @MainActor static func testProbeGate() async throws {
    let gate = ApplePackProbeGate<Int>(timeout: .milliseconds(100), capacity: 2)
    let value = try await gate.check { 42 }; precondition(value == 42)
    let mock = SuspendedProbe()
    let a = Task { try await gate.check { await mock.wait() } }
    let b = Task { try await gate.check { await mock.wait() } }
    try await mock.until(2)
    b.cancel()
    do { _ = try await b.value; fatalError("cancellation ignored") } catch is CancellationError {}
    do { _ = try await a.value; fatalError("missing system response") }
    catch let error as AppError { precondition(error.message.contains("超时")) }
    for _ in 0..<20 {
      do { _ = try await gate.check { fatalError("capacity exceeded") }; fatalError("capacity released too soon") }
      catch let error as AppError { precondition(error.message.contains("仍在等待")) }
    }
    mock.release()
    let deadline = ContinuousClock().now.advanced(by: .seconds(2))
    while true {
      do { let next = try await gate.check { 7 }; precondition(next == 7); break }
      catch { if ContinuousClock().now >= deadline { throw error }; await Task.yield() }
    }
    let overdue = ApplePackProbeGate<Int>(timeout: .milliseconds(30))
    do {
      _ = try await overdue.check {
        let clock = ContinuousClock(), end = ContinuousClock().now.advanced(by: .milliseconds(60))
        while clock.now < end {}
        return 12
      }
      fatalError("late system result escaped")
    } catch let error as AppError { precondition(error.message.contains("超时")) }
    let recovered = try await overdue.check { 13 }; precondition(recovered == 13)
    print("PASS Stage 8S: exact production pack probe gate: timeout, cancellation, saturation, ignored cancellation, late response rejection, recovery")
  }

  @MainActor static func waitRequest(_ bridge: AppleFeatureTranslator) async throws -> UUID {
    for _ in 0..<1000 {
      if let id = bridge.request?.id { return id }
      await Task.yield()
    }
    throw AppError(message: "request missing")
  }
  @MainActor static func main() async throws {
    try await testProbeGate()
    let b = AppleFeatureTranslator()
    try await b.requireInstalled(from: "it-IT", to: "zh-CN")
    // No status pre-gate: supported/unknown pairs pass requireInstalled and
    // are only rejected after a real translate failure; auto/same still throw.
    for from in ["en-US", "zz"] { try await b.requireInstalled(from: from, to: "zh-CN") }
    for from in ["auto", "zh-CN"] {
      do { try await b.requireInstalled(from: from, to: "zh-CN"); fatalError("unavailable pair") } catch is AppError {}
    }
    let first = Task { try await b.translate("ciao", from: "it-IT", to: "zh-CN") }
    let firstID = try await waitRequest(b)
    do { _ = try await b.translate("overlap", from: "it-IT", to: "zh-CN"); fatalError("overlap") } catch is AppError {}
    b.finish(firstID, .success("你好")); let value = try await first.value; precondition(value == "你好")
    let second = Task { try await b.translate("hello", from: "en-US", to: "zh-CN") }
    let secondID = try await waitRequest(b)
    b.finish(firstID, .success("stale")); precondition(b.request?.id == secondID)
    b.cancel(); do { _ = try await second.value; fatalError("cancellation") } catch is CancellationError {}
    let third = Task { try await b.translate("hello", from: "en-US", to: "zh-CN") }
    let thirdID = try await waitRequest(b); third.cancel()
    do { _ = try await third.value; fatalError("task cancellation") } catch is CancellationError {}
    b.finish(thirdID, .success("late")); precondition(b.request == nil)
    let fourth = Task { try await b.translate("ciao", from: "it-IT", to: "zh-CN") }
    let fourthID = try await waitRequest(b)
    b.finish(fourthID, .failure(AppError(message: "pack unavailable")))
    do { _ = try await fourth.value; fatalError("error swallowed") } catch is AppError {}
    for (text, source, target) in [("", "it-IT", "zh-CN"), ("x", "auto", "zh-CN"), ("x", "it-IT", "it-IT"), (String(repeating: "a", count: 64001), "it-IT", "zh-CN")] {
      do { _ = try await b.translate(text, from: source, to: target); fatalError("invalid request") } catch is AppError {}
    }
    // A worker that never calls back must not leave the caller suspended.
    let bounded = AppleFeatureTranslator(requestTimeout: .milliseconds(100))
    let missing = Task { try await bounded.translate("ciao", from: "it-IT", to: "zh-CN") }
    let missingID = try await waitRequest(bounded)
    do { _ = try await missing.value; fatalError("missing worker did not time out") }
    catch let error as AppError { precondition(error.message.contains("超时")) }
    precondition(bounded.request == nil)
    let retry = Task { try await bounded.translate("ciao", from: "it-IT", to: "zh-CN") }
    let retryID = try await waitRequest(bounded)
    bounded.finish(missingID, .success("late")); precondition(bounded.request?.id == retryID)
    bounded.finish(retryID, .success("你好")); let retried = try await retry.value; precondition(retried == "你好")
    // Block the main actor past the deadline so the watchdog cannot run first.
    let delayed = Task { try await bounded.translate("ciao", from: "it-IT", to: "zh-CN") }
    let delayedID = try await waitRequest(bounded)
    let clock = ContinuousClock(); let end = clock.now.advanced(by: .milliseconds(120))
    while clock.now < end {}
    bounded.finish(delayedID, .success("late"))
    do { _ = try await delayed.value; fatalError("late success") }
    catch let error as AppError { precondition(error.message.contains("超时")) }
    precondition(bounded.request == nil)
    let race = Task { try await bounded.translate("ciao", from: "it-IT", to: "zh-CN") }
    let raceID = try await waitRequest(bounded)
    bounded.finish(raceID, .success("completed")); race.cancel()
    do { _ = try await race.value; fatalError("cancelled success escaped") } catch is CancellationError {}
    print("PASS: missing Apple worker timeout, late result rejection, retry isolation, deadline despite delayed timer, cancellation after completion")
    TranslationSession.ready = true
    let direct = try await b.translate("ciao", from: "it-IT", to: "zh-CN")
    precondition(direct == "直连译文" && b.request == nil)
    TranslationSession.ready = false
    print("PASS: iOS26 ready direct session bypasses host, not-ready falls through")
    print("PASS: production Apple request bridge serialization, completion, stale callbacks, cancellation, pack error propagation and invalid input (mock worker)")
  }
}
SWIFT
swiftc -parse-as-library -swift-version 5 "$work/Bridge.swift" -o "$work/smoke"
"$work/smoke"
