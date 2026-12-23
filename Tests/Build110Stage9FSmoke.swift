// Run via Tests/run-stage9f-smoke.sh. The suspended operation deliberately
// ignores cancellation. No Apple SDK, Apple language pack or network is used.
@MainActor private final class SuspendedTranslation {
  private var response: CheckedContinuation<String, Never>?
  var current = true
  func wait() async -> String {
    await withCheckedContinuation { reply in
      precondition(response == nil)
      response = reply
    }
  }
  func untilStarted() async throws {
    let end = ContinuousClock().now.advanced(by: .seconds(3))
    while response == nil {
      if ContinuousClock().now >= end { throw AppError(message: "operation did not start") }
      await Task.yield()
    }
  }
  func resume() {
    guard let reply = response else { fatalError("unbalanced completion") }
    response = nil; reply.resume(returning: "late")
  }
}

// These shims only drive the actual worker's two closures. They do not model
// SwiftUI rendering, system actor annotations or TranslationSession lifetime.
private protocol View {}
@propertyWrapper private final class State<Value> {
  var wrappedValue: Value
  init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}
@MainActor private struct Color: View {
  static var clear: Self { Self() }
  var probe: (@MainActor () async -> Void)?
  var translate: (@MainActor (TranslationSession) async -> Void)?
  func task(_ action: @escaping @MainActor () async -> Void) -> Self {
    var copy = self; copy.probe = action; return copy
  }
  func translationTask(_ config: TranslationSession.Configuration?,
                       _ action: @escaping @MainActor (TranslationSession) async -> Void) -> Self {
    var copy = self
    if config != nil { copy.translate = action }
    return copy
  }
}
private enum ApplePackState { case installed, supported, unsupported, unknown }
@MainActor private enum ApplePackProbe {
  static var result = ApplePackState.installed
  static var freshResult: ApplePackState?
  static var freshCalls = 0
  static func status(from: Locale.Language, to: Locale.Language, fresh: Bool = false) async throws -> ApplePackState {
    if fresh { freshCalls += 1; return freshResult ?? result }
    return result
  }
}
@MainActor private final class TranslationSession {
  struct Configuration { let source: Locale.Language; let target: Locale.Language }
  struct Response { let targetText: String }
  var calls = 0, installs = 0
  var pending: SuspendedTranslation?
  var fail = false
  func prepareTranslation() async throws { installs += 1 }
  func translate(_ text: String) async throws -> Response {
    precondition(text == "ciao")
    calls += 1
    if fail { throw AppError(message: "session unavailable") }
    if let pending { return Response(targetText: await pending.wait()) }
    return Response(targetText: "  你好  ")
  }
}

