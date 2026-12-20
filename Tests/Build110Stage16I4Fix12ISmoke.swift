// Runs the exact controller with the existing Apple-platform mocks.
extension LiveController {
  @MainActor static func testReconnectAuthorization() async {
    let p = Provider(name: "fixture", base: "https://api.openai.com/v1", model: "fixture", mode: .responses)
    var altered = p; altered.base = "https://example.invalid/v1"
    let expected = "fixture-key"
    var count = 0
    for candidate in [Optional(p), Optional(altered), nil] {
      for key in [Optional(expected), Optional("new-key"), Optional(""), nil] {
        for available in [true, false] {
          precondition(LiveCredentialAuthorization.permits(expected: p, key: expected, current: candidate, currentKey: key, configurationAvailable: available) == (available && candidate == p && key == expected))
          count += 1
        }
      }
    }
    let from = Language(id: "it-IT", name: "意大利语", english: "Italian")
    let to = Language(id: "zh-CN", name: "简体中文", english: "Chinese")
    func fixture() -> LiveController {
      let c = LiveController()
      c.configuration = .init(backend: .openAI, model: "fixture", key: expected, from: from, to: to,
        playback: false, custom: "", noiseReduction: .off)
      c.active = true; c.ready = true; c.reconnectEnabled = true; c.sessionBudget = .init()
      c.sourceCaption.append("confirmed")
      return c
    }
    let denied = fixture(); denied.authorizeConnection = { false }
    denied.transportFailed(URLError(.networkConnectionLost), fallback: "failed")
    precondition(!denied.active && denied.retryTask == nil && denied.attempts == 0 && denied.source == "confirmed" + LiveConnectionCaptionMarker.configurationChanged)
    count += 1
    let pending = fixture(); var valid = true
    pending.authorizeConnection = { valid }
    pending.transportFailed(URLError(.networkConnectionLost), fallback: "failed")
    precondition(pending.retryTask != nil && pending.active && pending.attempts == 1)
    count += 1
    let queued = pending.retryTask!; valid = false
    await queued.value
    precondition(!pending.active && pending.socket == nil && pending.session == nil && pending.retryTask == nil && pending.source == "confirmed" + LiveConnectionCaptionMarker.interrupted + LiveConnectionCaptionMarker.configurationChanged)
    count += 1
    let handshake = fixture(); handshake.ready = false; handshake.authorizeConnection = { false }
    let id = handshake.generation
    precondition(!handshake.acceptHandshake(id: id, until: .now.advanced(by: .seconds(15))))
    precondition(!handshake.active && handshake.generation != id && handshake.source == "confirmed")
    count += 2
    let stale = fixture(); stale.ready = false; var checked = 0
    stale.authorizeConnection = { checked += 1; return true }
    precondition(!stale.acceptHandshake(id: UUID(), until: .now.advanced(by: .seconds(15))) && checked == 0 && stale.active)
    count += 1; stale.stop()
    let start = LiveController()
    await start.start(backend: .openAI, model: "fixture", key: expected, from: from, to: to,
      playback: false, custom: "", authorize: { false })
    precondition(!start.active && start.socket == nil && start.session == nil && !MediaWorkerGate.shared.isBusy)
    count += 1
    // Cluster D: pre-send recheck. Authorization passes the entry guard but
    // is revoked while the permission prompt resolves; start must abort at
    // the connectionAuthorized recheck before any socket exists.
    AVAudioApplication.granted = true
    let revoked = LiveController(); var authorizeCalls = 0
    await revoked.start(backend: .openAI, model: "fixture", key: expected, from: from, to: to,
      playback: false, custom: "", authorize: { authorizeCalls += 1; return authorizeCalls == 1 })
    precondition(authorizeCalls >= 2, "start rechecks authorization before sending")
    precondition(!revoked.active && revoked.socket == nil && revoked.session == nil && !MediaWorkerGate.shared.isBusy)
    count += 2
    // Cluster D: rotation with authorization already revoked at stop time.
    // stop() must cancel the rotation instead of restarting, with no socket.
    let rotationDenied = fixture()
    rotationDenied.rotationState = .buffering
    rotationDenied.authorizeConnection = { false }
    rotationDenied.stop()
    precondition(rotationDenied.rotationState == .none && rotationDenied.rotationPreserved == nil)
    precondition(!rotationDenied.active && rotationDenied.socket == nil && rotationDenied.session == nil && rotationDenied.rotationTask == nil)
    precondition(rotationDenied.status.contains("自动续接已取消"))
    count += 3
    // Cluster D: rotation authorized at stop time but revoked before the
    // restart's start() entry recheck. The restart must abort pre-send:
    // no socket, no session, rotation state cleaned up.
    let rotationRevoked = fixture()
    rotationRevoked.rotationState = .buffering
    var rotationValid = true; var rotationChecks = 0
    rotationRevoked.authorizeConnection = { rotationChecks += 1; return rotationValid }
    rotationRevoked.stop()
    // The restart task is scheduled on the main actor but has not run yet;
    // revoke now so its start() entry recheck observes the revocation.
    rotationValid = false
    let restartTask = rotationRevoked.rotationTask
    precondition(restartTask != nil, "rotation restart scheduled while authorized")
    await restartTask?.value
    precondition(rotationChecks >= 2, "rotation rechecks authorization at restart")
    precondition(!rotationRevoked.active && rotationRevoked.socket == nil && rotationRevoked.session == nil)
    precondition(rotationRevoked.rotationState == .none && rotationRevoked.rotationTask == nil)
    precondition(rotationRevoked.status.contains("自动续接失败"))
    count += 5
    print("PASS Fix12I: \(count) credential/actual controller assertions; no network")
  }
}
@main struct Fix12ISmoke { @MainActor static func main() async { await LiveController.testReconnectAuthorization() } }
