// Appended to the production controller. Tagged PCM comes from simulated AVFAudio.
extension LiveController {
  @MainActor static func smokeParallelHandoff() async throws {
    var checks = 0
    func check(_ condition: @autoclosure () -> Bool, _ label: String) {
      precondition(condition(), label); checks += 1
    }
    let zh = Language(id: "zh-CN", name: "中文", english: "Chinese")
    let it = Language(id: "it-IT", name: "Italiano", english: "Italian")
    let provider = Provider(name: "fixture", base: "https://example.invalid/v1", model: "fixture", mode: .chat)
    let speechKey = "fixture-voice-key", textKey = "fixture-text-key"
    let model = LockedTranscriptionProtocol.model
    func make(_ locked: Bool = true, playback: Bool = false) throws -> (LiveController, AsyncStream<Data>) {
      let c = LiveController(); c.active = true; c.playback = playback
      c.resourceSafety.audioOwner = MediaWorkerGate.shared.acquire()!
      c.configuration = .init(backend: .openAI, model: model, key: speechKey, from: zh, to: it,
        playback: playback, custom: "fixture", noiseReduction: .off)
      if locked { c.lockedPlan = .init(code: "zh", provider: provider, key: textKey, from: zh, to: it, custom: "fixture") }
      let stream = try c.prepareAudio(id: c.generation); c.ready = true
      return (c, stream)
    }
    func feed(_ tap: ((AVAudioPCMBuffer, AVAudioTime) -> Void)?, _ tag: Int16, _ time: Int64) {
      let b = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false)!, frameCapacity: 480)!
      b.frameLength = 480; b.testTag = tag
      tap?(b, AVAudioTime(isSampleTimeValid: true, sampleTime: time))
    }
    func bytes(_ tag: UInt8) -> Data { Data(Array(repeating: [tag,0], count: 240).flatMap { $0 }) }
    func compatible(_ c: LiveController, from: Language = it, to: Language = zh, key: String = speechKey, p: Provider? = provider, tk: String = textKey) -> Bool {
      guard let n = c.nextCapture else { return false }
      return c.compatibleNextCapture(n, backend: .openAI, model: model, key: key, from: from, to: to,
        playback: false, custom: "fixture", noiseReduction: .off, provider: p, translationKey: tk, automatic: false)
    }
    AVAudioConverter.simulatePCM = true
    defer { AVAudioConverter.simulatePCM = false; AVAudioSession.outputPorts = [] }
    for locked in [true, false] {
      let (c, oldStream) = try make(locked)
      let owner = c.resourceSafety.audioOwner!, oldEngine = c.engine, oldLoss = c.captureLoss, oldID = c.generation
      let oldTap = c.engine.inputNode.testTap
      feed(oldTap, 11, 0)
      c.sourceCaption.append("confirmed original"); c.targetCaption.append("confirmed translation")
      c.queueReverseCapture()
      check(c.active && c.finishing && c.capturingNextTurn, "new capture while old generation drains")
      check(c.engine === oldEngine && c.engine.isRunning && c.engine.inputNode.testInstalls == 1 && c.engine.inputNode.testRemovals == 0, "single engine and continuously installed tap")
      check(c.generation == oldID && c.captureLoss === oldLoss && c.sendTask == nil, "old transport untouched; new stream has no consumer")
      check(c.nextCapture?.pipe.loss !== oldLoss, "independent accounting")
      let newTap = c.engine.inputNode.testTap
      feed(newTap, 22, 480); feed(newTap, 23, 960)
      var old = oldStream.makeAsyncIterator()
      let oldFirst = await old.next(); let oldEnd = await old.next()
      check(oldFirst == bytes(11) && oldEnd == nil, "only old input reached old stream")
      check(oldLoss.accounting.captured == 480, "old byte accounting excludes next turn")
      check(c.nextCapture?.pipe.loss.accounting.captured == 960, "new byte accounting excludes old turn")
      if locked { check(c.nextCapture?.pipe.loss.accounting.inputFrames == 960, "new timestamp accounting") }
      check(compatible(c, p: locked ? provider : nil, tk: locked ? textKey : ""), "opposite direction valid")
      check(!compatible(c, from: zh, to: it, p: locked ? provider : nil, tk: locked ? textKey : ""), "same direction rejected")
      check(!compatible(c, key: "other-key", p: locked ? provider : nil, tk: locked ? textKey : ""), "changed voice key rejected")
      c.stop("normal", allowRestart: true)
      check(!c.active && c.mayStartNext && c.capturingNextTurn && c.engine === oldEngine, "old stop retains new capture")
      check(c.source == "confirmed original" && c.target == "confirmed translation", "old captions retained")
      check(MediaWorkerGate.shared.owns(owner) && MediaWorkerGate.shared.acquire() == nil, "gate retained across inactive boundary")
      feed(newTap, 24, 1440)
      let n = c.nextCapture!
      c.active = true; c.generation = UUID(); c.adoptNextCapture(n)
      check(c.nextCapture == nil && c.bufferingHandoff && c.installed && c.captureLoss === n.pipe.loss && c.engine === oldEngine, "exactly one adoption without second tap")
      check(c.engine.inputNode.testInstalls == 1 && c.engine.inputNode.testRemovals == 0, "no restart on adoption")
      do { _ = try c.takeHandoffCapture(id: oldID); preconditionFailure("stale ready") } catch { checks += 1 }
      let new = try c.takeHandoffCapture(id: c.generation)!
      check(!c.bufferingHandoff && c.preparedCapture == nil, "ready consumes once")
      let duplicate = try c.takeHandoffCapture(id: c.generation)
      check(duplicate == nil, "no duplicate stream transfer")
      feed(newTap, 25, 1920)
      var itNew = new.makeAsyncIterator()
      for tag: UInt8 in [22,23,24,25] {
        let chunk = await itNew.next(); check(chunk == bytes(tag), "new stream retains original order")
      }
      check(c.captureLoss.accounting.captured == 1920, "no duplicate bytes")
      check(!c.captureLoss.occurred, "continued tap does not poison new capture")
      c.stop(); check(!MediaWorkerGate.shared.isBusy && !oldEngine.isRunning && oldEngine.inputNode.testTap == nil && oldEngine.inputNode.testRemovals == 1, "new stop releases owner and tap exactly once")
      feed(oldTap, 100, 2400)
      check(c.captureLoss.accounting.captured == 1920, "retired physical tap cannot route late callbacks")
    }
    for reason in ["cancel", "failure", "route", "expired", "mismatch", "sameDirection", "oldAbnormal", "reset"] {
      let (c, old) = try make()
      c.queueReverseCapture(); let n = c.nextCapture!, e = c.engine
      var iterator = old.makeAsyncIterator(); _ = await iterator.next() // complete mocked converter drain
      if reason == "cancel" { c.cancelQueuedCapture(); check(c.active && c.finishing, "cancel keeps old text drain") }
      else if reason == "failure" { c.cancelQueuedCapture("fixture failed"); check(!c.queuedCaptureIssue.isEmpty, "failure reported") }
      else if reason == "route" { check(c.audioRouteChanged(deviceLost: false, routeNotification: true), "route override closes pending") }
      else if reason == "expired" { n.budget.cancel(); c.stop("normal", allowRestart: true); check(!c.mayStartNext, "expired cannot restart") }
      else if reason == "oldAbnormal" { c.stop("broken", allowRestart: false); check(!c.mayStartNext, "old abnormal cannot upload staged audio") }
      else if reason == "reset" { c.mediaServicesReset(); check(!c.mayStartNext, "reset cancels") }
      else {
        c.stop("normal", allowRestart: true)
        let f = reason == "sameDirection" ? zh : it, t = reason == "sameDirection" ? it : zh
        // The real start path rejects before creating any socket.
        await c.start(backend: .openAI, model: model, key: reason == "mismatch" ? "changed-key" : speechKey,
          from: f, to: t, playback: false, custom: "fixture", noiseReduction: .off,
          lockedTranslationProvider: provider, translationKey: textKey, earlyHandoff: true, authorize: { true })
        check(c.socket == nil && !c.active && !c.mayStartNext, "mismatch before network")
      }
      check(c.nextCapture == nil && !c.capturingNextTurn && n.pipe.loss.inputCancelled && n.budget.remaining() == 0, "pending discarded")
      check(!e.isRunning && e.inputNode.testTap == nil, "pending mic released")
      c.stop(); check(!MediaWorkerGate.shared.isBusy, "owner not leaked")
    }
    let (pending, old) = try make()
    pending.queueReverseCapture(); var iter = old.makeAsyncIterator(); _ = await iter.next()
    pending.stop("normal", allowRestart: true)
    pending.cancelQueuedCapture("expired before launch")
    check(!pending.active && !pending.mayStartNext && !MediaWorkerGate.shared.isBusy, "inactive gap cancellation")
    await pending.start(backend: .openAI, model: model, key: speechKey, from: it, to: zh, playback: false,
      custom: "fixture", noiseReduction: .off, lockedTranslationProvider: provider, translationKey: textKey, earlyHandoff: true, authorize: { true })
    check(!pending.active && pending.socket == nil && !MediaWorkerGate.shared.isBusy, "expired launch cannot create new socket")
    AVAudioSession.outputPorts = [.bluetoothA2DP]
    let (audio, legacyOld) = try make(false, playback: true)
    audio.queueReverseCapture(); check(audio.finishing && audio.nextCapture == nil && !audio.capturingNextTurn, "non-duplex playback route retains conservative handoff")
    var legacyIterator = legacyOld.makeAsyncIterator(); _ = await legacyIterator.next(); audio.stop()
    for rate in [16_000.0,24_000.0] {
      let b = LiveHandoffBudget(sampleRate: rate, now: 100, parallel: true)!
      check(b.maximumChunks == 6_000 && b.isParallel && b.remaining(now: 100) == 60, "parallel limits")
      check(b.admit(Int(rate*120), now: 159.9), "60 seconds exact bytes")
      check(!b.admit(2, now: 159.9) && !b.open(now: 159.9), "overflow fail closed")
      let d = LiveHandoffBudget(sampleRate: rate, now: 100, parallel: true)!
      check(d.remaining(now: 159) == 1 && !d.open(now: 160), "inclusive deadline")
      let chunks = LiveHandoffBudget(sampleRate: rate, now: 100, parallel: true)!
      for _ in 0..<LiveHandoffBudget.parallelChunks { check(chunks.admit(2, now: 101), "bounded fragments") }
      check(!chunks.admit(2, now: 101), "fragment overflow")
    }
    print("PASS Stage16D4B: \(checks) assertions (production controller / tagged simulated PCM)")
  }
}
@main struct ParallelHandoffSmoke { @MainActor static func main() async throws { try await LiveController.smokeParallelHandoff() } }
