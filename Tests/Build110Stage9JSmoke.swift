import Foundation

@propertyWrapper private final class Cell<T> {
  var wrappedValue: T
  init(wrappedValue: T) { self.wrappedValue = wrappedValue }
}
private struct Language {
  let id: String
  static let all = [Language(id: "it-IT"), Language(id: "zh-CN")]
}
@MainActor private final class AppleMock {
  var entered = 0, missing = false, suspended = false
  var pending: CheckedContinuation<String, Never>?
  func requireInstalled(from: String, to: String) async throws {
    if missing { throw AppError(message: "missing") }
  }
  func translate(_ text: String, from: String, to: String) async throws -> String {
    precondition(text == "ciao" && from == "it-IT" && to == "zh-CN")
    entered += 1
    if suspended { return await withCheckedContinuation { pending = $0 } }
    return "你好"
  }
  func cancel() {} // The underlying worker can ignore cancellation.
}
@MainActor private struct Host {
  let armed: RegionCaptureConfig?
  let channel: RegionCaptureChannel?
  let apple = AppleMock()
  let sourceID = "it-IT", targetID = "zh-CN"
  let translationEnabled = false, cloudConfirmation = false
  let pendingCloudRun: RegionCaptureRun? = nil
  @Cell var engineID = FeatureTranslationEngine.appleID
  @Cell var foregroundActive = true
  @Cell var snapshot: RegionCaptureSnapshot? = nil
  @Cell var translationTask: Task<Void, Never>? = nil
  @Cell var returnTicket: RegionOfflineReturn? = nil
  @Cell var returnText: String? = nil
  @Cell var error = ""
  @Cell var returnMessage = ""
  // HOST_ACTIONS
  func test() async throws {
    let c = channel!, cfg = armed!
    let segment = UUID()
    func begin() throws {
      let now = Date().timeIntervalSince1970
      snapshot = RegionCaptureSnapshot(id: cfg.id, time: now - 1, state: .wrongOrientation, text: "", segmentID: segment)
      try c.publish(snapshot!)
      armReturn()
      precondition(returnTicket?.waiting == true)
      returnTicket?.depart(at: Date().timeIntervalSince1970)
    }
    func arrive() async throws {
      try await Task.sleep(nanoseconds: 20_000_000)
      let now = Date().timeIntervalSince1970
      returnTicket?.reenter(at: now, uptime: ProcessInfo.processInfo.systemUptime)
      let frame = RegionCaptureSnapshot(id: cfg.id, time: now - 0.002, state: .running,
        text: " ciao ", previousMatchingTime: now - 0.009, segmentID: segment)
      try c.publish(frame)
      for _ in 0..<4 { pollReturn(config: cfg, channel: c, frame: frame, now: now) }
    }
    try begin()
    try await arrive()
    await translationTask?.value
    precondition(returnText == "你好" && apple.entered == 1 && !MediaWorkerGate.shared.isBusy,
      "result=\(returnText != nil) called=\(apple.entered) busy=\(MediaWorkerGate.shared.isBusy) reason=\(returnMessage) ticket=\(String(describing:returnTicket))")
    clearReturn()
    precondition(returnText == nil && returnTicket == nil)
    try c.stop(); try c.arm(cfg)
    apple.missing = true
    try begin(); try await arrive()
    await translationTask?.value
    precondition(apple.entered == 1 && returnText == nil && returnMessage == "missing")
    apple.missing = false; apple.suspended = true
    for cancel in [true, false] {
      try c.stop(); try c.arm(cfg)
      try begin(); try await arrive()
      let until = ContinuousClock.now.advanced(by: .seconds(3))
      while apple.pending == nil { precondition(ContinuousClock.now < until); await Task.yield() }
      if cancel { clearReturn() }
      else {
        try c.publish(.init(id: cfg.id, time: Date().timeIntervalSince1970, state: .running,
          text: "ciao", segmentID: UUID()))
      }
      precondition(MediaWorkerGate.shared.isBusy)
      apple.pending!.resume(returning: "late"); apple.pending = nil
      await translationTask?.value
      precondition(returnText == nil && returnTicket == nil && !MediaWorkerGate.shared.isBusy)
    }
    print("PASS 9J host: one Apple call despite duplicate polls; missing pack, cancelled or superseded worker, media ownership drain; actual mailbox and mock session")
  }
}
@main struct ReturnSmoke {
  @MainActor static func main() async throws {
    let cfg = RegionCaptureConfig(id: UUID(), armedAt: 1, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it-IT")
    let segment = UUID()
    func frame(_ time: Double = 14, prior: Double? = 13, id: UUID? = nil,
               text: String = "  ciao  ", state: RegionCaptureSnapshot.State = .running) -> RegionCaptureSnapshot {
      .init(id: cfg.id, time: time, state: state, text: text,
            previousMatchingTime: prior, segmentID: id ?? segment)
    }
    func make(_ apple: Bool = true, source: String = "it-IT", target: String = "zh-CN") -> RegionOfflineReturn? {
      .init(config: cfg, frame: frame(9, prior: nil), now: 10, source: source, target: target, appleSelected: apple)
    }
    precondition(make(false) == nil && make(source: "auto") == nil && make(target: "it-IT") == nil)
    var ticket = make()!
    func take(_ input: RegionCaptureSnapshot?, now: Double = 15, tick: Double = 60,
              target: String = "zh-CN", apple: Bool = true, active: Bool = true) -> String? {
      ticket.take(config: cfg, frame: input, now: now, uptime: tick, source: "it-IT", target: target,
        appleSelected: apple, foreground: active)
    }
    func ready() {
      ticket = make()!; ticket.depart(at: 12); ticket.reenter(at: 15, uptime: 60)
    }
    precondition(take(frame()) == nil)
    for invalid in [nil, frame(15), frame(16), frame(prior: nil), frame(prior: 12), frame(id: UUID()),
                    frame(text: RegionOverlayGuard.marker), frame(text: ""), frame(state: .paused)] {
      ready(); precondition(take(invalid) == nil && take(frame()) == nil)
    }
    ready(); precondition(take(frame(), active: false) == nil)
    ready(); precondition(take(frame(), target: "it-IT") == nil)
    ready(); precondition(take(frame(), apple: false) == nil)
    ready(); precondition(take(frame(), now: 18.01) == nil)
    ready(); precondition(take(frame(), tick: 59) == nil)
    ready(); precondition(take(frame(), tick: .nan) == nil)
    ready(); precondition(take(frame(), tick: 90) == nil)
    ticket = make()!; ticket.depart(at: 9); ticket.reenter(at: 15, uptime: 60)
    precondition(take(frame()) == nil)
    for _ in 0..<10_000 {
      ready()
      precondition(take(frame()) == "ciao" && take(frame()) == nil)
      precondition(!ticket.valid(config: cfg, frame: frame(45, prior: 44), now: 45, uptime: 61,
        source: "it-IT", target: "zh-CN", appleSelected: true))
    }
    print("PASS 9J: 10000 one-use handoffs, stable frame bounds, source, target, Apple opt-in, segment and two-clock rejection")
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let c = RegionCaptureChannel(directory: dir)
    try c.arm(cfg)
    try await Host(armed: cfg, channel: c).test()
  }
}
