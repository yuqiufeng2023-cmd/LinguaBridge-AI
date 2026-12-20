// Deterministic HTTP fixture: never sends requests to a remote service.
final class LockedHTTPFixture: URLProtocol {
  static var outcomes: [Int] = []
  static var calls = 0
  static var responseTexts = [String]()
  static var requestBodies = [String]()
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    Self.calls += 1
    if let data = request.httpBody { Self.requestBodies.append(String(decoding: data, as: UTF8.self)) }
    else if let stream = request.httpBodyStream {
      stream.open(); defer { stream.close() }
      var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
      while data.count <= 65536 {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count <= 0 { break }
        data.append(contentsOf: buffer.prefix(count))
      }
      Self.requestBodies.append(String(decoding: data, as: UTF8.self))
    }
    let code = Self.outcomes.isEmpty ? 500 : Self.outcomes.removeFirst()
    let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"application/json"])!
    let body: Data
    if code == 200 {
      let text = Self.responseTexts.isEmpty ? "Buongiorno" : Self.responseTexts.removeFirst()
      body = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content":text], "finish_reason":"stop"]]])
    } else { body = Data(#"{"error":{"code":"test"}}"#.utf8) }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: body); client?.urlProtocolDidFinishLoading(self)
  }
}
// Appended to the exact production controller by run-locked-controller-smoke.sh.
// This harness simulates ASR events synchronously on MainActor, never opens a
// microphone or network connection, and never invokes the scheduled text request.
extension LiveController {
  @MainActor static func smokeLockedController() async throws {
    let provider = Provider(name: "test", base: "https://example.invalid/v1", model: "test", mode: .chat)
    let plan = LockedPlan(code: "zh-cn", provider: provider, key: "fake-key-never-sent",
      from: Language(id: "zh-CN", name: "简体中文", english: "Chinese"),
      to: Language(id: "it-IT", name: "意大利语", english: "Italian"), custom: "")
    let reserved = MediaWorkerGate.shared.acquire()!
    let blocked = LiveController(); blocked.sourceCaption.append("existing caption")
    AVAudioSession.changes = []
    await blocked.start(backend: .openAI, model: "fixture", key: "fake", from: plan.from, to: plan.to, playback: false, custom: "", authorize: { true })
    precondition(!blocked.active && blocked.source == "existing caption" && MediaWorkerGate.shared.owns(reserved))
    blocked.stop(); precondition(AVAudioSession.changes.isEmpty && MediaWorkerGate.shared.owns(reserved))
    MediaWorkerGate.shared.release(reserved)
    AVAudioApplication.granted = false
    await blocked.start(backend: .openAI, model: "fixture", key: "fake", from: plan.from, to: plan.to, playback: false, custom: "", authorize: { true })
    precondition(!blocked.active && !MediaWorkerGate.shared.isBusy && AVAudioSession.changes.isEmpty)
    print("PASS Stage 8U: live conflict preserves captions, denied mic releases owner, stale stop cannot deactivate other feature (platform mocks)")
    let resetLive = LiveController()
    resetLive.active = true; resetLive.ready = true; resetLive.sourceCaption.append("confirmed")
    resetLive.resourceSafety.audioOwner = MediaWorkerGate.shared.acquire()!
    let resetGeneration = resetLive.generation
    resetLive.retryTask = Task { try? await Task.sleep(nanoseconds: 10_000_000_000) }
    let oldRetry = resetLive.retryTask!
    resetLive.mediaServicesReset()
    precondition(!resetLive.active && resetLive.generation != resetGeneration && resetLive.source == "confirmed")
    precondition(resetLive.retryTask == nil && oldRetry.isCancelled && !MediaWorkerGate.shared.isBusy && !resetLive.mayStartNext)
    let unrelated = MediaWorkerGate.shared.acquire()!
    resetLive.mediaServicesReset(); precondition(MediaWorkerGate.shared.owns(unrelated))
    MediaWorkerGate.shared.release(unrelated)
    print("PASS Stage 8V: media reset cancels pending reconnect, retains captions and does not release unrelated owner (mocks)")
    func fixture() -> LiveController {
      let c = LiveController()
      c.active = true; c.ready = true; c.lockedPlan = plan
      return c
    }
    func add(_ c: LiveController, number: Int, text: String, overridePlan: LockedPlan? = nil) throws {
      let item = "item-\(number)"
      try c.lockedTurns.request(.init(bytes: 4800, hasSignal: true, at: Double(number)))
      try c.lockedTurns.acknowledge(item, predecessor: number == 1 ? .root : .item("item-\(number-1)"))
      try c.lockedTurns.finish(item, text)
      try c.flushLockedFinals(plan: overridePlan ?? plan, id: c.generation)
    }
    let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24000, channels: 1, interleaved: true)!
    let converter = AVAudioConverter(from: format, to: format)!
    converter.scripted = [(.haveData, 20), (.inputRanDry, 0), (.endOfStream, 7)]
    var frames: [AVAudioFrameCount] = []; var failures: [String] = []
    LivePCMDrain.run(converter: converter, format: format, cancelled: { false }, yield: { frames.append($0.frameLength) }, fail: { failures.append($0) })
    precondition(frames == [20, 7] && failures.isEmpty && converter.requested.allSatisfy { $0 == .endOfStream })
    let brokenConverter = AVAudioConverter(from: format, to: format)!
    brokenConverter.scripted = [(.error, 12)]
    LivePCMDrain.run(converter: brokenConverter, format: format, cancelled: { false }, yield: { _ in fatalError("error audio delivered") }, fail: { failures.append($0) })
    precondition(failures.count == 1)
    let stalledConverter = AVAudioConverter(from: format, to: format)!
    LivePCMDrain.run(converter: stalledConverter, format: format, cancelled: { false }, yield: { _ in fatalError("empty audio delivered") }, fail: { failures.append($0) })
    precondition(failures.count == 2 && stalledConverter.requested.count == 32)
    let cancelledConverter = AVAudioConverter(from: format, to: format)!
    LivePCMDrain.run(converter: cancelledConverter, format: format, cancelled: { true }, yield: { _ in fatalError("cancelled audio delivered") }, fail: { _ in fatalError("cancel treated as failure") })
    precondition(cancelledConverter.requested.isEmpty)
    print("PASS: exact production PCM end-of-stream drain preserves final nonempty output, skips empty output, bounds stalled conversion and honors cancellation (mock converter)")
    let coalesced = fixture()
    coalesced.captionClock = { 10 }
    coalesced.publishCaptionRefresh()
    let initialRevision = coalesced.captionRevision
    for _ in 0..<200 { coalesced.sourceCaption.append("x") }
    precondition(coalesced.source.count == 200 && coalesced.captionRevision == initialRevision && coalesced.captionPublishTask != nil)
    for _ in 0..<100 where coalesced.captionPublishTask != nil {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    precondition(coalesced.captionRevision == initialRevision + 1 && coalesced.captionPublishTask == nil && coalesced.source.count == 200)
    coalesced.sourceCaption.append("y")
    precondition(coalesced.captionPublishTask != nil)
    let beforePreview = coalesced.captionRevision
    coalesced.provisionalTarget = "[1] Ciao"
    precondition(coalesced.captionRevision == beforePreview + 1 && coalesced.captionPublishTask == nil)
    coalesced.provisionalTarget = "[1] Ciao"
    precondition(coalesced.captionRevision == beforePreview + 1 && coalesced.captionPublishTask == nil)
    coalesced.provisionalTarget = "[1] Ciao!"
    precondition(coalesced.captionRevision == beforePreview + 1 && coalesced.captionPublishTask != nil)
    print("PASS: first translated preview publishes immediately; repeat is ignored and later changes coalesce")
    coalesced.clearScreen(); precondition(coalesced.visibleSource.isEmpty && coalesced.source.count == 201)
    coalesced.stop()
    precondition(coalesced.captionPublishTask == nil)
    print("PASS: coalesced caption publications retain all 200 raw deltas and flush on clear/stop")
    let c = fixture()
    try add(c, number: 1, text: "你好")
    let oldToken = c.lockedTranslationCircuit.epoch
    precondition(c.source == "[1] 你好\n" && c.target.isEmpty && c.lockedWork.count == 1)
    c.pauseLockedTranslation(plan: plan, id: c.generation)
    precondition(c.active && c.ready && c.lockedTranslationCircuit.paused)
    precondition(c.lockedTranslationTask == nil && !c.lockedTranslationCircuit.accepts(oldToken))
    try add(c, number: 2, text: "你好") // identical real speech must remain
    try add(c, number: 3, text: "안녕하세요") // rejected script never translated
    precondition(c.source == "[1] 你好\n[2] 你好\n[3] [本段识别语种可能不符，以下原文待核对] 안녕하세요\n")
    precondition(c.target.contains("[1] [Traduzione sospesa.") && c.target.contains("[2] [Traduzione sospesa."))
    precondition(c.target.contains("[3] [Non tradotto: lingua riconosciuta diversa.]"))
    precondition(c.lockedTranslationFailures == 2 && c.lockedWarnings == 1 && c.lockedWork.isEmpty)
    c.clearScreen()
    // Clear-screen is keep-alive: the session continues and later
    // finalized segments display normally.
    precondition(c.visibleSource.isEmpty && c.visibleTarget.isEmpty && c.active && !c.finishing)
    try add(c, number: 4, text: "最后一句")
    precondition(c.visibleSource.contains("[4] 最后一句") && c.visibleTarget.contains("[4] [Traduzione sospesa."))
    precondition(c.source.contains("[4] 最后一句") && c.target.contains("[4] [Traduzione sospesa."))
    let oldGeneration = c.generation
    c.stop()
    precondition(!c.active && !c.ready && c.generation != oldGeneration)
    try c.flushLockedFinals(plan: plan, id: oldGeneration)
    precondition(c.visibleSource.contains("[4] 最后一句"))
    print("PASS: production controller translation pause, continued ASR, wrong-language marker, repeated speech, keep-alive clear and stop")
    let backlog = fixture()
    for i in 1...25 { try add(backlog, number: i, text: "你好") }
    precondition(backlog.active && backlog.ready && backlog.lockedTranslationCircuit.paused)
    precondition(backlog.lockedTurns.completed == 25 && backlog.lockedTurns.pending == 0)
    precondition(backlog.lockedWork.isEmpty && backlog.lockedTranslationFailures == 25)
    precondition(backlog.source.split(separator: "\n").count == 25 && backlog.target.split(separator: "\n").count == 25)
    precondition(backlog.target.contains("[25] [Traduzione sospesa."))
    backlog.stop()
    print("PASS: production controller text queue saturation preserves 25 ordered ASR segments without stopping capture")
    let ordered = fixture()
    ordered.pauseLockedTranslation(plan: plan, id: ordered.generation)
    for i in 1...2 {
      try ordered.lockedTurns.request(.init(bytes: 4800, hasSignal: true, at: Double(i)))
      try ordered.lockedTurns.acknowledge("item-\(i)", predecessor: i == 1 ? .root : .item("item-1"))
    }
    try ordered.lockedTurns.finish("item-2", "第二句")
    try ordered.flushLockedFinals(plan: plan, id: ordered.generation)
    precondition(ordered.source.isEmpty && ordered.target.isEmpty)
    try ordered.lockedTurns.finish("item-1", "第一句")
    try ordered.flushLockedFinals(plan: plan, id: ordered.generation)
    precondition(ordered.source == "[1] 第一句\n[2] 第二句\n")
    precondition(ordered.target.hasPrefix("[1] ") && ordered.target.contains("\n[2] "))
    ordered.stop()
    print("PASS: production controller out-of-order finals remain paired by segment number during text failure")
    let recovering = fixture()
    recovering.pauseLockedTranslation(plan: plan, id: recovering.generation)
    for i in 1...3 {
      try recovering.lockedTurns.request(.init(bytes: 4800, hasSignal: true, at: Double(i)))
      try recovering.lockedTurns.acknowledge("recover-\(i)", predecessor: i == 1 ? .root : .item("recover-\(i-1)"))
    }
    try recovering.lockedTurns.finish("recover-2", "第二句已经识别完成")
    try recovering.flushLockedFinals(plan: plan, id: recovering.generation, now: 31)
    precondition(recovering.active && recovering.source.contains("[1] [本段未收到确认转写") && recovering.source.contains("[2] 第二句已经识别完成"))
    precondition(recovering.lockedTurns.pending == 1 && recovering.lockedTurns.missing == 1)
    try recovering.lockedTurns.finish("recover-1", "迟到字幕")
    try recovering.lockedTurns.finish("recover-3", "第三句")
    try recovering.flushLockedFinals(plan: plan, id: recovering.generation)
    precondition(recovering.source.contains("[3] 第三句") && !recovering.source.contains("迟到字幕"))
    recovering.stop()
    let stopped = fixture()
    for i in 1...2 {
      try stopped.lockedTurns.request(.init(bytes: 4800, hasSignal: true, at: Double(i)))
      try stopped.lockedTurns.acknowledge("stop-\(i)", predecessor: i == 1 ? .root : .item("stop-1"))
    }
    try stopped.lockedTurns.finish("stop-2", "停止前已确认的第二句")
    try stopped.flushLockedFinals(plan: plan, id: stopped.generation)
    precondition(stopped.source.isEmpty)
    stopped.clearScreen()
    stopped.stop("模拟连接中断")
    precondition(!stopped.active && stopped.source.contains("[1] [本段未收到确认转写") && stopped.source.contains("[2] 停止前已确认的第二句"))
    precondition(stopped.target.contains("[1] [Non tradotto: trascrizione non confermata.]") && stopped.target.contains("[2] [Traduzione sospesa."))
    // Segments salvaged after the clear are new finalized captions and show.
    precondition(stopped.visibleSource.contains("[2] 停止前已确认的第二句") && !stopped.mayStartNext)
    let silent = fixture()
    silent.pauseLockedTranslation(plan: plan, id: silent.generation)
    try silent.lockedTurns.request(.init(bytes: 4800, hasSignal: false, at: 1))
    try silent.lockedTurns.acknowledge("weak", predecessor: .root)
    try silent.lockedTurns.delta("weak", "虚假字幕")
    try silent.flushLockedFinals(plan: plan, id: silent.generation)
    precondition(silent.provisionalSource.isEmpty)
    try silent.lockedTurns.finish("weak", "虚假字幕")
    try silent.flushLockedFinals(plan: plan, id: silent.generation)
    precondition(!silent.source.contains("虚假字幕") && silent.source.contains("音频过弱或静音"))
    precondition(silent.target.contains("segnale audio insufficiente"))
    silent.stop()
    print("PASS: audit controller timeout recovers later finals, abnormal stop salvages ordered source/target markers, clear suppresses late captions, weak audio suppresses hallucinated preview/final")

    // Replay the actual previously failing parser/controller path, not a copied queue.
    let scoped = fixture()
    scoped.pauseLockedTranslation(plan: plan, id: scoped.generation)
    let ids = LiveEventIDs()
    func inject(_ c: LiveController, _ json: String) throws {
      for event in try LockedTranscriptionProtocol.events(Data(json.utf8), code: plan.code, ids: ids) {
        try c.applyLockedSegment(event, plan: plan)
        try c.flushLockedFinals(plan: plan, id: c.generation)
      }
    }
    try scoped.lockedTurns.request(.init(bytes: 4800, hasSignal: true, at: 1))
    try scoped.lockedTurns.request(.init(bytes: 4800, hasSignal: true, at: 2))
    try inject(scoped, #"{"type":"conversation.item.input_audio_transcription.failed","item_id":"a","event_id":"failure-a","error":{"code":"transcription_failed"}}"#)
    try inject(scoped, #"{"type":"input_audio_buffer.committed","item_id":"a","previous_item_id":null}"#)
    try inject(scoped, #"{"type":"input_audio_buffer.committed","item_id":"b","previous_item_id":"a"}"#)
    try inject(scoped, #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"b","transcript":"第二句话正常识别"}"#)
    try inject(scoped, #"{"type":"conversation.item.input_audio_transcription.failed","item_id":"a","event_id":"failure-a","error":{}}"#)
    try inject(scoped, #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"迟到的错误字幕"}"#)
    precondition(scoped.active && scoped.ready && scoped.lockedWarnings == 1 && scoped.lockedTurns.failed == 1 && scoped.lockedTurns.pending == 0)
    precondition(scoped.source == "[1] [本段语音识别失败，请重说]\n[2] 第二句话正常识别\n")
    precondition(scoped.target.contains("[1] [Non tradotto: riconoscimento vocale non riuscito.]") && scoped.target.contains("[2] [Traduzione sospesa."))
    scoped.stop()
    print("PASS: scoped ASR error is recoverable on the actual controller dispatch path; subsequent source retained")

    var boundary = LockedAudioBoundary()
    var commits = 0
    for _ in 0..<600 {
      if try boundary.append(Data(repeating: 0, count: LockedAudioBoundary.frameBytes)) {
        precondition(!boundary.hasSignal)
        commits += 1; boundary.reset()
      }
    }
    precondition(commits == 5)
    let silence = fixture()
    for i in 1...commits {
      try silence.lockedTurns.request(.init(bytes: LockedAudioBoundary.maxTurnBytes, hasSignal: false, at: Double(i)))
      try silence.lockedTurns.acknowledge("silence-\(i)", predecessor: i == 1 ? .root : .item("silence-\(i-1)"))
      try silence.lockedTurns.finish("silence-\(i)", "  \n")
      try silence.flushLockedFinals(plan: plan, id: silence.generation)
    }
    precondition(silence.active && !silence.hasTranscript && silence.source.isEmpty && silence.target.isEmpty)
    precondition(silence.lockedWarnings == 0 && silence.lockedSilentSegments == 5 && silence.lockedWork.isEmpty && silence.lockedTranslationTask == nil)
    precondition(silence.lockedTurns.completed == 5 && silence.lockedTurns.submittedBytes == 60 * LockedAudioBoundary.bytesPerSecond)
    silence.pauseLockedTranslation(plan: plan, id: silence.generation)
    try silence.lockedTurns.request(.init(bytes: 4800, hasSignal: true, at: 6))
    try silence.lockedTurns.acknowledge("speech", predecessor: .item("silence-5"))
    try silence.lockedTurns.finish("speech", "静音后的第一句话")
    try silence.flushLockedFinals(plan: plan, id: silence.generation)
    precondition(silence.source == "[6] 静音后的第一句话\n" && silence.target.hasPrefix("[6] "))
    try silence.lockedTurns.request(.init(bytes: 4800, hasSignal: true, at: 7))
    try silence.lockedTurns.acknowledge("empty-speech", predecessor: .item("speech"))
    try silence.lockedTurns.finish("empty-speech", "")
    try silence.flushLockedFinals(plan: plan, id: silence.generation)
    precondition(silence.lockedWarnings == 1 && silence.source.contains("[7] [本段未返回文字"))
    silence.stop()
    print("PASS: 60s silence produces no captions or translation calls; subsequent speech keeps correct numbering; empty signal-bearing final still warns")

    let cap = fixture()
    cap.targetCaption.append(String(repeating: "a", count: 19995))
    try add(cap, number: 1, text: "已经确认的第一句")
    try cap.lockedTurns.request(.init(bytes: 4800, hasSignal: true, at: 2))
    try cap.lockedTurns.acknowledge("item-2", predecessor: .item("item-1"))
    try cap.lockedTurns.finish("item-2", "已经确认的第二句")
    cap.stop("模拟连接中断")
    precondition(cap.source == "[1] 已经确认的第一句\n[2] 已经确认的第二句\n")
    // The target window archives instead of discarding confirmed results.
    precondition(!cap.lockedTargetFull && cap.lockedTranslationFailures == 2)
    precondition(cap.targetCaption.hasArchivedText && cap.target.count <= 20_000)
    precondition(cap.targetCaption.totalText.contains("[1] [") && cap.targetCaption.totalText.contains("[2] ["))
    precondition(!cap.active)

    // Exercise the scheduled production task without making an HTTP request:
    // wrong-script input creates a marker, which now archives into room.
    let activeCap = fixture()
    activeCap.targetCaption.append(String(repeating: "a", count: 19995))
    try add(activeCap, number: 1, text: "안녕하세요")
    let task = activeCap.lockedTranslationTask
    precondition(task != nil)
    await task?.value
    precondition(activeCap.active && activeCap.ready && !activeCap.lockedTargetFull && !activeCap.lockedTranslationCircuit.paused)
    precondition(activeCap.targetCaption.totalText.contains("[1] [Non tradotto: lingua riconosciuta diversa.]"))
    activeCap.pauseLockedTranslation(plan: plan, id: activeCap.generation)
    try add(activeCap, number: 2, text: "仍在继续识别原文")
    precondition(activeCap.source.contains("[2] 仍在继续识别原文") && activeCap.lockedWork.isEmpty && activeCap.lockedTranslationFailures == 1)
    precondition(activeCap.targetCaption.totalText.contains("[2] [Traduzione sospesa."))
    activeCap.clearScreen(); activeCap.stop()
    precondition(activeCap.visibleSource.isEmpty && activeCap.visibleTarget.isEmpty && activeCap.source.contains("仍在继续识别原文"))
    print("PASS: rolling archive during abnormal stop and active translation task cannot discard confirmed source; clear remains hidden")

    // Exercise actual production translation worker against local HTTP fixtures.
    let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [LockedHTTPFixture.self]
    let session = URLSession(configuration: cfg); defer { session.invalidateAndCancel() }
    func httpFixture(_ responses: [Int], overridePlan: LockedPlan? = nil) -> LiveController {
      LockedHTTPFixture.outcomes = responses; LockedHTTPFixture.calls = 0; LockedHTTPFixture.responseTexts = []; LockedHTTPFixture.requestBodies = []
      let c = LiveController(makeLockedAPI: { TranslationAPI(provider: $0, key: $1, session: session) })
      c.active = true; c.ready = true; c.lockedPlan = overridePlan ?? plan; return c
    }
    let pair = LockedPlan(code: "zh-cn,it", provider: provider, key: "fake-key-never-sent",
      from: plan.from, to: plan.to, custom: "")
    let duplex = httpFixture([200, 200], overridePlan: pair)
    LockedHTTPFixture.responseTexts = ["Buongiorno", "祝你有愉快的一天"]
    try add(duplex, number: 1, text: "你好世界", overridePlan: pair)
    try add(duplex, number: 2, text: "Buona giornata", overridePlan: pair)
    try add(duplex, number: 3, text: "안녕하세요", overridePlan: pair)
    // Originals are visible before awaiting any text translation.
    precondition(duplex.automaticCaption(first: true).contains("[1] 你好世界") && duplex.automaticCaption(first: false).contains("[2] Buona giornata"))
    await duplex.lockedTranslationTask?.value
    precondition(LockedHTTPFixture.calls == 2 && duplex.lockedTranslated == 2 && duplex.lockedWarnings == 1)
    let a = duplex.automaticCaption(first: true), b = duplex.automaticCaption(first: false)
    precondition(a.hasPrefix("[1] 你好世界\n[2] 祝你有愉快的一天") && b.hasPrefix("[1] Buongiorno\n[2] Buona giornata"))
    precondition(duplex.source.contains("[1] [简体中文]") && duplex.source.contains("[2] [意大利语]") && duplex.source.contains("低置信"))
    duplex.clearScreen(); duplex.stop()
    precondition(duplex.automaticCaption(first: true).isEmpty && duplex.automaticCaption(first: false).isEmpty && duplex.source.contains("Buona giornata"))
    print("PASS: auto pair ordered side captions, immediately displayed originals, wrong-script text not sent, low-confidence fallback labels and clear (mocked direction recognizer)")
    // Direction fallback: an ambiguous short reply is translated with a
    // low-confidence mark instead of being dropped; finalized segments
    // are emitted once for automatic history saving.
    let fallback = httpFixture([200, 200], overridePlan: pair)
    LockedHTTPFixture.responseTexts = ["Grazie", "Grazie mille"]
    var finalized: [LiveFinalizedSegment] = []
    fallback.onSegmentFinalized = { finalized.append($0) }
    try add(fallback, number: 1, text: "你好世界", overridePlan: pair)
    try add(fallback, number: 2, text: "谢谢", overridePlan: pair)
    await fallback.lockedTranslationTask?.value
    precondition(LockedHTTPFixture.calls == 2 && fallback.lockedTranslated == 2 && fallback.lockedWarnings == 0)
    precondition(fallback.source.contains("[2] [简体中文 · 低置信] 谢谢"))
    precondition(finalized.map(\.number) == [1, 2] && finalized[1].lowConfidence && finalized[1].original.contains("谢谢"))
    precondition(finalized[0].translated == "Grazie" && !finalized[0].lowConfidence)
    // Pair mode streams provisional source text again.
    try fallback.lockedTurns.request(.init(bytes: 4800, hasSignal: true, at: 3))
    try fallback.lockedTurns.acknowledge("item-3", predecessor: .item("item-2"))
    try fallback.lockedTurns.delta("item-3", "正在说")
    try fallback.flushLockedFinals(plan: pair, id: fallback.generation)
    precondition(fallback.provisionalSource == "正在说")
    fallback.clearScreen()
    precondition(fallback.active && !fallback.finishing && fallback.provisionalSource.isEmpty)
    fallback.stop()
    print("PASS: short-reply direction fallback translates with low-confidence mark, finalized segments emitted for auto history, pair provisional streaming, keep-alive clear")
    // Inject the native recognizer's possible false-positive outcome; the
    // recognizer itself is not available in Linux. Neither rejection path
    // may submit the retained raw transcript to the text provider.
    let mismatch = httpFixture([200])
    let uncertain = "Questo potrebbe essere un errore di riconoscimento"
    TextDirection.mismatchText = uncertain
    try add(mismatch, number: 1, text: uncertain)
    TextDirection.mismatchText = nil
    try add(mismatch, number: 2, text: "안녕하세요")
    try add(mismatch, number: 3, text: "正常原文")
    await mismatch.lockedTranslationTask?.value
    precondition(LockedHTTPFixture.calls == 1 && mismatch.lockedWarnings == 2 && mismatch.lockedTranslated == 1)
    precondition(mismatch.source.contains(uncertain) && mismatch.source.contains("안녕하세요"))
    precondition(mismatch.target.contains("[1] [Non tradotto:") && mismatch.target.contains("[2] [Non tradotto:") && mismatch.target.contains("[3] Buongiorno"))
    mismatch.clearScreen(); mismatch.stop()
    precondition(mismatch.visibleSource.isEmpty && mismatch.source.contains(uncertain))
    print("PASS: suspected language mismatch retains raw ASR in history, no rejected text HTTP request, next segment translates, clear stays hidden (recognizer outcome mocked)")
    let factReview = httpFixture([200, 200, 200])
    LockedHTTPFixture.responseTexts = ["Costa 53,80 euro.", "Costa 35,80 euro.", "Va bene."]
    try add(factReview, number: 1, text: "价格是35.80欧元。")
    await factReview.lockedTranslationTask?.value
    precondition(factReview.lockedWarnings == 1 && factReview.lockedTranslated == 1 && factReview.lockedTranslationFailures == 0)
    precondition(factReview.source.contains("价格是35.80欧元。") && factReview.target.contains("[1] [Possibile discrepanza") && factReview.target.contains("53,80 euro"))
    let nextFact = LockedSegmentWork(number: 2, content: .translate("还是35.80欧元。"), committedAt: 2)
    precondition(factReview.lockedTranslationContext.reference(for: nextFact).source.isEmpty)
    try add(factReview, number: 2, text: "还是35.80欧元。")
    await factReview.lockedTranslationTask?.value
    let followingFact = LockedSegmentWork(number: 3, content: .translate("好的。"), committedAt: 3)
    precondition(factReview.lockedTranslationContext.reference(for: followingFact).target == "Costa 35,80 euro.")
    try add(factReview, number: 3, text: "好的。")
    await factReview.lockedTranslationTask?.value
    precondition(LockedHTTPFixture.calls == 3 && factReview.lockedWarnings == 1 && factReview.lockedTranslated == 3 && !factReview.lockedTranslationCircuit.paused)
    precondition(factReview.target.contains("[2] Costa 35,80 euro.") && factReview.target.contains("[3] Va bene."))
    factReview.clearScreen(); factReview.stop()
    precondition(factReview.visibleTarget.isEmpty && factReview.target.contains("53,80 euro"))
    print("PASS 10E controller: marked suspect candidate, retained source and history, context reset, subsequent normal context and no additional requests")
    let structuredReview = httpFixture([200, 200, 200, 200, 200])
    LockedHTTPFixture.responseTexts = ["12 euro", "Via Roma 32", "passaporto: AB0012346", "Costa trentacinque euro.", "Va bene."]
    let structuredSources = ["12欧元和30欧元", "罗马街23号", "护照号码：AB0012345", "价格是35欧元。", "好的。"]
    for (i, source) in structuredSources.enumerated() {
      try add(structuredReview, number: i + 1, text: source)
      await structuredReview.lockedTranslationTask?.value
      if i < 3 {
        let next = LockedSegmentWork(number: i + 2, content: .translate(structuredSources[i+1]), committedAt: Double(i+2))
        precondition(structuredReview.lockedTranslationContext.reference(for: next).source.isEmpty)
      }
    }
    precondition(LockedHTTPFixture.calls == 5 && structuredReview.lockedWarnings == 3 && structuredReview.lockedTranslated == 5)
    precondition(structuredReview.target.contains("[1] [Possibile discrepanza negli importi") && structuredReview.target.contains("Via Roma 32") && structuredReview.target.contains("AB0012346"))
    precondition(structuredReview.target.contains("[4] Costa trentacinque euro.") && structuredReview.target.contains("[5] Va bene."))
    structuredReview.clearScreen(); structuredReview.stop()
    precondition(structuredReview.visibleTarget.isEmpty && structuredReview.source.contains("AB0012345"))
    print("PASS 10F controller: count/address/ID advisory, history retention, context isolation, accepted words and five calls for five segments")
    let semanticReview = httpFixture([200, 200, 200, 200])
    LockedHTTPFixture.responseTexts = ["2 kg", "posso", "15:35", "120 minuti"]
    let semanticSources = ["1公斤", "我不能", "下午3点30分", "2小时"]
    for (i, source) in semanticSources.enumerated() {
      try add(semanticReview, number: i + 1, text: source)
      await semanticReview.lockedTranslationTask?.value
      if i < 3 {
        let next = LockedSegmentWork(number: i + 2, content: .translate(semanticSources[i+1]), committedAt: Double(i+2))
        precondition(semanticReview.lockedTranslationContext.reference(for: next).source.isEmpty)
      }
    }
    precondition(LockedHTTPFixture.calls == 4 && semanticReview.lockedWarnings == 3 && semanticReview.lockedTranslated == 4)
    precondition(semanticReview.target.contains("[1] [Possibile discrepanza in misura") && semanticReview.target.contains("[4] 120 minuti"))
    let finalSemantic = LockedSegmentWork(number: 5, content: .translate("好的"), committedAt: 5)
    precondition(semanticReview.lockedTranslationContext.reference(for: finalSemantic).target == "120 minuti")
    semanticReview.clearScreen(); semanticReview.stop()
    precondition(semanticReview.visibleTarget.isEmpty && semanticReview.source.contains("我不能"))
    print("PASS 10G controller: measurement, polarity and time advisory; context recovery and four calls for four segments")
    let prefDefaults = UserDefaults(suiteName: "Stage10H-controller-\(UUID())")!
    prefDefaults.set("publicServices", forKey: TranslationPreferences.sceneKey)
    prefDefaults.set("居留证 => permesso di soggiorno", forKey: TranslationPreferences.glossaryKey)
    var glossaryPlan = plan
    glossaryPlan.preferences = TranslationPreferences.Snapshot(defaults: prefDefaults)
    prefDefaults.set("banking", forKey: TranslationPreferences.sceneKey)
    prefDefaults.set("居留证 => different-term", forKey: TranslationPreferences.glossaryKey)
    let spokenReview = httpFixture([200, 200, 200], overridePlan: glossaryPlan)
    LockedHTTPFixture.responseTexts = ["35 virgola cinque euro", "35 virgola zero cinque euro", "permesso di soggiorno"]
    try add(spokenReview, number: 1, text: "三十五点零五欧元", overridePlan: glossaryPlan)
    await spokenReview.lockedTranslationTask?.value
    precondition(spokenReview.lockedWarnings == 1 && spokenReview.target.contains("35 virgola cinque euro"))
    let afterDecimal = LockedSegmentWork(number: 2, content: .translate("三十五点零五欧元"), committedAt: 2)
    precondition(spokenReview.lockedTranslationContext.reference(for: afterDecimal).source.isEmpty)
    try add(spokenReview, number: 2, text: "三十五点零五欧元", overridePlan: glossaryPlan)
    await spokenReview.lockedTranslationTask?.value
    try add(spokenReview, number: 3, text: "我要续居留证", overridePlan: glossaryPlan)
    await spokenReview.lockedTranslationTask?.value
    precondition(LockedHTTPFixture.calls == 3 && spokenReview.lockedWarnings == 1 && spokenReview.lockedTranslated == 3)
    precondition(spokenReview.target.contains("[2] 35 virgola zero cinque euro") && spokenReview.target.contains("[3] permesso di soggiorno"))
    precondition(LockedHTTPFixture.requestBodies.count == 3, "fixture did not capture request bodies")
    precondition(LockedHTTPFixture.requestBodies[2].contains("permesso di soggiorno") && !LockedHTTPFixture.requestBodies[2].contains("different-term"))
    precondition(LockedHTTPFixture.requestBodies[2].contains("Preserve document types"))
    spokenReview.stop()
    print("PASS 10H controller: spoken decimal warning and recovery; three calls for three segments; request contains frozen glossary and scene")
    let rolling = httpFixture([200, 200, 200, 200, 200])
    LockedHTTPFixture.responseTexts = ["Ho visto Maria.", "Le ho detto che…", "Non posso.", "Va bene.", "Domani."]
    let rollingSources = ["我见到了Maria。", "我告诉她说……", "我可以。", "好的。", "明天。"]
    for (i, source) in rollingSources.enumerated() {
      try add(rolling, number: i + 1, text: source)
      await rolling.lockedTranslationTask?.value
    }
    precondition(LockedHTTPFixture.calls == 5 && rolling.lockedWarnings == 1 && rolling.lockedTranslated == 5)
    func conversationRequest(_ index: Int) throws -> ([String:Any], String) {
      let body = try JSONSerialization.jsonObject(with: Data(LockedHTTPFixture.requestBodies[index].utf8)) as! [String:Any]
      let messages = body["messages"] as! [[String:String]]
      let json = try JSONSerialization.jsonObject(with: Data(messages.last!["content"]!.utf8)) as! [String:Any]
      return (json, messages.first!["content"]!)
    }
    let (third, spokenInstruction) = try conversationRequest(2)
    precondition(third["text_to_translate"] as? String == rollingSources[2])
    precondition(third["previous_source_context"] as? String == rollingSources[1])
    precondition(third["earlier_context"] as? [String:String] == ["source":rollingSources[0],"translation":"Ho visto Maria."])
    precondition(spokenInstruction.contains("self-corrections") && spokenInstruction.contains("keep ambiguity"))
    let (fourth, _) = try conversationRequest(3)
    precondition(fourth["earlier_context"] == nil && fourth["previous_source_context"] == nil)
    let (fifth, _) = try conversationRequest(4)
    precondition(fifth["earlier_context"] == nil && fifth["previous_source_context"] as? String == rollingSources[3])
    precondition(rolling.source.contains(rollingSources[1]) && rolling.target.contains("Le ho detto che…"))
    rolling.stop()
    print("PASS 10I controller: five requests for five segments, two-pair context and spoken instruction, warning breaks chain, exact fragment retained")
    let omission = httpFixture([200, 200, 200, 200])
    LockedHTTPFixture.responseTexts = ["Va bene.", "Il prezzo è…", "Costa 35 euro.", "Domani."]
    let omissionSources = ["好的。", "三十五欧元", "35欧元", "明天。"]
    for (i, source) in omissionSources.enumerated() {
      try add(omission, number: i + 1, text: source)
      await omission.lockedTranslationTask?.value
    }
    precondition(LockedHTTPFixture.calls == 4 && omission.lockedWarnings == 1 && omission.lockedTranslated == 4)
    precondition(omission.source.contains("三十五欧元") && omission.target.contains("Il prezzo è") && omission.target.contains("Possibile omissione"))
    let (afterOmission, _) = try conversationRequest(2)
    precondition(afterOmission["previous_source_context"] == nil && afterOmission["earlier_context"] == nil)
    let (afterRecovery, _) = try conversationRequest(3)
    precondition(afterRecovery["previous_source_context"] as? String == omissionSources[2] && afterRecovery["earlier_context"] == nil)
    omission.stop()
    print("PASS 10J controller: incomplete target label retained with localized advisory, context reset, recovery and four calls for four segments")
    let names = httpFixture([200, 200, 200, 200])
    LockedHTTPFixture.responseTexts = ["Va bene.", "Nome: Marco Rossi", "Città: Prato", "Domani."]
    let nameSources = ["好的。", "姓名：Mario Rossi", "城市：Prato", "明天。"]
    for (i, source) in nameSources.enumerated() {
      try add(names, number: i + 1, text: source)
      await names.lockedTranslationTask?.value
    }
    precondition(LockedHTTPFixture.calls == 4 && names.lockedWarnings == 1 && names.lockedTranslated == 4)
    precondition(names.source.contains(nameSources[1]) && names.target.contains("Nome: Marco Rossi") && names.target.contains("nome proprio"))
    let (afterName, nameInstruction) = try conversationRequest(2)
    precondition(afterName["previous_source_context"] == nil && afterName["earlier_context"] == nil)
    precondition(nameInstruction.contains("retain the original written street designation") && nameInstruction.contains("current utterance and meaning"))
    let (afterNameRecovery, _) = try conversationRequest(3)
    precondition(afterNameRecovery["previous_source_context"] as? String == nameSources[2] && afterNameRecovery["earlier_context"] == nil)
    names.stop()
    print("PASS 10K controller: proper-name advisory, source and candidate retained, context isolation and recovery, four requests for four segments")
    let semantics = httpFixture([200, 200, 200, 200])
    LockedHTTPFixture.responseTexts = ["Va bene.", "Ho già pagato.", "Non ho ancora pagato.", "Domani."]
    let contrastSources = ["好的。", "我还没付钱", "我还没有付款", "明天。"]
    for (i, source) in contrastSources.enumerated() {
      try add(semantics, number: i + 1, text: source)
      await semantics.lockedTranslationTask?.value
    }
    precondition(LockedHTTPFixture.calls == 4 && semantics.lockedWarnings == 1 && semantics.lockedTranslated == 4)
    precondition(semantics.source.contains(contrastSources[1]) && semantics.target.contains("Ho già pagato") && semantics.target.contains("discrepanza temporale"))
    let (afterSemantic, semanticInstruction) = try conversationRequest(2)
    precondition(afterSemantic["previous_source_context"] == nil && afterSemantic["earlier_context"] == nil)
    precondition(semanticInstruction.contains("Italian negative concord") && semanticInstruction.contains("absence of obligation from prohibition"))
    let (afterSemanticRecovery, _) = try conversationRequest(3)
    precondition(afterSemanticRecovery["previous_source_context"] as? String == contrastSources[2] && afterSemanticRecovery["earlier_context"] == nil)
    semantics.stop()
    print("PASS 10L controller: semantic warning, source and candidate retained, context isolation and recovery, four requests for four segments")
    let appointments = httpFixture([200, 200, 200, 200])
    LockedHTTPFixture.responseTexts = ["Va bene.", "Vorrei posticipare l'appuntamento", "Vorrei anticipare l'appuntamento", "Domani."]
    let appointmentSources = ["好的。", "我想把预约时间提前", "我想把预约时间提前", "明天。"]
    for (i, source) in appointmentSources.enumerated() {
      try add(appointments, number: i + 1, text: source)
      await appointments.lockedTranslationTask?.value
    }
    precondition(LockedHTTPFixture.calls == 4 && appointments.lockedWarnings == 1 && appointments.lockedTranslated == 4)
    precondition(appointments.source.contains(appointmentSources[1]) && appointments.target.contains("Vorrei posticipare") && appointments.target.contains("discrepanza temporale"))
    let (afterAppointment, appointmentInstruction) = try conversationRequest(2)
    precondition(afterAppointment["previous_source_context"] == nil && afterAppointment["earlier_context"] == nil)
    precondition(appointmentInstruction.contains("moving an appointment earlier from postponing it") && appointmentInstruction.contains("short acknowledgement"))
    let (afterAppointmentRecovery, _) = try conversationRequest(3)
    precondition(afterAppointmentRecovery["previous_source_context"] as? String == appointmentSources[2] && afterAppointmentRecovery["earlier_context"] == nil)
    appointments.stop()
    print("PASS 13A controller: appointment reversal advisory, repeated speech retained, bad context excluded, next valid pair restored, no extra requests")
    let transient = httpFixture([503, 200, 500, 200])
    try add(transient, number: 1, text: "你好")
    try add(transient, number: 2, text: "第二句")
    try add(transient, number: 3, text: "第三句")
    await transient.lockedTranslationTask?.value
    precondition(LockedHTTPFixture.calls == 4 && transient.lockedTranslated == 2 && transient.lockedTranslationFailures == 1)
    precondition(!transient.lockedTranslationCircuit.paused && transient.target.contains("[1] Buongiorno") && transient.target.contains("[2] [Traduzione non riuscita.") && transient.target.contains("[3] Buongiorno"))
    transient.stop()
    let auth = httpFixture([401, 200])
    try add(auth, number: 1, text: "你好"); try add(auth, number: 2, text: "第二句")
    await auth.lockedTranslationTask?.value
    precondition(LockedHTTPFixture.calls == 1 && auth.lockedTranslationCircuit.paused && auth.lockedTranslationFailures == 2)
    auth.stop()
    var smallProvider = provider; smallProvider.maxOutputTokens = 256
    let smallPlan = LockedPlan(code: "zh-cn", provider: smallProvider, key: "fake-key-never-sent",
      from: Language(id: "zh-CN", name: "简体中文", english: "Chinese"),
      to: Language(id: "it-IT", name: "意大利语", english: "Italian"), custom: "")
    let multipart = String(repeating: "你好世界", count: 15)
    precondition(try! TranslationAPI.chunks(multipart, maximumBytes: 128).count == 2)
    for status in [400, 401, 402, 403, 404, 429] {
      for firstPartSucceeds in [false, true] {
        let c = httpFixture((firstPartSucceeds ? [200] : []) + [status, 200], overridePlan: smallPlan)
        try add(c, number: 1, text: multipart, overridePlan: smallPlan)
        try add(c, number: 2, text: "下一句", overridePlan: smallPlan)
        await c.lockedTranslationTask?.value
        precondition(LockedHTTPFixture.calls == (firstPartSucceeds ? 2 : 1))
        precondition(c.active && c.ready && c.lockedTranslationCircuit.paused && c.lockedTranslated == 0 && c.lockedTranslationFailures == 2)
        precondition(c.source.contains("下一句"))
        c.stop()
      }
    }
    let multipartTransient = httpFixture([200, 503, 200], overridePlan: smallPlan)
    try add(multipartTransient, number: 1, text: multipart, overridePlan: smallPlan)
    try add(multipartTransient, number: 2, text: "下一句", overridePlan: smallPlan)
    await multipartTransient.lockedTranslationTask?.value
    precondition(LockedHTTPFixture.calls == 3 && !multipartTransient.lockedTranslationCircuit.paused && multipartTransient.lockedTranslated == 1 && multipartTransient.lockedTranslationFailures == 1)
    multipartTransient.stop()
    print("PASS: multipart first/later permanent failures pause live worker; transient failure never replays billed parts; next utterance recovers")
    let expired = httpFixture([200])
    try add(expired, number: 1, text: "你好"); try add(expired, number: 2, text: "第二句")
    let expiredTask = expired.lockedTranslationTask
    expired.expireLockedTranslation(plan: plan, id: expired.generation)
    await expiredTask?.value; await expired.lockedTranslationTask?.value
    precondition(LockedHTTPFixture.calls == 1 && expired.lockedTranslationFailures == 1 && expired.lockedTranslated == 1 && !expired.lockedTranslationCircuit.paused)
    precondition(expired.target.contains("[1] [Traduzione non riuscita.") && expired.target.contains("[2] Buongiorno"))
    expired.stop()
    print("PASS: real translation worker local HTTP 503 retry, single 500 failure, next segment recovery, 401 no retry, watchdog cancels stale generation")
    // Stage 12D: a cancelled worker stays owned through its actual exit.
    let draining = httpFixture([200])
    try add(draining, number: 1, text: "你好"); try add(draining, number: 2, text: "第二句")
    let originalWorker = draining.lockedTranslationTask!, originalID = draining.lockedWorkerID
    draining.expireLockedTranslation(plan: plan, id: draining.generation)
    precondition(draining.lockedWorkerID == originalID && draining.lockedTranslationTask != nil && originalWorker.isCancelled)
    draining.expireLockedTranslation(plan: plan, id: draining.generation)
    precondition(draining.lockedTranslationFailures == 1 && draining.lockedWork.count == 1 && LockedHTTPFixture.calls == 0)
    await originalWorker.value; await draining.lockedTranslationTask?.value
    precondition(draining.lockedTranslated == 1 && LockedHTTPFixture.calls == 1 && Self.lockedWorkerOwner == nil)
    draining.stop()
    let oldQueue = httpFixture([200, 200])
    try add(oldQueue, number: 1, text: "过期的句子")
    try add(oldQueue, number: 2, text: "你好"); try add(oldQueue, number: 3, text: "你好")
    oldQueue.lockedWork[0].queuedAt = ProcessInfo.processInfo.systemUptime - 61
    await oldQueue.lockedTranslationTask?.value
    precondition(oldQueue.lockedTranslationFailures == 1 && oldQueue.lockedTranslated == 2 && LockedHTTPFixture.calls == 2)
    precondition(oldQueue.source.contains("过期的句子") && oldQueue.target.contains("[1] [Traduzione non riuscita."))
    oldQueue.stop()
    let lateExit = httpFixture([])
    try add(lateExit, number: 1, text: "你好"); try add(lateExit, number: 2, text: "第二句")
    let lateTask = lateExit.lockedTranslationTask!
    lateExit.expireLockedTranslation(plan: plan, id: lateExit.generation)
    lateExit.lockedTranslationDrainStarted = ProcessInfo.processInfo.systemUptime - 6
    await lateTask.value
    precondition(lateExit.lockedTranslationCircuit.paused && lateExit.lockedWork.isEmpty && LockedHTTPFixture.calls == 0)
    lateExit.stop()
    // Simulate a system call that has not returned after cancellation. The
    // real worker defer is separately exercised by the HTTP fixtures above.
    let stalled = fixture()
    try add(stalled, number: 1, text: "你好"); try add(stalled, number: 2, text: "第二句")
    let stalledTask = stalled.lockedTranslationTask!, held = stalled.lockedWorkerID!
    Self.lockedWorkerOwner = held
    stalled.expireLockedTranslation(plan: plan, id: stalled.generation)
    stalled.checkLockedTranslationDeadline(plan: plan, id: stalled.generation, now: stalled.lockedTranslationDrainStarted! + 5)
    precondition(stalled.lockedTranslationCircuit.paused && stalled.lockedWork.isEmpty && stalled.lockedTranslationFailures == 2)
    stalled.stop()
    precondition(Self.lockedWorkerOwner == held)
    let restart = LiveController(); restart.sourceCaption.append("existing")
    await restart.start(backend: .openAI, model: "fixture", key: "fake", from: plan.from, to: plan.to, playback: false, custom: "", lockedTranslationProvider: plan.provider, translationKey: plan.key, authorize: { true })
    precondition(!restart.active && restart.source == "existing" && restart.status.contains("仍在退出"))
    await stalledTask.value
    precondition(Self.lockedWorkerOwner == nil)
    print("PASS 12D: timeout retains worker until exit; repeated expiry idempotent; stale queued segment skipped; repeated genuine speech retained; drain limit and cross-controller restart gate")
    let sourceCap = fixture()
    sourceCap.pauseLockedTranslation(plan: plan, id: sourceCap.generation)
    sourceCap.sourceCaption.append(String(repeating: "甲", count: 19995))
    try add(sourceCap, number: 1, text: "达到上限的完整句子")
    // The window archives and the session keeps capturing.
    precondition(!sourceCap.finishing && sourceCap.active && sourceCap.lockedSourceLimitReached && sourceCap.source.contains("达到上限的完整句子"))
    precondition(sourceCap.sourceCaption.hasArchivedText && sourceCap.source.count <= 20_000)
    try add(sourceCap, number: 2, text: "继续收音的下一句")
    precondition(sourceCap.source.contains("继续收音的下一句") && !sourceCap.finishing)
    sourceCap.stop()
    precondition(sourceCap.sourceCaption.totalText.contains("继续收音的下一句") && sourceCap.lockedSourceOverflow == 0)
    let hardCap = fixture()
    hardCap.pauseLockedTranslation(plan: plan, id: hardCap.generation)
    hardCap.sourceCaption.append(String(repeating: "a", count: 999_995))
    try add(hardCap, number: 1, text: "容量不足的句子")
    // Even a pre-filled oversized buffer archives down to the window.
    precondition(hardCap.lockedSourceOverflow == 0 && !hardCap.finishing && hardCap.lockedTurns.completed == 1)
    precondition(hardCap.source.contains("容量不足的句子") && hardCap.source.count <= 20_000 && hardCap.source.utf8.count <= 80_000)
    hardCap.stop()
    precondition(hardCap.sourceCaption.totalText.contains("容量不足的句子"))
    print("PASS: source window archives without finishing capture; acknowledged tail retained across the archive boundary")


  }
}
@main struct LockedControllerSmoke {
  @MainActor static func main() async throws { try await LiveController.smokeLockedController() }
}
