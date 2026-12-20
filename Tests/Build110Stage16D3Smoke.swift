// Appended to the production controller for a portable regression; native AVFAudio is mocked.
extension LiveController {
  @MainActor static func smokeTurnHandoff() {
    let c = LiveController()
    c.skipEndingAudio()
    precondition(!c.skippedEndingAudio && !c.canSkipEndingAudio)
    c.active = true; c.ready = true; c.playback = true
    c.resourceSafety.audioOwner = MediaWorkerGate.shared.acquire()!
    let owner = c.resourceSafety.audioOwner!, generation = c.generation
    c.sourceCaption.append("confirmed original")
    c.targetCaption.append("confirmed translation")
    c.queuedFrames = 24000
    c.skipEndingAudio()
    precondition(c.queuedFrames == 24000 && !c.skippedEndingAudio)
    c.finishing = true
    let epoch = c.playbackEpoch
    precondition(c.canSkipEndingAudio)
    c.skipEndingAudio()
    precondition(c.skippedEndingAudio && !c.canSkipEndingAudio && c.queuedFrames == 0)
    precondition(c.active && c.generation == generation && c.playbackEpoch != epoch)
    precondition(MediaWorkerGate.shared.owns(owner))
    c.play(Data([0,0]), id: generation) // late delta must not play or stop the session
    precondition(c.active && c.queuedFrames == 0)
    c.skipEndingAudio()
    precondition(c.active && c.generation == generation)
    c.finishPlayback(id: generation, message: "normal", allowRestart: true)
    precondition(!c.active && c.mayStartNext && !MediaWorkerGate.shared.isBusy)
    precondition(c.source == "confirmed original" && c.target == "confirmed translation")
    precondition(c.status.contains("已跳过剩余译音"))
    for normal in [true, false] {
      let d = LiveController()
      d.active = true; d.ready = true; d.playback = true; d.finishing = true
      d.resourceSafety.audioOwner = MediaWorkerGate.shared.acquire()!
      d.queuedFrames = 24000
      d.finishPlayback(id: d.generation, message: "drain", allowRestart: normal)
      precondition(d.awaitingPlayback && d.active && d.canSkipEndingAudio)
      d.skipEndingAudio()
      precondition(!d.active && d.mayStartNext == normal && !MediaWorkerGate.shared.isBusy)
      precondition(d.status.contains("已跳过剩余译音"))
    }
    let noPlayback = LiveController(); noPlayback.active = true; noPlayback.finishing = true
    noPlayback.skipEndingAudio()
    precondition(!noPlayback.skippedEndingAudio && !noPlayback.canSkipEndingAudio)
    noPlayback.stop()
    print("PASS Stage16D3: explicit playback skip, late delta, gate ownership, normal/abnormal drain, caption preservation (platform mocks)")
  }
}
@main struct TurnHandoffSmoke { @MainActor static func main() { LiveController.smokeTurnHandoff() } }
