// Appended to the exact production controller. All audio and HTTP are simulated.
extension LiveController {
  @MainActor static func consolidatedLiveReliability() async throws {
    var checks = 0
    func check(_ condition: @autoclosure () -> Bool, _ message: String) {
      precondition(condition(), message); checks += 1
    }
    // FIFO dedup with exact UTF-8 identity and independent byte and count budgets.
    let ids = LiveEventIDs()
    for i in 0..<12_000 { check(ids.accept("event-\(i)"), "first event") }
    for i in 0..<12_000 { check(!ids.accept("event-\(i)"), "old duplicate") }
    for i in 12_000..<16_385 { check(ids.accept("event-\(i)"), "new event") }
    check(ids.accept("event-0"), "bounded eviction")
    let long = String(repeating: "a", count: 100_000)
    check(ids.accept(long) && !ids.accept(long), "long explicit ID")
    check(ids.accept("é") && ids.accept("e\u{301}") && !ids.accept("é") && !ids.accept("e\u{301}"), "opaque unicode IDs")
    check(ids.accept("") && ids.accept(""), "missing identity not a duplicate")
    let isolated = LiveEventIDs()
    check(isolated.accept("ordinary"), "ordinary ID")
    let huge = String(repeating: "z", count: 4 * 1024 * 1024)
    #if canImport(CryptoKit)
    check(isolated.accept(huge) && !isolated.accept(huge), "long identity SHA-256")
    check(isolated.accept(huge + "x"), "oversized identity bypass")
    #else
    check(isolated.accept(huge) && isolated.accept(huge), "portable long identity bypass")
    #endif
    check(!isolated.accept("ordinary"), "oversized ID cannot flush ordinary cache")
    let capped = String(repeating: "z", count: 128 * 1024)
    check(isolated.accept(capped) && !isolated.accept(capped), "per-ID boundary")
    let limited = LiveEventIDs(capacity: 3, byteLimit: 5)
    check(limited.accept("aa") && limited.accept("bb") && limited.accept("ccc"), "byte cap")
    check(!limited.accept("bb") && !limited.accept("ccc") && limited.accept("aa"), "FIFO by byte cap")
    check(!limited.accept("aa") && limited.accept("bb"), "next eviction")
    // Differential FIFO oracle, including repeated wraparound and variable byte cost.
    var rng: UInt64 = 1234567
    let cache = LiveEventIDs(capacity: 17, byteLimit: 63)
    var oracle: [String] = []
    for _ in 0..<20_000 {
      rng = rng &* 6364136223846793005 &+ 1
      let value = Int((rng >> 33) % 70)
      let id = String(repeating: "x", count: value % 10) + String(value)
      let expected = !oracle.contains(id)
      if expected {
        while oracle.count >= 17 || oracle.reduce(id.utf8.count, { $0 + $1.utf8.count }) > 63 { oracle.removeFirst() }
        oracle.append(id)
      }
      check(cache.accept(id) == expected, "FIFO oracle")
    }
    let nativeIDs = LiveEventIDs()
    let first = Data(#"{"type":"session.output_transcript.delta","delta":"sì","event_id":"a"}"#.utf8)
    let second = Data(#"{"type":"session.output_transcript.delta","delta":"sì","event_id":"b"}"#.utf8)
    let a = try LiveBackend.openAI.events(first, deduplicating: nativeIDs)
    let b = try LiveBackend.openAI.events(first, deduplicating: nativeIDs)
    let c = try LiveBackend.openAI.events(second, deduplicating: nativeIDs)
    check(a == [.target("sì")] && b.isEmpty && c == a, "repeat speech with distinct IDs")
    let gemini = Data(#"{"serverContent":{"outputTranscription":{"text":"sì"}}}"#.utf8)
    let g1 = try LiveBackend.gemini.events(gemini, deduplicating: nativeIDs)
    let g2 = try LiveBackend.gemini.events(gemini, deduplicating: nativeIDs)
    check(g1 == [.target("sì")] && g1 == g2, "no invented identity for Gemini")
    // Three device sample rates: stable mild drift for 30 minutes, with visible diagnostics.
    for rate in [16_000, 44_100, 48_000] {
      let loss = LiveCaptureLoss(); var tick: Int64 = 0
      for _ in 0..<1801 {
        check(loss.observeInput(sampleTime: tick, frames: rate, sampleRate: Double(rate)), "mild drift recovers")
        tick += Int64(rate + rate / 1000)
      }
      check(loss.timingWarning && loss.accounting.timestampDeviation == UInt64(1800 * (rate / 1000)), "diagnostics never erased")
      check(!loss.observeInput(sampleTime: tick + Int64(rate / 10), frames: rate, sampleRate: Double(rate)), "large gap rejected")
    }
    // Two hours PLUS an extra buffer, beyond the original 30-minute cliff.
    for magnitude: Int64 in [1, 2] {
      for polarity: Int64 in [1, -1] {
        let jitter = LiveCaptureLoss(); var time: Int64 = 0
        for i in 0...720_000 {
          check(jitter.observeInput(sampleTime: time, frames: 480, sampleRate: 48_000), "net-zero jitter must not accumulate drift debt")
          time += 480 + (i.isMultiple(of: 2) ? magnitude * polarity : -magnitude * polarity)
        }
        check(jitter.accounting.timestampDeviation == UInt64(720_000 * magnitude) && jitter.timingWarning, "alternating jitter remains observable")
      }
    }
    // Sustained drift must still stop in BOTH directions.
    for drift: Int64 in [240, -240] {
      let sustained = LiveCaptureLoss(); var tick: Int64 = 0
      for _ in 0..<50 {
        check(sustained.observeInput(sampleTime: tick, frames: 48_000, sampleRate: 48_000), "drift below long budget")
        tick += 48_000 + drift
      }
      check(!sustained.observeInput(sampleTime: tick, frames: 48_000, sampleRate: 48_000), "sustained signed drift rejected")
    }
    // Two near-budget discontinuities each second, opposite signs: the
    // short window stays below 40ms and signed drift cancels, but real lost/
    // repeated audio must not continue indefinitely.
    for rate in [16_000, 44_100, 48_000] {
      for polarity: Int64 in [1, -1] {
        let balanced = LiveCaptureLoss()
        let frames = rate / 10, gap = Int64(rate * 19 / 1000)
        var tick: Int64 = 0
        var rejected: Int? = nil
        for i in 0..<100 {
          let accepted = balanced.observeInput(sampleTime: tick, frames: frames, sampleRate: Double(rate))
          if !accepted { rejected = i; break }
          let delta = i % 10 == 1 ? gap * polarity : (i % 10 == 6 ? -gap * polarity : 0)
          tick += Int64(frames) + delta
        }
        check(rejected.map { (20..<100).contains($0) } == true && balanced.timingWarning, "balanced material discontinuities accumulate")
        // A rare isolated pair has time to recover and should not kill capture.
        let sparse = LiveCaptureLoss(); tick = 0
        for i in 0..<6000 {
          check(sparse.observeInput(sampleTime: tick, frames: frames, sampleRate: Double(rate)), "isolated gap pair recovers")
          let delta = i % 200 == 1 ? gap * polarity : (i % 200 == 6 ? -gap * polarity : 0)
          tick += Int64(frames) + delta
        }
      }
    }
    let burst = LiveCaptureLoss()
    for i in 0..<5 { check(burst.observeInput(sampleTime: Int64(i * 960), frames: 480, sampleRate: 48_000), "initial gaps") }
    check(!burst.observeInput(sampleTime: 4800, frames: 480, sampleRate: 48_000), "burst limit")
    // Whole paired reference, bounded as UTF-8, no context carried to opposite direction or across a topic switch.
    let src = "START " + String(repeating: "a", count: 594), dst = String(repeating: "中", count: 600)
    let pair = TranslationContextPair(source: src, target: dst)
    check(pair.valid, "600 character complete pair")
    var context = LockedTranslationContext()
    let one = LockedSegmentWork(number: 1, content: .translate(src), committedAt: 1)
    let two = LockedSegmentWork(number: 2, content: .translate("E poi?"), committedAt: 2)
    context.record(work: one, target: dst)
    let ref = context.reference(for: two)
    let spoken = try TranslationAPI.translationPayload("E poi?", previousSource: ref.source, previousTranslation: ref.target, spokenSegment: true)
    let decoded = try JSONSerialization.jsonObject(with: Data(spoken.utf8)) as! [String: String]
    check(decoded["previous_source_context"] == src && decoded["previous_translation_context"] == dst, "no suffix clipping")
    let legacy = try TranslationAPI.translationPayload("E poi?", previousSource: src, previousTranslation: dst)
    let old = try JSONSerialization.jsonObject(with: Data(legacy.utf8)) as! [String: String]
    check(old["previous_source_context"]?.count == 300 && old["previous_translation_context"]?.count == 300, "legacy unchanged")
    check(!TranslationContextPair(source: src + "a", target: dst).valid, "character cap")
    check(!TranslationContextPair(source: String(repeating: "😀", count: 600), target: dst).valid, "byte cap")
    context.record(work: one, target: dst)
    check(context.reference(for: .init(number: 2, content: .translate("你好"), reverse: true, committedAt: 2)).source.isEmpty, "direction isolation")
    context.record(work: one, target: dst)
    check(context.reference(for: .init(number: 2, content: .translate("Cambiamo discorso"), committedAt: 2)).source.isEmpty, "topic isolation")
    var face = InterpreterSegmentContext()
    let route = InterpreterRequestRoute(provider: Provider.presets[0], localID: "zh-CN", remoteID: "it-IT", offline: false, configurationAvailable: true)
    let aFace = face.begin(route: route, source: "Primo appuntamento", reverse: false, committedAt: 1)
    check(aFace.source.isEmpty, "interpreter first pair empty")
    face.record(work: aFace.work, target: "第一次预约", warning: "")
    let bFace = face.begin(route: route, source: "Secondo appuntamento", reverse: false, committedAt: 2)
    check(bFace.source == "Primo appuntamento" && bFace.earlier == nil, "interpreter adjacent pair")
    face.record(work: bFace.work, target: "第二次预约", warning: "")
    let cFace = face.begin(route: route, source: "E quello?", reverse: false, committedAt: 3)
    check(cFace.source == "Secondo appuntamento" && cFace.earlier?.source == "Primo appuntamento", "interpreter two complete pairs")
    let facePayload = try TranslationAPI.translationPayload("E quello?", previousSource: cFace.source, previousTranslation: cFace.target, earlierContext: cFace.earlier, spokenSegment: true)
    let faceJSON = try JSONSerialization.jsonObject(with: Data(facePayload.utf8)) as! [String: Any]
    check(faceJSON["earlier_context"] != nil, "older pair in payload")
    face.record(work: cFace.work, target: "那个呢？", warning: "数字需核对")
    let dFace = face.begin(route: route, source: "Nuovo", reverse: false, committedAt: 4)
    check(dFace.source.isEmpty, "warning clears context")
    face.record(work: dFace.work, target: "新的", warning: "")
    let eFace = face.begin(route: route, source: "你好", reverse: true, committedAt: 5)
    check(eFace.source.isEmpty, "direction change")
    face.record(work: eFace.work, target: "Ciao", warning: "")
    let fFace = face.begin(route: route, source: "再见", reverse: true, committedAt: 36)
    check(fFace.source.isEmpty, "capture gap")
    face.record(work: fFace.work, target: "Arrivederci", warning: "")
    let changedRoute = InterpreterRequestRoute(provider: Provider.presets[0], localID: "en-US", remoteID: "it-IT", offline: false, configurationAvailable: true)
    check(face.begin(route: changedRoute, source: "Hello", reverse: true, committedAt: 37).source.isEmpty, "route change")
    // Prior subtitles survive authorization failure, microphone denial, pending cancel;
    // callback observes the previous generation once before successful replacement.
    let zh = Language(id: "zh-CN", name: "中文", english: "Chinese")
    let it = Language(id: "it-IT", name: "Italiano", english: "Italian")
    let controller = LiveController(); controller.sourceCaption.append("旧原文"); controller.targetCaption.append("old translation")
    var commits = 0
    AVAudioApplication.granted = false
    await controller.start(backend: .openAI, model: "fixture", key: "fake", from: zh, to: it,
      playback: false, custom: "", onCaptionStart: { commits += 1 }, authorize: { false })
    check(controller.source == "旧原文" && controller.target == "old translation" && commits == 0, "authorization failure preserves pair")
    await controller.start(backend: .openAI, model: "fixture", key: "fake", from: zh, to: it,
      playback: false, custom: "", onCaptionStart: { commits += 1 }, authorize: { true })
    check(controller.source == "旧原文" && controller.target == "old translation" && commits == 0 && !controller.active, "denied mic preserves pair")
    check(!controller.pendingCaptionStart && controller.onCaptionStart == nil && !MediaWorkerGate.shared.isBusy, "cancel cleanup")
    controller.pendingCaptionStart = true; controller.onCaptionStart = { commits += 1 }
    controller.stop(); controller.commitCaptionStart()
    check(controller.source == "旧原文" && commits == 0, "late successful event cannot clear canceled session")
    controller.pendingCaptionStart = true; controller.onCaptionStart = {
      check(controller.source == "旧原文" && controller.target == "old translation", "archive before clear"); commits += 1
    }
    controller.commitCaptionStart(); controller.commitCaptionStart()
    check(controller.source.isEmpty && controller.target.isEmpty && commits == 1, "commit once")
    // Emergency controller destruction must remove the original physical tap once,
    // reject late callbacks, and cancel the outstanding capture gate.
    for _ in 0..<50 {
      var owner: LiveController? = LiveController()
      weak var weakOwner = owner
      owner!.active = true
      let engine = owner!.engine, loss = owner!.captureLoss
      _ = try owner!.prepareAudio(id: owner!.generation)
      let node = engine.inputNode, staleTap = node.testTap
      check(node.testInstalls == 1 && node.testRemovals == 0 && engine.isRunning, "installed")
      owner = nil
      check(weakOwner == nil && node.testRemovals == 1 && node.testTap == nil && !engine.isRunning && loss.inputCancelled, "deinit cleans original tap")
      let format = node.outputFormat(forBus: 0)
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480)!
      buffer.frameLength = 480
      staleTap?(buffer, AVAudioTime())
      check(loss.accounting.captured == 0 && !loss.beginInput(), "late callback closed")
    }
    let normal = LiveController(); normal.active = true
    let engine = normal.engine
    _ = try normal.prepareAudio(id: normal.generation)
    normal.stop(); normal.stop()
    check(engine.inputNode.testRemovals == 1 && normal.resourceSafety.tapCleanup == nil, "normal cleanup idempotent")
    print("PASS Consolidated10: \(checks) assertions (exact portable production protocol/controller; mocked Apple audio)")
  }
}
@main struct ConsolidatedLiveReliabilitySmoke {
  static func main() async throws { try await LiveController.consolidatedLiveReliability() }
}
