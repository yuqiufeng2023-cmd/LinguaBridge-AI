// Run via Tests/run-stage9m-smoke.sh. Observations here are test-only, in the
// same source file as the private production state. No system packs are used.
private extension ApplePackProbeGate {
  var probes: Int { running.count }
  var subscribers: Int { running.values.reduce(0) { $0 + $1.waiters.count } }
}

@MainActor private final class SuspendedProbe<Value: Sendable> {
  private(set) var started = 0
  private var replies: [Int: CheckedContinuation<Value, Never>] = [:]
  private(set) var cancelled: Set<Int> = []
  func call() async -> Value {
    // Deliberately ignore cancellation until the fixture releases the call.
    started += 1
    let token = started
    let value = await withCheckedContinuation { replies[token] = $0 }
    if Task.isCancelled { cancelled.insert(token) }
    return value
  }
  func release(_ token: Int, _ value: Value) {
    guard let reply = replies.removeValue(forKey: token) else { fatalError("unknown or repeated release") }
    reply.resume(returning: value)
  }
}

@MainActor private struct LanguageAvailability {
  enum Status: Sendable { case installed, supported, unsupported }
  static let system = SuspendedProbe<Status>()
  static var queried: [(Locale.Language, Locale.Language)] = []
  func status(from: Locale.Language, to: Locale.Language) async -> Status {
    Self.queried.append((from, to))
    return await Self.system.call()
  }
}

@MainActor @main private struct Stage9MSmoke {
  static let it = Locale.Language(identifier: "it-IT")
  static let hans = Locale.Language(identifier: "zh-Hans")
  static let hant = Locale.Language(identifier: "zh-Hant")
  static func until(_ condition: () -> Bool) async throws {
    let end = ContinuousClock.now.advanced(by: .seconds(3))
    while !condition() {
      if ContinuousClock.now >= end { throw AppError(message: "test condition timed out") }
      await Task.yield()
    }
  }
  static func checkCancellation<Value>(_ task: Task<Value, Error>) async throws {
    task.cancel()
    do { _ = try await task.value; fatalError("cancelled subscriber returned") }
    catch is CancellationError {}
  }
  static func wiring() async throws {
    let system = LanguageAvailability.system, gate = ApplePackProbe.gate
    let original = Task { try await ApplePackProbe.status(from: it, to: hans) }
    try await until { system.started == 1 }
    let reverse = Task { try await ApplePackProbe.status(from: hans, to: it) }
    try await until { system.started == 2 }
    precondition(LanguageAvailability.queried[0] == (it, hans))
    precondition(LanguageAvailability.queried[1] == (hans, it))
    do {
      _ = try await ApplePackProbe.status(from: it, to: hant)
      fatalError("different script merged or capacity exceeded")
    } catch let error as AppError { precondition(error.message.contains("仍在等待")) }
    let followers = (0..<15).map { _ in Task { try await ApplePackProbe.status(from: it, to: hans) } }
    try await until { gate.subscribers == 17 }
    precondition(system.started == 2 && gate.probes == 2)
    do {
      _ = try await ApplePackProbe.status(from: it, to: hans)
      fatalError("subscriber bound exceeded")
    } catch let error as AppError { precondition(error.message.contains("仍在等待")) }
    try await checkCancellation(original)
    try await checkCancellation(followers[0])
    precondition(gate.subscribers == 15)
    system.release(2, .unsupported)
    let backward = try await reverse.value
    precondition(backward == .unsupported && gate.probes == 1)
    system.release(1, .installed)
    for task in followers.dropFirst() {
      let result = try await task.value
      precondition(result == .installed)
    }
    precondition(system.cancelled.isEmpty && gate.probes == 0 && gate.subscribers == 0)
    // An installation can disappear between requests. No completed result may
    // be used in place of another check, even for the exact same direction.
    let fresh = Task { try await ApplePackProbe.status(from: it, to: hans) }
    try await until { system.started == 3 }
    system.release(3, .supported)
    let refreshed = try await fresh.value
    precondition(refreshed == .supported && gate.probes == 0)
    // A postcondition check must not join an already-running same-pair probe.
    let older = Task { try await ApplePackProbe.status(from: it, to: hans) }
    try await until { system.started == 4 }
    let independent = Task { try await ApplePackProbe.status(from: it, to: hans, fresh: true) }
    try await until { system.started == 5 }
    precondition(gate.probes == 2 && gate.subscribers == 2)
    system.release(5, .supported)
    let independentResult = try await independent.value
    precondition(independentResult == .supported && gate.probes == 1)
    system.release(4, .installed)
    let olderResult = try await older.value
    precondition(olderResult == .installed && gate.probes == 0)
    print("PASS Stage 11C: real probe wiring, independent same-direction postcondition does not join older probe")
    print("PASS Stage 9M: production direction wiring, reverse and script isolation, 16 subscribers per probe, independent cancellation, no installed-state cache")
  }

