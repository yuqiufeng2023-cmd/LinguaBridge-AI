// Appended to the exact production SpeechController by the runner.
extension SpeechController {
  @MainActor static func runAudit() async throws {
    AVAudioApplication.granted = true
    func wait(_ predicate: @escaping @MainActor () -> Bool) async throws {
      for _ in 0..<100 {
        if predicate() { return }
        try await Task.sleep(nanoseconds: 2_000_000)
      }
      fatalError("speech mock callback did not arrive")
    }
    let previousLocalPreference = UserDefaults.standard.object(forKey: "onDeviceSpeech")
    UserDefaults.standard.set(false, forKey: "onDeviceSpeech")
    let offline = SpeechController()
    await offline.start(locale: "it-IT", autoSegment: true, requireOnDevice: true) { _ in }
    precondition(offline.recording && offline.req?.requiresOnDeviceRecognition == true)
    let recOffline = offline.recognizer!
    precondition(try! offline.makeRequest(recOffline).requiresOnDeviceRecognition)
    UserDefaults.standard.set(false, forKey: "onDeviceSpeech")
    precondition(try! offline.makeRequest(recOffline).requiresOnDeviceRecognition)
    offline.cancel()
    SFSpeechRecognizer.localRecognitionSupported = false
    await offline.start(locale: "it-IT", requireOnDevice: true) { _ in fatalError("unsupported local capture") }
    precondition(!offline.recording && !offline.error.isEmpty && !MediaWorkerGate.shared.isBusy)
    SFSpeechRecognizer.localRecognitionSupported = true
    await offline.start(locale: "it-IT") { _ in }
    precondition(offline.recording && offline.req?.requiresOnDeviceRecognition == false)
    offline.cancel()
    UserDefaults.standard.set(true, forKey: "onDeviceSpeech")
    await offline.start(locale: "it-IT", autoSegment: true) { _ in }
    UserDefaults.standard.set(false, forKey: "onDeviceSpeech")
    precondition(offline.recording && (try! offline.makeRequest(offline.recognizer!)).requiresOnDeviceRecognition)
    offline.cancel()
    if let previousLocalPreference { UserDefaults.standard.set(previousLocalPreference, forKey: "onDeviceSpeech") }
    else { UserDefaults.standard.removeObject(forKey: "onDeviceSpeech") }
    print("PASS Stage16G2: 6 production request assertions (platform mocks)")
    // Actual controllers must respect the same process-wide gate as media/PiP.
    let blocker = MediaWorkerGate.shared.acquire()!
    let blocked = SpeechController()
    AVAudioSession.changes = []
    await blocked.start(locale: "zh-CN") { _ in fatalError("blocked capture started") }
    blocked.speak("hello", locale: "it-IT"); blocked.cancel()
    precondition(!blocked.recording && blocked.playing == nil && !blocked.error.isEmpty)
    precondition(MediaWorkerGate.shared.owns(blocker) && AVAudioSession.changes.isEmpty)
    MediaWorkerGate.shared.release(blocker)
    let voice = SpeechController(); voice.speak("ciao", locale: "it-IT")
    let oldUtterance = voice.playing!
    let secondVoice = SpeechController()
    await secondVoice.start(locale: "it-IT") { _ in }
    precondition(!secondVoice.recording && AVAudioSession.changes == [true])
    voice.stopPlayback()
    await secondVoice.start(locale: "it-IT") { _ in }
    precondition(secondVoice.recording && MediaWorkerGate.shared.isBusy)
    let before = AVAudioSession.changes
    voice.finishPlayback(oldUtterance); voice.cancel()
    precondition(AVAudioSession.changes == before && secondVoice.recording)
    secondVoice.cancel(); precondition(!MediaWorkerGate.shared.isBusy)
    print("PASS Stage 8U: ordinary speech/voice vs media gate, handoff and stale playback completion (production controller, platform mocks)")
    let resetVoice = SpeechController()
    var resetCompletions = 0
    await resetVoice.start(locale: "it-IT") { _ in resetCompletions += 1 }
    let staleRecognizer = resetVoice.recognizer!, oldEngine = resetVoice.engine, oldSpeaker = resetVoice.speaker
    staleRecognizer.emit(.init("Buongiorno")); try await wait { resetVoice.text == "Buongiorno" }
    resetVoice.mediaServicesReset()
    precondition(!resetVoice.recording && !MediaWorkerGate.shared.isBusy && resetVoice.takeInterruptedText() == "Buongiorno")
    precondition(resetVoice.engine !== oldEngine && resetVoice.speaker !== oldSpeaker && resetCompletions == 0)
    await resetVoice.start(locale: "it-IT") { _ in resetCompletions += 1 }
    staleRecognizer.emit(.init("stale", final: true)); try await Task.sleep(nanoseconds: 10_000_000)
    precondition(resetVoice.recording && resetVoice.text.isEmpty && resetCompletions == 0)
    resetVoice.cancel()
    resetVoice.speak("ciao", locale: "it-IT"); let staleUtterance = resetVoice.playing!
    resetVoice.mediaServicesReset(); precondition(resetVoice.playing == nil && !MediaWorkerGate.shared.isBusy)
    resetVoice.speak("new", locale: "it-IT"); resetVoice.finishPlayback(staleUtterance)
    precondition(resetVoice.playing != nil && MediaWorkerGate.shared.isBusy)
    resetVoice.stopPlayback()
    print("PASS Stage 8V: media reset preserves partial speech, rebuilds native objects, ignores stale speech/playback callbacks (mocks)")
    let c = SpeechController(); var completions: [String] = []
    await c.start(locale: "zh-CN") { completions.append($0) }
    precondition(c.recording)
    let rec = c.recognizer!, req = c.req!
    rec.emit(.init("你好，部分原文"))
    try await wait { c.text == "你好，部分原文" }
    // The request may not close before an admitted audio callback finishes.
    let gate = c.inputGate
    precondition(gate.beginInput()); c.stop()
    precondition(req.endCalls == 0 && !gate.beginInput())
    gate.endInput(); precondition(req.endCalls == 1)
    rec.emit(nil, AppError(message: "fixture terminal error"))
    try await wait { completions.count == 1 }
    precondition(completions == ["你好，部分原文"] && !c.recording && c.error.isEmpty && !c.warning.isEmpty)
    rec.emit(.init("迟到的结果", final: true))
    try await Task.sleep(nanoseconds: 10_000_000)
    precondition(completions.count == 1 && req.endCalls == 1)
    await c.start(locale: "it-IT") { completions.append($0) }
    let second = c.recognizer!
    second.emit(.init("Buongiorno")); try await wait { c.text == "Buongiorno" }
    c.stop(); second.emit(.init("", final: true))
    try await wait { completions.count == 2 }
    precondition(completions.last == "Buongiorno" && c.error.isEmpty && !c.warning.isEmpty)
    await c.start(locale: "it-IT") { completions.append($0) }
    c.recognizer!.emit(.init("Come stai")); try await wait { c.text == "Come stai" }
    c.stop()
    // Invoke the exact timeout/error terminal path without sleeping eight seconds.
    c.finishOrSalvage(c.sessionID, failure: "timeout fixture")
    precondition(completions.count == 3 && completions.last == "Come stai" && !c.warning.isEmpty && c.error.isEmpty)
    await c.start(locale: "zh-CN") { completions.append($0) }
    c.recognizer!.emit(.init("未确认原文")); try await wait { c.text == "未确认原文" }
    c.recognizer!.emit(nil, AppError(message: "unexpected service loss")); try await wait { !c.recording }
    precondition(completions.count == 3 && !c.error.isEmpty && c.takeInterruptedText() == "未确认原文" && c.takeInterruptedText().isEmpty)
    await c.start(locale: "zh-CN") { completions.append($0) }
    let emptyRec = c.recognizer!; c.stop(); emptyRec.emit(nil, AppError(message: "no text"))
    try await wait { !c.recording }
    precondition(completions.count == 3 && !c.error.isEmpty)
    // Actual controller rotates the recognizer while the original engine/gate stays live.
    let continuous = SpeechController(); var turns: [String] = []
    await continuous.start(locale: "zh-CN", autoSegment: true) { turns.append($0) }
    let originalEngine = continuous.engine, originalGate = continuous.inputGate
    let oldRequest = continuous.req!, rotatingRecognizer = continuous.recognizer!
    let oldCallback = rotatingRecognizer.callback!
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false)!
    func frame(_ count: UInt32) -> AVAudioPCMBuffer { let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!; b.frameLength = count; return b }
    precondition(continuous.requestRouter.append(frame(100)))
    rotatingRecognizer.emit(.init("第一句话")); try await wait { continuous.text == "第一句话" }
    continuous.rotateSegment()
    precondition(continuous.recording && originalEngine.isRunning && oldRequest.endCalls == 1)
    precondition(continuous.requestRouter.append(frame(101)))
    precondition(continuous.requestRouter.append(frame(102)))
    rotatingRecognizer.emit(.init("第一句话", final: true)); try await wait { turns.count == 1 }
    let nextRequest = continuous.req!
    precondition(continuous.engine === originalEngine && continuous.inputGate === originalGate && continuous.recording && nextRequest !== oldRequest)
    precondition(oldRequest.appended == [100] && nextRequest.appended == [101, 102])
    oldCallback(.init("迟到的旧句", final: true), nil)
    try await Task.sleep(nanoseconds: 10_000_000)
    precondition(turns == ["第一句话"] && continuous.text.isEmpty)
    precondition(continuous.requestRouter.append(frame(103)))
    rotatingRecognizer.emit(.init("第二句话")); try await wait { continuous.text == "第二句话" }
    continuous.rotateSegment()
    precondition(continuous.requestRouter.append(frame(104)))
    continuous.stop() // Stop while the old request is awaiting its final result.
    precondition(!originalEngine.isRunning && continuous.recording)
    rotatingRecognizer.emit(.init("第二句话", final: true)); try await wait { turns.count == 2 }
    let tailRequest = continuous.req!
    precondition(tailRequest !== nextRequest && tailRequest.appended == [104] && tailRequest.endCalls == 1)
    rotatingRecognizer.emit(.init("最后一句", final: true)); try await wait { turns.count == 3 }
    precondition(turns == ["第一句话", "第二句话", "最后一句"] && !continuous.recording)
    // Stop while rotating with no tail: no new recognizer, no spurious error.
    let noTail = SpeechController(); var noTailTurns = [String]()
    await noTail.start(locale: "zh-CN", autoSegment: true) { noTailTurns.append($0) }
    let noTailRec = noTail.recognizer!, noTailReq = noTail.req!
    noTailRec.emit(.init("不需要尾段")); try await wait { noTail.text == "不需要尾段" }
    noTail.rotateSegment(); noTail.stop()
    precondition(noTail.requestRouter.captureClosed && noTail.requestRouter.bufferedCount == 0)
    noTailRec.emit(.init("不需要尾段", final: true)); try await wait { !noTail.recording }
    precondition(noTailTurns == ["不需要尾段"] && noTail.error.isEmpty && noTail.req == nil && noTailReq.endCalls == 1)
    // Race: a callback entered before stop, but has not appended PCM when the old final arrives.
    let late = SpeechController(); var lateTurns = [String]()
    await late.start(locale: "it-IT", autoSegment: true) { lateTurns.append($0) }
    let lateRec = late.recognizer!, lateReq = late.req!, lateGate = late.inputGate, lateRouter = late.requestRouter
    let lateCallback = lateRec.callback!
    lateRec.emit(.init("Prima frase")); try await wait { late.text == "Prima frase" }
    late.rotateSegment(); precondition(lateGate.beginInput()); late.stop()
    lateRec.emit(.init("Prima frase", final: true)); try await wait { late.deferredFinal }
    precondition(late.recording && late.req === lateReq && lateTurns.isEmpty && !lateRouter.captureClosed)
    lateCallback(.init("obsolete", final: true), nil)
    try await Task.sleep(nanoseconds: 10_000_000)
    precondition(late.text == "Prima frase" && lateTurns.isEmpty)
    precondition(lateRouter.append(frame(105))); lateGate.endInput()
    try await wait { lateTurns.count == 1 }
    precondition(late.req !== lateReq && late.req!.appended == [105] && late.req!.endCalls == 1)
    lateRec.emit(.init("Ultima frase", final: true)); try await wait { !late.recording }
    precondition(lateTurns == ["Prima frase", "Ultima frase"] && late.error.isEmpty)
    // A drained callback may produce no audio. Also test cancellation before drain completes.
    for cancelBeforeDrain in [false, true] {
      let pending = SpeechController(); var pendingTurns = [String]()
      await pending.start(locale: "zh-CN", autoSegment: true) { pendingTurns.append($0) }
      let r = pending.recognizer!, g = pending.inputGate
      r.emit(.init("原文")); try await wait { pending.text == "原文" }
      pending.rotateSegment(); precondition(g.beginInput()); pending.stop()
      r.emit(.init("原文", final: true)); try await wait { pending.deferredFinal }
      if cancelBeforeDrain { pending.cancel() }
      g.endInput(); try await wait { !pending.recording }
      try await Task.sleep(nanoseconds: 10_000_000)
      precondition(pendingTurns == (cancelBeforeDrain ? [] : ["原文"]) && pending.error.isEmpty && pending.req == nil)
    }
    print("PASS: stop during rotation with empty tail, final before in-flight append, no-audio drain, cancellation during drain and stale callbacks (platform mocks)")
    let router = SpeechRequestRouter()
    let overflowFrame = frame(480_001)
    precondition(!router.append(overflowFrame) && router.bufferedCount == 0)
    let cancelled = SpeechRequestRouter(); precondition(cancelled.append(frame(100)))
    cancelled.cancelPending(); precondition(cancelled.bufferedCount == 0)
    precondition(cancelled.append(frame(100)) && cancelled.bufferedCount == 0)
    print("PASS: request handoff preserves engine and ordered buffers, stale callback rejected, user stop during rotation drains tail, bounded overflow/cancel (platform mocks)")
    // WS-B: recognition tiers map to partial, tail-wait and correction behavior.
    precondition(SpeechRecognitionTier.speed.finalTimeout == 4 && SpeechRecognitionTier.balanced.finalTimeout == 8 && SpeechRecognitionTier.accuracy.finalTimeout == 12)
    precondition(SpeechRecognitionTier.speed.partialPublishInterval == 0 && SpeechRecognitionTier.balanced.partialPublishInterval == 0.08 && SpeechRecognitionTier.accuracy.partialPublishInterval == 0.15)
    precondition(SpeechRecognitionTier.speed.rotationLimit == 25 && SpeechRecognitionTier.balanced.rotationLimit == 45 && SpeechRecognitionTier.accuracy.rotationLimit == 50)
    precondition(SpeechRecognitionTier.speed.silenceScale < SpeechRecognitionTier.balanced.silenceScale && SpeechRecognitionTier.balanced.silenceScale < SpeechRecognitionTier.accuracy.silenceScale)
    precondition(SpeechRecognitionTier.resolved(nil) == .balanced && SpeechRecognitionTier.resolved("accuracy") == .accuracy && SpeechRecognitionTier.resolved("bogus") == .balanced)
    precondition(SpeechRecognitionTier.balanced.label.contains("平衡") && SpeechRecognitionTier.speed.label.contains("速度") && SpeechRecognitionTier.accuracy.label.contains("准确"))
    let lowSegments = [SpeechFinalCorrection.Segment(text: "明天", confidence: 0.9, alternatives: []),
      SpeechFinalCorrection.Segment(text: "见", confidence: 0.2, alternatives: ["建"])]
    precondition(SpeechFinalCorrection.corrected(final: "明天见", alternatives: [], segments: lowSegments, tier: .balanced) == "明天建", "low-confidence segment reviewed")
    precondition(SpeechFinalCorrection.corrected(final: "明天见", alternatives: [], segments: lowSegments, tier: .speed) == "明天见", "speed skips review")
    let shortSegments = [SpeechFinalCorrection.Segment(text: "好", confidence: 0.2, alternatives: ["号"])]
    precondition(SpeechFinalCorrection.corrected(final: "好", alternatives: [], segments: shortSegments, tier: .balanced) == "号", "short replies can be reviewed")
    let digitSegments = [SpeechFinalCorrection.Segment(text: "3", confidence: 0.2, alternatives: ["4"]),
      SpeechFinalCorrection.Segment(text: "点见", confidence: 0.9, alternatives: [])]
    precondition(SpeechFinalCorrection.corrected(final: "3点见", alternatives: [], segments: digitSegments, tier: .accuracy) == "3点见", "digits never change")
    let farSegments = [SpeechFinalCorrection.Segment(text: "明天见", confidence: 0.2, alternatives: ["完全不同的话"])]
    precondition(SpeechFinalCorrection.corrected(final: "明天见", alternatives: [], segments: farSegments, tier: .accuracy) == "明天见", "large edits refused")
    let baseSegments = [SpeechFinalCorrection.Segment(text: "我想去意大利", confidence: 0.8, alternatives: [])]
    let strongAlternative = [SpeechFinalCorrection.Alternative(text: "我想去意大利。", confidence: 0.95)]
    precondition(SpeechFinalCorrection.corrected(final: "我想去意大利", alternatives: strongAlternative, segments: baseSegments, tier: .balanced) == "我想去意大利。", "confidence gap adopts alternative")
    let weakAlternative = [SpeechFinalCorrection.Alternative(text: "我想去意大利。", confidence: 0.88)]
    precondition(SpeechFinalCorrection.corrected(final: "我想去意大利", alternatives: weakAlternative, segments: baseSegments, tier: .balanced) == "我想去意大利", "small gap refused when balanced")
    precondition(SpeechFinalCorrection.corrected(final: "我想去意大利", alternatives: weakAlternative, segments: baseSegments, tier: .accuracy) == "我想去意大利。", "accuracy accepts the smaller gap")
    precondition(SpeechFinalCorrection.corrected(final: "没有备选", alternatives: [], segments: [], tier: .accuracy) == "没有备选", "no alternatives keeps final text")
    let tiered = SpeechController(); var tieredOut: [String] = []
    await tiered.start(locale: "zh-CN", tier: .accuracy) { tieredOut.append($0) }
    tiered.recognizer!.emit(.init("明天见", final: true, segments: [.init("明天", confidence: 0.9), .init("见", confidence: 0.2, alternatives: ["建"])]))
    try await wait { tieredOut.count == 1 }
    precondition(tieredOut == ["明天建"] && !tiered.warning.isEmpty, "accuracy final is reviewed before delivery")
    let speedy = SpeechController(); var speedyOut: [String] = []
    await speedy.start(locale: "zh-CN", tier: .speed) { speedyOut.append($0) }
    speedy.recognizer!.emit(.init("明天见", final: true, segments: [.init("明天", confidence: 0.9), .init("见", confidence: 0.2, alternatives: ["建"])]))
    try await wait { speedyOut.count == 1 }
    precondition(speedyOut == ["明天见"], "speed final is delivered unreviewed")
    let throttled = SpeechController()
    await throttled.start(locale: "zh-CN", tier: .accuracy) { _ in }
    throttled.recognizer!.emit(.init("第一")); try await wait { throttled.text == "第一" }
    throttled.recognizer!.emit(.init("第一句"))
    try await Task.sleep(nanoseconds: 30_000_000)
    precondition(throttled.text == "第一" && throttled.pendingPartialText == "第一句", "rapid partial merged")
    try await Task.sleep(nanoseconds: 250_000_000)
    precondition(throttled.text == "第一句" && throttled.pendingPartialText == nil, "merged partial flushed")
    throttled.cancel()
    print("PASS WS-B: tier parameter mapping, conservative final correction gates, tiered delivery and partial merging (platform mocks)")
    print("PASS: exact ordinary SpeechController callbacks, normal-stop error salvage, empty final salvage, timeout path, unexpected interruption preservation, empty failure, one completion, stale callbacks and request drain")
  }
}
@main struct SpeechControllerSmoke {
  @MainActor static func main() async throws { try await SpeechController.runAudit() }
}
