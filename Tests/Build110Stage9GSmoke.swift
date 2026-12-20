// Compiled in the same file as the exact production controller. All fixtures
// run sequentially. The byte source does not prebuffer the declared length.
final class ByteMeter {
  static var current = ByteMeter()
  var count = 0, requests = 0, stops = 0
  func cancel() { stops += 1 }
}
struct FixtureBytes: AsyncSequence, AsyncIteratorProtocol {
  typealias Element = UInt8
  let task: ByteMeter
  let prefix: [UInt8]
  let length: Int
  let failure: URLError.Code?
  func makeAsyncIterator() -> Self { self }
  mutating func next() async throws -> UInt8? {
    guard task.count < length else {
      if let failure { throw URLError(failure) }
      return nil
    }
    let i = task.count
    task.count += 1
    return i < prefix.count ? prefix[i] : 32
  }
}
extension URLSession {
  func stage9GBytes(for request: URLRequest) async throws -> (FixtureBytes, URLResponse) {
    let meter = ByteMeter.current
    meter.requests += 1
    let url = request.url!
    precondition(url.host == "fixture.invalid" && request.httpMethod == "POST")
    let route = url.pathComponents[2]
    if route == "offline" { throw URLError(.notConnectedToInternet) }
    var status = 200
    var length = 8 * 1024 * 1024
    var failure: URLError.Code?
    switch route {
    case "exact": break
    case "small": length = 23
    case "huge": length = Int.max
    case "rate": status = 429; length = 65536
    case "ambiguous": status = 429; length = Int.max
    case "busy": status = 503; length = 200
    case "busyDrop": status = 503; length = 200; failure = .notConnectedToInternet
    case "hugeBusy": status = 503; length = Int.max
    case "quotaDrop": status = 429; length = 128; failure = .notConnectedToInternet
    case "drop": length = 128; failure = .notConnectedToInternet
    case "cancel": length = 4098; failure = .cancelled
    case "tls": length = 10; failure = .serverCertificateUntrusted
    default: fatalError("unexpected route")
    }
    let body = status == 200 ? #"{"message":"ok"}"# : #"{"error":{"code":"rate_limit_exceeded"}}"#
    let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
    return (FixtureBytes(task: meter, prefix: Array(body.utf8), length: length, failure: failure), response)
  }
}
extension LiveController {
  @MainActor static func checkReconnect() async {
    let from = Language(id: "zh-CN", name: "简体中文", english: "Chinese")
    let to = Language(id: "it-IT", name: "意大利语", english: "Italian")
    func fixture(elapsed: Int) -> LiveController {
      let c = LiveController()
      c.configuration = Configuration(backend: .openAI, model: "test", key: "fake", from: from, to: to,
        playback: false, custom: "", noiseReduction: .farField)
      c.active = true; c.ready = true; c.reconnectEnabled = true
      c.authorizeConnection = { true }
      c.sessionBudget = .init(wallStart: Date().addingTimeInterval(3600), start: .now.advanced(by: .seconds(-elapsed)))
      c.sourceCaption.append("confirmed")
      return c
    }
    let handoff = fixture(elapsed: 5)
    handoff.ready = false; handoff.attempts = 1; handoff.reconnecting = true
    handoff.transportFailed(URLError(.dnsLookupFailed), fallback: "end")
    precondition(handoff.active && handoff.attempts == 2 && handoff.retryTask != nil)
    handoff.finish()
    let expired = fixture(elapsed: 590)
    expired.transportFailed(URLError(.networkConnectionLost), fallback: "end")
    precondition(!expired.active && expired.attempts == 0 && expired.retryTask == nil && expired.source == "confirmed")
    let live = fixture(elapsed: 400)
    live.transportFailed(URLError(.networkConnectionLost), fallback: "end")
    precondition(live.active && live.attempts == 1 && live.retryTask != nil && live.source.hasPrefix("confirmed"))
    let queued = live.retryTask!
    live.finish()
    precondition(queued.isCancelled && live.retryTask == nil && !live.active)
    // Simulate the app returning from suspension after the planned backoff.
    await expired.start(backend: .openAI, model: "test", key: "fake", from: from, to: to,
      playback: false, custom: "", autoReconnect: true, resuming: true, authorize: { true })
    precondition(!expired.active && expired.socket == nil && expired.session == nil &&
      expired.source == "confirmed" && !MediaWorkerGate.shared.isBusy && expired.status.contains("时限"))
    print("PASS 9G live controller with mocks: schedule/cancel, delayed restart denied, caption retention and owner release")
  }
}
@main struct Stage9GSmoke {
  static func main() async throws {
    let start = ContinuousClock.now
    let wall = Date(timeIntervalSinceReferenceDate: 10000)
    let budget = LiveSessionBudget(wallStart: wall, start: start)
    for i in 0..<10000 {
      let now = start.advanced(by: .milliseconds(i * 100))
      let remaining = budget.remaining(wall: wall.addingTimeInterval(-3600), now: now)
      precondition(abs(remaining - max(0, 600 - Double(i) / 10)) < 1e-8)
      for attempt in 0...2 {
        let delay = LiveRetryPolicy.delay(enabled: true, ready: true, finishing: false, attempts: attempt,
          remaining: remaining, error: URLError(.timedOut))
        let expected = Double((attempt + 1) * 2)
        precondition(delay == ((attempt < 2 && remaining > expected + 15) ? expected : nil))
      }
    }
    precondition(budget.remaining(wall: wall.addingTimeInterval(700), now: start) == 0)
    precondition(budget.remaining(wall: wall, now: start.advanced(by: .seconds(-1))) == 0)
    precondition(budget.remaining(wall: Date(timeIntervalSinceReferenceDate: .nan), now: start) == 0)
    for invalid in [Double.infinity, -.infinity, .nan] {
      precondition(LiveRetryPolicy.delay(enabled: true, ready: true, finishing: false, attempts: 0,
        remaining: invalid, error: URLError(.timedOut)) == nil)
    }
    print("PASS 9G: 10000 rollback/suspension budget cases, 30000 retry boundary checks and invalid time")
    for code in [URLError.Code.cannotFindHost, .dnsLookupFailed] {
      for flags in 0..<16 {
        for attempts in 0...2 {
          let result = LiveRetryPolicy.delay(enabled: flags & 1 != 0, ready: flags & 2 != 0,
            finishing: flags & 4 != 0, attempts: attempts, remaining: 100,
            error: URLError(code), reconnecting: flags & 8 != 0)
          precondition(result == (flags == 9 && attempts == 1 ? 4 : nil))
        }
      }
    }
    print("PASS 9G: 96 DNS cases, only the remaining slot of an opted-in reconnect before ready")
    await LiveController.checkReconnect()
    let url = URL(string: "https://fixture.invalid")!
    for status in [429, 503] {
      for value in ["0", "1", "01", "2", "+1", "-0", "1.0", "1, 0", "invalid"] {
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
          headerFields: ["Retry-After": value])!
        let result = TranslationRecovery.response(response, remoteError: ["code":"rate_limit_exceeded"])
        precondition(result == (["0","1","01"].contains(value) ? .retry : .pause))
      }
    }
    let provider = Provider(name: "test", base: "https://fixture.invalid/v1", model: "fixture", mode: .chat)
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let api = TranslationAPI(provider: provider, key: "fake-never-sent", session: session)
    for (route, count, recovery) in [
      ("small", 23, nil as TranslationRecovery?), ("exact", 8388608, nil),
      ("huge", 8388609, .singleFailure), ("rate", 65536, .retry),
      ("ambiguous", 65537, .pause), ("quotaDrop", 128, .pause),
      ("busy", 200, .retry), ("hugeBusy", 65537, .pause), ("busyDrop", 200, .singleFailure),
      ("drop", 128, .singleFailure), ("tls", 10, .pause),
      ("cancel", 4098, nil), ("offline", 0, .retry)
    ] {
      let meter = ByteMeter()
      ByteMeter.current = meter
      do {
        let json = try await api.request(route, body: [:])
        precondition((route == "exact" || route == "small") && json["message"] as? String == "ok")
      } catch is CancellationError {
        precondition(route == "cancel")
      } catch let error as AppError {
        precondition(error.recovery == recovery, route)
      }
      precondition(meter.count == count && meter.requests == 1 && meter.stops == (route == "offline" ? 0 : 1), route)
      if ["busy", "hugeBusy", "busyDrop", "rate", "ambiguous", "quotaDrop"].contains(route) {
        var streamProvider = provider
        streamProvider.base += "/" + route
        let streamAPI = TranslationAPI(provider: streamProvider, key: "fake-never-sent", session: session)
        let streamMeter = ByteMeter()
        ByteMeter.current = streamMeter
        do {
          _ = try await streamAPI.translate("你好", from: "简体中文", to: "意大利语", preview: { _ in fatalError("unexpected preview") })
          fatalError("rejected SSE returned success")
        } catch let error as AppError {
          precondition(error.recovery == recovery, route)
        }
        precondition(streamMeter.count == count && streamMeter.requests == 1 && streamMeter.stops == 1, route)
      }
    }
    print("PASS 9G JSON + SSE fixtures: exact body limits, overflow sentinel, no partial replay, cancel, TLS, preflight offline and strict Retry-After")
  }
}