  static func deadlines() async throws {
    let gate = ApplePackProbeGate<Int>(timeout: .milliseconds(1000), capacity: 1)
    let direction = ApplePackProbeGate<Int>.Direction(from: it, to: hans)
    let system = SuspendedProbe<Int>()
    let a = Task { try await gate.check(direction: direction) { await system.call() } }
    try await until { system.started == 1 }
    try await Task.sleep(for: .milliseconds(500))
    let b = Task { try await gate.check(direction: direction) { await system.call() } }
    try await until { gate.subscribers == 2 }
    do { _ = try await a.value; fatalError("initial deadline renewed") }
    catch let error as AppError { precondition(error.message.contains("超时")) }
    precondition(gate.subscribers == 1 && gate.probes == 1)
    // The later subscriber may still receive a timely reply. A new request
    // after the initial deadline cannot prolong this slow probe indefinitely.
    do {
      _ = try await gate.check(direction: direction) { fatalError("slot released too soon") }
      fatalError("expired join window")
    } catch let error as AppError { precondition(error.message.contains("仍在等待")) }
    system.release(1, 42)
    let response = try await b.value
    precondition(response == 42 && system.started == 1 && system.cancelled.isEmpty && gate.probes == 0)
    print("PASS Stage 9M: staggered independent deadlines, finite join window, timely second response")
  }

  static func cancellationAndDrain() async throws {
    let gate = ApplePackProbeGate<Int>()
    let direction = ApplePackProbeGate<Int>.Direction(from: it, to: hans)
    let system = SuspendedProbe<Int>()
    for index in 0..<500 {
      let first = index * 2 + 1
      let a = Task { try await gate.check(direction: direction) { await system.call() } }
      let b = Task { try await gate.check(direction: direction) { await system.call() } }
      try await until { gate.subscribers == 2 && system.started == first }
      try await checkCancellation(a)
      try await checkCancellation(b)
      precondition(gate.subscribers == 0 && gate.probes == 1)
      let replacement = Task { try await gate.check(direction: direction) { await system.call() } }
      try await until { system.started == first + 1 }
      let follower = Task { try await gate.check(direction: direction) { await system.call() } }
      try await until { gate.subscribers == 2 }
      do {
        _ = try await gate.check(direction: .init(from: hans, to: it)) { fatalError("third probe entered") }
        fatalError("capacity released while draining")
      } catch let error as AppError { precondition(error.message.contains("仍在等待")) }
      system.release(first, -1)
      try await until { gate.probes == 1 }
      precondition(system.cancelled.contains(first) && gate.subscribers == 2)
      system.release(first + 1, index)
      let x = try await replacement.value, y = try await follower.value
      precondition(x == index && y == index && gate.subscribers == 0 && gate.probes == 0)
    }
    precondition(system.started == 1000 && system.cancelled.count == 500)
    print("PASS Stage 9M: 500 complete-cancellation, occupied-slot, late-return and same-direction replacement cycles")
  }

  static func main() async throws {
    try await wiring()
    try await deadlines()
    try await cancellationAndDrain()
  }
}
