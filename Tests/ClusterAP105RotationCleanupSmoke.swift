import Foundation

// P1-05 regression: every rotation exit path must release or hand off
// the audio engine, tap, worker-gate owner and audio session.
//
// This harness models the controller's rotation resource state and
// drives it with decision logic. In the red run the decisions are
// transcribed from the pre-fix Live.swift:
//   - hasPendingAudio (Live.swift:59-61) ignored rotation state, so
//     background/interruption handling no-oped during .restarting;
//   - cancelRotationCapture (Live.swift:1739-1757) released the
//     engine/owner only in its .buffering branch via stop();
//   - restartAfterRotation's failure tail (Live.swift:1782-1789) set
//     the phase to .none before cancelling, so no release happened;
//   - stop() retained engine/owner for rotation (Live.swift:2279-2281)
//     and its cancel branch (2349-2354) hit the same no-release path;
//   - stopByUser handled only .buffering, leaving the pipe unfinished
//     and the phase stuck at .restarting after a user stop;
//   - route changes during .restarting were ignored by the guards.
// After the fix the harness uses the production policies from
// LiveProtocol.swift (LivePendingAudioPolicy,
// LiveRotationCleanupPolicy, LiveRotationRestartPolicy), which
// Live.swift now executes.

struct RotationResources {
  var phase: LiveRotationPhase = .none
  var active = false
  var hasCapture = false
  var engineRunning = false
  var tapInstalled = false
  var ownerHeld = false
  var sessionActive = false
  var ownsSession = false
  var pipeFinished = false
  var budgetCancelled = false
  var preservedKept = false
  var status = ""
  var bufferDroppedNoted = false

  var fullyReleased: Bool {
    !engineRunning && !tapInstalled && !ownerHeld && !sessionActive && pipeFinished && budgetCancelled
  }
  mutating func beginBuffering() {
    phase = .buffering; active = true; hasCapture = true
    engineRunning = true; tapInstalled = true; ownerHeld = true
    sessionActive = true; ownsSession = true; preservedKept = true
    pipeFinished = false; budgetCancelled = false
  }
  mutating func stopSessionRelease() {
    // stop(): releases engine/tap/owner/session when not retaining.
    tapInstalled = false; engineRunning = false
    ownerHeld = false; sessionActive = false; ownsSession = false
    active = false
  }
}

// Production-policy-driven controller model (mirrors fixed Live.swift).
struct FixedRotationModel {
  var r = RotationResources()
  var hasPendingAudio: Bool {
    LivePendingAudioPolicy.hasPendingAudio(
      active: r.active, finishing: false, awaitingPlayback: false,
      hasRetryTask: false, hasNextCapture: false, mayStartNext: false,
      hasRotationCapture: r.hasCapture, hasRotationTask: r.phase == .restarting,
      rotationPhase: r.phase)
  }
  mutating func cancelRotationCapture() {
    let actions = LiveRotationCleanupPolicy.actions(
      phase: r.phase, active: r.active, hasCapture: r.hasCapture,
      ownsAudioSession: r.ownsSession, hasAudioOwner: r.ownerHeld,
      audioServicesUnavailable: false)
    guard r.hasCapture else {
      if r.phase == .buffering { r.phase = .none; r.preservedKept = false }
      return
    }
    r.hasCapture = false
    if actions.contains(.cancelBudget) { r.budgetCancelled = true }
    if actions.contains(.finishPipe) { r.pipeFinished = true }
    if r.phase == .restarting { r.bufferDroppedNoted = true }
    if actions.contains(.stopSession) {
      r.phase = .none; r.preservedKept = false
      r.stopSessionRelease()
      return
    }
    if actions.contains(.removeTap) { r.tapInstalled = false }
    if actions.contains(.stopEngine) { r.engineRunning = false }
    if actions.contains(.releaseOwner) { r.ownerHeld = false }
    if actions.contains(.deactivateSession) { r.sessionActive = false; r.ownsSession = false }
    if actions.contains(.clearPreserved) { r.preservedKept = false }
    if r.phase != .restarting { r.phase = .none }
  }
  mutating func stopRetainingRotation() {
    // stop() with retainRotation: engine/owner kept for the restart.
    r.active = false
    r.phase = .restarting
  }
  mutating func stop() {
    // stop(): rotation teardown for .restarting, then release.
    let wasRestarting = r.phase == .restarting
    r.stopSessionRelease()
    if wasRestarting {
      r.phase = .none; r.preservedKept = false
      cancelRotationCapture()
    }
  }
  mutating func restartLoopTail(startSucceeded: Bool) {
    guard LiveRotationRestartPolicy.loopOwnsOutcome(phase: r.phase) else { return }
    r.phase = .none
    if startSucceeded {
      r.active = true
      r.status = "已自动续接"
      if r.bufferDroppedNoted { r.status += "（暂存超时，部分音频未上传）" }
    } else {
      cancelRotationCapture()
      r.preservedKept = false
      r.status += " · 自动续接失败，请手动重新开始"
    }
  }
  mutating func adoptCapture() {
    r.hasCapture = false; r.pipeFinished = false; r.budgetCancelled = false
    r.active = true
  }
}

@main struct ClusterAP105RotationCleanupSmoke {
  static func requireReleased(_ m: FixedRotationModel, _ label: String) {
    precondition(m.r.fullyReleased, "\(label): resources not fully released (engine=\(m.r.engineRunning) tap=\(m.r.tapInstalled) owner=\(m.r.ownerHeld) session=\(m.r.sessionActive) pipeFinished=\(m.r.pipeFinished) budgetCancelled=\(m.r.budgetCancelled))")
    precondition(m.r.phase == .none, "\(label): phase stuck at \(m.r.phase)")
    precondition(!m.r.preservedKept, "\(label): preserved state leaked")
  }