@main @MainActor private struct Stage9FSmoke {
  static func runWorker() async throws {
    for pack in [ApplePackState.installed, .supported, .unsupported, .unknown] {
      for install in [false, true] {
        ApplePackProbe.result = pack
        ApplePackProbe.freshResult = install && pack == .supported ? .installed : nil
        let job = OfflineTranslationJob(text: "ciao", sourceID: "it-IT", targetID: "zh-CN", install: install)
        let session = TranslationSession()
        var replies = [Result<String, Error>]()
        let worker = OfflineTranslationWorker(job: job, isCurrent: { true }) { id, outcome in
          precondition(id == job.id); replies.append(outcome)
        }
        await (worker.body as! Color).probe?()
        let prepared = worker.body as! Color
        await prepared.translate?(session)
        await prepared.translate?(session)
        precondition(replies.count == 1)
        // Translate-first: non-install jobs attempt translation regardless of
        // probed pack state (false not-downloaded prompts are gone); install
        // jobs prepare then require a fresh installed probe.
        if !install || pack == .installed || pack == .supported {
          let output = try replies[0].get()
          precondition(output == (install ? "" : "你好"))
          precondition(session.installs == (install ? 1 : 0) && session.calls == (install ? 0 : 1))
        } else {
          guard case .failure(let error) = replies[0], error is AppError else { fatalError("pack accepted") }
          precondition(session.installs == 1 && session.calls == 0)
        }
      }
    }
    // A preparation can return before the download finishes; a pack may also
    // disappear between initial probe and native session callback.
    // Install postcondition: fresh probe must confirm installed.
    for post in [ApplePackState.supported, .unsupported, .unknown] {
      ApplePackProbe.result = .supported; ApplePackProbe.freshResult = post
      ApplePackProbe.freshCalls = 0
      let job = OfflineTranslationJob(text: "ciao", sourceID: "it-IT", targetID: "zh-CN", install: true)
      let session = TranslationSession()
      var replies = [Result<String, Error>]()
      let worker = OfflineTranslationWorker(job: job, isCurrent: { true }) { _, result in replies.append(result) }
      await (worker.body as! Color).translate?(session)
      precondition(replies.count == 1 && ApplePackProbe.freshCalls == 1 && session.calls == 0 && session.installs == 1)
      guard case .failure(let error) = replies[0], error is AppError else { fatalError("unconfirmed pack accepted") }
    }
    // Translate-first failure classification: only a real failure plus a
    // supported/unsupported fresh probe rewrites the error; installed or
    // unknown keeps the original session error.
    for post in [ApplePackState.supported, .unsupported, .unknown, .installed] {
      ApplePackProbe.result = .installed; ApplePackProbe.freshResult = post
      ApplePackProbe.freshCalls = 0
      let job = OfflineTranslationJob(text: "ciao", sourceID: "it-IT", targetID: "zh-CN", install: false)
      let session = TranslationSession(); session.fail = true
      var replies = [Result<String, Error>]()
      let worker = OfflineTranslationWorker(job: job, isCurrent: { true }) { _, result in replies.append(result) }
      await (worker.body as! Color).translate?(session)
      precondition(replies.count == 1 && ApplePackProbe.freshCalls == 1 && session.calls == 1 && session.installs == 0)
      guard case .failure(let error) = replies[0],
            let appError = error as? AppError else { fatalError("failure swallowed") }
      switch post {
      case .supported: precondition(appError.message.contains("尚未下载"))
      case .unsupported: precondition(appError.message.contains("暂不支持"))
      case .unknown, .installed: precondition(appError.message == "session unavailable")
      }
    }
    ApplePackProbe.freshResult = nil
    ApplePackProbe.result = .installed
    let job = OfflineTranslationJob(text: "ciao", sourceID: "it-IT", targetID: "zh-CN", install: false)
    let session = TranslationSession(), suspended = SuspendedTranslation()
    session.pending = suspended
    var replies = [Result<String, Error>]()
    let worker = OfflineTranslationWorker(job: job, isCurrent: { suspended.current }) { id, outcome in
      precondition(id == job.id); replies.append(outcome)
    }
    await (worker.body as! Color).probe?()
    let prepared = worker.body as! Color
    let active = Task { await prepared.translate?(session) }
    try await suspended.untilStarted()
    await prepared.translate?(session)
    precondition(session.calls == 1 && replies.isEmpty)
    suspended.current = false; suspended.resume()
    await active.value
    guard replies.count == 1, case .failure(let error) = replies[0], error is CancellationError else {
      fatalError("stale worker result")
    }
    print("PASS Stage 9F: extracted worker closures, 8 pack/operation combinations, duplicate callbacks and stale response (mock UI/session)")
  }


