import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif
@main struct LiveSmoke {
  static func main() throws {
    try fixedLanguageChecks()
    try p2dChecks()
    let loss = LiveCaptureLoss()
    precondition(!loss.occurred && loss.mark() && loss.occurred && !loss.mark())
    let conversion = LiveCaptureLoss()
    precondition(conversion.mark("converter failed") && !conversion.mark() && conversion.message == "converter failed")
    let now = Date(timeIntervalSince1970: 100)
    var health = LiveCaptionHealth(now: now)
    precondition(!health.targetReceived("01234567890123456789", now: now.addingTimeInterval(7)))
    precondition(health.targetReceived("a", now: now.addingTimeInterval(8)))
    health.sourceReceived("ciao", now: now.addingTimeInterval(9))
    precondition(!health.targetReceived("a", now: now.addingTimeInterval(20)))
    var continuation: AsyncStream<Int>.Continuation?
    let stream = AsyncStream<Int>(bufferingPolicy: .bufferingNewest(1)) { continuation = $0 }
    if let c = continuation {
      _ = c.yield(1)
      if case .dropped(let old) = c.yield(2) { precondition(old == 1) }
      else { fatalError("bufferingNewest overflow did not report dropped value") }
      c.finish()
    } else { fatalError("missing continuation") }
    withExtendedLifetime(stream) {}
    print("PASS: overflow latch and bufferingNewest dropped-element semantics")
    let policy = LiveMicPolicy.self
    precondition(policy.action(active: false, finishing: false, current: true, pending: nil, tapped: false) == .start(false))
    precondition(policy.action(active: true, finishing: false, current: true, pending: nil, tapped: true) == .finish)
    precondition(policy.action(active: true, finishing: false, current: true, pending: nil, tapped: false) == .queue(false))
    precondition(policy.action(active: true, finishing: true, current: true, pending: false, tapped: false) == .cancelQueue)
    precondition(policy.action(active: true, finishing: true, current: true, pending: false, tapped: true) == .queue(true))
    precondition(policy.action(active: true, finishing: true, current: true, pending: nil, tapped: true) == .queue(true))
    let ids = LiveEventIDs(capacity: 2)
    precondition(ids.accept("a") && !ids.accept("a") && ids.accept("b") && ids.accept("c") && ids.accept("a"))
    print("PASS: microphone handoff and bounded event ID de-duplication")
    // Single-mic realtime state machine: positive and negative cases.
    precondition(LiveSessionPolicy.state(launching: false, active: false, ready: false, finishing: false, hasError: false) == .idle)
    precondition(LiveSessionPolicy.state(launching: true, active: false, ready: false, finishing: false, hasError: false) == .connecting)
    precondition(LiveSessionPolicy.state(launching: false, active: true, ready: false, finishing: false, hasError: false) == .connecting)
    precondition(LiveSessionPolicy.state(launching: false, active: true, ready: true, finishing: false, hasError: false) == .recording)
    precondition(LiveSessionPolicy.state(launching: false, active: true, ready: true, finishing: true, hasError: false) == .stopping)
    precondition(LiveSessionPolicy.state(launching: false, active: false, ready: false, finishing: false, hasError: true) == .error)
    precondition(LiveSessionPolicy.tapAction(.idle) == .start && LiveSessionPolicy.tapAction(.error) == .start)
    precondition(LiveSessionPolicy.tapAction(.connecting) == .stop && LiveSessionPolicy.tapAction(.recording) == .stop)
    precondition(LiveSessionPolicy.tapAction(.stopping) == .ignore)
    // Embedded realtime always automatic pair; legacy/manual stays opt-in.
    precondition(LiveSessionPolicy.usesAutomaticPair(embedded: true, fixedLanguage: false, automaticPair: false))
    precondition(LiveSessionPolicy.usesAutomaticPair(embedded: false, fixedLanguage: true, automaticPair: true))
    precondition(!LiveSessionPolicy.usesAutomaticPair(embedded: false, fixedLanguage: true, automaticPair: false))
    precondition(!LiveSessionPolicy.usesAutomaticPair(embedded: false, fixedLanguage: false, automaticPair: true))
    print("PASS: single-mic session states and automatic-pair routing")
    // Apple AI unavailable downgrades to Apple offline; available or
    // non-Apple engines never do.
    precondition(AppleAIFallbackPolicy.shouldFallback(isAppleAI: true, modelAvailable: false))
    precondition(!AppleAIFallbackPolicy.shouldFallback(isAppleAI: true, modelAvailable: true))
    precondition(!AppleAIFallbackPolicy.shouldFallback(isAppleAI: false, modelAvailable: false))
    precondition(Provider.appleFoundationModelsPreset.isAppleFoundationModels)
    precondition(Provider(id: Provider.appleFoundationModelsID, name: "x", base: "", model: "y", mode: .chat).isAppleFoundationModels)
    print("PASS: Apple AI fallback policy and identity")
    let o = LiveBackend.openAI
    let g = LiveBackend.gemini
    func candidate(_ base: String, _ mode: Provider.Mode) -> Provider {
      Provider(name: "fixture", base: base, model: "test", mode: mode)
    }
    for h in ["api.openai.com", "API.OPENAI.COM", "Api.OpenAI.Com"] {
      for mode in [Provider.Mode.chat, .responses] {
        precondition(o.acceptsCredentialProvider(candidate("https://\(h)/v1", mode)))
      }
    }
    for h in ["generativelanguage.googleapis.com", "GENERATIVELANGUAGE.GOOGLEAPIS.COM", "GenerativeLanguage.GoogleAPIs.com"] {
      precondition(g.acceptsCredentialProvider(candidate("https://\(h):443/v1beta", .gemini)))
    }
    for base in ["http://API.OPENAI.COM/v1", "https://API.OPENAI.COM:444/v1", "https://API.OPENAI.COM.evil.example/v1", "https://evil.example/v1", "https://API.OPENAI.COM/V1", "https://API.OPENAI.COM/v1beta", "https://API.OPENAI.COM/v1?x=1", "https://user@API.OPENAI.COM/v1"] {
      precondition(!o.acceptsCredentialProvider(candidate(base, .chat)))
    }
    precondition(!o.acceptsCredentialProvider(candidate("https://API.OPENAI.COM/v1", .gemini)))
    precondition(!g.acceptsCredentialProvider(candidate("https://GENERATIVELANGUAGE.GOOGLEAPIS.COM/v1beta", .chat)))
    precondition(!g.acceptsCredentialProvider(candidate("https://GENERATIVELANGUAGE.GOOGLEAPIS.COM:444/v1beta", .gemini)))
    precondition(!g.acceptsCredentialProvider(candidate("https://GENERATIVELANGUAGE.GOOGLEAPIS.COM/v1", .gemini)))
    print("PASS: live credential candidates: case-insensitive official hosts, strict scheme/port/path/mode")
    func parse(_ b: LiveBackend, _ s: String) throws -> [LiveEvent] { try b.events(Data(s.utf8), expectedTarget: "it") }
    let r = try o.request(model: "gpt-realtime-translate", key: "fake")
    precondition(
      r.url?.path == "/v1/realtime/translations"
        && r.value(forHTTPHeaderField: "Authorization") == "Bearer fake")
    do {
      _ = try g.request(model: "gemini-3.5-transcribe", key: "fake")
      fatalError("transcription-only model accepted for live translation")
    } catch { precondition(error.localizedDescription.contains("转写")) }
    let gr = try g.request(model: "test", key: "a+b")
    precondition(
      gr.url?.query == nil && gr.value(forHTTPHeaderField: "x-goog-api-key") == "a+b"
        && !gr.url!.absoluteString.contains("a+b"))
    let j = o.setup(model: "test", targetCode: "it", from: "Chinese", to: "Italian", custom: "")
    let a = (j["session"] as! [String: Any])["audio"] as! [String: Any]
    precondition((a["output"] as! [String: String])["language"] == "it")
    let inputConfig = a["input"] as! [String: Any]
    precondition((inputConfig["noise_reduction"] as! [String: String])["type"] == "far_field")
    for profile in LiveNoiseReduction.allCases {
      let setup = o.setup(model: "test", targetCode: "zh", from: "Italian", to: "Chinese", custom: "", noiseReduction: profile)
      let audio = (setup["session"] as! [String: Any])["audio"] as! [String: Any]
      let input = audio["input"] as! [String: Any]
      if profile == .off { precondition(input["noise_reduction"] is NSNull) }
      else { precondition((input["noise_reduction"] as! [String: String])["type"] == profile.rawValue) }
      precondition(JSONSerialization.isValidJSONObject(setup))
    }
    let dedup = LiveEventIDs()
    let repeated = Data(#"{"type":"session.output_transcript.delta","delta":"好","event_id":"one"}"#.utf8)
    let first = try o.events(repeated, deduplicating: dedup)
    let duplicate = try o.events(repeated, deduplicating: dedup)
    let second = try o.events(Data(#"{"type":"session.output_transcript.delta","delta":"好","event_id":"two"}"#.utf8), deduplicating: dedup)
    precondition(first == [.target("好")] && duplicate.isEmpty && second == [.target("好")])
    let gj = g.setup(
      model: "models/example", targetCode: "it", from: "Chinese", to: "Italian", custom: "formal")
    precondition((gj["setup"] as! [String: Any])["model"] as? String == "models/example")
    precondition(JSONSerialization.isValidJSONObject(gj))
    for (locale, expected) in [("zh-CN", "zh-Hans"), ("zh-TW", "zh-Hant"), ("it-IT", "it"), ("pt-PT", "pt-PT")] {
      let model = "gemini-4-live-translate"
      precondition(g.targetLanguageCode(locale: locale, model: model) == expected)
      let setup = g.setup(model: model, targetCode: expected, from: "Italian", to: "Chinese", custom: "")
      let config = (setup["setup"] as? [String: Any])?["generationConfig"] as? [String: Any]
      let translation = config?["translationConfig"] as? [String: Any]
      precondition(translation?["targetLanguageCode"] as? String == expected && translation?["echoTargetLanguage"] as? Bool == false)
    }
    let generic = (gj["setup"] as? [String: Any])?["generationConfig"] as? [String: Any]
    precondition(generic?["translationConfig"] == nil)
    let bytes = Data([0, 1, 2, 3])
    precondition(o.audio(bytes)["type"] as? String == "session.input_audio_buffer.append")
    precondition(JSONSerialization.isValidJSONObject(g.audio(bytes)))
    let e1 = try parse(o, #"{"type":"session.updated","session":{"type":"translation","audio":{"output":{"language":"it"}}}}"#)
    precondition(e1 == [.ready])
    let e2 = try parse(o, "{\"type\":\"session.output_transcript.delta\",\"delta\":\"ciao\"}")
    precondition(e2 == [.target("ciao")])
    let e3 = try parse(o, "{\"type\":\"session.input_transcript.delta\",\"delta\":\"你好\"}")
    precondition(e3 == [.source("你好")])
    let e4 = try parse(
      o, "{\"type\":\"session.output_audio.delta\",\"delta\":\"AAECAw==\",\"sample_rate\":24000}")
    precondition(e4 == [.audio(bytes)])
    let emptyAudio = try parse(o, #"{"type":"session.output_audio.delta","delta":""}"#)
    precondition(emptyAudio.isEmpty)
    let malformedAudio = try parse(o, #"{"type":"session.output_audio.delta","delta":1}"#)
    guard case .failure = malformedAudio.first else { fatalError("malformed audio ignored") }
    precondition(SpeechFinalPolicy.canSalvage(ending: true, text: "你好"))
    precondition(!SpeechFinalPolicy.canSalvage(ending: false, text: "你好"))
    precondition(!SpeechFinalPolicy.canSalvage(ending: true, text: " \n"))
    print("PASS: empty OpenAI audio ignored, malformed audio rejected, intentional speech partial salvage policy")
    let e5 = try parse(g, "{\"setupComplete\":{}}")
    precondition(e5 == [.ready])
    let nullOpenAI = try parse(o, #"{"type":"session.updated","error":null,"session":{"type":"translation","audio":{"output":{"language":"it"}}}}"#)
    let nullGemini = try parse(g, #"{"setupComplete":{},"error":null}"#)
    precondition(nullOpenAI == [.ready] && nullGemini == [.ready])
    for backend in [o, g] {
      let realError = try parse(backend, #"{"error":{"message":"fixture"}}"#)
      guard case .failure = realError.first else { fatalError("real error ignored") }
    }
    let typedError = try parse(o, #"{"type":"error","error":null}"#)
    guard case .failure = typedError.first else { fatalError("typed error ignored") }
    print("PASS: 5 nullable/error event fixture cases")
    let e6 = try parse(
      g,
      "{\"serverContent\":{\"inputTranscription\":{\"text\":\"你好\"},\"outputTranscription\":{\"text\":\"ciao\"},\"modelTurn\":{\"parts\":[{\"inlineData\":{\"mimeType\":\"audio/pcm;rate=24000\",\"data\":\"AAECAw==\"}}]},\"turnComplete\":true}}"
    )
    precondition(e6 == [.source("你好"), .target("ciao"), .audio(bytes), .turnEnd])
    for mime in [
      "audio/pcm;rate=240000", "audio/pcm;rate=16000", "audio/pcm;rate=24000;channels=2",
      "audio/pcm;rate=24000;rate=16000", "audio/pcmBAD", "audio/pcm;rate=",
    ] {
      precondition(!LiveBackend.validPCMType(mime))
      let invalid = try JSONSerialization.data(withJSONObject: [
        "serverContent": [
          "modelTurn": ["parts": [["inlineData": ["mimeType": mime, "data": "AAECaw=="]]]]
        ]
      ])
      let events = try g.events(invalid)
      guard case .failure = events.first else { fatalError("invalid Gemini PCM silently accepted") }
    }
    for mime in ["audio/pcm", "audio/pcm;rate=24000", "audio/pcm; rate=24000; channels=1"] {
      precondition(LiveBackend.validPCMType(mime))
    }
    for bad in ["AA==", "", "bad!"] {
      let invalid = try JSONSerialization.data(withJSONObject: [
        "serverContent": [
          "modelTurn": [
            "parts": [["inlineData": ["mimeType": "audio/pcm;rate=24000", "data": bad]]]
          ]
        ]
      ])
      let events = try g.events(invalid)
      guard case .failure = events.first else { fatalError("invalid PCM bytes silently accepted") }
    }
    print("PASS: 12 Gemini PCM MIME/data cases")
    let e7 = try parse(g, "{\"serverContent\":{\"interrupted\":true}}")
    precondition(e7 == [.interrupted])
    let e8 = try parse(o, "{\"type\":\"session.closed\"}")
    precondition(e8 == [.closed])
    precondition(o.end()["type"] as? String == "session.close")
    let e9 = try parse(o, "{\"type\":\"session.output_audio.delta\",\"delta\":\"AA==\"}")
    guard case .failure = e9.first else { fatalError("invalid PCM accepted") }
    do {
      _ = try g.request(model: "", key: "fake")
      fatalError("missing model accepted")
    } catch {}
    precondition(LivePlaybackPolicy.canQueue(current: 240000, additional: 240000))
    precondition(LivePlaybackPolicy.canQueue(current: 0, additional: 24000 * 90))
    precondition(!LivePlaybackPolicy.canQueue(current: 24000 * 90, additional: 1))
    precondition(!LivePlaybackPolicy.canQueue(current: 0, additional: 0))
    precondition(LivePlaybackPolicy.drainSeconds(queuedFrames: 24000 * 60) == 65)
    precondition(LivePlaybackPolicy.shouldDrain(playback: true, queuedFrames: 1))
    precondition(!LivePlaybackPolicy.shouldDrain(playback: false, queuedFrames: 1))
    precondition(!LivePlaybackPolicy.shouldDrain(playback: true, queuedFrames: 0))
    precondition(
      LiveTranscriptSafety.containsCredential(
        previous: "hello sk-", delta: "secret", key: "sk-secret"))
    precondition(
      LiveTranscriptSafety.containsCredential(previous: "", delta: "sk-secret", key: "sk-secret"))
    precondition(
      !LiveTranscriptSafety.containsCredential(previous: "sk-", delta: "other", key: "sk-secret"))
    precondition(!LiveTranscriptSafety.containsCredential(previous: "abc", delta: "def", key: ""))
    // Clearing visible captions preserves the history, limits and split-secret scanner.
    var caption = LiveCaptionBuffer()
    caption.append("第一句 sk-")
    caption.clearScreen()
    precondition(caption.full == "第一句 sk-" && caption.visible.isEmpty && caption.hasText)
    precondition(LiveTranscriptSafety.containsCredential(previous: caption.full, delta: "secret", key: "sk-secret"))
    caption.append("下一句")
    precondition(caption.full == "第一句 sk-下一句" && caption.visible == "下一句")
    caption.endTurn()
    precondition(caption.full.hasSuffix("\n") && caption.visible == "下一句\n")
    caption.clearScreen()
    caption.endTurn()
    precondition(caption.visible.isEmpty && caption.full.hasSuffix("\n"))
    var cleared = LiveCaptionBuffer()
    cleared.append("old")
    cleared.clearScreen(suppressUntilReset: true)
    cleared.append("late"); cleared.endTurn(); cleared.clearScreen(); cleared.append("late2")
    precondition(cleared.full == "oldlate\nlate2" && cleared.visible.isEmpty)
    cleared = LiveCaptionBuffer(); cleared.append("new")
    precondition(cleared.visible == "new")
    print("PASS: clear during capture suppresses late visible captions without erasing history")
    caption.replace("[hidden]")
    precondition(caption.full == "[hidden]" && caption.visible == "[hidden]")
    for up in [true, false] {
      precondition(LiveScreenRouting.isSource(localSide: true, localToRemote: up) == up)
      precondition(LiveScreenRouting.isSource(localSide: false, localToRemote: up) == !up)
    }
    for direction in [false, true] {
      for side in [false, true] {
        precondition(LiveScreenRouting.isSource(localSide: side, localToRemote: direction) ==
          LiveScreenRouting.isSource(localSide: !side, localToRemote: !direction))
      }
    }
    precondition(LiveLanguageSanity.probableMismatch("나는什么时候早上休呢？", locale: "it-IT"))
    precondition(!LiveLanguageSanity.probableMismatch("Quanto costa questo prodotto?", locale: "it-IT"))
    precondition(!LiveLanguageSanity.probableMismatch("这个产品多少钱？", locale: "zh-CN"))
    precondition(!LiveLanguageSanity.probableMismatch("Ciao 李", locale: "it-IT"))
    precondition(!LiveLanguageSanity.probableMismatch("", locale: "it-IT"))
    precondition(LiveLanguageSanity.probableMismatch("안녕하세요 반갑습니다", locale: "zh-CN"))
    precondition(!LiveLanguageSanity.probableMismatch("こんにちは世界", locale: "ja-JP"))
    print("PASS: caption clear, retention, credential boundary, both screen directions, swap and script diagnostic")
    print("PASS: 4 transcript credential checks, including split delta")
    print("PASS: 8 playback policy checks (not actual audio playback).")
    print("PASS: 15 realtime protocol fixture cases (no network).")
  }
  // Production protocol/state-machine fixtures: no paid API or iOS audio device.
  // Phase 2 P2-D: realtime protocol hardening.
  static func p2dChecks() throws {
    let o = LiveBackend.openAI, g = LiveBackend.gemini
    func parse(_ b: LiveBackend, _ s: String) throws -> [LiveEvent] {
      try b.events(Data(s.utf8), expectedTarget: "it")
    }
    func parsed(_ b: LiveBackend, _ s: String) -> [LiveEvent] { try! parse(b, s) }
    func failed(_ events: [LiveEvent]) -> Bool {
      guard case .failure = events.first else { return false }; return events.count == 1
    }
    // 1. Silence keepalive decision boundaries.
    precondition(LiveSilenceKeepalive.idleThreshold == 30 && LiveSilenceKeepalive.silenceByteCount == 3200)
    precondition(LiveSilenceKeepalive.silenceFrame.count == 3200 && LiveSilenceKeepalive.silenceFrame.allSatisfy { $0 == 0 })
    precondition(!LiveSilenceKeepalive.shouldSendSilenceKeepalive(engine: g, lastSentAt: 100, now: 129))
    precondition(LiveSilenceKeepalive.shouldSendSilenceKeepalive(engine: g, lastSentAt: 100, now: 130))
    precondition(LiveSilenceKeepalive.shouldSendSilenceKeepalive(engine: g, lastSentAt: 100, now: 500))
    precondition(!LiveSilenceKeepalive.shouldSendSilenceKeepalive(engine: o, lastSentAt: 100, now: 500))
    precondition(!LiveSilenceKeepalive.shouldSendSilenceKeepalive(engine: g, lastSentAt: nil, now: 500))
    precondition(!LiveSilenceKeepalive.shouldSendSilenceKeepalive(engine: g, lastSentAt: 100, now: .nan))
    // Silence must not produce captions: empty transcription segments vanish.
    precondition(parsed(g, #"{"serverContent":{"inputTranscription":{"text":""},"outputTranscription":{"text":""}}}"#).isEmpty)
    print("PASS: P2-D silence keepalive boundaries and silent-segment absorption")
    // 2. Gemini generationComplete / sessionResumptionUpdate / usageMetadata tolerance.
    precondition(parsed(g, #"{"serverContent":{"generationComplete":true}}"#) == [.turnEnd])
    precondition(parsed(g, #"{"serverContent":{"generationComplete":true,"turnComplete":true}}"#) == [.turnEnd])
    precondition(parsed(g, #"{"serverContent":{"generationComplete":false}}"#).isEmpty)
    precondition(failed(parsed(g, #"{"serverContent":{"generationComplete":"yes"}}"#)))
    precondition(
      parsed(g, #"{"serverContent":{"outputTranscription":{"text":"ciao"},"generationComplete":true}}"#)
        == [.target("ciao"), .turnEnd])
    precondition(
      parsed(g, #"{"sessionResumptionUpdate":{"newHandle":"handle-1","resumable":true}}"#)
        == [.sessionResumption(handle: "handle-1", resumable: true)])
    precondition(
      parsed(g, #"{"sessionResumptionUpdate":{"resumable":false}}"#)
        == [.sessionResumption(handle: nil, resumable: false)])
    precondition(
      parsed(g, #"{"sessionResumptionUpdate":{"newHandle":null,"resumable":true}}"#)
        == [.sessionResumption(handle: nil, resumable: true)])
    precondition(failed(parsed(g, #"{"sessionResumptionUpdate":{"newHandle":7}}"#)))
    precondition(failed(parsed(g, #"{"sessionResumptionUpdate":"x"}"#)))
    precondition(parsed(g, #"{"usageMetadata":{"promptTokenCount":3,"totalTokenCount":9}}"#).isEmpty)
    precondition(parsed(g, #"{"futureTopLevelKey":{"anything":true}}"#).isEmpty)
    // Resumption handle is carried into the next setup only when present.
    let resumed = g.setup(
      model: "gemini-4-live-translate", targetCode: "it", from: "Chinese", to: "Italian",
      custom: "", resumptionHandle: "handle-1")
    let resumedBody = resumed["setup"] as! [String: Any]
    precondition((resumedBody["sessionResumption"] as? [String: String])?["handle"] == "handle-1")
    let fresh = g.setup(
      model: "gemini-4-live-translate", targetCode: "it", from: "Chinese", to: "Italian", custom: "")
    precondition((fresh["setup"] as! [String: Any])["sessionResumption"] == nil)
    print("PASS: P2-D Gemini generationComplete, resumption handle, unknown-key tolerance")
    // 3. 100 ms audio framing.
    var gf = LiveAudioFramer(engine: g)
    precondition(gf.frameBytes == 3200)
    precondition(gf.append(Data(repeating: 1, count: 1000)).isEmpty && gf.pendingBytes == 1000)
    let gFrames = gf.append(Data(repeating: 2, count: 5400))
    precondition(gFrames.map(\.count) == [3200, 3200] && gf.pendingBytes == 0)
    precondition(gFrames[0].prefix(1000).allSatisfy { $0 == 1 } && gFrames[0].suffix(2200).allSatisfy { $0 == 2 })
    precondition(gf.flush() == nil)
    _ = gf.append(Data(repeating: 3, count: 700))
    precondition(gf.flush()?.count == 700 && gf.flush() == nil && gf.pendingBytes == 0)
    var of = LiveAudioFramer(engine: o)
    precondition(of.frameBytes == 4800)
    precondition(of.append(Data(repeating: 4, count: 9600)).map(\.count) == [4800, 4800])
    precondition(of.append(Data()).isEmpty)
    _ = of.append(Data(repeating: 5, count: 4799))
    precondition(of.append(Data(repeating: 6, count: 1)).map(\.count) == [4800])
    print("PASS: P2-D 100 ms audio framer alignment and tail flush")
    // 4. Legacy preview model detection.
    precondition(LiveBackend.recommendedGeminiLiveModel == "gemini-4-live-translate")
    for legacy in [
      "gemini-2.5-flash-preview-native-audio", "gemini-live-2.5-flash-preview",
      "models/gemini-live-2.5-flash-preview", " GEMINI-2.5-FLASH-PREVIEW-NATIVE-AUDIO ",
      "gemini-9-preview-x",
    ] { precondition(LiveBackend.isLegacyPreviewLiveModel(legacy), legacy) }
    for current in ["gemini-4-live-translate", "models/gemini-4-live-translate", "gemini-2.5-flash", "", "gpt-realtime-translate"] {
      precondition(!LiveBackend.isLegacyPreviewLiveModel(current), current)
    }
    print("PASS: P2-D legacy preview live model detection")
    // 5. live-translate systemInstruction convergence.
    let bare = g.setup(
      model: "gemini-4-live-translate", targetCode: "it", from: "Chinese", to: "Italian", custom: "  ")
    let bareBody = bare["setup"] as! [String: Any]
    precondition(bareBody["systemInstruction"] == nil)
    precondition(
      ((bareBody["generationConfig"] as? [String: Any])?["translationConfig"] as? [String: Any])?[
        "targetLanguageCode"] as? String == "it")
    let guided = g.setup(
      model: "models/gemini-4-live-translate", targetCode: "it", from: "Chinese", to: "Italian",
      custom: "Use formal register; translate 工厂 as fabbrica.")
    let guidedText = (((guided["setup"] as! [String: Any])["systemInstruction"] as? [String: Any])?[
      "parts"] as? [[String: String]])?.first?["text"] ?? ""
    precondition(guidedText.hasPrefix("Apply the following terminology and register guidance"))
    precondition(guidedText.contains("fabbrica") && !guidedText.contains("Act only as an interpreter"))
    let long = g.setup(
      model: "gemini-4-live-translate", targetCode: "it", from: "Chinese", to: "Italian",
      custom: String(repeating: "x", count: 3000))
    let longText = (((long["setup"] as! [String: Any])["systemInstruction"] as? [String: Any])?[
      "parts"] as? [[String: String]])?.first?["text"] ?? ""
    precondition(longText.count == "Apply the following terminology and register guidance to the translation: ".count + 2000)
    let classic = g.setup(
      model: "gemini-2.5-flash-native-audio", targetCode: "it", from: "Chinese", to: "Italian", custom: "")
    let classicText = (((classic["setup"] as! [String: Any])["systemInstruction"] as? [String: Any])?[
      "parts"] as? [[String: String]])?.first?["text"] ?? ""
    precondition(classicText.contains("Act only as an interpreter from Chinese to Italian"))
    print("PASS: P2-D live-translate instruction convergence")
    // 6. Tiered tolerance: unknown/ignorable events pass, malformed critical events fail.
    for type in [
      "rate_limits.updated", "response.created", "response.output_item.added",
      "response.content_part.added", "session.created", "response.done",
      "session.input_transcript.done", "totally.unknown.event",
    ] {
      precondition(parsed(o, "{\"type\":\"\(type)\"}").isEmpty, type)
    }
    precondition(failed(parsed(o, #"{"type":"session.input_transcript.delta"}"#)))
    precondition(failed(parsed(o, #"{"type":"session.output_transcript.delta","delta":3}"#)))
    precondition(failed(parsed(o, #"{"type":"session.updated","session":{"type":"translation"}}"#)))
    precondition(parsed(o, #"{"type":"session.output_transcript.delta","delta":""}"#).isEmpty)
    precondition(failed(parsed(g, #"{"serverContent":{"modelTurn":"x"}}"#)))
    precondition(failed(parsed(g, #"{"serverContent":{"modelTurn":{"parts":[7]}}}"#)))
    precondition(failed(parsed(g, #"{"serverContent":{"modelTurn":{"parts":[{"inlineData":5}]}}}"#)))
    precondition(
      parsed(g, #"{"serverContent":{"modelTurn":{"parts":[{"text":"note"}]}}}"#).isEmpty)
    print("PASS: P2-D tiered event tolerance with fail-closed critical fields")
    // 8. Custom endpoint validation and request building.
    for valid in [
      "wss://example.com/realtime", "wss://example.com:8443/v1/realtime/translations?model=x",
      " wss://EXAMPLE.com/ws ", "ws://localhost:8080/ws", "ws://127.0.0.1/ws", "ws://[::1]/ws",
    ] {
      precondition(LiveBackend.validatedCustomEndpoint(valid, engine: o) != nil, valid)
      precondition(LiveBackend.validatedCustomEndpoint(valid, engine: g) != nil, valid)
    }
    for invalid in [
      "", "   ", "http://example.com/ws", "https://example.com/ws", "ws://example.com/ws",
      "ws://192.168.1.10/ws", "wss://user@example.com/ws", "wss://user:pw@example.com/ws",
      "wss:///ws", "wss://", "example.com/ws", "wss://exa mple.com/ws",
      "wss://example.com/" + String(repeating: "a", count: 520),
    ] {
      precondition(LiveBackend.validatedCustomEndpoint(invalid, engine: o) == nil, invalid)
    }
    let customOpenAI = try o.request(
      model: "gpt-realtime-translate", key: "fake", customEndpoint: "wss://gw.example/v1/realtime")
    precondition(customOpenAI.url?.absoluteString == "wss://gw.example/v1/realtime?model=gpt-realtime-translate")
    precondition(customOpenAI.value(forHTTPHeaderField: "Authorization") == "Bearer fake")
    let customOpenAIQuery = try o.request(
      model: "gpt-realtime-translate", key: "fake", customEndpoint: "wss://gw.example/v1/realtime?model=other&x=1")
    precondition(customOpenAIQuery.url?.absoluteString == "wss://gw.example/v1/realtime?model=other&x=1")
    let customGemini = try g.request(
      model: "gemini-4-live-translate", key: "fake", customEndpoint: "wss://gw.example/ws/gemini")
    precondition(customGemini.url?.absoluteString == "wss://gw.example/ws/gemini")
    precondition(customGemini.value(forHTTPHeaderField: "x-goog-api-key") == "fake")
    do {
      _ = try o.request(model: "gpt-realtime-translate", key: "fake", customEndpoint: "http://gw.example/ws")
      fatalError("invalid custom endpoint accepted")
    } catch { precondition(error.localizedDescription.contains("自定义")) }
    let official = try o.request(model: "gpt-realtime-translate", key: "fake", customEndpoint: "  ")
    precondition(official.url?.host == "api.openai.com")
    print("PASS: P2-D custom endpoint validation and request building")
  }
  static func fixedLanguageChecks() throws {
    func requireError(_ f: () throws -> Void) {
      var failed = false
      do { try f() } catch { failed = true }
      precondition(failed)
    }
    let proto = LockedTranscriptionProtocol.self
    let key = "fake-test-key"
    let request = try proto.request(key: key)
    precondition(request.url?.absoluteString == "wss://api.openai.com/v1/realtime?intent=transcription")
    precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + key)
    requireError { _ = try proto.request(key: "") }
    requireError { _ = try proto.request(key: "abc\r\nAuthorization: other") }
    requireError { _ = try proto.code("xx-XX") }
    for (locale, expected) in [("zh-CN", "zh-cn"), ("it-IT", "it"), ("zh-TW", "zh-tw"), ("en-US", "en")] {
      let code = try proto.code(locale)
      precondition(code == expected)
      for profile in LiveNoiseReduction.allCases {
        let payload = proto.setup(code: code, noise: profile)
        precondition(JSONSerialization.isValidJSONObject(payload))
        let session = payload["session"] as! [String: Any]
        let audio = session["audio"] as! [String: Any]
        let input = audio["input"] as! [String: Any]
        let transcription = input["transcription"] as! [String: Any]
        precondition(session["type"] as? String == "transcription")
        precondition(transcription["languages"] as? [String] == [expected] && transcription["language"] == nil)
        precondition(transcription["model"] as? String == "gpt-live-transcribe" && input["turn_detection"] is NSNull)
        let format = input["format"] as! [String: Any]
        precondition(format["type"] as? String == "audio/pcm" && format["rate"] as? Int == 24000)
        if profile == .off { precondition(input["noise_reduction"] is NSNull) }
        else { precondition((input["noise_reduction"] as? [String: String])?["type"] == profile.rawValue) }
        let response = try JSONSerialization.data(withJSONObject: ["type": "session.updated", "session": session])
        let events = try proto.events(response, code: expected, ids: LiveEventIDs())
        precondition(events == [.ready])
        requireError { _ = try proto.events(response, code: expected == "it" ? "zh-cn" : "it", ids: LiveEventIDs()) }
      }
    }
    let missing = Data(#"{"type":"session.updated","session":{"type":"transcription"}}"#.utf8)
    requireError { _ = try proto.events(missing, code: "zh-cn", ids: LiveEventIDs()) }
    let wrongVAD = Data(#"{"type":"session.updated","session":{"type":"transcription","audio":{"input":{"format":{"type":"audio/pcm","rate":24000},"transcription":{"model":"gpt-live-transcribe","languages":["zh-cn"]},"turn_detection":{"type":"server_vad"}}}}}"#.utf8)
    requireError { _ = try proto.events(wrongVAD, code: "zh-cn", ids: LiveEventIDs()) }
    let wrongRate = Data(#"{"type":"session.updated","session":{"type":"transcription","audio":{"input":{"format":{"type":"audio/pcm","rate":16000},"transcription":{"model":"gpt-live-transcribe","languages":["zh-cn"]}}}}}"#.utf8)
    requireError { _ = try proto.events(wrongRate, code: "zh-cn", ids: LiveEventIDs()) }
    precondition(proto.audio(Data([1, 0]))["type"] as? String == "input_audio_buffer.append")
    precondition(proto.audio(Data([1, 0]))["audio"] as? String == "AQA=")
    precondition(proto.commit()["type"] as? String == "input_audio_buffer.commit")
    print("PASS: fixed-language endpoint, exact single-language settings, all noise profiles, fail-closed echo and PCM protocol")
    let ids = LiveEventIDs()
    func parse(_ json: String) throws -> [LockedTranscriptionEvent] { try proto.events(Data(json.utf8), code: "zh-cn", ids: ids) }
    let a = try parse(#"{"type":"input_audio_buffer.committed","item_id":"a","previous_item_id":null}"#)
    let b = try parse(#"{"type":"input_audio_buffer.committed","item_id":"b","previous_item_id":"a"}"#)
    let c = try parse(#"{"type":"input_audio_buffer.committed","item_id":"c"}"#)
    precondition(a == [.committed("a", .root)] && b == [.committed("b", .item("a"))] && c == [.committed("c", .unspecified)])
    let delta = #"{"type":"conversation.item.input_audio_transcription.delta","item_id":"a","content_index":0,"event_id":"e1","delta":"你好"}"#
    let firstDelta = try parse(delta), repeatedDelta = try parse(delta)
    precondition(firstDelta == [.delta("a", "你好")] && repeatedDelta.isEmpty)
    let final = try parse(#"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","content_index":0,"transcript":"你好，你好。"}"#)
    let empty = try parse(#"{"type":"conversation.item.input_audio_transcription.completed","item_id":"b","transcript":""}"#)
    let failed = try parse(#"{"type":"conversation.item.input_audio_transcription.failed","item_id":"a","error":{"message":"hidden"}}"#)
    precondition(final == [.final("a", "你好，你好。")] && empty == [.final("b", "")] && failed == [.segmentFailed("a")])
    requireError { _ = try parse(#"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a"}"#) }
    requireError { _ = try parse(#"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","content_index":1,"transcript":"hi"}"#) }
    requireError { _ = try parse(#"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","content_index":"wrong","transcript":"hi"}"#) }
    requireError { _ = try parse(#"{"type":"input_audio_buffer.committed","item_id":""}"#) }
    let fatalSession = try parse(#"{"type":"error","error":{"code":"server_error","message":"hidden"}}"#)
    precondition(fatalSession == [.failed])
    requireError { _ = try parse(#"{"type":"conversation.item.input_audio_transcription.failed","error":{}}"#) }
    requireError { _ = try parse(#"{"type":"conversation.item.input_audio_transcription.failed","item_id":"bad","content_index":1,"error":{}}"#) }
    let scopedJSON = #"{"type":"conversation.item.input_audio_transcription.failed","item_id":"a","content_index":0,"event_id":"scoped-failure","error":{"message":"hidden"}}"#
    let scopedFirst = try parse(scopedJSON), scopedDuplicate = try parse(scopedJSON)
    precondition(scopedFirst == [.segmentFailed("a")] && scopedDuplicate.isEmpty)
    print("PASS: transcription event fixtures, duplicates, empty/failure events, invalid item/index")
    var queue = LockedTurnQueue()
    let m1 = LockedTurnQueue.Metadata(bytes: 9600, hasSignal: true, at: 1)
    let m2 = LockedTurnQueue.Metadata(bytes: 19200, hasSignal: false, at: 2)
    try queue.delta("a", "你") // partial before commit
    try queue.delta("a", "好")
    precondition(queue.preview.isEmpty && queue.pending == 0)
    try queue.request(m1); try queue.request(m2)
    try queue.finish("b", "第二段") // completion BEFORE its ack, and before first final
    try queue.acknowledge("a", predecessor: .root)
    try queue.acknowledge("b", predecessor: .item("a"))
    precondition(queue.preview == "你好")
    precondition(queue.takeNext() == nil && queue.oldestUnconfirmed == 1)
    try queue.finish("a", "第一段，第一段")
    try queue.finish("a", "第一段，第一段")
    // A conflicting second final is a review candidate, not a failure;
    // a large edit is rejected and the first final stands.
    try queue.finish("a", "冲突")
    precondition(queue.oldestUnconfirmed == nil)
    let result1 = queue.takeNext(), result2 = queue.takeNext()
    precondition(result1 == .init(id: "a", text: "第一段，第一段", metadata: m1))
    precondition(result2 == .init(id: "b", text: "第二段", metadata: m2))
    try queue.delta("a", "迟到")
    try queue.finish("b", "重复")
    try queue.acknowledge("a", predecessor: .root)
    precondition(queue.pending == 0 && queue.preview.isEmpty && !queue.hasOrphanedEvents)
    precondition(queue.submitted == 2 && queue.completed == 2 && queue.submittedBytes == 28_800)
    try queue.request(m1)
    requireError { try queue.acknowledge("wrong", predecessor: .root) }
    requireError { try queue.acknowledge("wrong", predecessor: .item("missing")) }
    try queue.acknowledge("c", predecessor: .item("b"))
    try queue.finish("c", "")
    precondition(queue.takeNext()?.text == "")
    try queue.delta("orphan", "orphan")
    precondition(queue.hasOrphanedEvents)
    var saturated = LockedTurnQueue()
    for _ in 0..<24 { try saturated.request(m1) }
    requireError { try saturated.request(m1) }
    requireError { try saturated.finish("x", String(repeating: "a", count: 32_001)) }
    var unexpected = LockedTurnQueue()
    requireError { try unexpected.request(.init(bytes: 3, hasSignal: true, at: 1)) }
    requireError { try unexpected.request(.init(bytes: 9600, hasSignal: true, at: .nan)) }
    requireError { try unexpected.acknowledge("never-requested", predecessor: .root) }
    print("PASS: ordered acknowledgements/finals, out-of-order completion, genuine repeats, stale events, predecessor mismatch, backlog bounds")
    // Second-pass review: a small correction with unchanged numbers wins.
    var reviewQueue = LockedTurnQueue()
    try reviewQueue.request(m1)
    try reviewQueue.acknowledge("r", predecessor: .root)
    try reviewQueue.finish("r", "价格是35欧元")
    try reviewQueue.finish("r", "价格是35欧元。")
    let reviewed = reviewQueue.takeNext()
    precondition(reviewed?.text == "价格是35欧元。" && reviewed?.corrected == true)
    var numberQueue = LockedTurnQueue()
    try numberQueue.request(m1)
    try numberQueue.acknowledge("n", predecessor: .root)
    try numberQueue.finish("n", "价格是35欧元")
    try numberQueue.finish("n", "价格是36欧元")
    precondition(numberQueue.takeNext()?.text == "价格是35欧元")
    precondition(LiveTranscriptReview.corrected(first: "你好世界", second: "你好世界！", firstConfidence: 0.70, secondConfidence: 0.95, tier: .balanced) == "你好世界！")
    precondition(LiveTranscriptReview.corrected(first: "你好世界", second: "你好世界！", firstConfidence: 0.70, secondConfidence: 0.95, tier: .speed) == nil)
    precondition(LiveTranscriptReview.corrected(first: "好", second: "好的", firstConfidence: 0.60, secondConfidence: 0.80, tier: .accuracy) == nil)
    precondition(LiveTranscriptReview.conservativeCorrection("你 好 ， 世 界 。。", locale: "zh-CN", tier: .balanced) == "你好，世界。")
    precondition(LiveTranscriptReview.conservativeCorrection("你 好", locale: "zh-CN", tier: .speed) == "你 好")
    precondition(LiveTranscriptReview.conservativeCorrection("Prezzo ３５ euro", locale: "it-IT", tier: .balanced) == "Prezzo 35 euro")
    // Rotation keeps numbering and restarts the predecessor chain.
    var rotating = LockedTurnQueue()
    try rotating.request(m1); try rotating.request(m1)
    try rotating.acknowledge("old-1", predecessor: .root)
    try rotating.finish("old-1", "第一段")
    precondition(rotating.takeNext()?.text == "第一段" && rotating.completed == 1)
    rotating.beginNewConnection()
    precondition(rotating.pending == 0 && rotating.missing == 1 && rotating.connectionSubmittedBytes == 0)
    try rotating.request(m1)
    try rotating.acknowledge("new-1", predecessor: .root)
    try rotating.finish("new-1", "第二段")
    precondition(rotating.takeNext()?.text == "第二段" && rotating.completed == 2)
    // Direction fallback: script, short replies, previous direction.
    precondition(LockedDirectionPolicy.fallbackDirection("Grazie", first: "zh-CN", second: "it-IT", previous: nil).reverse == true)
    precondition(LockedDirectionPolicy.fallbackDirection("好", first: "zh-CN", second: "it-IT", previous: true).reverse == false)
    precondition(LockedDirectionPolicy.fallbackDirection("123", first: "zh-CN", second: "it-IT", previous: true).reverse == true)
    precondition(LockedDirectionPolicy.fallbackDirection("123", first: "zh-CN", second: "it-IT", previous: nil).reverse == false)
    precondition(LockedDirectionPolicy.fallbackDirection("ok", first: "zh-CN", second: "it-IT", previous: true).lowConfidence)
    // Tier thresholds and stream/language preference resolution.
    precondition(LiveRecognitionTier.speed.silenceCommitBytes < LiveRecognitionTier.balanced.silenceCommitBytes)
    precondition(LiveRecognitionTier.accuracy.silenceCommitBytes > LiveRecognitionTier.balanced.silenceCommitBytes)
    precondition(LiveRecognitionTier.balanced.silenceCommitBytes == 33_600 && LiveRecognitionTier.balanced.maxTurnBytes == LockedAudioBoundary.maxTurnBytes)
    precondition(LiveRecognitionTier.speed.maxTurnBytes == 8 * LockedAudioBoundary.bytesPerSecond)
    precondition(LiveRecognitionTier.speed.segmentTimeoutSeconds == 15 && LiveRecognitionTier.accuracy.segmentTimeoutSeconds == 45)
    var speedBoundary = LockedAudioBoundary(); speedBoundary.tier = .speed
    speedBoundary.reset(); precondition(speedBoundary.tier == .speed)
    precondition(LockedSpeechGate(tier: .accuracy).tier == .accuracy)
    precondition(LiveStreamPreference.resolved(newValue: nil, legacyValue: nil) == true)
    precondition(LiveStreamPreference.resolved(newValue: nil, legacyValue: false) == false)
    precondition(LiveStreamPreference.resolved(newValue: true, legacyValue: false) == true)
    precondition(LiveStreamPreference.resolved(newValue: false, legacyValue: true) == false)
    precondition(LiveLanguageMigration.migratedValue(shared: nil, legacy: "it-IT") == "it-IT")
    precondition(LiveLanguageMigration.migratedValue(shared: "en-US", legacy: "it-IT") == "en-US")
    var dedup = LiveHistoryDedup()
    precondition(dedup.markIfNew(session: "s", number: 1) && !dedup.markIfNew(session: "s", number: 1))
    precondition(dedup.markIfNew(session: "s", number: 2) && dedup.markIfNew(session: "t", number: 1))
    let budget = LiveSessionBudget()
    precondition(budget.rotationDelay() > 500 && !budget.shouldRotate())
    print("PASS: transcript review, rotation numbering, direction fallback, tiers, stream/language migration, history dedup")
    func pcm(_ sample: Int16, bytes: Int = 9600) -> Data {
      // Synthetic alternating PCM, not a DC offset masquerading as speech.
      return Data((0..<(bytes / 2)).flatMap { i in
        let n = UInt16(bitPattern: i % 2 == 0 ? sample : -sample)
        return [UInt8(truncatingIfNeeded: n), UInt8(truncatingIfNeeded: n >> 8)]
      })
    }
    // Build 106: idle capture must not upload or commit empty turns.
    var speechGate = LockedSpeechGate()
    let gateQuiet = pcm(0, bytes: LockedAudioBoundary.frameBytes)
    let gateVoice = pcm(150, bytes: LockedAudioBoundary.frameBytes)
    var gateCaptured = 0, gateSent = 0, gateCommits = 0
    for _ in 0..<6000 {
      let output = try speechGate.append(gateQuiet)
      gateCaptured += gateQuiet.count
      precondition(output.frames.isEmpty && !output.commit)
    }
    for frame in Array(repeating: gateVoice, count: 5) + Array(repeating: gateQuiet, count: 20) {
      let output = try speechGate.append(frame)
      gateCaptured += frame.count
      gateSent += output.frames.reduce(0) { $0 + $1.count }
      if output.commit { gateCommits += 1; speechGate.committed() }
    }
    precondition(gateCommits == 1 && gateSent >= 5 * gateVoice.count)
    speechGate.discardIdleTail()
    precondition(gateCaptured == gateSent + speechGate.discardedBytes)
    precondition(LockedCaptionMarker.localized("[本段未返回文字，可能是停顿或漏识别]", locale: "it-IT") == "[Nessuna trascrizione. Verificare o ripetere.]")
    // A VAD hangover on digital silence must not open the gate; sparse isolated
    // 20ms clicks far apart must not accumulate into a fictitious utterance.
    var noiseGate = LockedSpeechGate()
    for _ in 0..<100 { let r = try noiseGate.append(gateQuiet, activity: { _ in true }); precondition(r.frames.isEmpty && !r.commit) }
    let click = pcm(300, bytes: 960) + Data(repeating: 0, count: 3840)
    for _ in 0..<10 {
      let r = try noiseGate.append(click, activity: { samples in samples.contains { $0 != 0 } }); precondition(r.frames.isEmpty && !r.commit)
      for _ in 0..<5 { let r = try noiseGate.append(gateQuiet); precondition(r.frames.isEmpty && !r.commit) }
    }
    // A deliberate stop rescues two recent classified 20 ms windows only.
    for n in [0, 960, 1920, 2880] {
      var tail = LockedSpeechGate()
      let candidate = pcm(150, bytes: n) + Data(repeating: 0, count: gateQuiet.count - n)
      let quietOutput = try tail.append(gateQuiet)
      precondition(quietOutput.frames.isEmpty)
      let output = try tail.append(candidate, activity: { $0.contains { $0 != 0 } })
      let rescued = tail.finishIdleTail()
      let expected = n >= 1920 ? gateQuiet.count + candidate.count : 0
      let transmitted = (output.frames + rescued).reduce(0) { $0 + $1.count }
      precondition(transmitted == expected)
      precondition(tail.finishIdleTail().isEmpty)
      if transmitted > 0 { tail.committed() }
      tail.discardIdleTail()
      precondition(transmitted + tail.discardedBytes == gateQuiet.count + candidate.count)
    }
    var staleTail = LockedSpeechGate()
    _ = try staleTail.append(pcm(150, bytes: 1920) + Data(repeating: 0, count: 2880), activity: { $0.contains { $0 != 0 } })
    for _ in 0..<4 { _ = try staleTail.append(gateQuiet) }
    precondition(staleTail.finishIdleTail().isEmpty)
    print("PASS: explicit-stop short candidate rescue, no silence/single-click/stale rescue, no duplicate send, PCM accounting")
    var continuous = LockedSpeechGate(); var longCommits = 0; var longSent = 0
    for _ in 0..<260 {
      let r = try continuous.append(gateVoice, activity: { _ in true })
      longSent += r.frames.reduce(0) { $0 + $1.count }
      if r.commit { precondition(continuous.sentBytes <= LockedAudioBoundary.maxTurnBytes); longCommits += 1; continuous.committed() }
    }
    precondition(longCommits == 2 && longSent == 260 * gateVoice.count)
    precondition(TranslationRecovery.network(.notConnectedToInternet) == .retry && TranslationRecovery.network(.networkConnectionLost) == .singleFailure)
    precondition(TranslationRecovery.http(401) == .pause && TranslationRecovery.http(429) == .pause && TranslationRecovery.http(429, rateLimited: true) == .retry && TranslationRecovery.http(503) == .retry)
    precondition(TranslationRecovery.delay(attempt: 0) == 1_000_000_000 && TranslationRecovery.delay(attempt: 1) == 3_000_000_000 && TranslationRecovery.delay(attempt: 2) == nil)
    print("PASS: VAD silence hangover, sparse impulse rejection, 26s continuous audio no loss, retry classification and attempt bounds")
    print("PASS: Build 106 simulated 600-second silence, speech onset, single commit, PCM accounting and Italian caption")
    var boundary = LockedAudioBoundary()
    precondition(boundary.paddingBytes == 0)
    let short = try boundary.append(pcm(30, bytes: 200))
    precondition(!short && boundary.hasSignal && boundary.paddingBytes == 4600)
    boundary.reset()
    let speech = pcm(1000), silence = pcm(0), quietSpeech = pcm(30)
    var commitAt = 0
    for i in 1...8 {
      let cut = try boundary.append(i <= 4 ? speech : silence)
      if cut { commitAt = i }
    }
    precondition(commitAt == 8 && boundary.bytes == 76_800)
    boundary.reset()
    // Real 100 ms transport frames: quiet speech followed by a natural pause.
    let quietFrame = pcm(30, bytes: LockedAudioBoundary.frameBytes)
    let silentFrame = pcm(0, bytes: LockedAudioBoundary.frameBytes)
    for i in 1...12 {
      let cut = try boundary.append(i <= 5 ? quietFrame : silentFrame)
      precondition(cut == (i == 12))
    }
    precondition(boundary.bytes == 57_600 && boundary.hasSignal)
    boundary.reset()
    // Moderate stationary background energy, speech, then background again.
    let room = pcm(20, bytes: LockedAudioBoundary.frameBytes)
    let strong = pcm(150, bytes: LockedAudioBoundary.frameBytes)
    for i in 1...17 {
      let cut = try boundary.append((6...10).contains(i) ? strong : room)
      precondition(cut == (i == 17))
    }
    boundary.reset()
    // After 6 s, prefer a shorter 300 ms pause to a hard word cut at 12 s.
    for i in 1...63 {
      let cut = try boundary.append(i <= 60 ? quietFrame : silentFrame)
      precondition(cut == (i == 63))
    }
    precondition(boundary.bytes == 302_400)
    boundary.reset()
    // A brief silence within an utterance must not trigger an early commit.
    for i in 1...14 {
      let cut = try boundary.append((5...8).contains(i) ? silentFrame : quietFrame)
      precondition(!cut)
    }
    boundary.reset()
    for i in 1...60 {
      let cut = try boundary.append(quietSpeech)
      precondition(cut == (i == 60))
    }
    precondition(boundary.bytes == LockedAudioBoundary.maxTurnBytes && boundary.hasSignal && boundary.paddingBytes == 0)
    boundary.reset()
    for i in 1...60 {
      let cut = try boundary.append(silence)
      precondition(cut == (i == 60))
    }
    precondition(!boundary.hasSignal)
    requireError { _ = try boundary.append(speech) }
    requireError { _ = try boundary.append(Data([0])) }
    requireError { _ = try boundary.append(Data()) }
    boundary.reset()
    // Random-looking fixed frame counts and real byte conservation, including final short PCM.
    var total = 0, committed = 0
    for i in 0..<417 {
      let frame = i % 13 < 7 ? speech : quietSpeech
      total += frame.count
      if try boundary.append(frame) { committed += boundary.bytes; boundary.reset() }
    }
    let finalPCM = pcm(50, bytes: 302)
    total += finalPCM.count
    _ = try boundary.append(finalPCM)
    committed += boundary.bytes
    precondition(total == committed)
    print("PASS: adaptive 20-ms energy analysis, 100-ms frames, short/long pauses, low-volume input, 12-second cap and PCM conservation")
    var circuit = LockedTranslationCircuit()
    let token = circuit.epoch
    precondition(circuit.accepts(token) && !circuit.paused)
    circuit.pause()
    precondition(circuit.paused && !circuit.accepts(token) && !circuit.accepts(circuit.epoch))
    let pausedToken = circuit.epoch
    circuit.reset()
    precondition(!circuit.paused && circuit.accepts(circuit.epoch) && !circuit.accepts(token) && !circuit.accepts(pausedToken))
    let work = LockedSegmentWork(number: 7, content: .translate("你好"))
    let unavailableWork = LockedSegmentWork(number: 8, content: .unavailable("[未识别]"))
    precondition(work.needsTranslation && !unavailableWork.needsTranslation)
    precondition(LockedSegmentWork.label(work.number, "你好") == "[7] 你好")
    precondition(LockedSegmentWork.label(work.number, "Ciao") == "[7] Ciao")
    precondition(work.pausedResult.contains("原文已保留") && unavailableWork.pausedResult == "[未识别]")
    var context = LockedTranslationContext()
    let first = LockedSegmentWork(number: 7, content: .translate("你好"), committedAt: 10)
    let second = LockedSegmentWork(number: 8, content: .translate("谢谢"), committedAt: 11)
    precondition(context.reference(for: second).source.isEmpty)
    context.record(work: first, target: "Ciao")
    let reference = context.reference(for: second)
    precondition(reference.source == "你好" && reference.target == "Ciao")
    context.record(work: .init(number: 7, content: .translate(String(repeating: "好", count: 601)), committedAt: 10), target: "Ciao")
    precondition(context.reference(for: second).source.isEmpty)
    context.reset()
    precondition(context.reference(for: second).target.isEmpty)
    print("PASS: stable segment labels, pause markers, cancellation epoch and bounded adjacent translation context")
    let gate = LiveCaptureLoss()
    // The test uses a semaphore only as a deterministic thread-safe flag, not a blocking audio operation.
    let done = DispatchSemaphore(value: 0)
    precondition(gate.beginInput() && gate.beginInput())
    gate.closeInput { done.signal() }
    precondition(!gate.beginInput() && done.wait(timeout: .now()) == .timedOut)
    gate.endInput()
    precondition(done.wait(timeout: .now()) == .timedOut)
    gate.endInput()
    precondition(done.wait(timeout: .now()) == .success)
    let aborted = LiveCaptureLoss(), abortedDone = DispatchSemaphore(value: 0)
    precondition(aborted.beginInput())
    aborted.closeInput { abortedDone.signal() }
    aborted.cancelInput(); aborted.endInput()
    precondition(abortedDone.wait(timeout: .now()) == .timedOut && !aborted.beginInput())
    let accounting = LiveCaptureLoss()
    precondition(accounting.observeInput(sampleTime: 0, frames: 480, sampleRate: 16_000))
    precondition(accounting.observeInput(sampleTime: 480, frames: 480, sampleRate: 16_000))
    precondition(!accounting.observeInput(sampleTime: 1440, frames: 480, sampleRate: 16_000))
    accounting.recordCaptured(960); accounting.recordTransmitted(960)
    let totals = accounting.accounting
    precondition(totals.inputFrames == 1440 && totals.captured == 960 && totals.transmitted == 960 && totals.lastCapture != nil)
    let check = LockedCaptureAccounting.self
    precondition(check.consistent(inputFrames: 48_000, inputRate: 48_000, captured: 48_000, sent: 48_000, submitted: 48_000))
    precondition(!check.consistent(inputFrames: 48_000, inputRate: 48_000, captured: 48_000, sent: 47_998, submitted: 47_998))
    precondition(!check.consistent(inputFrames: 48_000, inputRate: 48_000, captured: 48_000, sent: 48_000, submitted: 47_998))
    precondition(!check.consistent(inputFrames: 48_000, inputRate: 48_000, captured: 24_000, sent: 24_000, submitted: 24_000))
    precondition(!check.consistent(inputFrames: 48_000, inputRate: 0, captured: 48_000, sent: 48_000, submitted: 48_000))
    print("PASS: graceful input drain/cancel, timestamp-gap detection and capture/convert/send/commit accounting")
    precondition(!proto.wrongScript("안你说什么", locale: "zh-CN", strictSource: true)) // isolated foreign character is not proof
    precondition(!proto.wrongScript("Yeah", locale: "zh-CN", strictSource: true)) // ambiguous short word, not proven wrong
    for text in ["WiFi", "USB", "你好，안녕是韩语问候。", "我家在Prato。"] {
      precondition(!proto.wrongScript(text, locale: "zh-CN", strictSource: true))
    }
    precondition(!proto.sourceNeedsLanguageCheck("我家在Prato。", locale: "zh-CN"))
    precondition(proto.sourceNeedsLanguageCheck("This is a full English sentence", locale: "zh-CN"))
    precondition(proto.wrongScript("안녕하세요", locale: "zh-CN", strictSource: true))
    precondition(proto.wrongScript("ありがとう", locale: "zh-CN", strictSource: true))
    precondition(!proto.wrongScript("Ho comprato un telefono 华为", locale: "it-IT", strictSource: true))
    precondition(proto.wrongScript("안녕하세요", locale: "it-IT", strictSource: true))
    precondition(proto.wrongScript("你好", locale: "it-IT", strictSource: true))
    precondition(!proto.wrongScript("今天买了iPhone手机，价格1200欧元。", locale: "zh-CN", strictSource: true))
    precondition(!proto.wrongScript("OK", locale: "zh-CN", strictSource: true))
    precondition(!proto.wrongScript("1234", locale: "zh-CN", strictSource: true))
    precondition(!proto.wrongScript("Quanto costa questo prodotto?", locale: "it-IT", strictSource: true))
    print("PASS: conservative Chinese/Italian wrong-language rejection and names/numbers preservation")
    // A real 50 ms gap still stops. Sub-2ms drift is diagnostic; repeated
    // overlaps count in the same short-window budget and cannot cancel preceding gaps.
    let gaps = LiveCaptureLoss()
    precondition(gaps.observeInput(sampleTime: 0, frames: 2400, sampleRate: 48_000))
    precondition(!gaps.observeInput(sampleTime: 4800, frames: 2400, sampleRate: 48_000))
    precondition(gaps.accounting.timestampDeviation == 2400)
    let drift = LiveCaptureLoss()
    precondition(drift.observeInput(sampleTime: 0, frames: 480, sampleRate: 48_000))
    precondition(drift.observeInput(sampleTime: 530, frames: 480, sampleRate: 48_000))
    precondition(drift.observeInput(sampleTime: 960, frames: 480, sampleRate: 48_000))
    precondition(drift.accounting.timestampDeviation == 100 && drift.timingWarning)
    let repeated = LiveCaptureLoss()
    var pos: Int64 = 0
    for _ in 0..<4 {
      precondition(repeated.observeInput(sampleTime: pos, frames: 480, sampleRate: 48_000))
      pos += 480 + 480
    }
    precondition(repeated.observeInput(sampleTime: pos, frames: 480, sampleRate: 48_000))
    pos += 960
    precondition(!repeated.observeInput(sampleTime: pos, frames: 480, sampleRate: 48_000))
    let absent = LiveCaptureLoss()
    precondition(absent.observeInput(sampleTime: 0, frames: 480, sampleRate: 48_000))
    precondition(absent.observeInput(sampleTime: nil, frames: 480, sampleRate: 48_000))
    precondition(absent.observeInput(sampleTime: 960, frames: 480, sampleRate: 48_000))
    precondition(absent.missingTimestamps == 1 && absent.timingWarning && absent.accounting.timestampDeviation == 0)
    for _ in 0..<7 { precondition(absent.observeInput(sampleTime: nil, frames: 480, sampleRate: 48_000)) }
    precondition(!absent.observeInput(sampleTime: nil, frames: 480, sampleRate: 48_000))
    // Long-running small deviations remain visible even after window reset.
    let long = LiveCaptureLoss(); var tick: Int64 = 0
    for _ in 0..<1801 {
      precondition(long.observeInput(sampleTime: tick, frames: 48000, sampleRate: 48_000))
      tick += 48048
    }
    precondition(long.timingWarning && long.accounting.timestampDeviation == 86400)
    let sustained = LiveCaptureLoss(); tick = 0
    for _ in 0..<50 {
      precondition(sustained.observeInput(sampleTime: tick, frames: 48000, sampleRate: 48_000))
      tick += 48240
    }
    precondition(!sustained.observeInput(sampleTime: tick, frames: 48000, sampleRate: 48_000))
    print("PASS: tiered timestamp budgets, mild drift warning, missing timestamps, repeated gaps, overlap and long-session accumulation")
    var weak = LockedAudioBoundary()
    let tinyDC = Data((0..<2400).flatMap { _ in [UInt8(1), UInt8(0)] })
    for i in 1...120 {
      let cut = try weak.append(tinyDC)
      precondition(cut == (i == 120))
    }
    precondition(!weak.hasSignal && weak.bytes == LockedAudioBoundary.maxTurnBytes)
    weak.reset()
    _ = try weak.append(pcm(1, bytes: 4800)); precondition(!weak.hasSignal)
    _ = try weak.append(pcm(12, bytes: 4800)); precondition(weak.hasSignal)
    var timeoutQueue = LockedTurnQueue()
    try timeoutQueue.request(m1); try timeoutQueue.request(m2)
    try timeoutQueue.acknowledge("one", predecessor: .root)
    try timeoutQueue.acknowledge("two", predecessor: .item("one"))
    try timeoutQueue.delta("one", "未确认")
    try timeoutQueue.finish("two", "第二句已经识别完成")
    precondition(timeoutQueue.takeNext(now: 30.99) == nil)
    let missingFinal = timeoutQueue.takeNext(now: 31)
    precondition(missingFinal?.id == "one" && missingFinal?.missing == true && missingFinal?.text == "")
    precondition(timeoutQueue.takeNext()?.text == "第二句已经识别完成")
    try timeoutQueue.finish("one", "迟到内容")
    precondition(timeoutQueue.pending == 0 && timeoutQueue.completed == 2 && timeoutQueue.missing == 1 && !timeoutQueue.hasOrphanedEvents)
    var silentQueue = LockedTurnQueue()
    try silentQueue.request(m2); try silentQueue.delta("silent", "假字幕")
    try silentQueue.acknowledge("silent", predecessor: .root)
    precondition(silentQueue.preview.isEmpty)
    var unacked = LockedTurnQueue(); try unacked.request(m1)
    try unacked.finish("unlinked", "未关联结果")
    precondition(unacked.takeNext(now: 100, forceMissing: true) == nil && unacked.oldestAwaitingAcknowledgement == 1)
    print("PASS: audit regressions: cumulative timestamp gaps/overlaps, weak DC/quantization noise, quiet AC signal, ordered timeout recovery, retired events and unknown ack protection")
    var failedQueue = LockedTurnQueue()
    // Failure may arrive before the item is acknowledged; ordering still follows commits.
    try failedQueue.request(m1); try failedQueue.request(m2)
    try failedQueue.delta("failed", "未确认临时文字")
    try failedQueue.fail("failed"); try failedQueue.fail("failed")
    try failedQueue.finish("later", "下一句话")
    try failedQueue.acknowledge("failed", predecessor: .root)
    try failedQueue.acknowledge("later", predecessor: .item("failed"))
    precondition(failedQueue.preview.isEmpty && failedQueue.oldestUnconfirmed == nil)
    try failedQueue.finish("failed", "迟到冲突结果")
    precondition(failedQueue.takeNext() == .init(id: "failed", text: "", metadata: m1, failed: true))
    try failedQueue.fail("later") // already confirmed final wins
    precondition(failedQueue.takeNext()?.text == "下一句话")
    try failedQueue.delta("failed", "迟到增量")
    try failedQueue.fail("failed")
    precondition(failedQueue.pending == 0 && failedQueue.completed == 2 && failedQueue.missing == 0 && failedQueue.failed == 1 && !failedQueue.hasOrphanedEvents)
    var failedOrphan = LockedTurnQueue(); try failedOrphan.fail("unknown")
    precondition(failedOrphan.hasOrphanedEvents)
    var failureFlood = LockedTurnQueue()
    for i in 1...26 { try failureFlood.fail("failure-\(i)") }
    requireError { try failureFlood.fail("overflow") }
    print("PASS: scoped failures before acknowledgement, ordered release, duplicate/late events, final-first precedence and bounded orphan failures")
    // Exhaustively enumerate interleavings of four serial acknowledgements
    // and four independently ordered terminal events (8! / 4! = 1680).
    let texts = ["第一句", "", "", "第四句"]
    let fixtureMeta = [m1, m1, m2, m1]
    var initial = LockedTurnQueue()
    for metadata in fixtureMeta { try initial.request(metadata) }
    var explored = 0
    func explore(_ queue: LockedTurnQueue, ack: Int, pendingTerminals: [Int], released: [LockedTurnQueue.Final]) throws {
      var q = queue; var seen = released
      while let next = q.takeNext() { seen.append(next) }
      if ack == 4 && pendingTerminals.isEmpty {
        precondition(seen.map(\.id) == ["seg-0", "seg-1", "seg-2", "seg-3"])
        precondition(seen.map(\.text) == texts && seen.map(\.metadata) == fixtureMeta)
        precondition(seen.map(\.failed) == [false, true, false, false] && seen.allSatisfy { !$0.missing })
        precondition(q.pending == 0 && q.completed == 4 && q.failed == 1 && q.missing == 0 && !q.hasOrphanedEvents)
        explored += 1; return
      }
      if ack < 4 {
        var a = q
        try a.acknowledge("seg-\(ack)", predecessor: ack == 0 ? .root : .item("seg-\(ack-1)"))
        try explore(a, ack: ack + 1, pendingTerminals: pendingTerminals, released: seen)
      }
      for index in pendingTerminals {
        var t = q
        if index == 1 { try t.fail("seg-\(index)"); try t.fail("seg-\(index)") }
        else { try t.finish("seg-\(index)", texts[index]); try t.finish("seg-\(index)", texts[index]) }
        try explore(t, ack: ack, pendingTerminals: pendingTerminals.filter { $0 != index }, released: seen)
      }
    }
    try explore(initial, ack: 0, pendingTerminals: Array(0..<4), released: [])
    precondition(explored == 1680)
    print("PASS: all 1680 acknowledgement/terminal interleavings preserve ordered source, failure and silent segment identity")



  }

}
