// Extracted controller, deterministic monotonic clock, no socket or audio.
extension LiveController {
  @MainActor static func testSetupBoundary() {
    let end = ContinuousClock.now
    let current = LiveController()
    current.active = true; current.authorizeConnection = { true }
    let id = current.generation
    for i in 1...10_000 {
      precondition(current.acceptHandshake(id: id, until: end, now: end.advanced(by: .nanoseconds(-i))))
      precondition(!current.acceptHandshake(id: UUID(), until: end, now: end))
    }
    precondition(current.active && current.generation == id)
    current.ready = true
    precondition(!current.acceptHandshake(id: id, until: end, now: end) && current.active)
    current.ready = false
    current.sourceCaption.append("confirmed")
    precondition(!current.acceptHandshake(id: id, until: end, now: end))
    precondition(!current.active && current.generation != id && current.source == "confirmed")
    precondition(current.retryTask == nil && current.status.contains("超时"))
    let retry = LiveController()
    let from = Language(id: "it-IT", name: "意大利语", english: "Italian")
    let to = Language(id: "zh-CN", name: "简体中文", english: "Chinese")
    retry.configuration = Configuration(backend: .openAI, model: "test", key: "fake",
      from: from, to: to, playback: false, custom: "", noiseReduction: .farField)
    retry.authorizeConnection = { true }; retry.sessionBudget = .init()
    retry.active = true; retry.reconnecting = true; retry.attempts = 1; retry.reconnectEnabled = true
    let old = retry.generation
    precondition(!retry.acceptHandshake(id: old, until: end, now: end.advanced(by: .seconds(1))))
    precondition(retry.attempts == 2 && retry.retryTask != nil && retry.active)
    let queued = retry.retryTask!
    precondition(!retry.acceptHandshake(id: old, until: end, now: end))
    precondition(retry.attempts == 2 && retry.retryTask == queued && !queued.isCancelled)
    retry.finish()
    precondition(!retry.active && queued.isCancelled && !MediaWorkerGate.shared.isBusy)
    print("PASS 9K: 10000 timely and 10000 stale generation checks, exact/late expiry, no timer double count, caption retention and cancellation of last retry")
  }
}
@main struct Stage9KSmoke {
  @MainActor static func main() { LiveController.testSetupBoundary() }
}
