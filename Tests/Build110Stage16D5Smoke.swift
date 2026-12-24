// Appended to the exact production controller. Platform services are simulated.
extension LiveController {
  @MainActor static func smokeInterruptions() async throws {
    var checks = 0
    func check(_ condition: @autoclosure () -> Bool, _ label: String) {
      if !condition() { print("FAIL", label); Foundation.exit(1) }; checks += 1
    }
    let zh = Language(id: "zh-CN", name: "中文", english: "Chinese")
    let it = Language(id: "it-IT", name: "Italiano", english: "Italian")
    let provider = Provider(name: "fixture", base: "https://example.invalid/v1", model: "fixture", mode: .chat)
    func make(locked: Bool = false, playback: Bool = false) throws -> LiveController {
      let c = LiveController(); c.active = true; c.playback = playback
      c.resourceSafety.audioOwner = MediaWorkerGate.shared.acquire()!
      c.configuration = .init(backend: .openAI, model: "fixture", key: "fixture-voice", from: zh, to: it,
        playback: playback, custom: "", noiseReduction: .off)
      if locked { c.lockedPlan = .init(code: "zh", provider: provider, key: "fixture-text", from: zh, to: it, custom: "") }
      _ = try c.prepareAudio(id: c.generation); c.ready = true
      c.sourceCaption.append("confirmed original"); c.targetCaption.append("confirmed translation")
      return c
    }
    func start(_ c: LiveController, resuming: Bool = false, early: Bool = false) async {
      await c.start(backend: .openAI, model: "fixture", key: "fixture-voice", from: zh, to: it,
        playback: false, custom: "", resuming: resuming, earlyHandoff: early, authorize: { true })
    }
    defer { AVAudioApplication.deferPermission = false; AVAudioApplication.pendingPermission = nil
      AVAudioApplication.granted = false; AVAudioSession.outputPorts = [] }
    AVAudioSession.outputPorts = [.headphones]
    for locked in [false, true] {
      for event in ["call", "inactive", "background", "lost", "reset", "engine", "playback"] {
        if locked && event == "playback" { continue }
        let c = try make(locked: locked, playback: event == "playback")
        let e = c.engine, generation = c.generation, loss = c.captureLoss
        let owner = c.resourceSafety.audioOwner!
        if event == "playback" { c.queuedFrames = 24000; c.finishPlayback(id: c.generation); check(c.awaitingPlayback, "playback drain") }
        switch event {
        case "inactive": check(c.foregroundChanged(false), "inactive stops capture")
        case "background": check(c.foregroundChanged(false, background: true), "background stops capture")
        case "lost": c.mediaServicesLost(); check(!c.manualAudioStartAllowed, "lost blocks start")
        case "reset": c.mediaServicesReset()
        case "engine": e.stop(); c.audioConfigurationChanged(e)
        default: check(c.interruptAudio("call interrupted"), "call stops capture")
        }
        check(!c.active && !c.ready && !c.finishing && !c.mayStartNext, "retired session")
        check(c.generation != generation && loss.inputCancelled && !e.isRunning && e.inputNode.testTap == nil, "old generation and input retired")
        check(c.source == "confirmed original" && c.target == "confirmed translation", "confirmed captions retained")
        check(c.socket == nil && c.retryTask == nil && c.sendTask == nil && c.queuedFrames == 0, "all work cancelled")
        check(!MediaWorkerGate.shared.owns(owner) && !MediaWorkerGate.shared.isBusy, "owner released")
        check(c.status.contains("未确认尾音"), "tail uncertainty visible")
        let stopped = c.generation, changes = AVAudioSession.changes
        if event == "lost" { await start(c); check(c.generation == stopped, "explicit start blocked while services lost"); c.mediaServicesReset() }
        _ = c.foregroundChanged(true)
        c.audioInterruptionEnded(shouldResume: true)
        let endStatus = c.status
        c.audioInterruptionEnded(shouldResume: false)
        check(c.status == endStatus, "duplicate ended harmless")
        c.audioConfigurationChanged(e)
        await start(c, resuming: true); await start(c, early: true)
        check(c.generation == stopped && !c.active && c.socket == nil && AVAudioSession.changes == changes, "no restart on ended/foreground/old engine/automatic retry")
        check(c.manualAudioStartAllowed, "manual restart permitted after recovery")
        AVAudioApplication.granted = false
        await start(c)
        check(c.generation != stopped && !c.active && c.socket == nil && !MediaWorkerGate.shared.isBusy, "explicit new start reaches permission gate")
      }
    }
    for state in ["retry", "launch", "queued", "retained", "early"] {
      let c: LiveController
      if state == "queued" || state == "retained" { c = try make(); c.queueReverseCapture(); check(c.capturingNextTurn, "parallel capture staged") }
      else { c = LiveController() }
      if state == "retained" { c.stop("normal", allowRestart: true); check(!c.active && c.capturingNextTurn, "inactive owner retained") }
      if state == "retry" { c.active = true; c.retryTask = Task { try? await Task.sleep(nanoseconds: 20_000_000_000) } }
      if state == "early" { c.active = true; c.resourceSafety.audioOwner = MediaWorkerGate.shared.acquire()!; try c.prepareHandoffCapture(id: c.generation) }
      let n = c.nextCapture, b = c.handoffBudget, r = c.retryTask, id = c.generation
      check(c.interruptAudio("call interrupted", pendingLaunch: state == "launch"), "interrupt pending \(state)")
      check(c.generation != id && !c.active && !c.mayStartNext && c.nextCapture == nil && c.preparedCapture == nil && c.retryTask == nil, "no pending handoff or retry")
      if let n { check(n.budget.remaining() == 0 && n.pipe.loss.inputCancelled, "parallel data discarded") }
      if let b { check(b.remaining() == 0, "early capture discarded") }
      if let r { check(r.isCancelled, "sleep cancelled") }
      check(!MediaWorkerGate.shared.isBusy, "pending owner released")
    }
    for event in ["background", "call", "inactiveGrant", "lost"] {
      let c = LiveController(); AVAudioApplication.deferPermission = true
      let task = Task { @MainActor in await start(c) }
      for _ in 0..<1000 { if AVAudioApplication.pendingPermission != nil { break }; await Task.yield() }
      check(AVAudioApplication.pendingPermission != nil, "permission requested")
      check(c.active && !c.ready && c.socket == nil, "waiting permission")
      check(!c.foregroundChanged(false) && c.active, "permission dialog exception")
      if event == "background" { check(c.foregroundChanged(false, background: true), "background cancels permission launch") }
      if event == "call" { check(c.interruptAudio("call interrupted"), "call cancels permission launch") }
      if event == "lost" { c.mediaServicesLost() }
      let callback = AVAudioApplication.pendingPermission!; AVAudioApplication.pendingPermission = nil
      callback(true); await task.value
      check(!c.active && c.socket == nil && !MediaWorkerGate.shared.isBusy, "late grant cannot capture")
      AVAudioApplication.deferPermission = false
    }
    let failed = try make()
    failed.captureLoss.mark("fixture capture failure")
    _ = failed.interruptAudio("call interrupted")
    check(failed.status.contains("call interrupted") && failed.status.contains("未确认尾音") && failed.status.contains("fixture capture failure"), "both capture and interruption reasons retained")
    check(!MediaWorkerGate.shared.isBusy, "failed capture released")
    let other = MediaWorkerGate.shared.acquire()!, idle = LiveController()
    AVAudioSession.changes = []
    check(!idle.interruptAudio("unrelated call"), "idle ignores unrelated call")
    idle.mediaServicesLost(); idle.mediaServicesReset(); idle.audioInterruptionEnded(shouldResume: true)
    check(MediaWorkerGate.shared.owns(other) && AVAudioSession.changes.isEmpty, "unrelated owner intact")
    MediaWorkerGate.shared.release(other)
    let normal = try make(locked: true)
    normal.finish(); normal.audioConfigurationChanged(normal.engine)
    check(normal.active && normal.finishing, "intentional locked finish is not a failure")
    normal.stop(); check(!MediaWorkerGate.shared.isBusy, "cleanup")
    print("PASS Stage16D5: \(checks) assertions (production controller / simulated audio lifecycle)")
  }
}
@main struct InterruptionSmoke { @MainActor static func main() async throws { try await LiveController.smokeInterruptions() } }