  static func main() async throws {
    try await runWorker()
    let job = OfflineTranslationJob(text: "ciao", sourceID: "it-IT", targetID: "zh-CN", install: false)
    precondition(job.matches(input: "ciao", from: "it-IT", to: "zh-CN"))
    precondition(!job.matches(input: "altro", from: "it-IT", to: "zh-CN"))
    precondition(!job.matches(input: "ciao", from: "fr-FR", to: "zh-CN"))
    precondition(!job.matches(input: "ciao", from: "it-IT", to: "zh-TW"))
    precondition(job.target == Locale.Language(identifier: "zh-Hans"))
    let install = OfflineTranslationJob(text: String(repeating: "A", count: 100_000), sourceID: "zh-TW", targetID: "it-IT", install: true)
    precondition(install.text.isEmpty && install.source == Locale.Language(identifier: "zh-Hant"))
    precondition(install.matches(input: "new", from: "zh-TW", to: "it-IT"))
    precondition(!install.matches(input: "", from: "zh-CN", to: "it-IT"))

    let gate = AppleTranslationCallGate.shared
    let installWait = SuspendedTranslation(), translateWait = SuspendedTranslation()
    let installTask = Task {
      try await gate.prepare(id: UUID(), isCurrent: { installWait.current }) { _ = await installWait.wait() }
    }
    try await installWait.untilStarted()
    let translateTask = Task {
      try await gate.translate(id: UUID(), deadline: job.deadline, isCurrent: { true }) { await translateWait.wait() }
    }
    try await translateWait.untilStarted()
    installTask.cancel()
    for _ in 0..<2_000 {
      do {
        try await gate.prepare(id: UUID(), isCurrent: { true }) { fatalError("prepare exceeded shared capacity") }
        fatalError("prepare accepted while native call draining")
      } catch let error as AppError { precondition(error.message.contains("等待")) }
    }
    installWait.resume()
    do { try await installTask.value; fatalError("cancelled prepare succeeded") } catch is CancellationError {}
    try await gate.prepare(id: UUID(), isCurrent: { true }) {}
    translateWait.resume(); _ = try await translateTask.value
    print("PASS Stage 11C: 7 pack postcondition/failure classifications, fresh probe, shared preparation/translation capacity, 2000 rejected preparations during cancelled native drain")
    let a = SuspendedTranslation(), b = SuspendedTranslation()
    let first = Task {
      try await gate.translate(id: job.id, deadline: job.deadline, isCurrent: { a.current }) { await a.wait() }
    }
    try await a.untilStarted()
    do {
      _ = try await gate.translate(id: job.id, deadline: job.deadline, isCurrent: { true }) {
        fatalError("duplicate entered")
      }
      fatalError("duplicate accepted")
    } catch let error as AppError { precondition(error.message.contains("等待")) }
    let second = Task {
      try await gate.translate(id: UUID(), deadline: job.deadline, isCurrent: { b.current }) { await b.wait() }
    }
    try await b.untilStarted()
    first.cancel()
    b.current = false
    for _ in 0..<2_000 {
      do {
        _ = try await gate.translate(id: UUID(), deadline: job.deadline, isCurrent: { true }) {
          fatalError("capacity released before native return")
        }
        fatalError("capacity exceeded")
      } catch let error as AppError { precondition(error.message.contains("等待")) }
    }
    a.resume()
    do { _ = try await first.value; fatalError("cancelled success") } catch is CancellationError {}
    let recovered = try await gate.translate(id: UUID(), deadline: job.deadline, isCurrent: { true }) { "  你好\n" }
    precondition(recovered == "你好")
    b.resume()
    do { _ = try await second.value; fatalError("obsolete success") } catch is CancellationError {}

    let clock = ContinuousClock()
    do {
      _ = try await gate.translate(id: UUID(), deadline: clock.now, isCurrent: { true }) { fatalError("expired call") }
      fatalError("expired accepted")
    } catch let error as AppError { precondition(error.message.contains("超时")) }
    do {
      _ = try await gate.translate(id: UUID(), deadline: job.deadline, isCurrent: { false }) { fatalError("stale call") }
      fatalError("stale accepted")
    } catch is CancellationError {}
    let late = clock.now.advanced(by: .milliseconds(50))
    var started = false
    do {
      _ = try await gate.translate(id: UUID(), deadline: late, isCurrent: { true }) {
        started = true
        try await clock.sleep(until: late)
        return "too late"
      }
      fatalError("late response accepted")
    } catch let error as AppError { precondition(started && error.message.contains("超时")) }

    enum MockError: Error { case unavailable }
    // Reusing the same ID in this loop checks cleanup on every exit path.
    for index in 0..<10_000 {
      let mode = index % 4
      do {
        let answer = try await gate.translate(id: job.id, deadline: job.deadline, isCurrent: { true }) {
          switch mode {
          case 0: throw MockError.unavailable
          case 1: throw CancellationError()
          case 2: return "   \n\t"
          default: return "  成功  "
          }
        }
        precondition(mode == 3 && answer == "成功")
      } catch MockError.unavailable { precondition(mode == 0) }
      catch is CancellationError { precondition(mode == 1) }
      catch let error as AppError { precondition(mode == 2 && error.message.contains("未返回")) }
    }
    print("PASS Stage 9F: Apple job identity, no original text in install job, duplicate guard, 2000 saturation attempts with cancellation-ignoring operations, deadline checks, stale response rejection, 10000 mixed completions")
  }
}