  static func main() {
    // 1. Handshake/authorize failure: start() returns early without
    //    stop(); the restart loop tail must release everything.
    var m1 = FixedRotationModel()
    m1.r.beginBuffering()
    m1.stopRetainingRotation()
    precondition(m1.hasPendingAudio, "handshake failure: restarting must count as pending audio")
    m1.restartLoopTail(startSucceeded: false)
    requireReleased(m1, "handshake failure")
    print("PASS: P1-05 handshake/authorize failure releases engine, tap, owner, session")

    // 2. Background interruption during .restarting: interruptAudio
    //    must see pending audio and stop the restart.
    var m2 = FixedRotationModel()
    m2.r.beginBuffering()
    m2.stopRetainingRotation()
    precondition(m2.hasPendingAudio, "background: restarting must count as pending audio")
    m2.r.status = "应用进入后台，已停止同传，请手动重新开始"
    m2.stop()
    requireReleased(m2, "background interruption")
    m2.restartLoopTail(startSucceeded: false)
    precondition(m2.r.status == "应用进入后台，已停止同传，请手动重新开始",
      "background: loop tail overwrote interruption status")
    print("PASS: P1-05 background interruption during restart releases and keeps status")

    // 3. User stop during .restarting: pipe finished, phase reset,
    //    user status preserved.
    var m3 = FixedRotationModel()
    m3.r.beginBuffering()
    m3.stopRetainingRotation()
    m3.r.phase = .none; m3.r.preservedKept = false
    m3.cancelRotationCapture()
    m3.r.status = "已停止"
    m3.stop()
    requireReleased(m3, "user stop")
    m3.restartLoopTail(startSucceeded: false)
    precondition(m3.r.status == "已停止", "user stop: loop tail overwrote user status")
    print("PASS: P1-05 user stop during restart finishes pipe and keeps status")

    // 4. Permission denied after adoption: stop() releases; loop tail
    //    must not resurrect rotation state.
    var m4 = FixedRotationModel()
    m4.r.beginBuffering()
    m4.stopRetainingRotation()
    m4.adoptCapture()
    m4.r.pipeFinished = true; m4.r.budgetCancelled = true
    m4.r.status = "请允许麦克风权限"
    m4.stop()
    precondition(!m4.r.engineRunning && !m4.r.tapInstalled && !m4.r.ownerHeld && !m4.r.sessionActive,
      "permission denied: stop did not release")
    precondition(m4.r.phase == .none, "permission denied: phase stuck")
    m4.restartLoopTail(startSucceeded: false)
    precondition(m4.r.status == "请允许麦克风权限", "permission denied: status overwritten")
    print("PASS: P1-05 permission denial after adoption releases and keeps status")

    // 5. Route change during .restarting: capture cancelled and
    //    released; restart then proceeds fresh and notes dropped audio.
    var m5 = FixedRotationModel()
    m5.r.beginBuffering()
    m5.stopRetainingRotation()
    m5.cancelRotationCapture()
    precondition(m5.r.fullyReleased, "route change cancel: stale capture not released")
    precondition(m5.r.phase == .restarting, "route change: loop lost outcome ownership")
    precondition(m5.r.bufferDroppedNoted, "route change: dropped buffer not noted")
    precondition(m5.r.preservedKept, "route change: preserved state must survive for fresh restart")
    m5.r.engineRunning = true; m5.r.tapInstalled = true; m5.r.ownerHeld = true
    m5.r.sessionActive = true; m5.r.ownsSession = true
    m5.restartLoopTail(startSucceeded: true)
    precondition(m5.r.active && m5.r.phase == .none, "route change: fresh restart failed")
    precondition(m5.r.status.contains("部分音频未上传"), "route change: dropped audio not surfaced")
    print("PASS: P1-05 route change during restart releases stale capture, restart notes dropped audio")

    // 6. Consecutive rotations: first succeeds, second fails at
    //    handshake; resources released, no state carried over.
    var m6 = FixedRotationModel()
    m6.r.beginBuffering()
    m6.stopRetainingRotation()
    m6.adoptCapture()
    m6.restartLoopTail(startSucceeded: true)
    precondition(m6.r.active && m6.r.phase == .none && m6.r.engineRunning, "consecutive: first rotation failed")
    m6.r.beginBuffering()
    m6.stopRetainingRotation()
    m6.restartLoopTail(startSucceeded: false)
    requireReleased(m6, "consecutive second failure")
    print("PASS: P1-05 consecutive rotations: success then failure leaves no leaked state")

    // 7. Buffering-phase cancel (deadline/loss): stop-session path.
    var m7 = FixedRotationModel()
    m7.r.beginBuffering()
    m7.cancelRotationCapture()
    requireReleased(m7, "buffering cancel")
    print("PASS: P1-05 buffering-phase cancel stops session and releases")

    // 8. Pending-audio matrix spot checks.
    precondition(!LivePendingAudioPolicy.hasPendingAudio(
      active: false, finishing: false, awaitingPlayback: false, hasRetryTask: false,
      hasNextCapture: false, mayStartNext: false, hasRotationCapture: false,
      hasRotationTask: false, rotationPhase: .none), "pending: idle must be false")
    precondition(LivePendingAudioPolicy.hasPendingAudio(
      active: false, finishing: false, awaitingPlayback: false, hasRetryTask: false,
      hasNextCapture: false, mayStartNext: false, hasRotationCapture: true,
      hasRotationTask: false, rotationPhase: .none), "pending: orphaned capture must be true")
    print("PASS: P1-05 pending-audio policy covers rotation capture/task/phase")
    print("PASS: P1-05 all rotation exit paths release or hand off resources (device mic release pending verification)")
  }
}
