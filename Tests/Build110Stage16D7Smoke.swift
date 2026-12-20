// Appended to the production controller, with simulated AVFAudio and tagged PCM.
extension LiveController {
  @MainActor static func smokePlaybackHandoff() async throws {
    var checks = 0
    func check(_ condition: @autoclosure () -> Bool, _ label: String) {
      precondition(condition(), label); checks += 1
    }
    let zh = Language(id: "zh-CN", name: "中文", english: "Chinese")
    let it = Language(id: "it-IT", name: "Italiano", english: "Italian")
    let key = "fixture-voice-key", model = "fixture"
    func make(_ backend: LiveBackend = .openAI) throws -> (LiveController, AsyncStream<Data>) {
      let c = LiveController(); c.active = true; c.playback = true; c.backend = backend
      c.resourceSafety.audioOwner = MediaWorkerGate.shared.acquire()!
      c.configuration = .init(backend: backend, model: model, key: key, from: zh, to: it,
        playback: true, custom: "fixture", noiseReduction: .off)
      let stream = try c.prepareAudio(id: c.generation); c.ready = true
      return (c, stream)
    }
    func feed(_ tap: ((AVAudioPCMBuffer, AVAudioTime) -> Void)?, _ tag: Int16, _ time: Int64) {
      let b = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false)!, frameCapacity: 480)!
      b.frameLength = 480; b.testTag = tag
      tap?(b, AVAudioTime(isSampleTimeValid: true, sampleTime: time))
    }
    func valid(_ c: LiveController, _ backend: LiveBackend, playback: Bool = true) -> Bool {
      guard let n = c.nextCapture else { return false }
      return c.compatibleNextCapture(n, backend: backend, model: model, key: key, from: it, to: zh,
        playback: playback, custom: "fixture", noiseReduction: .off, provider: nil, translationKey: "", automatic: false)
    }
    func bytes(_ tag: UInt8, _ b: LiveBackend) -> Data { Data(Array(repeating: [tag,0], count: Int(b.rate / 100)).flatMap { $0 }) }
    AVAudioConverter.simulatePCM = true
    defer { AVAudioConverter.simulatePCM = false; AVAudioSession.outputPorts = [] }
    for backend in [LiveBackend.openAI, .gemini] {
      for port in [AVAudioSession.Port.headphones, .bluetoothHFP] {
        for alreadyDraining in [false, true] {
          AVAudioSession.outputPorts = [port]
          let (c, stream) = try make(backend)
          let old = c.engine.inputNode.testTap, oldID = c.generation, engine = c.engine, player = c.player
          feed(old, 11, 0)
          c.targetCaption.append("confirmed")
          c.play(Data(repeating: 0, count: 480), id: oldID)
          check(c.queuedFrames == 240 && player.isPlaying, "old audio queued")
          let callback = player.testCompletions[0]
          if alreadyDraining { c.finishPlayback(id: oldID) }
          // In a real drain the old stream was consumed. Test direct drain's cancellation separately.
          c.queueReverseCapture()
          check(c.finishing && c.capturingNextTurn && c.nextCapture != nil, "explicit reverse tap during playback")
          check(c.engine === engine && c.player === player && engine.isRunning && engine.inputNode.isVoiceProcessingEnabled, "single AEC engine and old player retained")
          check(engine.inputNode.testInstalls == (alreadyDraining ? 2 : 1) && engine.inputNode.testRemovals == (alreadyDraining ? 1 : 0), "immediate handoff keeps tap; late request installs fresh tap")
          let n = c.nextCapture!, new = engine.inputNode.testTap
          check(valid(c, backend) && !valid(c, backend, playback: false), "next route and playback snapshot match")
          if alreadyDraining { feed(old, 99, 480) } // removed physical tap must be retired
          feed(new, 22, 480)
          var oldIter = stream.makeAsyncIterator()
          let first = await oldIter.next(); let end = await oldIter.next()
          check(first == bytes(11, backend) && end == nil, "no new PCM sent to old stream")
          if !alreadyDraining { c.finishPlayback(id: oldID) }
          check(c.awaitingPlayback && c.nextCapture?.pipe.loss === n.pipe.loss && engine.inputNode.testTap != nil, "transport close does not remove staged tap")
          feed(new, 23, 960)
          callback(.dataPlayedBack)
          for _ in 0..<100 where c.active { await Task.yield() }
          check(!c.active && c.mayStartNext && c.nextCapture != nil && engine.isRunning, "playback completion keeps new capture")
          check(c.target == "confirmed", "confirmed caption preserved")
          c.active = true; c.generation = UUID(); c.adoptNextCapture(n)
          check(c.player === player && c.engine === engine && c.installed && c.bufferingHandoff, "adopt player and mic without rebuild")
          let adopted = try c.takeHandoffCapture(id: c.generation)!
          let duplicate = try c.takeHandoffCapture(id: c.generation)
          check(duplicate == nil, "single adoption")
          c.play(Data(repeating: 0, count: 960), id: c.generation)
          callback(.dataPlayedBack) // old completion must not decrement new queue
          await Task.yield()
          check(c.queuedFrames == 480, "stale playback completion ignored")
          var nextIter = adopted.makeAsyncIterator()
          let a = await nextIter.next(), b = await nextIter.next()
          check(a == bytes(22, backend) && b == bytes(23, backend), "staged PCM retains order and direction")
          c.stop(); check(!MediaWorkerGate.shared.isBusy && !engine.isRunning, "final release")
        }
      }
    }
    for port in [AVAudioSession.Port.bluetoothA2DP, .bluetoothLE, .usbAudio] {
      AVAudioSession.outputPorts = [port]
      let (c, _) = try make()
      c.queueReverseCapture()
      check(c.finishing && c.nextCapture == nil && c.engine.isRunning, "unverified duplex route serial fallback")
      c.stop(); check(!MediaWorkerGate.shared.isBusy, "serial cleanup")
    }
    for reason in ["cancel", "skip", "route", "aec", "abnormal", "expiry", "beforeReady", "beforeAdopt", "interrupt"] {
      AVAudioSession.outputPorts = [.headphones]
      let (c, _) = try make(); let e = c.engine
      c.play(Data(repeating: 0, count: 480), id: c.generation)
      c.queueReverseCapture(); let n = c.nextCapture!
      if reason == "cancel" {
        c.cancelQueuedCapture(); check(c.active && c.finishing && e.isRunning && c.queuedFrames == 240 && e.inputNode.testTap == nil, "cancel keeps old player but removes staged mic")
      } else if reason == "skip" {
        c.finishPlayback(id: c.generation); c.skipEndingAudio()
        check(!c.active && c.mayStartNext && c.nextCapture != nil && e.isRunning, "explicit skip retains next capture")
      } else if reason == "route" || reason == "aec" {
        if reason == "route" { AVAudioSession.outputPorts = [.bluetoothA2DP] }
        else { e.inputNode.isVoiceProcessingEnabled = false }
        check(c.audioRouteChanged(deviceLost: false) && !c.active && !c.mayStartNext, "lost duplex safety stops both")
      } else if reason == "abnormal" {
        c.finishPlayback(id: c.generation, message: "failure", allowRestart: false)
        check(c.awaitingPlayback && c.nextCapture == nil && e.isRunning, "abnormal old close discards next immediately but drains confirmed playback")
      } else if reason == "expiry" {
        n.budget.cancel(); c.stop("normal", allowRestart: true)
        check(!c.active && !c.mayStartNext, "expired next not retained")
      } else if reason == "beforeReady" || reason == "beforeAdopt" {
        c.finishPlayback(id: c.generation); c.skipEndingAudio()
        check(c.nextCapture != nil, "pending retained before next handshake")
        if reason == "beforeAdopt" {
          e.inputNode.isVoiceProcessingEnabled = false
          check(!valid(c, .openAI), "reject invalid route before adoption")
          c.cancelQueuedCapture("unsafe")
        } else {
          c.active = true; c.generation = UUID(); c.adoptNextCapture(n)
          AVAudioSession.outputPorts = [.usbAudio]
          do { _ = try c.takeHandoffCapture(id: c.generation); preconditionFailure("unsafe upload") } catch { checks += 1 }
        }
      } else { _ = c.interruptAudio("fixture interruption"); check(!c.active && !c.mayStartNext, "interruption discards pending") }
      c.stop(); c.cancelQueuedCapture()
      check(n.pipe.loss.inputCancelled && n.budget.remaining() == 0 && !MediaWorkerGate.shared.isBusy && !e.isRunning, "no pending audio survives cancellation")
    }
    print("PASS Stage16D7: \(checks) assertions (production controller / simulated duplex routing and PCM)")
  }
}
@main struct PlaybackHandoffSmoke { @MainActor static func main() async throws { try await LiveController.smokePlaybackHandoff() } }
