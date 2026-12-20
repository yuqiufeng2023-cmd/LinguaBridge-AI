extension LiveController {
  @MainActor static func stage14C() async {
    let from = Language(id: "zh-CN", name: "中文", english: "Chinese")
    let to = Language(id: "it-IT", name: "Italiano", english: "Italian")
    let live = LiveController()
    func configure(ready: Bool, reconnecting: Bool) {
      live.configuration = Configuration(backend: .openAI, model: "test", key: "fake", from: from, to: to, playback: false, custom: "", noiseReduction: .farField)
      live.active = true; live.ready = ready; live.reconnecting = reconnecting; live.reconnectEnabled = true
      live.authorizeConnection = { true }
    }
    live.sessionBudget = .init()
    live.sourceCaption.append("confirmed")
    live.targetCaption.append("confirmed translation")
    configure(ready: true, reconnecting: false)
    live.transportFailed(URLError(.networkConnectionLost), fallback: "end")
    precondition(live.attempts == 1 && live.active && live.retryTask != nil)
    precondition(live.source == "confirmed\n[连接中断]\n")
    precondition(live.status.contains("不会补传"))
    let source = live.source, target = live.target
    let first = live.retryTask!
    first.cancel(); live.retryTask = nil
    configure(ready: false, reconnecting: true)
    live.transportFailed(URLError(.dnsLookupFailed), fallback: "end")
    precondition(live.attempts == 2 && live.active && live.retryTask != nil)
    precondition(live.source == source && live.target == target && live.reconnectGapPending)
    let second = live.retryTask!
    live.finish()
    precondition(second.isCancelled && !live.active && live.retryTask == nil && live.source == source)
    precondition(!live.reconnectGapPending && !live.source.contains("[连接已恢复]"))
    let recovery = LiveController()
    recovery.sourceCaption.append("confirmed")
    recovery.reconnectGapPending = true
    // Pure controller marker hook; the real call site is after ready/audio start.
    precondition(recovery.finishReconnectCaptionGap() && recovery.source == "confirmed")
    recovery.reconnecting = true
    precondition(recovery.finishReconnectCaptionGap() && recovery.source == "confirmed" + LiveConnectionCaptionMarker.restored)
    precondition(recovery.target.isEmpty && !recovery.reconnectGapPending)
    let restored = recovery.source
    precondition(recovery.finishReconnectCaptionGap() && recovery.source == restored)
    var tooFull = LiveCaptionBuffer(), normal = LiveCaptionBuffer()
    tooFull.append(String(repeating: "a", count: LiveCaptionBuffer.nativeCharacterLimit - 1))
    normal.append("existing"); normal.clearScreen(suppressUntilReset: true)
    // Rolling archive makes room: markers apply even at the window cap.
    let overflowMarked = LiveConnectionCaptionMarker.applying(LiveConnectionCaptionMarker.interrupted, source: normal, target: tooFull)!
    precondition(overflowMarked.target.full.hasSuffix(LiveConnectionCaptionMarker.interrupted))
    precondition(overflowMarked.target.full.count < LiveCaptionBuffer.nativeCharacterLimit && overflowMarked.target.hasArchivedText)
    precondition(overflowMarked.target.totalText == String(repeating: "a", count: LiveCaptionBuffer.nativeCharacterLimit - 1) + LiveConnectionCaptionMarker.interrupted)
    precondition(normal.full == "existing" && normal.visible.isEmpty)
    let marked = LiveConnectionCaptionMarker.applying(LiveConnectionCaptionMarker.interrupted, source: normal, target: LiveCaptionBuffer())!
    precondition(marked.source.full == "existing" + LiveConnectionCaptionMarker.interrupted && marked.source.visible.isEmpty && marked.target.full.isEmpty)
    var exact = LiveCaptionBuffer()
    exact.append(String(repeating: "a", count: LiveCaptionBuffer.nativeCharacterLimit - LiveConnectionCaptionMarker.configurationChanged.count))
    precondition(LiveConnectionCaptionMarker.applying(LiveConnectionCaptionMarker.configurationChanged, source: exact, target: LiveCaptionBuffer(), leaveRoom: false)?.source.full.count == LiveCaptionBuffer.nativeCharacterLimit)
    let roomy = LiveConnectionCaptionMarker.applying(LiveConnectionCaptionMarker.configurationChanged, source: exact, target: LiveCaptionBuffer())!
    precondition(roomy.source.full.count < LiveCaptionBuffer.nativeCharacterLimit && roomy.source.full.hasSuffix(LiveConnectionCaptionMarker.configurationChanged))
    precondition(roomy.source.totalText == String(repeating: "a", count: LiveCaptionBuffer.nativeCharacterLimit - LiveConnectionCaptionMarker.configurationChanged.count) + LiveConnectionCaptionMarker.configurationChanged)
    var byteFull = LiveCaptionBuffer()
    byteFull.append(String(repeating: "a" + String(repeating: "\u{301}", count: 40), count: 987) + String(repeating: "x", count: 40))
    precondition(byteFull.full.count < LiveCaptionBuffer.nativeCharacterLimit && byteFull.full.utf8.count <= LiveCaptionBuffer.nativeByteLimit &&
      byteFull.full.utf8.count + LiveConnectionCaptionMarker.restored.utf8.count > LiveCaptionBuffer.nativeByteLimit)
    let byteMarked = LiveConnectionCaptionMarker.applying(LiveConnectionCaptionMarker.restored, source: byteFull, target: normal)!
    precondition(byteMarked.source.full.hasSuffix(LiveConnectionCaptionMarker.restored) && byteMarked.source.full.utf8.count < LiveCaptionBuffer.nativeByteLimit)
    print("PASS controller: atomic interruption/recovery markers, blank and suppressed sides, cancellation, rolling-archive cap boundaries")
    let nearCap = LiveController()
    nearCap.configuration = Configuration(backend: .openAI, model: "test", key: "fake", from: from, to: to, playback: false, custom: "", noiseReduction: .farField)
    nearCap.active = true; nearCap.ready = true; nearCap.reconnectEnabled = true
    nearCap.authorizeConnection = { true }; nearCap.sessionBudget = .init()
    let prefix = String(repeating: "a", count: LiveCaptionBuffer.nativeCharacterLimit - LiveConnectionCaptionMarker.interrupted.count - 1)
    nearCap.sourceCaption.append(prefix)
    nearCap.transportFailed(URLError(.networkConnectionLost), fallback: "end")
    // Archiving frees room for the recovery marker, so reconnect proceeds.
    precondition(nearCap.active && nearCap.attempts == 1 && nearCap.retryTask != nil)
    precondition(nearCap.sourceCaption.totalText == prefix + LiveConnectionCaptionMarker.interrupted)
    precondition(nearCap.source.hasSuffix(LiveConnectionCaptionMarker.interrupted) && nearCap.source.count < LiveCaptionBuffer.nativeCharacterLimit)
    nearCap.retryTask?.cancel(); nearCap.retryTask = nil
    nearCap.finish()
    precondition(!nearCap.active)
    let delayed = LiveController()
    delayed.configuration = Configuration(backend: .openAI, model: "test", key: "fake", from: from, to: to, playback: false, custom: "", noiseReduction: .farField)
    delayed.active = true; delayed.ready = true; delayed.reconnectEnabled = true
    delayed.authorizeConnection = { true }
    delayed.sessionBudget = .init()
    delayed.sourceCaption.append("confirmed")
    delayed.transportFailed(URLError(.networkConnectionLost), fallback: "end")
    let scheduled = delayed.retryTask!
    delayed.sessionBudget = .init(wallStart: Date().addingTimeInterval(-590))
    await scheduled.value
    precondition(!delayed.active && delayed.socket == nil && delayed.session == nil && delayed.retryTask == nil)
    precondition(delayed.status.contains("剩余时间不足") && delayed.source.hasPrefix("confirmed") && !MediaWorkerGate.shared.isBusy)
    print("PASS delayed wake: exhausted budget stops before new audio or socket")
    let revoked = LiveController()
    revoked.configuration = Configuration(backend: .openAI, model: "test", key: "fake", from: from, to: to, playback: false, custom: "", noiseReduction: .farField)
    revoked.active = true; revoked.ready = true; revoked.reconnectEnabled = true; revoked.sessionBudget = .init()
    revoked.authorizeConnection = { false }
    revoked.sourceCaption.append("confirmed")
    revoked.transportFailed(URLError(.networkConnectionLost), fallback: "end")
    precondition(!revoked.active && revoked.retryTask == nil && revoked.socket == nil && revoked.source == "confirmed" + LiveConnectionCaptionMarker.configurationChanged)
    precondition(revoked.status.contains("配置或密钥已变化"))
    print("PASS revoked credential: no reconnect, prior confirmed captions preserved")
  }
}
@main struct Stage14CSmoke {
  @MainActor static func main() async {
    for i in 0...1000 {
      let jitter = Double(i)/1000
      for attempt in 0...1 {
        let expected = Double(2 * (attempt+1)) + jitter
        func delay(_ remaining: Double) -> Double? {
          LiveRetryPolicy.delay(enabled: true, ready: true, finishing: false, attempts: attempt,
            remaining: remaining, error: URLError(.networkConnectionLost), jitter: jitter)
        }
        precondition(delay(100) == expected)
        precondition(delay(expected + 15) == nil)
        precondition(delay(expected + 15 + 0.001) == expected)
      }
    }
    for jitter in [-1, 1.01, .infinity, -.infinity, .nan] {
      precondition(LiveRetryPolicy.delay(enabled: true, ready: true, finishing: false, attempts: 0,
        remaining: 100, error: URLError(.networkConnectionLost), jitter: jitter) == nil)
    }
    for code in [URLError.Code.cancelled, .secureConnectionFailed, .serverCertificateUntrusted, .userAuthenticationRequired] {
      precondition(LiveRetryPolicy.delay(enabled: true, ready: true, finishing: false, attempts: 0,
        remaining: 100, error: URLError(code), jitter: 0.5) == nil)
    }
    print("PASS 6006 jitter and budget boundary checks; invalid jitter and unsafe failures rejected")
    await LiveController.stage14C()
  }
}
