// Appended to production controller; AVFAudio and routing are simulated.
extension LiveController {
  @MainActor static func smokeEchoRoute() throws {
    var checks = 0
    func check(_ condition: @autoclosure () -> Bool, _ label: String) {
      precondition(condition(), label); checks += 1
    }
    func controller(playback: Bool) -> LiveController {
      let c = LiveController(); c.active = true; c.playback = playback
      c.resourceSafety.audioOwner = MediaWorkerGate.shared.acquire()!
      return c
    }
    defer { AVAudioSession.outputPorts = []; AVAudioInputNode.failVoiceProcessing = false }
    let privatePorts: [AVAudioSession.Port] = [.headphones, .bluetoothHFP, .bluetoothA2DP, .bluetoothLE, .usbAudio]
    let unsafeRoutes: [[AVAudioSession.Port]] = [[], [.builtInSpeaker], [.builtInReceiver], [.headphones, .builtInSpeaker]]
    for port in privatePorts {
      AVAudioSession.outputPorts = [port]
      let c = controller(playback: true)
      _ = try c.prepareAudio(id: c.generation); c.ready = true
      check(c.engine.inputNode.isVoiceProcessingEnabled, "AEC enabled before capture")
      check(c.installed && c.engine.isRunning, "capture ready")
      check(!c.audioRouteChanged(deviceLost: false) && c.active, "private route preserved")
      c.targetCaption.append("confirmed")
      AVAudioSession.outputPorts = [.builtInSpeaker]
      check(c.audioRouteChanged(deviceLost: false), "override to speaker detected")
      check(!c.active && !c.mayStartNext && c.target == "confirmed", "stop with confirmed captions")
      check(!MediaWorkerGate.shared.isBusy, "owner released")
    }
    for ports in unsafeRoutes {
      AVAudioSession.outputPorts = ports
      let c = controller(playback: true)
      do { _ = try c.prepareAudio(id: c.generation); preconditionFailure("unsafe initial route") }
      catch { check(!c.installed && !c.engine.isRunning, "no capture with unsafe route") }
      c.stop(); check(!MediaWorkerGate.shared.isBusy, "cleanup after unsafe route")
    }
    AVAudioSession.outputPorts = [.headphones]
    AVAudioInputNode.failVoiceProcessing = true
    let failed = controller(playback: true)
    do { _ = try failed.prepareAudio(id: failed.generation); preconditionFailure("AEC fail open") }
    catch { check(!failed.installed && !failed.engine.isRunning, "fail closed on AEC error") }
    failed.stop(); check(!MediaWorkerGate.shared.isBusy, "AEC failure cleanup")
    AVAudioInputNode.failVoiceProcessing = false
    let c = controller(playback: true)
    _ = try c.prepareAudio(id: c.generation); c.ready = true
    c.engine.inputNode.isVoiceProcessingEnabled = false
    check(c.audioRouteChanged(deviceLost: false) && !c.active, "lost AEC stops session")
    let draining = controller(playback: true)
    _ = try draining.prepareAudio(id: draining.generation); draining.ready = true
    draining.queuedFrames = 24000
    draining.finishPlayback(id: draining.generation)
    check(draining.awaitingPlayback, "draining before route change")
    AVAudioSession.outputPorts = [.builtInSpeaker]
    check(draining.audioRouteChanged(deviceLost: false) && !draining.active && !draining.mayStartNext, "drain route failure")
    check(draining.queuedFrames == 0 && !MediaWorkerGate.shared.isBusy, "queued audio discarded")
    let text = controller(playback: false)
    _ = try text.prepareAudio(id: text.generation); text.ready = true
    check(!text.engine.inputNode.isVoiceProcessingEnabled, "text capture processing unchanged")
    check(!text.audioRouteChanged(deviceLost: false) && text.active, "text-only speaker route permitted")
    check(text.audioRouteChanged(deviceLost: true) && !text.active, "physical input loss stops text capture")
    let early = controller(playback: true)
    AVAudioSession.outputPorts = [.headphones]
    try early.prepareHandoffCapture(id: early.generation)
    AVAudioSession.outputPorts = [.builtInReceiver]
    check(early.audioRouteChanged(deviceLost: false) && !early.active, "pre-ready route loss")
    check(early.preparedCapture == nil && early.handoffBudget == nil, "no pre-ready replay")
    let fresh = controller(playback: false)
    check(!fresh.audioRouteChanged(deviceLost: true) && fresh.active, "unowned session notification ignored")
    fresh.stop()
    print("PASS Stage16D4: \(checks) assertions (production controller / simulated AVFAudio routing)")
  }
}
@main struct EchoRouteSmoke { @MainActor static func main() throws { try LiveController.smokeEchoRoute() } }
