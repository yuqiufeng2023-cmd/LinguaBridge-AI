import AVFoundation
import Combine
import SwiftUI
import UIKit

// Own resources without a reference back to the controller. Normal stop
// releases them first; this is a final fallback, not global session deactivation.
private final class LiveResourceSafety {
  var session: URLSession?
  var engine: AVAudioEngine?
  var stream: AsyncStream<Data>.Continuation?
  var audioOwner: UUID?
  var audioActive = false
  var tapCleanup: ((Bool) -> Void)?
  deinit {
    tapCleanup?(true)
    stream?.finish(); session?.invalidateAndCancel(); engine?.stop()
    let owner = audioOwner, activated = audioActive
    if let owner { Task { @MainActor in
      guard MediaWorkerGate.shared.owns(owner) else { return }
      if activated { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
      MediaWorkerGate.shared.release(owner)
    } }
  }
}

// End-of-stream is a distinct converter phase. Even a final call that
// reports endOfStream may have produced PCM that must be delivered.
private enum LivePCMDrain {
  static func run(converter: AVAudioConverter, format: AVAudioFormat,
    cancelled: () -> Bool, yield: (AVAudioPCMBuffer) -> Void, fail: (String) -> Void) {
    for _ in 0..<32 {
      guard !cancelled() else { return }
      guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2048) else {
        fail("无法分配末尾音频缓冲"); return
      }
      var err: NSError?
      let result = converter.convert(to: out, error: &err) { _, flag in
        flag.pointee = .endOfStream; return nil
      }
      guard !cancelled() else { return }
      guard result != .error, err == nil else { fail("末尾音频转换失败"); return }
      if out.frameLength > 0 { yield(out) }
      if result == .endOfStream { return }
    }
    fail("末尾音频转换未能正常排空")
  }
}

@MainActor final class LiveController: ObservableObject {
  @Published private(set) var active = false
  private(set) var mayStartNext = false
  // System interruption is not a transport retry. Only a new user-initiated
  // start may restart recording; the ended notification is informational.
  private var foregroundEligible = true
  private var audioServicesUnavailable = false
  private var interruptionNeedsManualStart = false
  var manualAudioStartAllowed: Bool { foregroundEligible && !audioServicesUnavailable }
  private var hasPendingAudio: Bool {
    LivePendingAudioPolicy.hasPendingAudio(
      active: active, finishing: finishing, awaitingPlayback: awaitingPlayback,
      hasRetryTask: retryTask != nil, hasNextCapture: nextCapture != nil, mayStartNext: mayStartNext,
      hasRotationCapture: rotationCapture != nil, hasRotationTask: rotationTask != nil,
      rotationPhase: rotationState)
  }
  // Raw captions are always updated immediately for ordering, export and
  // credential checks. Coalesce only UI invalidations (not transcript data).
  private var sourceCaption = LiveCaptionBuffer() { didSet { scheduleCaptionRefresh() } }
  private var targetCaption = LiveCaptionBuffer() { didSet { scheduleCaptionRefresh() } }
  private(set) var provisionalSource = "" { didSet { if oldValue != provisionalSource { scheduleCaptionRefresh() } } }
  private(set) var provisionalTarget = "" { didSet {
    guard oldValue != provisionalTarget else { return }
    // First visible translated text should not wait behind source-caption coalescing.
    if oldValue.isEmpty && !provisionalTarget.isEmpty { publishCaptionRefresh() }
    else { scheduleCaptionRefresh() }
  } }
  @Published private var captionRevision: UInt64 = 0
  private var captionPublishTask: Task<Void, Never>?
  private var lastCaptionPublication: TimeInterval = -.infinity
  private var captionClock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
  private func publishCaptionRefresh() {
    captionPublishTask?.cancel(); captionPublishTask = nil
    lastCaptionPublication = captionClock()
    captionRevision &+= 1
  }
  private func scheduleCaptionRefresh() {
    let now = captionClock()
    let remaining = 0.15 - (now - lastCaptionPublication)
    if !active || remaining <= 0 { publishCaptionRefresh(); return }
    guard captionPublishTask == nil else { return }
    let id = generation
    captionPublishTask = Task { @MainActor [weak self] in
      do { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) } catch { return }
      guard let self, self.generation == id, !Task.isCancelled else { return }
      self.captionPublishTask = nil
      self.publishCaptionRefresh()
    }
  }
  @Published private(set) var captureDiagnostics = ""
  private var vadStatus = "自适应能量检测"
  @Published private(set) var ready = false
  private var lockedPreviewHidden = false
  var source: String { sourceCaption.full }
  var target: String { targetCaption.full }
  var visibleSource: String { sourceCaption.visible }
  var visibleTarget: String { targetCaption.visible }
  var hasTranscript: Bool { sourceCaption.hasText || targetCaption.hasText }
  // Clear-screen is display-only: the connection, capture, segment
  // numbering and translation context all stay alive. Segments finalized
  // after the clear display normally; earlier pair-mode segments stay
  // hidden behind the watermark but remain in history/full text.
  func clearScreen() {
    provisionalSource = ""; provisionalTarget = ""
    automaticClearWatermark = lockedTurns.completed
    sourceCaption.clearScreen()
    targetCaption.clearScreen()
    publishCaptionRefresh()
  }
  @Published private(set) var status = "未连接"
  @Published private(set) var sourceCaptionWarning = false
  private var captionHealth = LiveCaptionHealth()
  @Published private var transportQuietWarning = false
  var displayStatus: String {
    if active && ready && !finishing && transportQuietWarning { return "暂未收到服务事件 · 静音时可能正常，若正在说话请检查连接" }
    return active && !finishing && sourceCaptionWarning ? "译文仍在返回 · 原文字幕可能延迟" : status
  }
  private var heartbeatTask: Task<Void, Never>?
  private var heartbeat: LiveHeartbeatPolicy?
  // Monotonic time of the last outbound audio frame on the current socket;
  // drives the Gemini silence keepalive from the heartbeat loop.
  private var lastAudioSentAt: TimeInterval?
  // Server-issued Gemini resumption handle, retained across rotation and
  // reconnect so the next socket can resume context.
  private var geminiResumptionHandle: String?
  private var socket: URLSessionWebSocketTask?
  private var session: URLSession?
  private var receiveTask: Task<Void, Never>?, sendTask: Task<Void, Never>?,
    deadline: Task<Void, Never>?
  private var continuation: AsyncStream<Data>.Continuation?
  private var engine = AVAudioEngine(), player = AVAudioPlayerNode()
  private var ownsAudioSession = false
  @Published private(set) var bufferingHandoff = false
  private var handoffBudget: LiveHandoffBudget?
  private var preparedCapture: AsyncStream<Data>?
  // The queued direction has a separate converter, accounting latch and stream.
  // The old socket can only see its own closed stream. One engine/owner remains.
  private typealias CaptureRouter = LiveCaptureRouter<AVAudioPCMBuffer, AVAudioTime>
  private var captureRouter: CaptureRouter?
  private struct CapturePipe {
    let stream: AsyncStream<Data>
    let continuation: AsyncStream<Data>.Continuation
    let loss: LiveCaptureLoss
    let format: AVAudioFormat
    let drain: () -> Void
    let endpoint: CaptureRouter.Endpoint
  }
  private struct NextCapture {
    let pipe: CapturePipe
    let budget: LiveHandoffBudget
    let config: Configuration
    let plan: LockedPlan?
  }
  private var nextCapture: NextCapture?
  private var nextCaptureDeadline: Task<Void, Never>?
  @Published private(set) var capturingNextTurn = false
  @Published private(set) var queuedCaptureIssue = ""
  private var captureFormat: AVAudioFormat?
  private var drainCapture: (() -> Void)?
  private let resourceSafety = LiveResourceSafety()
  private var installed = false, generation = UUID()
  @Published private(set) var finishing = false
  private var playback = false, queuedFrames = 0
  private var playbackEpoch = UUID()
  @Published private(set) var skippedEndingAudio = false
  var canSkipEndingAudio: Bool { active && finishing && playback && !skippedEndingAudio }
  // User explicitly opts out of only the remaining audio. Keep the old socket,
  // captions and ownership intact until the normal end-of-stream boundary.
  func skipEndingAudio() {
    guard canSkipEndingAudio else { return }
    skippedEndingAudio = true
    playbackEpoch = UUID() // reject already scheduled completion callbacks
    queuedFrames = 0
    player.stop()
    if awaitingPlayback { stop(drainMessage, allowRestart: drainAllowsRestart) }
  }
  private var awaitingPlayback = false
  private var drainMessage = "已结束"
  private var drainAllowsRestart = false
  private var endSent = false
  private var endRequested = false
  private var geminiTail = GeminiTailWindow()
  private var geminiTailTask: Task<Void, Never>?
  private var captureLoss = LiveCaptureLoss()
  private var reconnecting = false
  private var reconnectGapPending = false
  private var backend = LiveBackend.openAI
  private var retryTask: Task<Void, Never>?
  private var reconnectEnabled = false, attempts = 0
  private var sessionBudget: LiveSessionBudget?
  private struct Configuration {
    let backend: LiveBackend
    let model: String
    let key: String
    let from: Language
    let to: Language
    let playback: Bool
    let custom: String
    let noiseReduction: LiveNoiseReduction
    var customEndpoint: String = ""
  }
  private var configuration: Configuration?
  private var authorizeConnection: (@MainActor () -> Bool)?
  private func connectionAuthorized() -> Bool { authorizeConnection?() == true }
  // A fixed transcription-language and text-provider snapshot belongs to one generation only.
  private struct LockedPlan {
    let code: String
    let provider: Provider
    let key: String
    let from: Language
    let to: Language
    let custom: String
    var streaming: Bool = false
    var preferences = TranslationPreferences.Snapshot()
  }
  private var lockedPlan: LockedPlan?
  private struct AutomaticSegment {
    let reverse: Bool; let original: String; var translation: String?
  }
  private var automaticSegments: [Int:AutomaticSegment] = [:]
  private var automaticHidden = false
  private var automaticClearWatermark = 0
  private var previousDirection: Bool?
  // Last direction established by the strong policy; weak-signal fallback
  // segments reuse it without overwriting it.
  private var establishedDirection: Bool?
  private var recognitionTier: LiveRecognitionTier = .balanced
  // Originals of in-flight segments, used to emit finalized history entries.
  private var segmentOriginals: [Int: LiveFinalizedSegment] = [:]
  var onSegmentFinalized: (@MainActor (LiveFinalizedSegment) -> Void)?
  private var nativeSegmentCounter = 0
  private var nativeSourceEmitted = 0
  private var nativeTargetEmitted = 0
  // Transparent connection rotation state.
  private typealias RotationState = LiveRotationPhase
  private var rotationState: RotationState = .none
  private var rotationCapture: NextCapture?
  private var rotationTask: Task<Void, Never>?
  private var rotationDeadline: Task<Void, Never>?
  // Set when a restarting rotation loses its buffered capture (deadline,
  // route/config change) so the restart success status can say so.
  private var rotationBufferDropped = false
  private(set) var rotationCount = 0
  private struct RotationPreserved {
    let plan: LockedPlan?
    let turns: LockedTurnQueue
    let work: [LockedSegmentWork]
    let context: LockedTranslationContext
    let previousDirection: Bool?
    let establishedDirection: Bool?
    let automaticSegments: [Int: AutomaticSegment]
    let watermark: Int
    let translated: Int
    let warnings: Int
    let failures: Int
    let silentSegments: Int
    let segmentOriginals: [Int: LiveFinalizedSegment]
    let nativeSegmentCounter: Int
    let nativeSourceEmitted: Int
    let nativeTargetEmitted: Int
    let resumptionHandle: String?
  }
  private var rotationPreserved: RotationPreserved?
  private var pendingCaptionStart = false
  private var onCaptionStart: (@MainActor () -> Void)?
  // Only a successful audio start replaces the prior transcript and UI labels.
  private func commitCaptionStart() {
    guard pendingCaptionStart else { return }
    pendingCaptionStart = false
    let action = onCaptionStart; onCaptionStart = nil; action?()
    sourceCaption = LiveCaptionBuffer(); targetCaption = LiveCaptionBuffer()
    automaticSegments.removeAll(); automaticHidden = false; automaticClearWatermark = 0
    segmentOriginals.removeAll(); establishedDirection = nil
    nativeSegmentCounter = 0; nativeSourceEmitted = 0; nativeTargetEmitted = 0
    publishCaptionRefresh()
  }
  func automaticCaption(first: Bool) -> String {
    guard !automaticHidden else { return "" }
    return automaticSegments.keys.sorted().filter { $0 > automaticClearWatermark }.compactMap { number in
      guard let segment = automaticSegments[number] else { return nil }
      let value = (first != segment.reverse) ? segment.original : segment.translation
      return value.map { LockedSegmentWork.label(number, $0) }
    }.joined(separator: "\n")
  }
  private func languagePair(_ plan: LockedPlan, reverse: Bool) -> (Language, Language) {
    reverse ? (plan.to, plan.from) : (plan.from, plan.to)
  }
  private var lockedTurns = LockedTurnQueue()
  private var lockedWork: [LockedSegmentWork] = []
  private var lockedTranslationCircuit = LockedTranslationCircuit()
  private var lockedTranslationFailures = 0
  private var lockedTranslationContext = LockedTranslationContext()
  // Dependency is immutable in production; fixtures can supply a local URLProtocol session.
  private let makeLockedAPI: (Provider, String) -> TranslationAPI
  init(makeLockedAPI: @escaping (Provider, String) -> TranslationAPI = { TranslationAPI(provider: $0, key: $1) }) {
    self.makeLockedAPI = makeLockedAPI
  }
  // Actual worker ownership survives cancellation and even controller teardown.
  // Only the worker's exit can release the process-wide text-worker slot.
  private static var lockedWorkerOwner: UUID?
  private var lockedWorkerID: UUID?
  private var lockedTranslationDrainStarted: TimeInterval?
  private var lockedTranslationTask: Task<Void, Never>?
  private var lockedWatchdog: Task<Void, Never>?
  private var lockedTranslationStarted: TimeInterval?
  private var lockedCaptureStarted: TimeInterval?
  private var lockedWarnings = 0
  private var lockedSilentSegments = 0
  private var lockedFilteredBytes = 0
  private var lockedVoiceBytes = 0
  private var lockedWeakInput = false
  private var lockedLastAudioSummary = ""
  private var lockedTargetFull = false
  private var lockedSourceLimitReached = false
  private var lockedSourceOverflow = 0
  private var lockedTranslated = 0
  private let outputFormat = AVAudioFormat(
    commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)
  func start(
    backend: LiveBackend, model: String, key: String, from: Language, to: Language, playback: Bool,
    custom: String, autoReconnect: Bool = false, resuming: Bool = false,
    noiseReduction: LiveNoiseReduction = .farField,
    lockedTranslationProvider: Provider? = nil, translationKey: String = "", automaticDirection: Bool = false, earlyHandoff: Bool = false,
    recognitionTier: LiveRecognitionTier = .balanced, rotationContinuation: Bool = false,
    customEndpoint: String = "", resumptionHandle: String? = nil,
    onCaptionStart: (@MainActor () -> Void)? = nil,
    authorize: @escaping @MainActor () -> Bool
  ) async {
    guard !active else { return }
    guard manualAudioStartAllowed, !(interruptionNeedsManualStart && (resuming || earlyHandoff)) else {
      if earlyHandoff { cancelQueuedCapture() }
      if audioServicesUnavailable && !status.contains("系统音频服务暂不可用") {
        status += " · 系统音频服务暂不可用，请在恢复后手动开始"
      }
      return
    }
    guard !Task.isCancelled, !earlyHandoff || mayStartNext else {
      if earlyHandoff { cancelQueuedCapture() }; return
    }
    guard authorize() else {
      if earlyHandoff { cancelQueuedCapture() }
      status = "实时服务配置或密钥已变化或不可用，请手动重新开始"; return
    }
    if lockedTranslationProvider == nil {
      do { try backend.validateTarget(locale: to.id, model: model) }
      catch {
        if earlyHandoff { cancelQueuedCapture() }
        status = error.localizedDescription; return
      }
    }
    if !earlyHandoff && nextCapture != nil { cancelQueuedCapture() }
    let inherited = rotationContinuation ? nil : nextCapture
    let inheritedRotation = rotationContinuation ? rotationCapture : nil
    if rotationContinuation && rotationPreserved == nil {
      rotationState = .none; cancelRotationCapture("自动续接状态已失效，请手动重新开始"); return
    }
    if let next = inherited, !compatibleNextCapture(next, backend: backend, model: model, key: key,
      from: from, to: to, playback: playback, custom: custom, noiseReduction: noiseReduction,
      customEndpoint: customEndpoint,
      provider: lockedTranslationProvider, translationKey: translationKey, automatic: automaticDirection) {
      cancelQueuedCapture("反向配置或音频已变化，暂存未上传，请重新开始"); return
    }
    if let rotation = inheritedRotation, rotation.budget.remaining() <= 0 || rotation.pipe.loss.occurred {
      rotationState = .none; rotationPreserved = nil
      cancelRotationCapture("自动续接暂存已失效，请手动重新开始"); return
    }
    defer { if let inherited, nextCapture?.pipe.loss === inherited.pipe.loss { cancelQueuedCapture("反向连接未启动，暂存未上传") } }
    if lockedTranslationProvider != nil, Self.lockedWorkerOwner != nil {
      reconnecting = false
      status = "上次文字翻译仍在退出，请稍后重试；已保留字幕"; return
    }
    let retainedOwner = (inherited == nil && inheritedRotation == nil) ? nil : resourceSafety.audioOwner
    guard let owner = retainedOwner ?? MediaWorkerGate.shared.acquire(), MediaWorkerGate.shared.owns(owner) else {
      reconnecting = false
      status = "其他录音、同传、朗读、浮窗或音视频任务仍在处理，请先停止后重试"; return
    }
    var handedOff = false
    defer { if !handedOff && inherited == nil && inheritedRotation == nil { MediaWorkerGate.shared.release(owner) } }
    publishCaptionRefresh()
    mayStartNext = false
    queuedCaptureIssue = ""
    skippedEndingAudio = false
    self.recognitionTier = recognitionTier
    if rotationContinuation, let preserved = rotationPreserved {
      // Rotation keeps captions, numbering, context and counters; only the
      // transport and its per-connection budget are new.
      lockedPlan = preserved.plan
      lockedTurns = preserved.turns
      lockedTurns.beginNewConnection()
      lockedWork = preserved.work
      lockedTranslationContext = preserved.context
      previousDirection = preserved.previousDirection
      establishedDirection = preserved.establishedDirection
      automaticSegments = preserved.automaticSegments
      automaticClearWatermark = preserved.watermark
      lockedTranslated = preserved.translated
      lockedWarnings = preserved.warnings
      lockedTranslationFailures = preserved.failures
      lockedSilentSegments = preserved.silentSegments
      segmentOriginals = preserved.segmentOriginals
      nativeSegmentCounter = preserved.nativeSegmentCounter
      nativeSourceEmitted = preserved.nativeSourceEmitted
      nativeTargetEmitted = preserved.nativeTargetEmitted
      lockedFilteredBytes = 0; lockedVoiceBytes = 0; lockedWeakInput = false; lockedLastAudioSummary = ""
      lockedTargetFull = false; lockedSourceLimitReached = false; lockedSourceOverflow = 0
      lockedTranslationCircuit.reset()
      rotationPreserved = nil
    } else {
      lockedPlan = nil
      lockedTurns = LockedTurnQueue()
      lockedWork.removeAll()
      previousDirection = nil
      establishedDirection = nil
      segmentOriginals.removeAll()
      lockedWarnings = 0; lockedSilentSegments = 0; lockedTranslated = 0; lockedFilteredBytes = 0; lockedVoiceBytes = 0; lockedWeakInput = false; lockedLastAudioSummary = ""
      lockedTargetFull = false; lockedSourceLimitReached = false; lockedSourceOverflow = 0
      lockedTranslationCircuit.reset(); lockedTranslationFailures = 0; lockedTranslationContext.reset()
    }
    lockedTurns.tier = recognitionTier
    lockedPreviewHidden = false; provisionalSource = ""; provisionalTarget = ""; captureDiagnostics = ""
    reconnecting = resuming && !rotationContinuation
    if !resuming || rotationContinuation {
      reconnectGapPending = false
      attempts = 0
      sessionBudget = LiveSessionBudget()
      // Keep old text through permission, handshake and audio setup failure.
    }
    if let provider = lockedTranslationProvider, !rotationContinuation {
      do {
        let code = try automaticDirection ? LockedTranscriptionProtocol.pairCode(from.id, to.id) : LockedTranscriptionProtocol.code(from.id)
        guard backend == .openAI, !resuming, TranslationAPI.canAuthenticate(provider, key: translationKey),
          provider.textModelIssue == nil, !provider.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
          throw AppError(message: "请先配置可用的文字翻译模型及官方 OpenAI 转写密钥")
        }
        lockedPlan = .init(code: code, provider: provider, key: translationKey, from: from, to: to, custom: custom, streaming: LiveStreamPreference.resolved())
      } catch {
        status = error.localizedDescription
        return
      }
    }
    guard let budget = sessionBudget, budget.remaining() > (resuming ? LiveRetryPolicy.handshake : 0) else {
      stop("已达到会话时限")
      return
    }
    pendingCaptionStart = !resuming && !rotationContinuation
    self.onCaptionStart = (resuming || rotationContinuation) ? nil : onCaptionStart
    resourceSafety.audioOwner = owner; handedOff = true
    interruptionNeedsManualStart = false
    reconnectEnabled = autoReconnect && lockedPlan == nil
    authorizeConnection = authorize
    configuration = Configuration(
      backend: backend, model: model, key: key, from: from, to: to, playback: playback,
      custom: custom, noiseReduction: noiseReduction, customEndpoint: customEndpoint)
    // Only a resume/rotation of the same user session may carry the
    // server-issued handle; a fresh start always opens a fresh session.
    geminiResumptionHandle = (resuming || rotationContinuation) ? resumptionHandle : nil
    lastAudioSentAt = nil
    let id = UUID()
    generation = id
    active = true
    ready = false
    finishing = false
    endSent = false
    endRequested = false
    geminiTailTask?.cancel(); geminiTailTask = nil
    geminiTail = GeminiTailWindow()
    geminiTail.quietSeconds = recognitionTier.tailQuietSeconds
    captureLoss = LiveCaptureLoss()
    captionHealth = LiveCaptionHealth()
    sourceCaptionWarning = false
    status = "等待麦克风权限 · 尚未开始录音"
    self.backend = backend
    self.playback = playback && lockedPlan == nil
    if let next = inherited { adoptNextCapture(next) }
    if let rotation = inheritedRotation { adoptRotationCapture(rotation) }
    let granted: Bool
    if inherited != nil || inheritedRotation != nil { granted = true } // current app-owned capture already has permission
    else {
      do {
        granted = try await NativePermissionDecision.request { callback in
          AVAudioApplication.requestRecordPermission { callback($0) }
        }
      } catch {
        if generation == id { stop(Task.isCancelled ? "录音已取消" : error.localizedDescription) }
        return
      }
    }
    guard generation == id else { return }
    guard !Task.isCancelled else { stop("录音已取消"); return }
    // Permission may complete after a system dialog or scene transition.
    // Never open a socket or activate audio after losing foreground eligibility.
    guard manualAudioStartAllowed else { interruptAudio("页面未处于前台，录音未启动，请手动重新开始"); return }
    guard granted else {
      stop("请允许麦克风权限")
      return
    }
    guard connectionAuthorized() else {
      stop("实时服务配置或密钥已变化或不可用，请手动重新开始"); return
    }
    let remainingForSetup = budget.remaining()
    guard remainingForSetup > (resuming ? LiveRetryPolicy.handshake : 0) else {
      stop("会话剩余时间不足，已取消连接")
      return
    }
    do {
      let r: URLRequest
      if lockedPlan != nil { r = try LockedTranscriptionProtocol.request(key: key) }
      else { r = try backend.request(model: model, key: key, customEndpoint: customEndpoint) }
      let network = URLSessionConfiguration.ephemeral
      network.httpShouldSetCookies = false
      network.httpCookieStorage = nil
      network.urlCredentialStorage = nil
      network.urlCache = nil
      network.requestCachePolicy = .reloadIgnoringLocalCacheData
      let s = URLSession(
        configuration: network, delegate: NoRedirectDelegate(), delegateQueue: nil)
      session = s
      resourceSafety.session = s
      let w = s.webSocketTask(with: r)
      w.maximumMessageSize = 2 * 1024 * 1024
      socket = w
      let setupSeconds = LiveHandoffBudget.setupSeconds(sessionRemaining: budget.remaining(),
        earlyHandoff: earlyHandoff && !resuming, stagedRemaining: handoffBudget?.remaining())
      guard setupSeconds > 0 else { throw AppError(message: "反向暂存或会话已超时，请重新开始") }
      let setupDeadline = ContinuousClock.now.advanced(by: .seconds(setupSeconds))
      // Initial starts and reconnects retain handshake-first behavior.
      if earlyHandoff && !resuming && inherited == nil { try prepareHandoffCapture(id: id) }
      w.resume()
      status = bufferingHandoff ? "反向收音中 · 本地暂存，等待连接" : "正在连接语音服务 · 尚未开始录音"
      let code = backend.targetLanguageCode(locale: to.id, model: model)
      deadline = Task { [weak self] in
        try? await ContinuousClock().sleep(until: setupDeadline)
        guard !Task.isCancelled, let self = self, self.generation == id, !self.ready else { return }
        self.transportFailed(URLError(.timedOut), fallback: self.bufferingHandoff ? "反向连接超过暂存或握手时限，请重新开始" : "连接超时，请检查模型或网络")
      }
      let hints = (UserDefaults.standard.string(forKey: "speechKeywordsV110") ?? "").components(separatedBy: .newlines).filter { hint in
        (key.isEmpty || !hint.contains(key)) && (translationKey.isEmpty || !hint.contains(translationKey))
      }
      let setup = lockedPlan.map { LockedTranscriptionProtocol.setup(code: $0.code, noise: noiseReduction, keywords: hints) }
        ?? backend.setup(model: model, targetCode: code, from: from.english, to: to.english, custom: custom,
          noiseReduction: noiseReduction, resumptionHandle: geminiResumptionHandle)
      guard acceptHandshake(id: id, until: setupDeadline) else { return }
      try await send(setup, on: w)
      guard generation == id else { return }
      guard !Task.isCancelled else { stop("连接已取消"); return }
      guard acceptHandshake(id: id, until: setupDeadline) else { return }
      receiveTask = Task { [weak self] in
        guard let self = self else { return }
        if let plan = self.lockedPlan { await self.receiveLocked(w, id: id, plan: plan, setupDeadline: setupDeadline) }
        else { await self.receive(w, id: id, setupDeadline: setupDeadline, expectedTarget: code) }
      }
    } catch {
      if generation == id {
        transportFailed(error, fallback: (error as? AppError)?.message ?? "无法连接实时服务，请检查网络及配置")
      }
    }
  }
  private func send(_ j: [String: Any], on w: URLSessionWebSocketTask) async throws {
    let data = try JSONSerialization.data(withJSONObject: j)
    try await w.send(.string(String(decoding: data, as: UTF8.self)))
  }
  // A queued ready event can beat the timer when the main actor resumes.
  // Both paths share the deadline captured for this particular connection.
  private func acceptHandshake(id: UUID, until end: ContinuousClock.Instant,
                               now: ContinuousClock.Instant = .now) -> Bool {
    guard generation == id, active, !ready, !finishing else { return false }
    guard connectionAuthorized() else {
      if reconnecting && reconnectGapPending { stopForRevokedReconnect() }
      else { stop("实时服务配置或密钥已变化或不可用，请手动重新开始") }
      return false
    }
    guard now < end else {
      transportFailed(URLError(.timedOut), fallback: "连接超时，请检查模型或网络")
      return false
    }
    return true
  }
  private func receive(_ w: URLSessionWebSocketTask, id: UUID, setupDeadline: ContinuousClock.Instant, expectedTarget: String) async {
    let eventIDs = LiveEventIDs()
    do {
      while generation == id && !Task.isCancelled {
        let m = try await w.receive()
        guard generation == id, !awaitingPlayback, !Task.isCancelled else { return }
        noteTransportEvent()
        let d: Data
        switch m {
        case .data(let a): d = a
        case .string(let a): d = Data(a.utf8)
        @unknown default: continue
        }
        for e in try backend.events(d, deduplicating: eventIDs, expectedTarget: expectedTarget) {
          guard generation == id, !Task.isCancelled else { return }
          guard LiveNativeInboundPolicy.accepts(e, ready: ready) else {
            stop("实时服务在连接确认前返回内容，已停止以保护当前会话。")
            return
          }
          switch e {
          case .ready:
            if !ready {
              guard let budget = sessionBudget, budget.remaining() > 0 else {
                stop("已达到会话时限"); return
              }
              guard acceptHandshake(id: id, until: setupDeadline) else { return }
              try beginAudio(w, id: id)
              commitCaptionStart()
              ready = true
              guard finishReconnectCaptionGap() else {
                stop("连接已恢复但未能写入完整恢复标记，已停止")
                return
              }
              startHeartbeat(w, id: id)
              captionHealth = LiveCaptionHealth()
              reconnecting = false
              deadline?.cancel()
              status = "实时听译中 · 音频正在发送"
              scheduleRotation(id: id)
            }
          case .closed:
            let normal = finishing && endRequested
            finishPlayback(id: id, message: normal ? "已结束" : "服务端提前结束，末尾可能不完整", allowRestart: normal)
            return
          case .source(let t):
            if backend == .gemini && !t.isEmpty { geminiTail.notePayload() }
            guard
              !LiveTranscriptSafety.containsCredential(
                previous: source, delta: t, key: configuration?.key ?? "")
            else {
              sourceCaption.replace("[已隐藏可能包含密钥的字幕]")
              stop("实时字幕包含密钥，已停止")
              return
            }
            guard sourceCaption.appendNative(t) else {
              stop("字幕包含无法保留的超长字符，已停止")
              return
            }
            if !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
              captionHealth.sourceReceived(t)
              if sourceCaptionWarning { sourceCaptionWarning = false }
            }
          case .target(let t):
            if backend == .gemini && !t.isEmpty { geminiTail.notePayload() }
            guard
              !LiveTranscriptSafety.containsCredential(
                previous: target, delta: t, key: configuration?.key ?? "")
            else {
              targetCaption.replace("[已隐藏可能包含密钥的字幕]")
              stop("实时字幕包含密钥，已停止")
              return
            }
            guard targetCaption.appendNative(t) else {
              stop("字幕包含无法保留的超长字符，已停止")
              return
            }
            if !sourceCaptionWarning && captionHealth.targetReceived(t) { sourceCaptionWarning = true }
          case .audio(let d):
            if backend == .gemini && !d.isEmpty { geminiTail.notePayload() }
            if playback { play(d, id: id) }
          case .interrupted:
            if backend == .gemini { geminiTail.notePayload() }
            playbackEpoch = UUID()
            player.stop()
            queuedFrames = 0
          case .turnEnd:
            let sourceOK = source.isEmpty || source.hasSuffix("\n") || sourceCaption.appendNative("\n")
            let targetOK = target.isEmpty || target.hasSuffix("\n") || targetCaption.appendNative("\n")
            guard sourceOK && targetOK else {
              stop("字幕包含无法保留的超长字符，已停止"); return
            }
            emitNativeSegment()
            if backend == .gemini && finishing && endRequested {
              geminiTail.noteTurnEnd(requested: true)
              startGeminiTailWait(id: id)
            }
          case .goAway(let seconds):
            // GoAway is not a successful finalization. Use a fresh bounded
            // reconnect only when the user opted in; do not replay old PCM.
            transportFailed(LiveServerRetirement(seconds: seconds), fallback: "Gemini 服务即将结束，末尾可能不完整，请手动重新连接")
            return
          case .sessionResumption(let handle, let resumable):
            // Metadata only: retain the newest handle for rotation/reconnect.
            if resumable {
              if let handle, !handle.isEmpty { geminiResumptionHandle = handle }
            } else { geminiResumptionHandle = nil }
          case .failure(let t):
            stop(t)
            return
          }
        }
      }
    } catch {
      if generation == id {
        transportFailed(
          error,
          fallback: finishing
            ? "已结束（末尾可能未完整返回）" : ((error as? AppError)?.message ?? "实时连接中断，请检查网络、模型和权限"))
      }
    }
  }
  private func receiveLocked(_ w: URLSessionWebSocketTask, id: UUID, plan: LockedPlan, setupDeadline: ContinuousClock.Instant) async {
    let ids = LiveEventIDs()
    do {
      while generation == id && !Task.isCancelled {
        let message = try await w.receive()
        guard generation == id, !Task.isCancelled else { return }
        noteTransportEvent()
        let data: Data
        switch message {
        case .data(let value): data = value
        case .string(let value): data = Data(value.utf8)
        @unknown default: continue
        }
        for event in try LockedTranscriptionProtocol.events(data, code: plan.code, ids: ids) {
          guard generation == id else { return }
          switch event {
          case .ready:
            if !ready {
              guard let budget = sessionBudget, budget.remaining() > 0 else {
                stop("已达到会话时限"); return
              }
              guard acceptHandshake(id: id, until: setupDeadline) else { return }
              try beginAudio(w, id: id)
              commitCaptionStart()
              ready = true
              startHeartbeat(w, id: id)
              lockedCaptureStarted = ProcessInfo.processInfo.systemUptime
              deadline?.cancel()
              scheduleRotation(id: id)
              startLockedWatchdog(id: id)
              // Release finals preserved across a rotation and resume any
              // queued translation on the fresh connection.
              try flushLockedFinals(plan: plan, id: id)
              refreshLockedStatus()
            }
          case .failed:
            stop("指定语种转写接口失败，请检查模型权限、余额和语言支持；不会切换为自动识别")
            return
          case .committed, .delta, .final, .segmentFailed:
            try applyLockedSegment(event, plan: plan)
          }
          try flushLockedFinals(plan: plan, id: id)
          guard generation == id else { return }
          refreshLockedStatus()
          completeLockedIfDrained(id: id)
        }
      }
    } catch {
      guard generation == id, !Task.isCancelled else { return }
      stop((error as? AppError)?.message ?? "指定语种转写连接中断，末尾可能未完整识别")
    }
  }
  private func applyLockedSegment(_ event: LockedTranscriptionEvent, plan: LockedPlan) throws {
    guard ready else { throw AppError(message: "语音服务在准备完成前返回分段事件") }
    switch event {
    case .committed(let item, let predecessor): try lockedTurns.acknowledge(item, predecessor: predecessor)
    case .delta(let item, let text):
      try lockedTurns.delta(item, text)
      if containsLockedCredential(previous: source, delta: lockedTurns.accumulatedText(item), plan: plan) {
        throw AppError(message: "识别内容可能包含 API 密钥，已停止并隐藏临时字幕")
      }
    case .final(let item, let text): try lockedTurns.finish(item, text)
    case .segmentFailed(let item): try lockedTurns.fail(item)
    case .ready, .failed: throw AppError(message: "分段事件类型无效")
    }
  }
  private func normalizedLockedText(_ text: String, locale: String) -> String {
    if locale == "zh-CN" {
      return text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
    }
    return text
  }
  private func containsLockedCredential(previous: String, delta: String, plan: LockedPlan) -> Bool {
    LiveTranscriptSafety.containsCredential(previous: previous, delta: delta, key: configuration?.key ?? "") ||
      LiveTranscriptSafety.containsCredential(previous: previous, delta: delta, key: plan.key)
  }
  private func appendLockedSource(_ text: String) -> Bool {
    // The 20k window rolls into the archive instead of stopping the
    // session; finalized segments are auto-saved to history separately.
    guard sourceCaption.appendArchiving(text) else {
      lockedSourceOverflow += 1; return false
    }
    sourceCaption.endTurn()
    if sourceCaption.hasArchivedText { lockedSourceLimitReached = true }
    return true
  }
  private func appendLockedTarget(_ text: String) -> Bool {
    guard targetCaption.appendArchiving(text) else {
      lockedTargetFull = true; return false
    }
    targetCaption.endTurn()
    if targetCaption.hasArchivedText { lockedSourceLimitReached = true }
    return true
  }
  private func emitFinalized(_ segment: LiveFinalizedSegment) {
    onSegmentFinalized?(segment)
  }
  // Native (non-locked) mode finalizes at turn boundaries: emit the source
  // and target text accumulated since the previous turn.
  private func emitNativeSegment(flush: Bool = false) {
    // Absolute UTF-8 offsets: archive trimming shifts the retained
    // window but never these cursors, so long sessions keep emitting
    // every turn. `flush` releases the volatile last grapheme cluster
    // at stream end; turn-end calls are newline-terminated already.
    // Unemitted text lost to archive trimming is reported by the
    // buffer and surfaced in history instead of silently clamped
    // away (R2-04).
    let source = sourceCaption.unemittedText(since: nativeSourceEmitted, flush: flush)
    let target = targetCaption.unemittedText(since: nativeTargetEmitted, flush: flush)
    nativeSourceEmitted = source.newOffset
    nativeTargetEmitted = target.newOffset
    var original = source.text.trimmingCharacters(in: .whitespacesAndNewlines)
    let translated = target.text.trimmingCharacters(in: .whitespacesAndNewlines)
    if source.trimmedUnemittedBytes > 0 || target.trimmedUnemittedBytes > 0 {
      original = "[部分字幕因归档上限被淘汰]\n" + original
    }
    guard !original.isEmpty || !translated.isEmpty else { return }
    nativeSegmentCounter += 1
    emitFinalized(.init(number: nativeSegmentCounter, original: original, translated: translated))
  }
  private func updateLockedPreview(plan: LockedPlan) throws {
    let preview = lockedTurns.preview
    guard !containsLockedCredential(previous: source, delta: preview, plan: plan) else {
      provisionalSource = ""
      throw AppError(message: "识别内容可能包含 API 密钥，已停止并隐藏临时字幕")
    }
    if plan.code.contains(",") {
      // Pair mode streams the provisional source too. It has no reliable
      // side assignment yet, so it shows as an unconfirmed preview and is
      // hidden only when it is wrong-script for both pair languages.
      let hasHan = preview.unicodeScalars.contains { (0x3400...0x4DBF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }
      let safe = hasHan ? normalizedLockedText(preview, locale: "zh-CN") : preview
      let foreignToBoth = LockedTranscriptionProtocol.wrongScript(safe, locale: plan.from.id, strictSource: true)
        && LockedTranscriptionProtocol.wrongScript(safe, locale: plan.to.id, strictSource: true)
      let next = lockedPreviewHidden || foreignToBoth ? "" : safe
      if provisionalSource != next { provisionalSource = next }
      return
    }
    let safe = normalizedLockedText(preview, locale: plan.from.id)
    let next = lockedPreviewHidden || LockedTranscriptionProtocol.wrongScript(safe, locale: plan.from.id, strictSource: true)
      || (LockedTranscriptionProtocol.sourceNeedsLanguageCheck(safe, locale: plan.from.id) && TextDirection.likelyMismatch(safe, expected: plan.from.id)) ? "" : safe
    if provisionalSource != next { provisionalSource = next }
  }
  private func appendLockedResult(_ work: LockedSegmentWork, _ text: String) -> Bool {
    let appended: Bool
    if let plan = lockedPlan, plan.code.contains(",") {
      let targetLanguage = languagePair(plan, reverse: work.reverse).1
      appended = appendLockedTarget(LockedSegmentWork.label(work.number, "[\(targetLanguage.name)] " + text))
      if appended, var segment = automaticSegments[work.number] { segment.translation = text; automaticSegments[work.number] = segment; scheduleCaptionRefresh() }
    } else {
      appended = appendLockedTarget(LockedSegmentWork.label(work.number, text))
    }
    if appended, let original = segmentOriginals.removeValue(forKey: work.number) {
      emitFinalized(.init(number: work.number, original: original.original, translated: text,
        reverse: work.reverse, lowConfidence: work.lowConfidence, corrected: work.corrected))
    }
    return appended
  }
  private func drainPausedTranslation() {
    guard lockedTranslationCircuit.paused else { return }
    while let work = lockedWork.first {
      _ = appendLockedResult(work, LockedCaptionMarker.localized(work.pausedResult, locale: lockedPlan.map { languagePair($0, reverse: work.reverse).1.id } ?? "zh-CN"))
      if work.needsTranslation { lockedTranslationFailures += 1 }
      lockedWork.removeFirst()
    }
  }
  private func flushLockedFinals(plan: LockedPlan, id: UUID, now: TimeInterval? = nil,
    forceMissing: Bool = false, startTranslation: Bool = true) throws {
    guard generation == id else { return }
    drainPausedTranslation()
    while generation == id, lockedWork.count < 24, let next = lockedTurns.takeNext(now: now, forceMissing: forceMissing) {
      let number = lockedTurns.completed
      let raw = next.text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !containsLockedCredential(previous: source, delta: raw, plan: plan) else {
        throw AppError(message: "转写内容可能包含 API 密钥，已停止且未显示该段")
      }
      let auto = plan.code.contains(",")
      let strongDirection = auto ? TextDirection.automaticDirection(raw, first: plan.from.id, second: plan.to.id) : false
      // Short or ambiguous segments fall back to script/previous-direction
      // evidence and are translated with a low-confidence mark instead of
      // being dropped. Strong wrong-script vetoes below still apply.
      let fallback = auto && strongDirection == nil
        ? LockedDirectionPolicy.fallbackDirection(raw, first: plan.from.id, second: plan.to.id, previous: establishedDirection)
        : nil
      let reverse = strongDirection ?? fallback?.reverse ?? false
      let lowConfidence = fallback != nil
      if let strongDirection { establishedDirection = strongDirection }
      let sourceLanguage = languagePair(plan, reverse: reverse).0
      let original: String
      var unverifiedTranscript: String? = nil
      var corrected = next.corrected
      let content: LockedSegmentWork.Content
      if next.failed {
        lockedWarnings += 1
        original = "[本段语音识别失败，请重说]"
        content = .unavailable("[本段未翻译：语音识别失败]")
      } else if next.missing {
        lockedWarnings += 1
        original = "[本段未收到确认转写，请核对或重说]"
        content = .unavailable("[本段未翻译：原文未确认]")
      } else if !next.metadata.hasSignal && raw.isEmpty {
        // A successful empty final on quiet audio is normal. Retire its ID
        // for ordering/byte accounting, but do not add subtitles or warnings.
        lockedSilentSegments += 1
        continue
      } else if !next.metadata.hasSignal {
        lockedWarnings += 1
        original = "[本段音频过弱或静音，请核对]"
        content = .unavailable("[本段未翻译：未检测到足够音频信号]")
      } else {
        let normalized = normalizedLockedText(raw, locale: sourceLanguage.id)
        let text = LiveTranscriptReview.conservativeCorrection(normalized, locale: sourceLanguage.id, tier: recognitionTier)
        if text != normalized { corrected = true }
        if text.isEmpty {
          lockedWarnings += 1
          original = "[本段未返回文字，可能是停顿或漏识别]"
          content = .unavailable("[本段没有可翻译的原文]")
        } else if LockedTranscriptionProtocol.wrongScript(text, locale: sourceLanguage.id, strictSource: true) ||
          (LockedTranscriptionProtocol.sourceNeedsLanguageCheck(text, locale: sourceLanguage.id) && TextDirection.likelyMismatch(text, expected: sourceLanguage.id)) {
          lockedWarnings += 1
          original = "[本段识别语种可能不符，以下原文待核对]"
          // A heuristic is not proof. Retain the actual ASR final for review,
          // but never send a rejected transcript to the translation provider.
          unverifiedTranscript = raw
          content = .unavailable("[本段未翻译：识别语种不符]")
        } else {
          original = text; content = .translate(text)
        }
      }
      let shownOriginal: String
      if case .unavailable = content {
        let marker = LockedCaptionMarker.localized(original, locale: sourceLanguage.id)
        shownOriginal = unverifiedTranscript.map { marker + " " + $0 } ?? marker
      } else {
        shownOriginal = corrected ? original + "（已校正）" : original
      }
      let directionLabel = lowConfidence ? "\(sourceLanguage.name) · 低置信" : sourceLanguage.name
      let labeledOriginal = auto ? "[\(directionLabel)] " + shownOriginal : shownOriginal
      if !appendLockedSource(LockedSegmentWork.label(number, labeledOriginal)) {
        // Only an unretainable oversized grapheme reaches here. Never
        // translate text that could not be retained; keep draining.
        continue
      }
      if auto { automaticSegments[number] = AutomaticSegment(reverse: reverse, original: shownOriginal, translation: nil); scheduleCaptionRefresh() }
      segmentOriginals[number] = .init(number: number, original: shownOriginal, translated: "",
        reverse: reverse, lowConfidence: lowConfidence, corrected: corrected)
      var work = LockedSegmentWork(number: number, content: content, reverse: reverse, committedAt: next.metadata.at, queuedAt: ProcessInfo.processInfo.systemUptime)
      work.lowConfidence = lowConfidence
      work.corrected = corrected
      lockedWork.append(work)
      // Do not let a slow text service block the ordered ASR final queue.
      if lockedWork.count >= 24 { disableLockedTranslation() }
      drainPausedTranslation()
    }
    try updateLockedPreview(plan: plan)
    if startTranslation {
      startLockedTranslationIfNeeded(plan: plan, id: id)
    }
  }
  private func disableLockedTranslation() {
    guard !lockedTranslationCircuit.paused else { return }
    lockedTranslationCircuit.pause(); lockedTranslationContext.reset()
    lockedTranslationTask?.cancel(); lockedTranslationTask = nil
    lockedWorkerID = nil; lockedTranslationDrainStarted = nil
    lockedTranslationStarted = nil
  }
  private func pauseLockedTranslation(plan: LockedPlan, id: UUID) {
    provisionalTarget = ""
    guard generation == id, !lockedTranslationCircuit.paused else { return }
    disableLockedTranslation()
    do {
      try flushLockedFinals(plan: plan, id: id)
      refreshLockedStatus(); completeLockedIfDrained(id: id)
    } catch {
      stop((error as? AppError)?.message ?? "字幕处理失败，请核对已保存原文")
    }
  }
  private func expireLockedTranslation(plan: LockedPlan, id: UUID) {
    guard generation == id, !lockedTranslationCircuit.paused, lockedTranslationTask != nil,
      lockedTranslationDrainStarted == nil, let work = lockedWork.first else { return }
    lockedTranslationCircuit.reset() // invalidate late completion before cancelling
    lockedTranslationTask?.cancel(); lockedTranslationStarted = nil
    lockedTranslationDrainStarted = ProcessInfo.processInfo.systemUptime
    provisionalTarget = ""; lockedTranslationContext.reset()
    let marker = work.needsTranslation ? "[本段翻译失败，原文已保留]" : work.pausedResult
    guard appendLockedResult(work, LockedCaptionMarker.localized(marker, locale: languagePair(plan, reverse: work.reverse).1.id)) else {
      pauseLockedTranslation(plan: plan, id: id); return
    }
    if work.needsTranslation { lockedTranslationFailures += 1 }
    lockedWork.removeFirst()
    do { try flushLockedFinals(plan: plan, id: id); refreshLockedStatus(); completeLockedIfDrained(id: id) }
    catch { stop("字幕处理失败，请核对原文") }
  }
  private func startLockedTranslationIfNeeded(plan: LockedPlan, id: UUID) {
    guard generation == id, !lockedTranslationCircuit.paused, lockedTranslationTask == nil, !lockedWork.isEmpty else { return }
    let token = lockedTranslationCircuit.epoch, workerID = UUID()
    lockedWorkerID = workerID
    lockedTranslationTask = Task { @MainActor [weak self] in
      defer {
        if Self.lockedWorkerOwner == workerID { Self.lockedWorkerOwner = nil }
        if let self, self.generation == id, self.lockedWorkerID == workerID {
          let drainExpired = self.lockedTranslationDrainStarted.map {
            ProcessInfo.processInfo.systemUptime - $0 >= 5
          } ?? false
          self.lockedWorkerID = nil; self.lockedTranslationTask = nil
          self.lockedTranslationStarted = nil; self.lockedTranslationDrainStarted = nil
          // A timeout retires the old epoch; resume queued segments only after
          // the cancelled worker has actually returned (no concurrent replay).
          // Also enforce the cleanup deadline when the watchdog was delayed.
          if drainExpired {
            self.pauseLockedTranslation(plan: plan, id: id)
          } else {
            self.startLockedTranslationIfNeeded(plan: plan, id: id)
            self.refreshLockedStatus(); self.completeLockedIfDrained(id: id)
          }
        }
      }
      guard let self, self.generation == id, self.lockedWorkerID == workerID,
        self.lockedTranslationCircuit.accepts(token), !Task.isCancelled else { return }
      guard Self.lockedWorkerOwner == nil else {
        self.pauseLockedTranslation(plan: plan, id: id); return
      }
      Self.lockedWorkerOwner = workerID
      do {
        while self.generation == id, self.lockedTranslationCircuit.accepts(token), !Task.isCancelled, let work = self.lockedWork.first {
          let (workFrom, workTo) = self.languagePair(plan, reverse: work.reverse)
          if self.previousDirection != work.reverse { self.lockedTranslationContext.reset(); self.previousDirection = work.reverse }
          switch work.content {
          case .unavailable(let marker):
            self.lockedTranslationContext.reset()
            guard self.appendLockedResult(work, LockedCaptionMarker.localized(marker, locale: workTo.id)) else {
              self.pauseLockedTranslation(plan: plan, id: id); return
            }
          case .translate(let text):
            // Old queued speech remains visible but is not sent as a stale paid request.
            if work.isExpired(now: ProcessInfo.processInfo.systemUptime) {
              self.lockedTranslationContext.reset()
              guard self.appendLockedResult(work, LockedCaptionMarker.localized("[本段翻译失败，原文已保留]", locale: workTo.id)) else {
                self.pauseLockedTranslation(plan: plan, id: id); return
              }
              self.lockedTranslationFailures += 1
              self.lockedWork.removeFirst()
              try self.flushLockedFinals(plan: plan, id: id); self.refreshLockedStatus()
              continue
            }
            self.lockedTranslationStarted = ProcessInfo.processInfo.systemUptime
            self.refreshLockedStatus()
            let reference = self.lockedTranslationContext.reference(for: work)
            var result: String?
            var attempt = 0
            let update: (@MainActor @Sendable (String) -> Void)?
            if plan.streaming &&
              !LockedFactReview.requiresFinalPreview(source: text, from: workFrom.id, to: workTo.id) { update = { @MainActor [weak self] value in
              guard let self, self.generation == id, self.lockedTranslationCircuit.accepts(token), !self.lockedPreviewHidden, !Task.isCancelled, !self.lockedRequestDeadlineReached() else { return }
              let safe = TranslationStreamAccumulator.safePreview(value, keys: [plan.key, self.configuration?.key ?? ""])
              guard !self.containsLockedCredential(previous: self.target, delta: safe, plan: plan) else { self.provisionalTarget = ""; return }
              let visible = safe.allSatisfy(\.isWhitespace) ? "" : LockedSegmentWork.label(work.number, String(safe.suffix(4000)))
              if self.provisionalTarget != visible { self.provisionalTarget = visible }
            } } else { update = nil }
            while result == nil {
              if self.lockedRequestDeadlineReached() { self.expireLockedTranslation(plan: plan, id: id); return }
              do {
              result = try await self.makeLockedAPI(plan.provider, plan.key).forSpokenSegment().translate(
                text, from: workFrom.english, to: workTo.english, custom: plan.custom,
                contextSource: reference.source, contextTranslation: reference.target, preferenceSnapshot: plan.preferences,
                earlierContext: reference.earlier, spokenSegment: true, authorizePart: { @MainActor [weak self] in
                  guard let self else { return false }
                  return self.generation == id && self.lockedTranslationCircuit.accepts(token) &&
                    !Task.isCancelled && !self.lockedRequestDeadlineReached()
                }, preview: update)
            } catch {
              guard self.generation == id, self.lockedTranslationCircuit.accepts(token), !Task.isCancelled else { return }
              if self.lockedRequestDeadlineReached() { self.expireLockedTranslation(plan: plan, id: id); return }
              self.provisionalTarget = ""
              let recovery = (error as? AppError)?.recovery ?? .singleFailure
              if recovery == .pause { self.pauseLockedTranslation(plan: plan, id: id); return }
              if recovery == .retry, TranslationRecovery.canReplay(text, maxOutputTokens: plan.provider.maxOutputTokens),
                let delay = TranslationRecovery.delay(attempt: attempt) {
                attempt += 1
                try await Task.sleep(nanoseconds: delay)
                guard self.generation == id, self.lockedTranslationCircuit.accepts(token), !Task.isCancelled else { return }
                continue
              }
              break
              }
            }
            guard self.generation == id, self.lockedTranslationCircuit.accepts(token), !Task.isCancelled else { return }
            if self.lockedRequestDeadlineReached() { self.expireLockedTranslation(plan: plan, id: id); return }
            self.provisionalTarget = ""
            guard let result else {
              self.lockedTranslationContext.reset()
              guard self.appendLockedResult(work, LockedCaptionMarker.localized("[本段翻译失败，原文已保留]", locale: workTo.id)) else {
                self.pauseLockedTranslation(plan: plan, id: id); return
              }
              self.lockedTranslationFailures += 1
              self.lockedWork.removeFirst(); self.lockedTranslationStarted = nil
              try self.flushLockedFinals(plan: plan, id: id); self.refreshLockedStatus()
              continue
            }
            let translated = self.normalizedLockedText(result.trimmingCharacters(in: .whitespacesAndNewlines), locale: workTo.id)
            guard !self.containsLockedCredential(previous: self.target, delta: translated, plan: plan) else {
              throw AppError(message: "译文可能包含 API 密钥，已停止且未显示该段")
            }
            let factFindings = LockedFactReview.findings(source: text, target: translated, from: workFrom.id, to: workTo.id)
            if translated.isEmpty || LockedTranscriptionProtocol.wrongScript(translated, locale: workTo.id) ||
              TextDirection.likelyMismatch(translated, expected: workTo.id) {
              self.lockedWarnings += 1
              self.lockedTranslationContext.reset()
              guard self.appendLockedResult(work, LockedCaptionMarker.localized("[本段译文缺失或语言不符，请核对原文]", locale: workTo.id)) else {
                self.pauseLockedTranslation(plan: plan, id: id); return
              }
            } else if !factFindings.isEmpty {
              self.lockedWarnings += 1
              self.lockedTranslationContext.reset()
              let structured = !factFindings.isDisjoint(with: [.amountCount, .houseNumber, .identifier])
              let semantic = !factFindings.isDisjoint(with: [.measurement, .clock, .polarity])
              let marker = LockedCaptionMarker.localized(factFindings.contains(.properName) ? "[本段人名或地名可能不一致或遗漏，请核对原文]" : factFindings.contains(.missingValue) ? "[本段译文可能遗漏明确数值，请核对原文]" : factFindings.contains(.semanticContrast) ? "[本段时态、条件或肯否含义可能不一致，请核对原文]": semantic ? "[本段计量、时间或肯否含义可能不一致，请核对原文]" : (structured ? "[本段金额项目、门牌或证件编号可能不一致，请核对原文]" : "[本段数字信息可能不一致，请核对原文]"), locale: workTo.id)
              guard self.appendLockedResult(work, marker + " " + translated) else {
                self.pauseLockedTranslation(plan: plan, id: id); return
              }
              self.lockedTranslated += 1 // a candidate was returned, but is not context-eligible
            } else {
              guard self.appendLockedResult(work, translated) else {
                self.pauseLockedTranslation(plan: plan, id: id); return
              }
              self.lockedTranslated += 1
              self.lockedTranslationContext.record(work: work, target: translated)
            }
          }
          self.lockedWork.removeFirst()
          self.lockedTranslationStarted = nil
          try self.flushLockedFinals(plan: plan, id: id)
          self.refreshLockedStatus()
        }
      } catch {
        guard self.generation == id, self.lockedTranslationCircuit.accepts(token), !Task.isCancelled else { return }
        self.stop((error as? AppError)?.message ?? "字幕处理失败，已保留确认原文")
      }
    }
  }
  private func sendLockedAudio(_ stream: AsyncStream<Data>, on w: URLSessionWebSocketTask, id: UUID, loss: LiveCaptureLoss, stagedBudget: LiveHandoffBudget?) async {
    do {
      var pending = Data()
      var gate = LockedSpeechGate(tier: recognitionTier)
      let vad = LocalSpeechVAD(enabled: UserDefaults.standard.bool(forKey: LocalSpeechVAD.preferenceKey))
      vadStatus = vad.available ? "WebRTC VAD" : "自适应能量检测"
      func sendFrame(_ frame: Data) async throws {
        guard generation == id, !Task.isCancelled else { throw CancellationError() }
        let output = try gate.append(frame, activity: vad.available ? vad.classify : nil)
        lockedFilteredBytes = gate.discardedBytes
        lockedVoiceBytes = gate.voiceBytes
        lockedWeakInput = gate.weakInputWarning
        for frame in output.frames {
          try await send(LockedTranscriptionProtocol.audio(frame), on: w)
          guard generation == id, !Task.isCancelled else { throw CancellationError() }
          guard loss.recordTransmitted(frame.count) else { throw AppError(message: "音频累计计数异常，已停止以避免漏译") }
        }
        if output.commit { try await commitBoundary() }
      }
      func commitBoundary() async throws {
        guard generation == id, !Task.isCancelled else { throw CancellationError() }
        guard gate.sentBytes > 0 else { return }
        let padding = max(0, LockedAudioBoundary.minimumCommitBytes - gate.sentBytes)
        if padding > 0 {
          try await send(LockedTranscriptionProtocol.audio(Data(repeating: 0, count: padding)), on: w)
          guard generation == id, !Task.isCancelled else { throw CancellationError() }
        }
        try lockedTurns.request(.init(bytes: gate.sentBytes, hasSignal: gate.hasSignal, at: ProcessInfo.processInfo.systemUptime))
        lockedLastAudioSummary = String(format: " · 最近分段 %.2f秒/有效 %.0f%%/峰值窗口RMS %.0f", Double(gate.sentBytes) / 48_000, 100 * Double(gate.voiceBytes) / Double(gate.sentBytes), gate.maxRMS)
        gate.committed(); lockedVoiceBytes = 0; lockedWeakInput = false
        try await send(LockedTranscriptionProtocol.commit(), on: w)
        guard generation == id, !Task.isCancelled else { throw CancellationError() }
        refreshLockedStatus()
      }
      for await chunk in stream {
        guard generation == id, !Task.isCancelled else { return }
        if let message = loss.message { stop(message); return }
        stagedBudget?.consume(chunk.count)
        pending.append(chunk)
        while pending.count >= LockedAudioBoundary.frameBytes {
          if let message = loss.message { stop(message); return }
          let frame = Data(pending.prefix(LockedAudioBoundary.frameBytes)); pending.removeFirst(LockedAudioBoundary.frameBytes)
          try await sendFrame(frame)
        }
      }
      guard generation == id, !Task.isCancelled else { return }
      if let message = loss.message { stop(message); return }
      guard finishing else { stop("录音流提前结束，可能漏识别"); return }
      if !pending.isEmpty { try await sendFrame(pending) }
      for frame in gate.finishIdleTail() {
        guard generation == id, !Task.isCancelled else { throw CancellationError() }
        try await send(LockedTranscriptionProtocol.audio(frame), on: w)
        guard generation == id, !Task.isCancelled else { throw CancellationError() }
        guard loss.recordTransmitted(frame.count) else { throw AppError(message: "音频累计计数异常，已停止以避免漏译") }
      }
      try await commitBoundary()
      gate.discardIdleTail(); lockedFilteredBytes = gate.discardedBytes
      guard generation == id, !Task.isCancelled else { return }
      let stats = loss.accounting
      guard let inputRate = captureFormat?.sampleRate, LockedCaptureAccounting.consistent(inputFrames: stats.inputFrames,
        inputRate: inputRate, captured: stats.captured, sent: stats.transmitted, submitted: lockedTurns.connectionSubmittedBytes, discarded: lockedFilteredBytes) else {
        stop("音频采集、转换、发送或分段统计不一致，可能漏译"); return
      }
      endSent = true
      refreshLockedStatus()
      completeLockedIfDrained(id: id)
    } catch {
      guard generation == id, !Task.isCancelled else { return }
      stop((error as? AppError)?.message ?? "指定语种音频上传中断，可能漏识别")
    }
  }
  private func lockedRequestDeadlineReached(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
    lockedTranslationStarted.map { now - $0 >= 35 } ?? false
  }
  private func checkLockedTranslationDeadline(plan: LockedPlan, id: UUID, now: TimeInterval) {
    guard generation == id else { return }
    if let draining = lockedTranslationDrainStarted, now - draining >= 5 {
      // Do not wait indefinitely in the UI for an uncooperative request.
      // The global slot stays occupied until the original task exits.
      pauseLockedTranslation(plan: plan, id: id)
    } else if lockedRequestDeadlineReached(now: now) {
      expireLockedTranslation(plan: plan, id: id)
    }
  }
  private func noteTransportEvent() {
    heartbeat?.eventReceived(now: ProcessInfo.processInfo.systemUptime)
    if transportQuietWarning { transportQuietWarning = false }
  }
  private func stopHeartbeat() {
    heartbeatTask?.cancel(); heartbeatTask = nil
    heartbeat = nil; transportQuietWarning = false
    lastAudioSentAt = nil
  }
  private func startHeartbeat(_ w: URLSessionWebSocketTask, id: UUID) {
    stopHeartbeat()
    let started = ProcessInfo.processInfo.systemUptime
    heartbeat = LiveHeartbeatPolicy(now: started)
    lastAudioSentAt = started
    heartbeatTask = Task { @MainActor [weak self, weak w] in
      while !Task.isCancelled {
        do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
        guard let self, let w, self.generation == id, self.socket === w,
          self.ready, !self.awaitingPlayback, !Task.isCancelled else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // The locked watchdog already handles capture and segment deadlines.
        if self.lockedPlan == nil && !self.finishing && LiveHeartbeatPolicy.captureStalled(
          now: now, started: started, lastCapture: self.captureLoss.accounting.lastCapture) {
          self.stop("麦克风超过4秒未返回音频，请检查权限与录音设备"); return
        }
        // Silence without application events is legal; warn, never reconnect on this alone.
        let quiet = self.lockedPlan == nil && !self.finishing && (self.heartbeat?.eventsQuiet(now: now) ?? false)
        if self.transportQuietWarning != quiet { self.transportQuietWarning = quiet }
        // Gemini drops idle sessions after ~120 s without audio input and
        // ignores WebSocket pings for that timer. This loop is generation-
        // scoped and cancelled with the heartbeat, so the keepalive can
        // never outlive its socket or leak across rotation.
        if self.lockedPlan == nil && !self.finishing
          && LiveSilenceKeepalive.shouldSendSilenceKeepalive(
            engine: self.backend, lastSentAt: self.lastAudioSentAt, now: now) {
          do {
            try await self.send(self.backend.audio(LiveSilenceKeepalive.silenceFrame), on: w)
            guard self.generation == id, self.socket === w, !Task.isCancelled else { return }
            self.lastAudioSentAt = ProcessInfo.processInfo.systemUptime
          } catch {
            guard self.generation == id, self.socket === w, !Task.isCancelled else { return }
            self.transportFailed(error, fallback: "实时连接保活失败，请重新连接")
            return
          }
        }
        switch self.heartbeat?.tick(now: now) ?? .wait {
        case .wait: break
        case .timeout:
          self.transportFailed(URLError(.timedOut), fallback: "实时连接心跳超时，断线语音可能未识别，请重新连接")
          return
        case .ping(let token):
          w.sendPing { [weak self, weak w] error in
            Task { @MainActor [weak self, weak w] in
              guard let self, let w, self.generation == id, self.socket === w,
                self.heartbeat?.acceptPong(token, now: ProcessInfo.processInfo.systemUptime) == true else { return }
              if let error {
                self.transportFailed(error, fallback: "实时连接心跳失败，断线语音可能未识别，请重新连接")
              }
            }
          }
        }
      }
    }
  }
  private func startLockedWatchdog(id: UUID) {
    lockedWatchdog?.cancel()
    lockedWatchdog = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
        guard let self, self.generation == id, self.lockedPlan != nil, !Task.isCancelled else { return }
        self.updateLockedDiagnostics()
        if let failure = self.captureLoss.message { self.stop(failure); return }
        if !self.finishing, let last = self.captureLoss.accounting.lastCapture ?? self.lockedCaptureStarted,
          ProcessInfo.processInfo.systemUptime - last > 4 {
          self.stop("麦克风超过4秒未返回音频，请检查权限与录音设备"); return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let plan = self.lockedPlan, let oldest = self.lockedTurns.oldestUnconfirmed, now - oldest >= self.recognitionTier.segmentTimeoutSeconds {
          do {
            // Known item IDs can be retired safely without blocking later
            // confirmed finals. An unacknowledged commit cannot be guessed.
            try self.flushLockedFinals(plan: plan, id: id, now: now)
            if let waiting = self.lockedTurns.oldestAwaitingAcknowledgement, now - waiting >= 30 {
              self.stop("语音服务未确认分段顺序，已保留已确认原文；请重新连接"); return
            }
            self.refreshLockedStatus(); self.completeLockedIfDrained(id: id)
            guard self.generation == id else { return }
          } catch {
            self.stop((error as? AppError)?.message ?? "转写分段恢复失败，请核对原文"); return
          }
        }
        if let plan = self.lockedPlan {
          self.checkLockedTranslationDeadline(plan: plan, id: id, now: now)
        }
      }
    }
  }
  private func updateLockedDiagnostics() {
    let a = captureLoss.accounting
    let seconds = LockedCaptureAccounting.sourceSeconds(frames: a.inputFrames, rate: captureFormat?.sampleRate ?? 0)
    let deviation = captureFormat.map { Double(a.timestampDeviation) / $0.sampleRate * 1000 } ?? 0
    var next = String(format: "收音 %.1f秒 / 转换 %.1f秒 / 发送 %.1f秒 · 时间戳偏差 %.1fms · 转写 %d/%d · 未确认 %d · 识别失败 %d · 静音 %d · 已译 %d · 待译 %d · 需核对 %d · 未生成译文 %d",
      seconds, Double(a.captured) / 48_000, Double(a.transmitted) / 48_000, deviation,
      lockedTurns.completed - lockedTurns.missing - lockedTurns.failed, lockedTurns.submitted, lockedTurns.missing, lockedTurns.failed, lockedSilentSegments, lockedTranslated, lockedWork.count, lockedWarnings, lockedTranslationFailures)
    next += String(format: " · 本地过滤 %.1f秒 · 当前有效语音 %.2f秒", Double(lockedFilteredBytes) / 48_000, Double(lockedVoiceBytes) / 48_000)
    if rotationCount > 0 { next += " · 已自动续接 \(rotationCount) 次" }
    if sourceCaption.hasArchivedText || targetCaption.hasArchivedText { next += " · 早期字幕已归档至历史" }
    if lockedWeakInput { next += " · 检测到较弱声音，请靠近麦克风或提高音量" }
    next += lockedLastAudioSummary
    if captureLoss.timingWarning { next += " · 时间戳需核对（缺失 \(captureLoss.missingTimestamps)次）" }
    let value = vadStatus + " · " + next
    if captureDiagnostics != value { captureDiagnostics = value }
  }
  private func refreshLockedStatus() {
    guard let plan = lockedPlan, ready else { return }
    let name = plan.code.contains(",") ? "\(plan.from.name) / \(plan.to.name)" : plan.from.name
    let next: String
    if lockedTargetFull {
      next = finishing ? "译文包含无法保留的超长字符 · 正在保留末尾原文" : "译文包含无法保留的超长字符 · 继续识别原文"
    } else if rotationState == .buffering {
      next = "连接到期 · 正在自动续接，字幕与上下文不中断"
    } else if lockedTranslationCircuit.paused {
      next = finishing ? "已停止收音 · 正在完成最后原文（文字翻译已暂停）" : "文字翻译已暂停 · 继续识别\(name)原文，请检查翻译服务"
    } else if finishing { next = "已停止收音 · 正在完成最后转写与译文" }
    else if lockedTurns.pending > 0 || !lockedWork.isEmpty { next = "正在听\(name) · 转写/翻译中" }
    else { next = "已开始收音 · \(name)，请说话" }
    if status != next { status = next }
    updateLockedDiagnostics()
  }
  private func completeLockedIfDrained(id: UUID) {
    guard generation == id, finishing, endSent, lockedPlan != nil,
      lockedTurns.pending == 0, lockedWork.isEmpty, lockedTranslationTask == nil else { return }
    if lockedTurns.hasOrphanedEvents {
      stop("语音服务返回未关联分段，末尾可能不完整"); return
    }
    let a = captureLoss.accounting
    guard let inputRate = captureFormat?.sampleRate, LockedCaptureAccounting.consistent(inputFrames: a.inputFrames,
      inputRate: inputRate, captured: a.captured, sent: a.transmitted, submitted: lockedTurns.connectionSubmittedBytes, discarded: lockedFilteredBytes) else {
      stop("音频采集、转换、发送或分段统计不一致，可能漏译"); return
    }
    let message = a.captured == 0 ? "已结束 · 没有采集到音频" :
      (lockedSilentSegments == lockedTurns.completed && (lockedSilentSegments > 0 || lockedFilteredBytes > 0) ? "已结束 · 未检测到足够语音" :
      (lockedTranslationFailures > 0 ? "已结束 · 原文已保留，部分译文未生成" :
        (lockedWarnings > 0 ? "已结束 · 部分片段需核对" : "已结束 · 已返回各段转写和译文")))
    stop(message, allowRestart: !lockedTranslationCircuit.paused)
  }
  private func prepareAudio(id: UUID) throws -> AsyncStream<Data> {
    guard generation == id, active, !finishing, !installed, captureRouter == nil else { throw CancellationError() }
    let a = AVAudioSession.sharedInstance()
    let fixedLanguage = lockedPlan != nil
    // Measurement mode avoids voice-chat processing suppressing quiet speech.
    // No simultaneous speaker output in the fixed-language mode.
    let bluetooth: AVAudioSession.CategoryOptions
    #if compiler(>=6.2)
    if #available(iOS 26.0, *) { bluetooth = .allowBluetoothHFP } else { bluetooth = .allowBluetooth }
    #else
    bluetooth = .allowBluetooth
    #endif
    try a.setCategory(.playAndRecord, mode: fixedLanguage ? .measurement : .voiceChat, options: [bluetooth])
    try a.setActive(true)
    ownsAudioSession = true; resourceSafety.audioActive = true
    if playback && !privatePlaybackRouteAvailable() {
      throw AppError(message: "请连接耳机或关闭实时声音")
    }
    let node = engine.inputNode
    // VoiceChat alone does not enable full AEC. Only enable voice I/O when
    // simultaneous synthesized audio is requested; preserve weak-speech
    // measurement capture in locked mode. No silent unprocessed fallback.
    if playback {
      do { try node.setVoiceProcessingEnabled(true) }
      catch { throw AppError(message: "回声消除初始化失败，请关闭实时声音后重试") }
      guard node.isVoiceProcessingEnabled else {
        throw AppError(message: "回声消除未启用，请关闭实时声音后重试")
      }
      guard privatePlaybackRouteAvailable() else {
        throw AppError(message: "回声消除启动后耳机路由不可用，请重新连接")
      }
    }
    let input = node.outputFormat(forBus: 0)
    guard LiveAudioGeometry.supportedRate(input.sampleRate), input.channelCount > 0,
      let fmt = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: backend.rate, channels: 1, interleaved: true),
      let converter = AVAudioConverter(from: input, to: fmt)
    else { throw AppError(message: "麦克风格式不可用") }
    captureFormat = input
    if playback {
      guard let outputFormat = outputFormat else { throw AppError(message: "译音格式初始化失败") }
      engine.attach(player)
      engine.connect(player, to: engine.mainMixerNode, format: outputFormat)
    }
    let pipe = makeCapture(input: input, fmt: fmt, converter: converter,
      fixedLanguage: fixedLanguage, loss: captureLoss, localBudget: handoffBudget)
    installCaptureTap(node: node, pipe: pipe)
    continuation = pipe.continuation; drainCapture = pipe.drain
    resourceSafety.engine = engine; resourceSafety.stream = pipe.continuation
    installed = true
    engine.prepare()
    try engine.start()
    if playback && (!privatePlaybackRouteAvailable() || !node.isVoiceProcessingEnabled) {
      throw AppError(message: "录音启动后耳机路由或回声消除不可用，请重新连接")
    }
    return pipe.stream
  }
  private func makeCapture(input: AVAudioFormat, fmt: AVAudioFormat,
    converter: AVAudioConverter, fixedLanguage: Bool, loss: LiveCaptureLoss,
    localBudget: LiveHandoffBudget?) -> CapturePipe {
    let pair = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingNewest(localBudget?.maximumChunks ?? 80))
    let stream = pair.stream, cont = pair.continuation
    let reportLoss: @Sendable (String) -> Void = { [weak self] message in
      let first = loss.mark(message)
      cont.finish()
      if first {
        Task { @MainActor [weak self] in
          guard let self else { return }
          if self.nextCapture?.pipe.loss === loss { self.cancelQueuedCapture(message) }
          else if self.rotationCapture?.pipe.loss === loss { self.cancelRotationCapture(message) }
          else if self.active && self.captureLoss === loss { self.stop(message) }
        }
      }
    }
    // Serialize converter use, including its end-of-stream drain. Only one
    // capture gate owns the converter; cancellation closes the gate first.
    let converterLock = NSLock()
    let captureScratch = LiveCaptureScratch<AVAudioPCMBuffer>()
    let yieldPCM: @Sendable (AVAudioPCMBuffer) -> Void = { out in
      guard !loss.occurred, !loss.inputCancelled, out.frameLength > 0 else { return }
      guard let ptr = out.int16ChannelData?[0] else {
        reportLoss("麦克风音频数据无效，已停止以避免漏译"); return
      }
      let count = Int(out.frameLength) * 2
      guard localBudget?.admit(count) != false else {
        if !loss.inputCancelled { reportLoss("反向收音暂存已超时或达到上限，请重新开始") }
        return
      }
      let data = Data(bytes: ptr, count: count)
      guard loss.recordCaptured(data.count) else { reportLoss("音频累计计数异常，已停止以避免漏译"); return }
      switch cont.yield(data) {
      case .dropped: reportLoss(LiveCaptureLoss.overflow)
      case .terminated: if !loss.inputCancelled && !loss.occurred { reportLoss("音频流提前关闭，末尾可能不完整") }
      case .enqueued: break
      @unknown default: reportLoss("音频缓冲返回未知状态")
      }
    }
    let drain: () -> Void = {
      loss.closeInput {
        // Never block the main actor on converter I/O. All admitted tap
        // callbacks have exited, so the converter has no concurrent user.
        DispatchQueue.global(qos: .userInitiated).async {
          defer { cont.finish() }
          guard !loss.occurred, !loss.inputCancelled else { return }
          converterLock.lock(); defer { converterLock.unlock() }
          LivePCMDrain.run(converter: converter, format: fmt,
            cancelled: { loss.inputCancelled || loss.occurred }, yield: yieldPCM, fail: reportLoss)
        }
      }
    }
    let endpoint = CaptureRouter.Endpoint(loss: loss) { buffer, when in
      converterLock.lock(); defer { converterLock.unlock() }
      guard !loss.occurred, !loss.inputCancelled else { return }
      // A zero-frame callback contains no audio. A format change must not
      // feed a converter configured for the previous hardware route.
      guard buffer.frameLength > 0 else { return }
      guard buffer.format.isEqual(input),
        let capacity = LiveAudioGeometry.conversionCapacity(frames: buffer.frameLength,
          inputRate: input.sampleRate, outputRate: fmt.sampleRate) else {
        reportLoss("麦克风格式或缓冲容量异常，请重新连接后再录音"); return
      }
      if fixedLanguage && !loss.observeInput(sampleTime: when.isSampleTimeValid ? when.sampleTime : nil,
        frames: Int(buffer.frameLength), sampleRate: input.sampleRate) {
        reportLoss("麦克风时间戳严重或持续不连续，请重新录音"); return
      }
      // Exact capacity preserves the original converter output geometry.
      // Reset valid length on every use; yieldPCM copies the valid bytes
      // into independent Data before the converter lock is released.
      guard let out = captureScratch.acquire(capacity: capacity,
        allocate: { AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: $0) },
        reset: { $0.frameLength = 0 }) else {
        reportLoss("无法分配麦克风音频缓冲，已停止以避免漏译"); return
      }
      var supplied = false
      var err: NSError?
      let result = converter.convert(to: out, error: &err) { _, flag in
        if supplied {
          flag.pointee = .noDataNow
          return nil
        }
        supplied = true
        flag.pointee = .haveData
        return buffer
      }
      guard result != .error, err == nil else {
        reportLoss("麦克风音频转换失败，已停止以避免漏译"); return
      }
      yieldPCM(out)
    }
    return CapturePipe(stream: stream, continuation: cont, loss: loss, format: input, drain: drain, endpoint: endpoint)
  }
  private func installCaptureTap(node: AVAudioInputNode, pipe: CapturePipe) {
    precondition(captureRouter == nil)
    let router = CaptureRouter(pipe.endpoint)
    captureRouter = router
    resourceSafety.engine = engine
    node.installTap(onBus: 0, bufferSize: 2048, format: pipe.format) { buffer, when in
      router.route(buffer, when)
    }
    resourceSafety.tapCleanup = { emergency in
      if emergency { router.cancelAndClear() } else { router.clear() }
      node.removeTap(onBus: 0)
    }
  }
  private func removeCaptureTap() {
    guard let router = captureRouter else { return }
    captureRouter = nil
    let cleanup = resourceSafety.tapCleanup; resourceSafety.tapCleanup = nil
    if let cleanup { cleanup(false) }
    else { router.clear(); engine.inputNode.removeTap(onBus: 0) }
  }
  // Explicit opposite-direction tap only, never automatic mode or reconnect.
  // For playback, allow overlap only with verified voice I/O and a headset
  // route; AEC reduces echo but does not prove that the PCM is echo-free.
  // Replace only the endpoint; do not remove/reinstall the physical tap.
  // Already-admitted old callbacks may drain on their original converter.
  func queueReverseCapture() {
    guard manualAudioStartAllowed, !interruptionNeedsManualStart else { return }
    guard active, ready, nextCapture == nil,
      let config = configuration, lockedPlan?.code.contains(",") != true else { finish(); return }
    if playback {
      guard !audioRouteChanged(deviceLost: false) else { return }
      guard parallelPlaybackAvailable() else { finish(); return }
    } else if awaitingPlayback { return }
    queuedCaptureIssue = ""
    guard ownsAudioSession,
      let owner = resourceSafety.audioOwner, MediaWorkerGate.shared.owns(owner),
      let budget = LiveHandoffBudget(sampleRate: backend.rate, parallel: true) else { finish(); return }
    // A normal immediate reverse requires the original running tap. A user
    // who explicitly requests reverse after Stop may start a fresh tap; that
    // late path is not a continuous handoff.
    if !finishing && (!installed || captureRouter == nil || !engine.isRunning) {
      finish(); cancelQueuedCapture("反向收音引擎不可用，请在结束后重新开始"); return
    }
    let node = engine.inputNode, input = node.outputFormat(forBus: 0)
    guard let old = captureFormat, old.isEqual(input),
      let fmt = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: backend.rate, channels: 1, interleaved: true),
      let converter = AVAudioConverter(from: input, to: fmt) else {
      finish(); cancelQueuedCapture("反向收音格式不可用，请在结束后重新开始"); return
    }
    let pipe = makeCapture(input: input, fmt: fmt, converter: converter,
      fixedLanguage: lockedPlan != nil, loss: LiveCaptureLoss(), localBudget: budget)
    if let router = captureRouter { router.replace(pipe.endpoint) }
    else { installCaptureTap(node: node, pipe: pipe) }
    nextCapture = NextCapture(pipe: pipe, budget: budget, config: config, plan: lockedPlan)
    resourceSafety.stream = pipe.continuation
    finish(keepCaptureEngine: true)
    do {
      if !engine.isRunning { engine.prepare(); try engine.start() }
      guard !pipe.loss.occurred, !playback || parallelPlaybackAvailable() else {
        throw AppError(message: "反向收音初始化失败或耳机回声消除不可用")
      }
      capturingNextTurn = true
    } catch { cancelQueuedCapture("反向收音启动失败，请在结束后重新开始"); return }
    let expiry = ContinuousClock.now.advanced(by: .seconds(budget.remaining()))
    nextCaptureDeadline = Task { @MainActor [weak self] in
      do { try await ContinuousClock().sleep(until: expiry) } catch { return }
      guard let self, self.nextCapture?.pipe.loss === pipe.loss else { return }
      self.cancelQueuedCapture("反向收音暂存超过\(Int(LiveHandoffBudget.parallelSeconds))秒，未上传，请重新说")
    }
  }
  func cancelQueuedCapture(_ issue: String = "") {
    nextCaptureDeadline?.cancel(); nextCaptureDeadline = nil
    if let next = nextCapture {
      nextCapture = nil; capturingNextTurn = false
      next.budget.cancel(); next.pipe.loss.cancelInput(); next.pipe.continuation.finish()
      removeCaptureTap()
      // Cancel only the next-turn microphone; the old player may still have
      // confirmed audio to drain. The normal stop path releases the engine.
      if !active || !playback || skippedEndingAudio { engine.stop() }
      resourceSafety.stream = nil
    }
    queuedCaptureIssue = issue
    if !active, ownsAudioSession {
      if let owner = resourceSafety.audioOwner, MediaWorkerGate.shared.owns(owner) {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        MediaWorkerGate.shared.release(owner)
      }
      ownsAudioSession = false; resourceSafety.audioOwner = nil; resourceSafety.audioActive = false
      resourceSafety.engine = nil
      if !audioServicesUnavailable { engine = AVAudioEngine(); player = AVAudioPlayerNode() }
      mayStartNext = false
    }
    if !active && !issue.isEmpty { status = issue }
  }
  private func compatibleNextCapture(_ next: NextCapture, backend: LiveBackend, model: String, key: String,
    from: Language, to: Language, playback: Bool, custom: String, noiseReduction: LiveNoiseReduction,
    customEndpoint: String = "",
    provider: Provider?, translationKey: String, automatic: Bool) -> Bool {
    let c = next.config
    return c.playback == playback && (!playback || parallelPlaybackAvailable()) &&
      !automatic && c.backend == backend && c.model == model && c.key == key &&
      c.from.id == to.id && c.to.id == from.id && c.custom == custom && c.noiseReduction == noiseReduction &&
      c.customEndpoint == customEndpoint &&
      next.plan?.provider == provider && (next.plan?.key ?? "") == translationKey &&
      next.budget.remaining() > 0 && !next.pipe.loss.occurred && engine.isRunning &&
      next.pipe.format.isEqual(engine.inputNode.outputFormat(forBus: 0))
  }
  func validateQueuedCapture(backend: LiveBackend, model: String, key: String, from: Language, to: Language,
    playback: Bool, custom: String, noiseReduction: LiveNoiseReduction, customEndpoint: String = "",
    provider: Provider?, translationKey: String,
    automatic: Bool) -> Bool {
    guard mayStartNext else { return false }
    guard let next = nextCapture else { return true } // prior handshake-only path
    guard compatibleNextCapture(next, backend: backend, model: model, key: key, from: from, to: to,
      playback: playback, custom: custom, noiseReduction: noiseReduction, customEndpoint: customEndpoint,
      provider: provider,
      translationKey: translationKey, automatic: automatic) else {
      cancelQueuedCapture("反向配置或音频已变化，暂存未上传，请重新开始"); return false
    }
    return true
  }
  private func adoptNextCapture(_ next: NextCapture) {
    nextCaptureDeadline?.cancel(); nextCaptureDeadline = nil
    nextCapture = nil; capturingNextTurn = false
    captureLoss = next.pipe.loss; captureFormat = next.pipe.format
    continuation = next.pipe.continuation; drainCapture = next.pipe.drain
    handoffBudget = next.budget; preparedCapture = next.pipe.stream
    bufferingHandoff = true; installed = true
    resourceSafety.stream = next.pipe.continuation
  }
  // Transparent connection rotation. The per-connection budget expiring
  // never ends the user session: capture switches to a bounded local
  // buffer, the old connection drains its finals, and a fresh connection
  // continues with the same captions, numbering and context.
  private func scheduleRotation(id: UUID) {
    rotationTask?.cancel()
    guard let budget = sessionBudget else { return }
    let delay = budget.rotationDelay()
    rotationTask = Task { @MainActor [weak self] in
      if delay > 0 {
        do { try await ContinuousClock().sleep(until: ContinuousClock.now.advanced(by: .seconds(delay))) } catch { return }
      }
      guard let self, self.generation == id, !Task.isCancelled else { return }
      self.rotationTask = nil
      if self.beginRotation() { return }
      // Not rotatable right now (e.g. finishing): retry briefly, then fall
      // back to a graceful finish at the hard per-connection limit.
      guard self.active, !self.finishing, (self.sessionBudget?.remaining() ?? 0) > 2 else {
        if self.active && !self.finishing { self.finish() }
        return
      }
      self.rotationTask = Task { @MainActor [weak self] in
        do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
        guard let self, self.generation == id, !Task.isCancelled else { return }
        self.rotationTask = nil
        self.scheduleRotation(id: id)
      }
    }
  }
  @discardableResult
  private func beginRotation() -> Bool {
    guard active, ready, !finishing, rotationState == .none,
      manualAudioStartAllowed, !interruptionNeedsManualStart,
      let config = configuration, connectionAuthorized(),
      nextCapture == nil else { return false }
    rotationBufferDropped = false
    // Serial fallback when parallel capture cannot be proven echo-safe:
    // finish the old connection, then restart without buffered audio.
    let buffered = !playback || parallelPlaybackAvailable()
    if buffered {
      guard ownsAudioSession, installed, captureRouter != nil, engine.isRunning,
        let owner = resourceSafety.audioOwner, MediaWorkerGate.shared.owns(owner),
        let budget = LiveHandoffBudget(sampleRate: backend.rate, parallel: true) else { return false }
      let node = engine.inputNode, input = node.outputFormat(forBus: 0)
      guard let old = captureFormat, old.isEqual(input),
        let fmt = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: backend.rate, channels: 1, interleaved: true),
        let converter = AVAudioConverter(from: input, to: fmt) else { return false }
      let pipe = makeCapture(input: input, fmt: fmt, converter: converter,
        fixedLanguage: lockedPlan != nil, loss: LiveCaptureLoss(), localBudget: budget)
      captureRouter?.replace(pipe.endpoint)
      rotationCapture = NextCapture(pipe: pipe, budget: budget, config: config, plan: lockedPlan)
      resourceSafety.stream = pipe.continuation
      rotationState = .buffering
      rotationCount += 1
      snapshotRotationState()
      finish(keepCaptureEngine: true)
      if !engine.isRunning {
        engine.prepare()
        do { try engine.start() } catch { cancelRotationCapture("自动续接收音启动失败，请手动重新开始"); return true }
      }
      let expiry = ContinuousClock.now.advanced(by: .seconds(budget.remaining()))
      rotationDeadline = Task { @MainActor [weak self] in
        do { try await ContinuousClock().sleep(until: expiry) } catch { return }
        guard let self, self.rotationCapture?.pipe.loss === pipe.loss else { return }
        self.cancelRotationCapture("自动续接暂存超时，未上传，请手动重新开始")
      }
      refreshLockedStatus()
      return true
    }
    rotationState = .buffering
    rotationCount += 1
    snapshotRotationState()
    finish()
    return true
  }
  private func snapshotRotationState() {
    rotationPreserved = RotationPreserved(
      plan: lockedPlan, turns: lockedTurns, work: lockedWork,
      context: lockedTranslationContext, previousDirection: previousDirection,
      establishedDirection: establishedDirection, automaticSegments: automaticSegments,
      watermark: automaticClearWatermark, translated: lockedTranslated,
      warnings: lockedWarnings, failures: lockedTranslationFailures,
      silentSegments: lockedSilentSegments, segmentOriginals: segmentOriginals,
      nativeSegmentCounter: nativeSegmentCounter,
      nativeSourceEmitted: nativeSourceEmitted, nativeTargetEmitted: nativeTargetEmitted,
      resumptionHandle: geminiResumptionHandle)
  }
  private func adoptRotationCapture(_ rotation: NextCapture) {
    rotationDeadline?.cancel(); rotationDeadline = nil
    rotationCapture = nil
    captureLoss = rotation.pipe.loss; captureFormat = rotation.pipe.format
    continuation = rotation.pipe.continuation; drainCapture = rotation.pipe.drain
    handoffBudget = rotation.budget; preparedCapture = rotation.pipe.stream
    bufferingHandoff = true; installed = true
    resourceSafety.stream = rotation.pipe.continuation
  }
  func cancelRotationCapture(_ issue: String = "") {
    rotationDeadline?.cancel(); rotationDeadline = nil
    let actions = LiveRotationCleanupPolicy.actions(
      phase: rotationState, active: active, hasCapture: rotationCapture != nil,
      ownsAudioSession: ownsAudioSession, hasAudioOwner: resourceSafety.audioOwner != nil,
      audioServicesUnavailable: audioServicesUnavailable)
    if let rotation = rotationCapture {
      rotationCapture = nil
      if rotationState == .restarting { rotationBufferDropped = true }
      if actions.contains(.cancelBudget) { rotation.budget.cancel() }
      rotation.pipe.loss.cancelInput()
      if actions.contains(.finishPipe) { rotation.pipe.continuation.finish() }
      if actions.contains(.stopSession) {
        // The old connection is draining into a dead buffer; stop cleanly
        // with captions preserved instead of pretending continuity.
        rotationState = .none; rotationPreserved = nil
        removeCaptureTap()
        engine.stop()
        stop(issue.isEmpty ? "自动续接已取消，请手动重新开始" : issue)
        return
      }
      // Inactive exits (restart failure, deadline, route/config change,
      // stop teardown) owe the retained engine/tap/owner/session a
      // direct release; stop() kept them alive for the restart.
      if actions.contains(.removeTap) { removeCaptureTap() }
      if actions.contains(.stopEngine) { engine.stop() }
      if actions.contains(.releaseOwner) {
        releaseRotationAudioOwner(
          deactivate: actions.contains(.deactivateSession),
          recreate: actions.contains(.recreateEngine))
      }
      if actions.contains(.clearPreserved) { rotationPreserved = nil }
      // During .restarting the restart loop still owns the outcome
      // (it may start fresh and must reset the phase itself); every
      // other caller has already preset .none or ends the rotation.
      if rotationState != .restarting { rotationState = .none }
    }
    if rotationState == .buffering { rotationState = .none; rotationPreserved = nil }
    if !active && !issue.isEmpty { status = issue }
  }
  private func releaseRotationAudioOwner(deactivate: Bool, recreate: Bool) {
    let owner = resourceSafety.audioOwner
    let hadOwnership = ownsAudioSession || owner != nil
    if let owner, MediaWorkerGate.shared.owns(owner) {
      if deactivate && ownsAudioSession {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
      }
      MediaWorkerGate.shared.release(owner)
    }
    ownsAudioSession = false; resourceSafety.audioOwner = nil; resourceSafety.audioActive = false
    resourceSafety.engine = nil; resourceSafety.stream = nil
    if recreate && hadOwnership { engine = AVAudioEngine(); player = AVAudioPlayerNode() }
    mayStartNext = false
  }
  // Called from stop() after teardown when a rotation drain completed.
  private func restartAfterRotation(config: Configuration, authorize: @escaping @MainActor () -> Bool) {
    rotationState = .restarting
    let plan = rotationPreserved?.plan
    let preservedHandle = rotationPreserved?.resumptionHandle
    rotationTask = Task { @MainActor [weak self] in
      guard let self else { return }
      for attempt in 0..<3 {
        await self.start(
          backend: config.backend, model: config.model, key: config.key,
          from: config.from, to: config.to, playback: config.playback, custom: config.custom,
          autoReconnect: self.reconnectEnabled, resuming: true, noiseReduction: config.noiseReduction,
          lockedTranslationProvider: plan?.provider, translationKey: plan?.key ?? "",
          automaticDirection: plan?.code.contains(",") == true,
          recognitionTier: self.recognitionTier, rotationContinuation: true,
          customEndpoint: config.customEndpoint, resumptionHandle: preservedHandle,
          authorize: authorize)
        if self.active || attempt == 2 || !self.status.contains("仍在退出") { break }
        // The previous text worker may still be exiting after a drain
        // timeout; wait briefly and retry the same rotation once more.
        self.rotationState = .restarting
        do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { break }
        guard self.rotationState == .restarting, self.manualAudioStartAllowed,
          !self.interruptionNeedsManualStart else { break }
      }
      self.rotationTask = nil
      // An external stop (user, interruption, permission, background)
      // resets the phase and owns status/state; only a loop that still
      // owns the rotation applies success/failure cleanup here.
      guard LiveRotationRestartPolicy.loopOwnsOutcome(phase: self.rotationState) else { return }
      self.rotationState = .none
      if !self.active {
        self.cancelRotationCapture()
        self.rotationPreserved = nil
        self.rotationBufferDropped = false
        if !self.status.contains("自动续接") { self.status += " · 自动续接失败，请手动重新开始" }
      } else {
        self.status = self.lockedPlan != nil ? self.status : "已自动续接 · 实时听译中"
        self.refreshLockedStatus()
        if self.rotationBufferDropped {
          self.status += "（续接暂存已失效，部分音频未上传）"
          self.rotationBufferDropped = false
        }
      }
    }
  }
  private func prepareHandoffCapture(id: UUID) throws {
    guard generation == id, active, !ready, !finishing, !installed, preparedCapture == nil,
      let localBudget = LiveHandoffBudget(sampleRate: backend.rate) else {
      throw AppError(message: "反向收音缓冲不可用")
    }
    handoffBudget = localBudget
    preparedCapture = try prepareAudio(id: id)
    bufferingHandoff = true
  }
  private func takeHandoffCapture(id: UUID) throws -> AsyncStream<Data>? {
    guard generation == id, active, !finishing else { throw CancellationError() }
    guard let buffered = preparedCapture else { return nil }
    guard !captureLoss.occurred,
      !(playback && handoffBudget?.isParallel == true) || parallelPlaybackAvailable(),
      handoffBudget?.open() == true else {
      throw AppError(message: "反向收音暂存失效，请重新开始")
    }
    preparedCapture = nil
    bufferingHandoff = false
    return buffered
  }
  private func beginAudio(_ w: URLSessionWebSocketTask, id: UUID) throws {
    let stream = try takeHandoffCapture(id: id) ?? prepareAudio(id: id)
    let loss = captureLoss, fixedLanguage = lockedPlan != nil, b = backend
    let stagedBudget = handoffBudget
    sendTask = Task { [weak self] in
      if fixedLanguage {
        guard let self else { return }
        await self.sendLockedAudio(stream, on: w, id: id, loss: loss, stagedBudget: stagedBudget)
        return
      }
      do {
        // Outbound PCM is aligned to 100 ms frames (Gemini 3200 bytes,
        // OpenAI 4800 bytes) regardless of capture chunk sizes.
        var framer = LiveAudioFramer(engine: b)
        for await chunk in stream {
          guard let self = self, self.generation == id, !Task.isCancelled else { return }
          if let message = loss.message { self.stop(message); return }
          stagedBudget?.consume(chunk.count)
          for frame in framer.append(chunk) {
            guard self.generation == id, !Task.isCancelled else { return }
            if let message = loss.message { self.stop(message); return }
            try await self.send(b.audio(frame), on: w)
            self.lastAudioSentAt = ProcessInfo.processInfo.systemUptime
          }
        }
        guard let self = self, self.generation == id, !Task.isCancelled else { return }
        if let message = loss.message {
          self.stop(message)
          return
        }
        if self.finishing {
          if var tail = framer.flush() {
            if b == .openAI && tail.count < framer.frameBytes {
              tail.append(Data(repeating: 0, count: framer.frameBytes - tail.count))
            }
            try await self.send(b.audio(tail), on: w)
            self.lastAudioSentAt = ProcessInfo.processInfo.systemUptime
          }
          guard self.generation == id, !Task.isCancelled else { return }
          self.endRequested = true
          try await self.send(b.end(), on: w)
          guard self.generation == id, !Task.isCancelled else { return }
          self.endSent = true
          if b == .gemini { self.geminiTail.notePayload(); self.startGeminiTailWait(id: id) }
        } else {
          self.stop("音频上传速度不足，请检查网络")
        }
      } catch {
        if let self = self, self.generation == id {
          self.transportFailed(error, fallback: "音频上传中断")
        }
      }
    }
  }
  private func appendConnectionMarker(_ marker: String, leaveRoom: Bool = true) -> Bool {
    guard let pair = LiveConnectionCaptionMarker.applying(marker, source: sourceCaption,
      target: targetCaption, leaveRoom: leaveRoom) else { return false }
    sourceCaption = pair.source; targetCaption = pair.target
    publishCaptionRefresh()
    return true
  }
  // Called only after the native handshake and actual audio start succeed.
  private func finishReconnectCaptionGap() -> Bool {
    guard reconnecting && reconnectGapPending else { return true }
    guard appendConnectionMarker(LiveConnectionCaptionMarker.restored) else { return false }
    reconnectGapPending = false
    return true
  }
  private func stopForRevokedReconnect() {
    let marked = !(ready || reconnectGapPending) ||
      appendConnectionMarker(LiveConnectionCaptionMarker.configurationChanged, leaveRoom: false)
    stop("实时服务配置或密钥已变化或不可用，已取消自动重连" + (marked ? "" : " · 字幕容量不足，未写入终止标记"))
  }
  private func transportFailed(_ error: Error, fallback: String) {
    if awaitingPlayback { return }
    if lockedPlan != nil {
      stop(captureLoss.message ?? (finishing ? "语音连接中断，末尾可能未完整识别" : fallback)); return
    }
    if let message = captureLoss.message {
      stop(message)
      return
    }
    if finishing {
      finishPlayback(id: generation, message: "连接中断（末尾可能未完整返回）", allowRestart: false)
      return
    }
    guard manualAudioStartAllowed, !interruptionNeedsManualStart,
      let config = configuration,
      let delay = LiveRetryPolicy.delay(
        enabled: reconnectEnabled, ready: ready, finishing: finishing, attempts: attempts,
        remaining: sessionBudget?.remaining() ?? 0, error: error, reconnecting: reconnecting,
        jitter: Double.random(in: 0...1))
    else {
      stop(fallback)
      return
    }
    guard let authorize = authorizeConnection, authorize() else {
      stopForRevokedReconnect(); return
    }
    // A failed handshake during recovery did not capture new audio. Do not
    // insert another gap marker for the same outage.
    let hadAudioConnection = ready
    let previousGap = reconnectGapPending
    attempts += 1
    stop(error is LiveServerRetirement
      ? "Gemini 服务即将结束 · 将尝试新会话（断线语音不会补传）"
      : "连接中断 · 将尝试重连（断线语音不会补传）")
    active = true
    let id = generation
    if hadAudioConnection {
      // Rolling archive guarantees room for the interruption marker.
      guard appendConnectionMarker(LiveConnectionCaptionMarker.interrupted) else {
        stop("未能写入中断标记，已停止")
        return
      }
      reconnectGapPending = sourceCaption.hasText || targetCaption.hasText
    } else {
      reconnectGapPending = previousGap
    }
    retryTask = Task { [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
      guard !Task.isCancelled, let self = self, self.generation == id else { return }
      self.retryTask = nil
      guard self.manualAudioStartAllowed, !self.interruptionNeedsManualStart else {
        self.interruptAudio("自动重连已取消，请手动重新开始"); return
      }
      // A suspended app may wake well after the planned delay. Check the
      // shared monotonic budget before acquiring audio or asking permission.
      guard (self.sessionBudget?.remaining() ?? 0) > LiveRetryPolicy.handshake else {
        self.stop("会话剩余时间不足，已取消重连"); return
      }
      guard authorize() else {
        self.stopForRevokedReconnect(); return
      }
      self.active = false
      await self.start(
        backend: config.backend, model: config.model, key: config.key, from: config.from,
        to: config.to, playback: config.playback, custom: config.custom, autoReconnect: true,
        resuming: true, noiseReduction: config.noiseReduction,
        customEndpoint: config.customEndpoint, resumptionHandle: self.geminiResumptionHandle,
        authorize: authorize)
    }
  }
  private func privatePlaybackRouteAvailable() -> Bool {
    let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
    return !outputs.isEmpty && outputs.allSatisfy {
      [AVAudioSession.Port.headphones, .bluetoothHFP, .bluetoothA2DP, .bluetoothLE, .usbAudio]
        .contains($0.portType)
    }
  }
  // USB/A2DP/LE routes are allowed for existing serial playback, but their
  // port types alone do not establish an isolated headset duplex path.
  private func parallelPlaybackAvailable() -> Bool {
    let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
    return engine.isRunning && engine.inputNode.isVoiceProcessingEnabled &&
      !outputs.isEmpty && outputs.allSatisfy {
        [AVAudioSession.Port.headphones, .bluetoothHFP].contains($0.portType)
      }
  }
  // Check every route notification, not only physical unplug events:
  // overrides/category changes can also send queued audio to the speaker.
  @discardableResult
  func audioRouteChanged(deviceLost: Bool, routeNotification: Bool = false) -> Bool {
    guard ownsAudioSession, (active && (ready || bufferingHandoff || installed || awaitingPlayback)) || nextCapture != nil || rotationCapture != nil else { return false }
    if rotationCapture != nil && (deviceLost || routeNotification) {
      cancelRotationCapture("自动续接收音设备已断开，暂存未上传")
      if active { stop("音频设备路由已变化，请重新连接") }
      return true
    }
    if nextCapture != nil && (deviceLost || routeNotification) {
      cancelQueuedCapture("反向收音设备已断开，暂存未上传")
      if active { stop("音频设备路由已变化，请重新连接") }
      return true
    }
    if bufferingHandoff && handoffBudget?.isParallel == true && routeNotification {
      stop("反向收音设备路由已变化，暂存未上传，请重新说"); return true
    }
    if (nextCapture?.config.playback == true || (playback && bufferingHandoff && handoffBudget?.isParallel == true)) &&
      !parallelPlaybackAvailable() {
      stop("反向收音耳机路由或回声消除已失效，暂存未上传，请重新说")
      return true
    }
    if playback && !skippedEndingAudio {
      if !privatePlaybackRouteAvailable() {
        stop("耳机路由已变化，已停止以防译音外放和回声；请重新连接")
        return true
      }
      if (installed || nextCapture != nil || awaitingPlayback) && !engine.inputNode.isVoiceProcessingEnabled {
        stop("回声消除已停用，请重新连接或关闭实时声音")
        return true
      }
    }
    if deviceLost {
      stop("音频设备已断开，请重新连接")
      return true
    }
    return false
  }
  private func play(_ data: Data, id: UUID) {
    guard generation == id, active, !skippedEndingAudio, !data.isEmpty else { return }
    guard !audioRouteChanged(deviceLost: false) else { return }
    guard privatePlaybackRouteAvailable() else {
      stop("耳机已断开，实时翻译停止")
      return
    }
    let count = data.count / 2
    guard data.count % 2 == 0,
      LivePlaybackPolicy.canQueue(current: queuedFrames, additional: count),
      let outputFormat = outputFormat,
      let buffer = AVAudioPCMBuffer(
        pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(count)),
      let ptr = buffer.floatChannelData?[0]
    else {
      stop("译音缓冲异常或积压超过90秒，已停止；字幕可能保留，请重新连接")
      return
    }
    buffer.frameLength = AVAudioFrameCount(count)
    data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
      for i in 0..<count {
        let lo = UInt16(raw[i * 2])
        let hi = UInt16(raw[i * 2 + 1])
        ptr[i] = Float(Int16(bitPattern: lo | (hi << 8))) / 32768
      }
    }
    guard engine.isRunning else { stop("音频引擎已停止，字幕可保留，请重新连接"); return }
    let epoch = playbackEpoch
    queuedFrames += count
    player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
      Task { @MainActor in
        guard let self = self, self.generation == id, self.playbackEpoch == epoch else { return }
        self.queuedFrames = max(0, self.queuedFrames - count)
        if self.awaitingPlayback && self.queuedFrames == 0 { self.stop(self.drainMessage, allowRestart: self.drainAllowsRestart) }
      }
    }
    guard engine.isRunning else { stop("音频引擎已停止，请重新连接"); return }
    guard privatePlaybackRouteAvailable() else { stop("耳机路由已变化，实时翻译停止"); return }
    if !player.isPlaying { player.play() }
  }
  // Gemini turnComplete is not a session.closed equivalent. Keep receiving
  // late independent transcripts/audio after a turn boundary. Do not extend
  // the existing hard finish deadline; a missing boundary still times out.
  private func startGeminiTailWait(id: UUID) {
    guard generation == id, active, finishing, backend == .gemini,
      endSent, geminiTail.quietDeadline != nil, geminiTailTask == nil else { return }
    geminiTailTask = Task { [weak self] in
      while !Task.isCancelled {
        guard let deadline = self?.geminiTail.quietDeadline else { return }
        do { try await ContinuousClock().sleep(until: deadline) } catch { return }
        guard !Task.isCancelled, let self = self, self.generation == id,
          self.active, self.finishing, !self.awaitingPlayback else { return }
        // Payloads may extend the quiet window while this task is asleep.
        guard self.geminiTail.mayFinish(endSent: self.endSent) else { continue }
        self.finishPlayback(id: id, message: "已结束 · Gemini 尾部按静默窗口收尾，完整性未确认", allowRestart: true)
        return
      }
    }
  }
  // Both protocols use the same end-of-stream drain. Stop capturing and close the
  // transport, but keep the audio engine/session alive until playback completes.
  private func finishPlayback(id: UUID, message: String = "已结束", allowRestart: Bool = true) {
    guard generation == id, !awaitingPlayback else { return }
    geminiTailTask?.cancel(); geminiTailTask = nil
    finishing = true
    if !allowRestart && nextCapture != nil {
      cancelQueuedCapture("旧连接未正常结束，反向暂存未上传，请重新说")
    }
    captureLoss.cancelInput()
    drainCapture = nil
    if installed {
      removeCaptureTap()
      installed = false
    }
    sendTask?.cancel()
    sendTask = nil
    receiveTask?.cancel()
    receiveTask = nil
    continuation?.finish()
    continuation = nil
    deadline?.cancel()
    stopHeartbeat()
    socket?.cancel(with: .normalClosure, reason: nil)
    session?.invalidateAndCancel()
    socket = nil
    session = nil
    guard LivePlaybackPolicy.shouldDrain(playback: playback && !skippedEndingAudio, queuedFrames: queuedFrames) else {
      stop(message, allowRestart: allowRestart)
      return
    }
    awaitingPlayback = true
    drainMessage = message
    drainAllowsRestart = allowRestart
    status = "正在播放末尾译音…"
    let seconds = LivePlaybackPolicy.drainSeconds(queuedFrames: queuedFrames)
    deadline = Task { [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
      guard !Task.isCancelled, let self = self, self.generation == id else { return }
      self.stop("译音播放超时，末尾可能不完整")
    }
  }
  // Cancel both paid and local pending work; stop() preserves acknowledged
  // finals, retires callbacks and releases only this controller's audio owner.
  // Never send a final commit or replay buffered audio as a side effect of a call.
  @discardableResult
  func interruptAudio(_ message: String, pendingLaunch: Bool = false) -> Bool {
    guard hasPendingAudio || pendingLaunch else { return false }
    interruptionNeedsManualStart = true
    let wasReady = ready || bufferingHandoff || nextCapture != nil || awaitingPlayback
    let detail = message + (wasReady ? " · 未确认尾音或译音可能不完整" : "")
    stop(detail, allowRestart: false)
    if !status.contains(detail) { status = detail + " · " + status }
    return true
  }
  func audioInterruptionEnded(shouldResume: Bool) {
    guard interruptionNeedsManualStart, !hasPendingAudio, !audioServicesUnavailable else { return }
    // shouldResume is a system recommendation, not consent to record speech.
    guard !status.contains("系统音频中断已结束") else { return }
    status += shouldResume ? " · 系统音频中断已结束，请手动开始" :
      " · 系统音频中断已结束，请确认音频可用后手动开始"
  }
  @discardableResult
  func foregroundChanged(_ eligible: Bool, background: Bool = false, pendingLaunch: Bool = false) -> Bool {
    foregroundEligible = eligible
    guard !eligible else { return false }
    // A microphone permission sheet can temporarily make the scene inactive.
    // Do not cancel the dialog itself, but recheck eligibility after it returns.
    let waitingForPermission = active && socket == nil && !ready && !finishing && !bufferingHandoff &&
      !installed && retryTask == nil && nextCapture == nil
    if waitingForPermission && !background && !pendingLaunch { return false }
    return interruptAudio(background ? "应用进入后台，已停止同传，请手动重新开始" :
      "页面暂时离开前台，已停止同传，请手动重新开始", pendingLaunch: pendingLaunch)
  }
  func mediaServicesLost(pendingLaunch: Bool = false) {
    audioServicesUnavailable = true
    _ = interruptAudio("系统音频服务暂不可用，请等待恢复后手动开始", pendingLaunch: pendingLaunch)
  }
  func mediaServicesReset(pendingLaunch: Bool = false) {
    let wasUnavailable = audioServicesUnavailable
    audioServicesUnavailable = false
    if interruptAudio("系统音频服务已重置；已保留字幕，请手动重新连接", pendingLaunch: pendingLaunch) { return }
    if wasUnavailable {
      // Re-create idle native audio objects after a lost/reset pair, without
      // activating the session or touching another feature's audio owner.
      engine = AVAudioEngine(); player = AVAudioPlayerNode()
      if interruptionNeedsManualStart { status += " · 系统音频服务已恢复，请手动开始" }
      else { status = "系统音频服务已恢复 · 请手动开始" }
    }
  }
  func audioConfigurationChanged(_ engineObject: Any? = nil) {
    guard (active && (ready || bufferingHandoff)) || nextCapture != nil || rotationCapture != nil else { return }
    if let object = engineObject as? AVAudioEngine, object !== engine { return }
    if let rotation = rotationCapture, !engine.isRunning || !rotation.pipe.format.isEqual(engine.inputNode.outputFormat(forBus: 0)) {
      cancelRotationCapture("自动续接收音配置已变化，暂存未上传")
      if active { stop("音频配置已变化，请重新连接") }
      return
    }
    if let next = nextCapture, !engine.isRunning || !next.pipe.format.isEqual(engine.inputNode.outputFormat(forBus: 0)) {
      cancelQueuedCapture("反向收音配置已变化，暂存未上传")
      if active { stop("音频配置已变化，请重新连接") }
      return
    }
    if audioRouteChanged(deviceLost: false) { return }
    // A configuration notification cannot prove capture continuity. Even if
    // the format is unchanged, do not restart a stopped engine automatically.
    if installed, let old = captureFormat, !old.isEqual(engine.inputNode.outputFormat(forBus: 0)) {
      stop("麦克风格式已变化，请重新连接")
      return
    }
    guard !engine.isRunning else { return }
    if bufferingHandoff { stop("反向收音引擎中断，请重新开始"); return }
    if lockedPlan != nil && finishing && !installed && nextCapture == nil {
      // A normal locked finish intentionally stops capture while text drains.
      return
    }
    _ = interruptAudio("录音引擎中断，不能保证音频连续；请手动重新连接")
  }
  func audioRouteLost() { _ = audioRouteChanged(deviceLost: true) }
  // User-initiated stop must not be reinterpreted as a rotation drain.
  func stopByUser() {
    if rotationState != .none {
      rotationState = .none; rotationPreserved = nil; cancelRotationCapture()
    }
    stop()
  }
  func finish(keepCaptureEngine: Bool = false) {
    if rotationState == .buffering && finishing {
      // The user asked to end while a rotation drain was in flight:
      // cancel the rotation and let the drain finish the session.
      rotationState = .none; rotationPreserved = nil; cancelRotationCapture()
      return
    }
    guard active, !finishing else { return }
    guard ready else {
      stop("已取消", allowRestart: !bufferingHandoff)
      return
    }
    finishing = true
    status = lockedPlan != nil ? "已停止收音，正在完成最后转写与译文…" : "正在接收末尾译文…"
    let locked = lockedPlan != nil
    if let drain = drainCapture { drain(); drainCapture = nil }
    else { let stream = continuation; captureLoss.closeInput { stream?.finish() } }
    if installed {
      if !keepCaptureEngine { removeCaptureTap() }
      installed = false
    }
    if locked && !keepCaptureEngine { engine.stop() }
    deadline?.cancel()
    let id = generation
    deadline = Task { [weak self] in
      try? await Task.sleep(nanoseconds: locked ? 45_000_000_000 : 15_000_000_000)
      guard !Task.isCancelled, let self = self, self.generation == id else { return }
      if locked { self.stop("末尾转写或翻译超时，可能不完整，请核对后重试") }
      else { self.finishPlayback(id: id, message: "接收末尾译文超时（可能未完整返回）", allowRestart: false) }
    }
  }
  func stop(_ message: String = "已停止", allowRestart: Bool = false) {
    pendingCaptionStart = false; onCaptionStart = nil
    geminiTailTask?.cancel(); geminiTailTask = nil
    geminiTail = GeminiTailWindow()
    geminiTail.quietSeconds = recognitionTier.tailQuietSeconds
    let rotationConfig = configuration
    let rotationAuthorize = authorizeConnection
    let rotating = rotationState == .buffering
    captureLoss.cancelInput()
    let discardedHandoff = bufferingHandoff || preparedCapture != nil
    handoffBudget?.cancel(); handoffBudget = nil
    preparedCapture = nil; bufferingHandoff = false
    drainCapture = nil
    let failure = captureLoss.message
    var finalMessage = failure ?? message
    if discardedHandoff { finalMessage += " · 连接前暂存音频已丢弃，未补传" }
    if skippedEndingAudio { finalMessage += " · 已跳过剩余译音" }
    skippedEndingAudio = false
    if let plan = lockedPlan {
      if captureLoss.timingWarning { finalMessage += " · 收音时间戳存在轻微偏差，请核对" }
      // On an abnormal stop, preserve acknowledged finals even when an older
      // item is missing. Do not start new network requests during teardown.
      if lockedTurns.pending > 0 || !lockedWork.isEmpty {
        disableLockedTranslation()
        do { try flushLockedFinals(plan: plan, id: generation, forceMissing: true, startTranslation: false) }
        catch { finalMessage += " · 部分字幕未能保存（长度或安全检查）" }
      }
      updateLockedDiagnostics()
      let unfinished = lockedWork.count
      let unconfirmed = lockedTurns.pending
      let a = captureLoss.accounting
      let unsubmitted = max(0, a.captured - min(a.captured, lockedTurns.connectionSubmittedBytes))
      let unaccounted = unsubmitted - min(unsubmitted, lockedFilteredBytes)
      if unaccounted > 0 {
        finalMessage += String(format: " · 约 %.1f秒音频未提交转写", Double(unaccounted) / 48_000)
      }
      if unfinished > 0 || unconfirmed > 0 {
        finalMessage += " · 未确认转写 \(unconfirmed) 段，未完成翻译 \(unfinished) 段"
        if unfinished > 0 {
          _ = appendLockedTarget(LockedCaptionMarker.unfinished(unfinished, locale: plan.to.id, target: true))
        }
        if unconfirmed > 0 && source.count + 80 < 20_000 && source.utf8.count + 256 < 1_000_000 {
          sourceCaption.append(LockedCaptionMarker.unfinished(unconfirmed, locale: plan.from.id, target: false) + "\n")
        }
      }
      if lockedTargetFull { finalMessage += " · 部分译文包含无法保留的超长字符，原文独立保留" }
      if lockedSourceLimitReached { finalMessage += " · 早期字幕已滚动归档至历史" }
      if lockedSourceOverflow > 0 { finalMessage += " · \(lockedSourceOverflow)段因超长字符未保留" }
      if lockedWarnings > 0 { finalMessage += " · \(lockedWarnings)段需核对" }
      if lockedTranslationFailures > 0 { finalMessage += " · \(lockedTranslationFailures)段原文未生成译文" }
    } else {
      emitNativeSegment(flush: true)
    }
    if rotating { snapshotRotationState() }
    mayStartNext = allowRestart && failure == nil && queuedCaptureIssue.isEmpty && (lockedPlan == nil ||
      (lockedTurns.pending == 0 && lockedWork.isEmpty && !lockedTranslationCircuit.paused))
    let retainNext = mayStartNext && nextCapture.map {
      $0.budget.remaining() > 0 && !$0.pipe.loss.occurred && engine.isRunning &&
      (!$0.config.playback || parallelPlaybackAvailable())
    } == true
    let retainRotation = rotating && rotationCapture.map {
      $0.budget.remaining() > 0 && !$0.pipe.loss.occurred && engine.isRunning
    } == true && failure == nil && !interruptionNeedsManualStart && manualAudioStartAllowed
    if nextCapture != nil && !retainNext {
      mayStartNext = false
      cancelQueuedCapture("旧会话未正常结束或反向暂存失效，未上传，请重新说")
    }
    if !queuedCaptureIssue.isEmpty { finalMessage += " · " + queuedCaptureIssue }
    queuedCaptureIssue = ""
    lockedTranslationTask?.cancel(); lockedTranslationTask = nil
    lockedWorkerID = nil; lockedTranslationDrainStarted = nil
    lockedWatchdog?.cancel(); lockedWatchdog = nil
    lockedTranslationStarted = nil; lockedCaptureStarted = nil
    lockedPlan = nil; lockedTurns = LockedTurnQueue(); lockedWork.removeAll(); lockedTranslationCircuit.reset(); lockedTranslationContext.reset()
    provisionalSource = ""; provisionalTarget = ""; lockedPreviewHidden = false
    generation = UUID()
    stopHeartbeat()
    playbackEpoch = UUID()
    awaitingPlayback = false
    reconnecting = false
    reconnectGapPending = false
    active = false
    ready = false
    finishing = false
    retryTask?.cancel()
    retryTask = nil
    rotationTask?.cancel()
    rotationTask = nil
    configuration = nil
    authorizeConnection = nil
    deadline?.cancel()
    receiveTask?.cancel()
    sendTask?.cancel()
    deadline = nil
    receiveTask = nil
    sendTask = nil
    continuation?.finish()
    continuation = nil
    if installed {
      removeCaptureTap()
      installed = false
    }
    player.stop()
    if !retainNext && !retainRotation {
      removeCaptureTap()
      engine.stop()
      if !audioServicesUnavailable { engine = AVAudioEngine(); player = AVAudioPlayerNode() }
    }
    queuedFrames = 0
    captureFormat = nil
    socket?.cancel(with: .goingAway, reason: nil)
    session?.invalidateAndCancel()
    socket = nil
    session = nil
    if !retainNext && !retainRotation {
      if let owner = resourceSafety.audioOwner, MediaWorkerGate.shared.owns(owner) {
        if ownsAudioSession { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        MediaWorkerGate.shared.release(owner)
      }
      ownsAudioSession = false; resourceSafety.audioOwner = nil; resourceSafety.audioActive = false
      resourceSafety.engine = nil; resourceSafety.stream = nil
    }
    resourceSafety.session = nil
    if rotationState == .restarting {
      // External stop during restart: finish the rotation pipe and
      // release anything stop() retained; the restart loop sees phase
      // .none and leaves this stop's status untouched.
      rotationState = .none; rotationPreserved = nil
      cancelRotationCapture()
    }
    publishCaptionRefresh()
    sourceCaptionWarning = false
    status = finalMessage
    if rotating {
      if let rotationConfig, let rotationAuthorize, failure == nil,
        manualAudioStartAllowed, !interruptionNeedsManualStart, rotationAuthorize() {
        status = "连接到期 · 正在自动续接"
        restartAfterRotation(config: rotationConfig, authorize: rotationAuthorize)
      } else {
        rotationState = .none
        rotationPreserved = nil
        if rotationCapture != nil { cancelRotationCapture() }
        status = finalMessage + " · 自动续接已取消，请手动重新开始"
      }
    }
  }
}

private final class LiveViewLifetime: ObservableObject {
  var onRelease: (@MainActor () -> Void)?
  deinit { let action = onRelease; Task { @MainActor in action?() } }
}

@MainActor struct LiveView: View {
  // Embedded in the interpreter page: no own title/close button, the
  // parent page owns the realtime/continuous switch.
  var embedded = false
  @Binding var mode: InterpretationMode
  var onSelectMode: (InterpretationMode) -> Void = { _ in }
  init(embedded: Bool = false, mode: Binding<InterpretationMode> = .constant(.realtime),
       onSelectMode: @escaping (InterpretationMode) -> Void = { _ in }) {
    self.embedded = embedded; self._mode = mode; self.onSelectMode = onSelectMode
  }
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) var dismiss
  @Environment(\.scenePhase) var phase
  @StateObject private var live = LiveController()
  @StateObject private var lifetime = LiveViewLifetime()
  @State private var lastCaptionScroll = [Bool: TimeInterval]()
  @State private var pendingCaptionScroll = [Bool: UUID]()
  @StateObject private var speech = SpeechController()
  @StateObject private var appleTranslator = AppleFeatureTranslator()
  @AppStorage(LocalSpeechVAD.preferenceKey) private var professionalVAD = false
  // Shared with the main interpreter tab; legacy live-only keys migrate once.
  @AppStorage(LiveLanguageMigration.localKey) private var localID = "zh-CN"
  @AppStorage(LiveLanguageMigration.remoteKey) private var remoteID = "it-IT"
  @AppStorage(LiveRecognitionTier.preferenceKey) private var recognitionTier = LiveRecognitionTier.balanced.rawValue
  @AppStorage(LiveStreamPreference.key) private var streamTranslation = true
  @AppStorage(AutoTranslatePreference.live) private var interpreterAutoTranslate = true
  @State private var draftBaseline = ""
  @State private var draftComposing = false
  @State private var draftWarning = ""
  @State private var draftPreview: TextTranslationSnapshot?
  @State private var draftPreviewRoute: InterpreterRequestRoute?
  @State private var draftPreviewCredential: Data?
  @State private var detectedCaptionMismatch = false
  private var local: Language { Language.all.first { $0.id == localID } ?? Language.all[0] }
  private var remote: Language { Language.all.first { $0.id == remoteID } ?? Language.all[1] }
  @State private var preferredUp = true
  @State private var resultUp = true
  @State private var pendingAudioUp: Bool?
  @State private var pendingAudioAutomatic = false
  private var activeAudioUp: Bool { pendingAudioUp ?? resultUp }
  private var activeAudioAutomatic: Bool { pendingAudioUp != nil ? pendingAudioAutomatic : resultAutomatic }
  @State private var backend = LiveBackend.openAI
  @State private var selected: UUID?
  @State private var playback = false
  @State private var resultModel = ""
  @State private var resultFixedLanguage = false
  @State private var resultAutomatic = false
  @State private var resultID = UUID()
  @State private var resultDate = Date()
  // Finalized segments auto-save through the store-owned pending
  // outbox (R2-01); this queue only holds submissions the store
  // rejected at the hard bound, for a later manual save. R3-01:
  // it holds creation-stamped tokens (never bare entries) and is
  // hard-bounded by count and encoded bytes — past the bound new
  // records are refused explicitly instead of accumulating.
  @State private var pendingHistory = LivePendingHistoryQueue<LivePendingSubmission>(
    byteSize: { (try? JSONEncoder().encode($0.entry).count) ?? Int.max })
  @State private var historyDedup = LiveHistoryDedup()
  @State private var reverseAfterFinish: Bool?
  @State private var launching = false
  @State private var launchTask: Task<Void, Never>?
  @State private var launchID = UUID()
  @State private var confirmClose = false
  @State private var showConfig = false
  @State private var showHistory = false
  @State private var showOffline = false
  // This page's own text-translation engine choice (provider UUID),
  // restored into the store on entry like the other pages, so pages do
  // not drag each other's engine along. Empty follows the store.
  @AppStorage("livePageEngineV1") private var pageEngineID = ""
  @State private var error = ""
  @AppStorage("liveFlipRemote") private var flip = true
  @AppStorage("liveAutoReconnect") private var autoReconnect = false
  @AppStorage("liveNoiseReductionV098") private var noiseReduction = LiveNoiseReduction.farField.rawValue
  @AppStorage("liveFixedLanguageV0911") private var fixedLanguage = true
  @AppStorage("liveAutoPairV110") private var automaticPair = true
  @AppStorage("speechKeywordsV110") private var speechKeywords = ""
  @AppStorage("liveFixedNoiseV0911") private var fixedNoiseReduction = LiveNoiseReduction.off.rawValue
  @AppStorage("openAILiveModel") private var openAIModel = "gpt-realtime-translate"
  @AppStorage("geminiLiveModel") private var geminiModel = "gemini-4-live-translate"
  // Optional custom realtime endpoints; empty means the official default.
  @AppStorage("liveCustomEndpointOpenAI") private var openAIEndpoint = ""
  @AppStorage("liveCustomEndpointGemini") private var geminiEndpoint = ""
  @AppStorage("translationPrompt") private var custom = ""
  @AppStorage(TranslationPreferences.sceneKey) private var typedScene = "general"
  @AppStorage(TranslationPreferences.glossaryKey) private var typedGlossary = ""
  @AppStorage("fontSize") private var fontSize = 23.0
  // Text entry uses the ordinary translation provider, not the audio websocket.
  @State private var typedMode = false
  @State private var typedUp = true
  @State private var typedSource = ""
  @State private var typedTarget = ""
  @State private var draft = ""
  @State private var editing: Side?
  @State private var typingTask: Task<Void, Never>?
  @State private var typingID = UUID()
  @State private var typingBusy = false
  private enum Side: Equatable { case local, remote }

  private var sessionFixedLanguage: Bool { embedded || fixedLanguage }
  private var sessionAutomaticPair: Bool {
    LiveSessionPolicy.usesAutomaticPair(embedded: embedded, fixedLanguage: fixedLanguage, automaticPair: automaticPair)
  }
  private var sessionState: LiveSessionState {
    LiveSessionPolicy.state(launching: launching, active: live.active, ready: live.ready,
      finishing: live.finishing, hasError: !error.isEmpty)
  }
  private var effectiveBackend: LiveBackend { sessionFixedLanguage ? .openAI : backend }
  var candidates: [Provider] {
    store.providers.filter { effectiveBackend.acceptsCredentialProvider($0) }
  }
  var model: String { sessionFixedLanguage ? LockedTranscriptionProtocol.model : (backend == .openAI ? openAIModel : geminiModel) }
  private var canStart: Bool {
    candidates.contains(where: { $0.id == selected }) && !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
  private var activeOrLaunching: Bool { live.active || launching }
  private var currentUp: Bool { typedMode ? typedUp : (activeOrLaunching || !live.visibleSource.isEmpty || !live.visibleTarget.isEmpty ? resultUp : preferredUp) }
  private var unsaved: Bool { store.keepHistory && (store.livePendingCount > 0 || !pendingHistory.isEmpty) }
  @State private var historySaving = false
  private var canSave: Bool { store.keepHistory && (store.livePendingCount > 0 || !pendingHistory.isEmpty) && !historySaving }
  private var displaySource: String { typedMode ? typedSource : live.visibleSource }
  private var displayTarget: String { typedMode ? typedTarget : live.visibleTarget }
  private func language(_ localSide: Bool) -> Language { localSide ? local : remote }
  private func from(_ up: Bool) -> Language { language(up) }
  private func to(_ up: Bool) -> Language { language(!up) }
  private func selectProvider() {
    selected = candidates.first(where: { $0.id == store.current.id })?.id ?? candidates.first?.id
  }
  private func endpointInvalid(_ raw: String, engine: LiveBackend) -> Bool {
    !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && LiveBackend.validatedCustomEndpoint(raw, engine: engine) == nil
  }
  // Manual save re-offers locally held overflow submissions to
  // the store outbox with their original creation epoch (R3-01),
  // then forces a flush with a fresh retry budget. Submissions
  // leave the local queue only after the store accepts them
  // (durable or volatile); rejections stay visible, never silent.
  private func saveVoiceHistory() {
    guard canSave else { return }
    historySaving = true
    Task { @MainActor [weak store, pendingState = $pendingHistory, savingState = $historySaving] in
      defer { savingState.wrappedValue = false }
      guard let store else { return }
      for submission in pendingState.wrappedValue.entries {
        let outcome = await store.enqueueLivePending(submission)
        // Accepted and permanently stale (fenced) tokens leave
        // the queue; capacity rejections stay for the next retry.
        if !outcome.rejectedIDs.contains(submission.id) || outcome.staleIDs.contains(submission.id) {
          pendingState.wrappedValue.remove(ids: [submission.id])
        }
      }
      await store.retryLivePending()
    }
  }
  private func flushPendingHistory() {
    guard store.keepHistory else { return }
    store.kickLivePendingFlush(force: false)
  }
  // Exit paths rely on the store-owned outbox: accepted entries are
  // already durable or volatile-held by the store, so dismissing
  // this view cannot strand them. Local overflow is offered once
  // more in case space freed up meanwhile.
  private func handoffPendingHistoryOnExit() {
    flushPendingHistory()
    let overflow = pendingHistory.entries
    guard !overflow.isEmpty else { return }
    Task { @MainActor [weak store, pendingState = $pendingHistory] in
      guard let store else { return }
      for submission in overflow {
        let outcome = await store.enqueueLivePending(submission)
        if !outcome.rejectedIDs.contains(submission.id) || outcome.staleIDs.contains(submission.id) {
          pendingState.wrappedValue.remove(ids: [submission.id])
        }
      }
    }
  }
  private func startSession(up: Bool, earlyHandoff: Bool = false) {
    var scheduled = false
    defer { if earlyHandoff && !scheduled { live.cancelQueuedCapture() } }
    guard !historySaving, !activeOrLaunching, !typingBusy, editing == nil, phase == .active else { return }
    guard live.manualAudioStartAllowed else { error = "系统音频暂不可用，请恢复后重试。"; return }
    guard canStart, let p = candidates.first(where: { $0.id == selected }) else {
      showConfig = true; return
    }
    guard let key = KeyStore.availableKey(p) else { error = "无法安全读取实时服务密钥，请检查钥匙串及配置恢复状态。"; return }
    let selectedBackend = effectiveBackend, selectedModel = model, useFixedLanguage = sessionFixedLanguage
    let useAutomatic = sessionAutomaticPair
    let selectedPlayback = !useFixedLanguage && playback
    let prompt = custom, reconnect = !useFixedLanguage && autoReconnect
    let textProvider = store.current
    guard let textKey = useFixedLanguage ? (textProvider.isAppleFoundationModels ? "" : KeyStore.availableKey(textProvider)) : Optional("") else {
      error = "无法安全读取文字翻译服务密钥，请检查钥匙串及配置恢复状态。"; return
    }
    let sourceLanguage = from(up), targetLanguage = to(up)
    let authorize: @MainActor () -> Bool = { [weak store] in
      guard let store, store.configurationWritable,
        let current = store.providers.first(where: { $0.id == p.id }),
        LiveCredentialAuthorization.permits(expected: p, key: key, current: current,
          currentKey: KeyStore.availableKey(current), configurationAvailable: true) else { return false }
      if useFixedLanguage {
        return LiveCredentialAuthorization.permits(expected: textProvider, key: textKey,
          current: store.current, currentKey: KeyStore.availableKey(store.current),
          configurationAvailable: store.configurationWritable)
      }
      return true
    }
    let selectedNoiseReduction = useFixedLanguage
      ? (LiveNoiseReduction(rawValue: fixedNoiseReduction) ?? .off)
      : (LiveNoiseReduction(rawValue: noiseReduction) ?? .farField)
    // Custom endpoints apply to the native realtime mode only; the locked
    // transcription path always uses the official OpenAI endpoint.
    let selectedEndpoint = useFixedLanguage ? "" : (selectedBackend == .openAI ? openAIEndpoint : geminiEndpoint)
    // Validate both services before replacing the old transcript or direction labels.
    do {
      if useFixedLanguage {
        if useAutomatic { _ = try LockedTranscriptionProtocol.pairCode(sourceLanguage.id, targetLanguage.id) }
        else { _ = try LockedTranscriptionProtocol.code(sourceLanguage.id) }
        _ = try LockedTranscriptionProtocol.request(key: key)
        guard TranslationAPI.canAuthenticate(textProvider, key: textKey), textProvider.textModelIssue == nil,
          !textProvider.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
          throw AppError(message: "请先在主页面配置普通文字翻译服务与模型，指定语种模式需要它翻译最终原文。")
        }
      } else {
        try selectedBackend.validateTarget(locale: targetLanguage.id, model: selectedModel)
        _ = try selectedBackend.request(model: selectedModel, key: key, customEndpoint: selectedEndpoint)
      }
    } catch { self.error = error.localizedDescription; return }
    launching = true; scheduled = true
    let id = UUID(); launchID = id
    launchTask = Task { @MainActor in
      defer { if launchID == id { launching = false; launchTask = nil } }
      guard !Task.isCancelled, launchID == id, phase == .active, live.manualAudioStartAllowed,
        !earlyHandoff || live.mayStartNext else { if earlyHandoff && launchID == id { live.cancelQueuedCapture() }; return }
      guard authorize() else {
        if earlyHandoff { live.cancelQueuedCapture() }
        error = "实时服务配置或密钥已变化或不可用，请手动重新开始。"; return
      }
      if earlyHandoff && !live.validateQueuedCapture(backend: selectedBackend, model: selectedModel, key: key,
        from: sourceLanguage, to: targetLanguage, playback: selectedPlayback, custom: prompt, noiseReduction: selectedNoiseReduction,
        customEndpoint: selectedEndpoint,
        provider: useFixedLanguage ? textProvider : nil, translationKey: textKey, automatic: useAutomatic) {
        error = "反向暂存已失效，请重新开始。"; return
      }
      speech.stopPlayback()
      pendingAudioUp = up; pendingAudioAutomatic = useAutomatic
      launching = false
      await live.start(backend: selectedBackend, model: selectedModel, key: key,
        from: sourceLanguage, to: targetLanguage, playback: selectedPlayback, custom: prompt, autoReconnect: reconnect,
        noiseReduction: selectedNoiseReduction, lockedTranslationProvider: useFixedLanguage ? textProvider : nil,
        translationKey: textKey, automaticDirection: useAutomatic, earlyHandoff: earlyHandoff,
        recognitionTier: LiveRecognitionTier(rawValue: recognitionTier) ?? .balanced,
        customEndpoint: selectedEndpoint,
        onCaptionStart: { [idState = $resultID, dateState = $resultDate, preferredState = $preferredUp, directionState = $resultUp,
          fixedState = $resultFixedLanguage, automaticState = $resultAutomatic, modelState = $resultModel,
          typedState = $typedMode, pendingState = $pendingAudioUp, dedupState = $historyDedup] in
          idState.wrappedValue = UUID(); dateState.wrappedValue = Date()
          dedupState.wrappedValue = LiveHistoryDedup()
          preferredState.wrappedValue = up; directionState.wrappedValue = up
          fixedState.wrappedValue = useFixedLanguage; automaticState.wrappedValue = useAutomatic
          modelState.wrappedValue = useFixedLanguage ? "\(selectedModel) → \(textProvider.model)" : selectedModel
          typedState.wrappedValue = false; pendingState.wrappedValue = nil
        }, authorize: authorize)
      if !live.active { pendingAudioUp = nil }
    }
  }
  private var canChangeLanguages: Bool {
    !activeOrLaunching && !typingBusy && editing == nil && reverseAfterFinish == nil
  }
  private func swapLanguages() {
    guard canChangeLanguages else { return }
    speech.stopPlayback()
    let old = localID; localID = remoteID; remoteID = old
    // The transcript stays attached to its original language; only its physical side changes.
    preferredUp.toggle(); resultUp.toggle(); typedUp.toggle()
  }
  private func changeLanguage(_ lang: Language, localSide: Bool) {
    guard canChangeLanguages, lang.id != language(localSide).id, lang.id != language(!localSide).id else { return }
    // Finalized segments carry their language pair; unconfirmed ones
    // stay queued across the switch and keep retrying.
    flushPendingHistory()
    clearScreen()
    if localSide { localID = lang.id } else { remoteID = lang.id }
  }
  private func languagePicker(localSide: Bool) -> some View {
    Menu {
      ForEach(Language.all.filter { $0.id != language(!localSide).id }) { lang in
        Button { changeLanguage(lang, localSide: localSide) } label: {
          if lang.id == language(localSide).id { Label(lang.name, systemImage: "checkmark") }
          else { Text(lang.name) }
        }
      }
    } label: {
      HStack(spacing: 4) { Text(language(localSide).name).font(.headline); Image(systemName: "chevron.down").font(.caption) }
        .padding(.vertical, 10).contentShape(Rectangle())
    }.disabled(!canChangeLanguages).accessibilityLabel("选择\(language(localSide).name)一侧的语言")
  }
  private func draftSnapshot(up: Bool) -> TextTranslationSnapshot {
    .init(input: draft, sourceID: from(up).id, targetID: to(up).id)
  }
  private func mic(_ localSide: Bool) {
    if editing != nil {
      if editing == (localSide ? .local : .remote) { sendDraft(up: localSide) }
      return
    }
    guard !typingBusy else { return }
    if embedded {
      // One microphone owns the whole bidirectional session. State policy
      // makes connecting/stopping taps safe: no second capture or socket.
      switch LiveSessionPolicy.tapAction(sessionState) {
      case .start: error = ""; reverseAfterFinish = nil; startSession(up: true)
      case .stop: reverseAfterFinish = nil; live.finish()
      case .ignore: break
      }
      return
    }
    guard !launching else { return }
    if live.active && !live.ready && pendingAudioUp != nil {
      reverseAfterFinish = nil; live.finish(); return
    }
    if (live.active && activeAudioAutomatic) || (!live.active && fixedLanguage && automaticPair) {
      reverseAfterFinish = nil
      if live.active { if !live.finishing { live.finish() } }
      else { startSession(up: true) }
      return
    }
    switch LiveMicPolicy.action(active: live.active, finishing: live.finishing, current: resultUp,
      pending: reverseAfterFinish, tapped: localSide) {
    case .start(let side):
      reverseAfterFinish = nil
      startSession(up: side)
    case .finish: live.finish()
    case .queue(let side):
      if !sessionFixedLanguage {
        do { try effectiveBackend.validateTarget(locale: to(side).id, model: model) }
        catch { self.error = error.localizedDescription; return }
      }
      reverseAfterFinish = side
      if side != resultUp { live.queueReverseCapture() }
      else { live.cancelQueuedCapture(); live.finish() }
    case .cancelQueue: reverseAfterFinish = nil; live.cancelQueuedCapture()
    }
  }
  private func beginEditing(_ localSide: Bool) {
    guard !historySaving else { return }
    guard !activeOrLaunching, !typingBusy, editing == nil else { return }
    speech.stopPlayback()
    draft = resultAutomatic && !typedMode ? live.automaticCaption(first: localSide == resultUp) : (LiveScreenRouting.isSource(localSide: localSide, localToRemote: currentUp) ? displaySource : displayTarget)
    draftBaseline = draft; draftComposing = false; draftWarning = ""; draftPreview = nil
    editing = localSide ? .local : .remote
  }
  private func cancelEditing() {
    if typingBusy { cancelTextRequest() }
    editing = nil
    draft = ""; draftBaseline = ""; draftComposing = false; draftWarning = ""; draftPreview = nil
  }
  private func cancelTextRequest() {
    typingID = UUID()
    typingTask?.cancel()
    typingTask = nil
    typingBusy = false
  }
  private func changeDraft(_ text: String, composing: Bool, up: Bool) {
    guard editing == (up ? .local : .remote), text != draft || composing != draftComposing else { return }
    if typingBusy { cancelTextRequest() }
    if text != draft {
      draftPreview = nil; draftBaseline = ""; typedMode = true; typedUp = up; preferredUp = up
      typedSource = text; typedTarget = ""
    }
    draft = text; draftComposing = composing
    draftWarning = !composing && TextDirection.likelyMismatch(text, expected: from(up).id)
      ? "文字语言可能不符，已暂停自动翻译；可手动发送。" : ""
  }
  private var typedRoute: InterpreterRequestRoute {
    .init(provider: store.current, localID: local.id, remoteID: remote.id,
      offline: false, configurationAvailable: store.configurationWritable,
      cloudSettings: .init(prompt: custom, style: "", scene: typedScene, glossary: typedGlossary,
        credentialRevision: store.credentialRevision))
  }
  private func autoKey(up: Bool) -> DraftAutoKey {
    .init(snapshot: draftSnapshot(up: up), enabled: interpreterAutoTranslate,
      active: phase == .active && !showConfig && !showHistory && !showOffline && !confirmClose && typedRoute.configurationAvailable,
      composing: draftComposing, route: typedRoute)
  }
  private func sendDraft(up: Bool, automatic: Bool = false) {
    let captured = draftSnapshot(up: up)
    let text = captured.input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, !activeOrLaunching, !typingBusy, !draftComposing,
      editing == (up ? .local : .remote) else { return }
    let route = typedRoute
    guard route.permits(current: typedRoute), phase == .active, !showConfig, !showHistory, !showOffline, !confirmClose else { return }
    if automatic {
      guard InterpreterDraftPolicy.shouldSubmit(captured, current: draftSnapshot(up: up), baseline: draftBaseline,
        enabled: interpreterAutoTranslate, active: autoKey(up: up).active, busy: typingBusy,
        composing: draftComposing, mismatch: !draftWarning.isEmpty) else { return }
    } else if draftPreview == captured && draftPreviewRoute == route &&
      (store.current.isAppleFoundationModels || KeyStore.matchesFingerprint(draftPreviewCredential, provider: store.current)) {
      cancelEditing()
      if store.autoSpeak { speech.speak(typedTarget, locale: to(up).id) }
      return
    }
    let p = store.current
    if let issue = p.textModelIssue { error = issue; return }
    guard !p.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      error = "请先在主页面配置普通文字翻译模型。"; return
    }
    let sourceLanguage = from(up), targetLanguage = to(up), prompt = route.cloudSettings?.prompt ?? ""
    if automatic { draftBaseline = captured.input }
    else { cancelEditing() }
    preferredUp = up
    typedUp = up
    typedMode = true
    typedSource = text
    typedTarget = ""
    typingBusy = true
    let id = UUID(); typingID = id
    typingTask = Task { @MainActor in
      defer { if typingID == id { typingBusy = false; typingTask = nil } }
      guard typingID == id, !Task.isCancelled, phase == .active, route.permits(current: typedRoute) else { return }
      do {
        // Apple AI model not ready: automatically downgrade to Apple
        // offline; never touch the Keychain for Apple AI.
        let key = p.isAppleFoundationModels ? "" : try KeyStore.requireAvailableKey(p)
        let result: String
        if p.appleAIUnavailable {
          result = try await appleTranslator.translate(text, from: sourceLanguage.id, to: targetLanguage.id)
        } else {
          result = try await TranslationAPI(provider: p, key: key).translate(
          text, from: sourceLanguage.english, to: targetLanguage.english, custom: prompt,
          preferenceSnapshot: route.cloudSettings?.preferences, authorizePart: {
            typingID == id && !Task.isCancelled && phase != .background && route.permits(current: typedRoute) &&
              (!automatic || (editing == (up ? .local : .remote) && !draftComposing && draftSnapshot(up: up) == captured)) && (p.isAppleFoundationModels || KeyStore.matches(key, provider: p))
          })
        }
        guard typingID == id, !Task.isCancelled, route.permits(current: typedRoute),
          !automatic || (editing == (up ? .local : .remote) && !draftComposing && draftSnapshot(up: up) == captured) else { return }
        guard p.isAppleFoundationModels || KeyStore.matches(key, provider: p) else { throw AppError(message: "密钥已变化或无法读取，旧译文未采用。") }
        typedTarget = result
        if automatic { draftPreview = captured; draftPreviewRoute = route; draftPreviewCredential = KeyStore.fingerprint(key); draftBaseline = captured.input }
        store.record(.init(original: text, translated: result, from: sourceLanguage.name,
          to: targetLanguage.name, model: p.model, kind: .live))
        if !automatic && store.autoSpeak && phase == .active { speech.speak(result, locale: targetLanguage.id) }
      } catch {
        guard typingID == id, !Task.isCancelled, route.permits(current: typedRoute) else { return }
        self.error = error.localizedDescription
      }
    }
  }
  private func clearScreen() {
    guard !historySaving else { return }
    if editing != nil { cancelEditing() }
    draftBaseline = ""; draftPreview = nil; draftComposing = false; draftWarning = ""; detectedCaptionMismatch = false
    reverseAfterFinish = nil
    // Clearing the screen never cancels a launch or the live connection.
    cancelTextRequest()
    speech.stopPlayback()
    live.clearScreen()
    typedSource = ""
    typedTarget = ""
    typedMode = false
  }
  private func cancelAudioLaunch() {
    reverseAfterFinish = nil
    launchID = UUID()
    launchTask?.cancel(); launchTask = nil; launching = false
  }
  private func stopAll() {
    cancelAudioLaunch()
    cancelTextRequest()
    speech.stopPlayback()
    live.stopByUser()
    handoffPendingHistoryOnExit()
  }
  // Small plain icon buttons pinned to each panel's bottom-left:
  // keyboard / speak / copy / favorite (plus a small send while typing).
  private func smallControl(_ icon: String, _ label: String,
    disabled: Bool = false, tint: Color = .indigo, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 17, weight: .medium))
        .frame(width: 30, height: 30).contentShape(Rectangle())
    }.buttonStyle(.plain).foregroundStyle(tint).disabled(disabled).accessibilityLabel(label)
  }
  // The text shown on one side, for copy/speak/favorite. While typing,
  // the edited side reads the draft; the other side keeps its caption.
  private func sideText(_ localSide: Bool) -> String {
    if editing == (localSide ? .local : .remote) { return draft }
    let autoDisplay = resultAutomatic && !typedMode
    if autoDisplay { return live.automaticCaption(first: localSide == resultUp) }
    return LiveScreenRouting.isSource(localSide: localSide, localToRemote: currentUp) ? displaySource : displayTarget
  }
  private func favoriteEntry(localSide: Bool) -> Entry? {
    let mine = sideText(localSide), other = sideText(!localSide)
    guard !mine.isEmpty, !other.isEmpty else { return nil }
    // Either orientation counts, so both panels show the same star.
    return store.history.first {
      $0.kind == .live && (($0.original == mine && $0.translated == other)
        || ($0.original == other && $0.translated == mine))
    }
  }
  private func toggleFavorite(localSide: Bool) {
    let mine = sideText(localSide), other = sideText(!localSide)
    guard !mine.isEmpty, !other.isEmpty else { return }
    if let entry = favoriteEntry(localSide: localSide) { store.toggleEntry(entry.id); return }
    // No history row yet (e.g. history was off): save a starred record
    // so the favorite is real, not just a filled icon.
    store.record(.init(original: mine, translated: other,
      from: language(localSide).name, to: language(!localSide).name,
      model: resultModel.isEmpty ? store.current.model : resultModel, starred: true, kind: .live))
  }
  private func applyPageEngine() {
    guard !activeOrLaunching, !typingBusy, editing == nil,
      let id = UUID(uuidString: pageEngineID),
      store.providers.contains(where: { $0.id == id }) else { return }
    if store.active != id { store.active = id }
  }
  private func selectPageProvider(_ provider: Provider) {
    pageEngineID = provider.id.uuidString
    store.active = provider.id
  }
  private func selectPageModel(_ provider: Provider, model: String) {
    var updated = provider; updated.model = model
    pageEngineID = provider.id.uuidString
    store.update(updated, activate: true)
  }
  private func scrollCaption(_ proxy: ScrollViewProxy, side: Bool, force: Bool = false) {
    let now = ProcessInfo.processInfo.systemUptime
    if force || now - (lastCaptionScroll[side] ?? -.infinity) >= 0.15 {
      lastCaptionScroll[side] = now
      pendingCaptionScroll.removeValue(forKey: side)
      proxy.scrollTo("captionEnd", anchor: .bottom)
    } else if pendingCaptionScroll[side] == nil { pendingCaptionScroll[side] = UUID() }
  }
  private func panel(localSide: Bool) -> some View {
    let lang = language(localSide)
    let isSource = LiveScreenRouting.isSource(localSide: localSide, localToRemote: currentUp)
    let autoDisplay = resultAutomatic && !typedMode
    let text = sideText(localSide)
    let isEditing = editing == (localSide ? .local : .remote)
    let isRecording = live.active && live.ready && !live.finishing && (activeAudioAutomatic || activeAudioUp == localSide)
    let isConnecting = live.active && !live.ready && !live.finishing && (activeAudioAutomatic || activeAudioUp == localSide)
    let isQueued = reverseAfterFinish == localSide
    let isFinishing = live.active && live.finishing && (activeAudioAutomatic || activeAudioUp == localSide)
    let micTitle = isQueued ? "取消切换" : (isConnecting ? "连接中·取消" : (isRecording ? "停止" : (isFinishing ? "再次说话" : "说话")))
    let visibleMicTitle = lang.id.hasPrefix("it") ? (isQueued ? "Annulla" : (isConnecting ? "Connetto" : (isRecording ? "Stop" : (isFinishing ? "Riparla" : "Parla")))) : micTitle
    let micIcon = isQueued ? "xmark" : (isRecording || isConnecting ? "stop.fill" : "mic.fill")
    let isOtherSideEditing = editing != nil && !isEditing
    // Embedded realtime has one microphone, centered in the lower
    // (local) panel, owning the whole bidirectional automatic session.
    // Typing hides the big microphone: return key or the small send
    // button submits, swipe down from the panel top cancels.
    let micVisible = editing == nil && (!embedded || localSide)
    let favorite = !activeOrLaunching && favoriteEntry(localSide: localSide)?.starred == true
    return VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 4) {
        Text(lang.name).font(.headline)
        Text(isEditing ? (lang.id.hasPrefix("it") ? "Testo" : "输入") : (autoDisplay ? (lang.id.hasPrefix("it") ? "Sottotitoli" : "双向字幕") : (lang.id.hasPrefix("it") ? (isSource ? "Originale" : "Traduzione") : (isSource ? "原文" : "译文"))))
          .font(.caption).foregroundStyle(.secondary)
        Spacer(minLength: 0)
      }
      if isEditing {
        // Inline editor in this panel, like the home page: return sends
        // (marked/pinyin composing text keeps the system confirm and
        // never submits), auto-translate pauses while composing.
        InterpreterInput(value: draft, fontSize: fontSize, label: "输入\(lang.name)文字",
          onSubmit: { sendDraft(up: localSide) }) { text, composing in
          changeDraft(text, composing: composing, up: localSide)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
          .modifier(InterpreterAutoSubmit(key: autoKey(up: localSide)) { key in
            guard key == autoKey(up: localSide) else { return }
            sendDraft(up: localSide, automatic: true)
          })
        if typingBusy { ProgressView("正在翻译…").font(.caption2) }
        if !draftWarning.isEmpty { Text(draftWarning).font(.caption2).foregroundStyle(.orange) }
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            VStack(alignment: .leading, spacing: 0) {
              if text.isEmpty && !activeOrLaunching && !typingBusy && editing == nil {
                Button { beginEditing(localSide) } label: {
                  Text(lang.id.hasPrefix("it") ? "Tocca per scrivere" : (localSide ? "点击输入文字，或使用下方麦克风" : "点击输入文字"))
                    .font(.system(size: CGFloat(fontSize))).foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain)
              } else {
                // After a translation, tapping the text re-opens the
                // inline editor on this side.
                Text(text.isEmpty ? (lang.id.hasPrefix("it") ? (isSource ? "In attesa della trascrizione…" : "La traduzione apparirà qui") : (isSource ? "等待原文字幕…" : "译文将显示在这里")) : text)
                  .font(.system(size: CGFloat(fontSize)))
                  .foregroundStyle(text.isEmpty ? Color.secondary : Color.primary)
                  .textSelection(.enabled)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .contentShape(Rectangle())
                  .onTapGesture { beginEditing(localSide) }
              }
              if isSource && live.active && !live.provisionalSource.isEmpty && !typedMode {
                Text(lang.id.hasPrefix("it") ? "Trascrizione provvisoria" : "正在识别 · 临时原文（未确认）").font(.caption2).foregroundStyle(.secondary).padding(.top, 6)
                Text(live.provisionalSource)
                  .font(.system(size: CGFloat(fontSize))).foregroundStyle(.secondary)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
              if !isSource && live.active && !live.provisionalTarget.isEmpty && !typedMode {
                Text(lang.id.hasPrefix("it") ? "Traduzione provvisoria" : "正在翻译 · 未确认译文").font(.caption2).foregroundStyle(.secondary)
                Text(live.provisionalTarget).font(.system(size: CGFloat(fontSize))).foregroundStyle(.secondary)
              }
              Color.clear.frame(height: 1).id("captionEnd")
            }
          }.scrollDismissesKeyboard(.interactively)
          .onChange(of: text) { _, _ in
            if live.active { scrollCaption(proxy, side: localSide) }
          }.onChange(of: live.provisionalSource) { _, _ in
            if live.active && isSource { scrollCaption(proxy, side: localSide) }
          }.onChange(of: live.provisionalTarget) { _, _ in
            if live.active && !isSource { scrollCaption(proxy, side: localSide) }
          }.onChange(of: live.active) { _, active in
            if !active { pendingCaptionScroll.removeValue(forKey: localSide); proxy.scrollTo("captionEnd", anchor: .bottom) }
          }
          .task(id: pendingCaptionScroll[localSide]) {
            guard let token = pendingCaptionScroll[localSide], live.active else { return }
            do { try await Task.sleep(nanoseconds: 150_000_000) } catch { return }
            guard !Task.isCancelled, live.active, pendingCaptionScroll[localSide] == token else { return }
            scrollCaption(proxy, side: localSide, force: true)
          }
          .onDisappear { pendingCaptionScroll.removeValue(forKey: localSide); lastCaptionScroll.removeValue(forKey: localSide) }
        }
      }
      Spacer(minLength: 0)
      ZStack {
        HStack(spacing: 2) {
          smallControl("keyboard", isEditing ? "取消输入" : "输入\(lang.name)文字",
            disabled: activeOrLaunching || typingBusy || isOtherSideEditing || (isEditing && draftComposing)) {
            if isEditing { cancelEditing() } else { beginEditing(localSide) }
          }
          smallControl("speaker.wave.2", "朗读\(lang.name)字幕",
            disabled: text.isEmpty || activeOrLaunching || typingBusy || isOtherSideEditing) {
            speech.error = ""
            speech.speak(text, locale: lang.id)
          }
          smallControl("doc.on.doc", "复制\(lang.name)字幕",
            disabled: text.isEmpty || isOtherSideEditing) {
            UIPasteboard.general.string = text
          }
          smallControl(favorite ? "star.fill" : "star", favorite ? "取消收藏" : "收藏",
            disabled: text.isEmpty || sideText(!localSide).isEmpty || activeOrLaunching || typingBusy || editing != nil,
            tint: favorite ? .orange : .indigo) {
            toggleFavorite(localSide: localSide)
          }
          if isEditing {
            smallControl("paperplane.fill", "发送翻译",
              disabled: typingBusy || draftComposing || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
              sendDraft(up: localSide)
            }
          }
          Spacer(minLength: 0)
        }
        if micVisible {
          MicrophoneControlButton(icon: micIcon, title: visibleMicTitle,
            label: "\(lang.name) · \(visibleMicTitle)",
            active: isRecording, warning: isQueued || isConnecting,
            disabled: typingBusy || (embedded && sessionState == .stopping)) {
            mic(localSide)
          }
        }
      }.frame(minHeight: micVisible ? 72 : 36)
      if isEditing {
        HStack(spacing: 12) {
          Button("取消") { cancelEditing() }.font(.headline)
            .frame(maxWidth: .infinity, minHeight: 52).background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
          Button { sendDraft(up: localSide) } label: { Label("发送", systemImage: "paperplane.fill").font(.headline) }
            .frame(maxWidth: .infinity, minHeight: 52).background(Color.indigo, in: RoundedRectangle(cornerRadius: 14)).foregroundStyle(.white)
            .disabled(typingBusy || draftComposing || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }.padding(12)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 22))
      .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Color.secondary.opacity(0.13)))
      .rotationEffect(.degrees(!localSide && flip && !isEditing ? 180 : 0))
      // Swipe down from the top of the editing panel cancels typing
      // (no big cancel button); composing text is never discarded.
      .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
        guard isEditing, value.startLocation.y < 64, value.translation.height > 56,
          abs(value.translation.width) < value.translation.height, !draftComposing else { return }
        cancelEditing()
      })
  }
  private var configuration: some View {
    NavigationStack {
      Form {
        Section("实时接口") {
          LabeledContent("本页文字翻译引擎", value: "\(store.current.name) · \(store.current.model.isEmpty ? "未配置模型" : store.current.model)")
          Text("引擎与模型在齿轮菜单里切换；这里只放高级项。").font(.caption).foregroundStyle(.secondary)
          if embedded { Text("实时同传固定使用自动双向识别：中文自动译意大利语，意大利语自动译中文，无需手动切换方向。").font(.caption).foregroundStyle(.secondary) }
          Picker("语音模式", selection: $fixedLanguage) {
            Text("指定语种 · 原文优先（推荐）").tag(true)
            Text("旧版实时音频翻译（自动识别）").tag(false)
          }
          if !fixedLanguage {
            Picker("服务", selection: $backend) { ForEach(LiveBackend.allCases) { Text($0.rawValue).tag($0) } }
          }
          if candidates.isEmpty {
            Text("未配置 OpenAI：实时转写固定使用 OpenAI，请先在设置里添加 OpenAI 服务商与 API Key。文字翻译仍用当前引擎 \(store.current.name)。")
              .font(.caption).foregroundStyle(.orange)
          } else {
            Picker("语音 API 密钥来源（OpenAI）", selection: Binding(
              get: { selected ?? candidates.first?.id },
              set: { if let value = $0 { selected = value } })) {
              ForEach(candidates) { p in Text(p.name).tag(Optional(p.id)) }
            }
            Text("实时转写固定使用 OpenAI 密钥；译文由当前文字引擎 \(store.current.name) 生成。")
              .font(.caption).foregroundStyle(.secondary)
          }
          if fixedLanguage {
            Toggle("自动双向识别（实验）", isOn: $automaticPair)
            Text("开启后按一次麦克风即可连续收听两种已选语言；方向不明的短句会按脚本与上一句方向兜底翻译并标记低置信，不会整段丢弃。关闭可恢复原来的手动指定方向。") .font(.caption).foregroundStyle(.secondary)
            Picker("识别精度", selection: $recognitionTier) {
              ForEach(LiveRecognitionTier.allCases) { Text($0.label).tag($0.rawValue) }
            }
            Text((LiveRecognitionTier(rawValue: recognitionTier) ?? .balanced).explanation + "下次连接生效。") .font(.caption).foregroundStyle(.secondary)
            Toggle("流式翻译预览", isOn: $streamTranslation)
            Text("开启后边说边显示临时原文与译文预览（自动双向同样生效）；关闭后只显示定稿字幕。下次连接生效。") .font(.caption).foregroundStyle(.secondary)
            TextField("语音常用词（每行一个）", text: $speechKeywords, axis: .vertical).lineLimit(2...5)
            Text("最多50个词、每词80字符；下次连接生效。语音关键词会发送至转写服务商。") .font(.caption).foregroundStyle(.secondary)
            Toggle("WebRTC 专业 VAD（实验）", isOn: $professionalVAD)
            Text("本地检测自然停顿，不删除采集音频；不可用时使用自适应能量检测。下次连接生效。") .font(.caption).foregroundStyle(.secondary)
            LabeledContent("转写模型", value: LockedTranscriptionProtocol.model)
            LabeledContent("文字翻译模型", value: store.current.model)
            Picker("服务端降噪", selection: $fixedNoiseReduction) {
              ForEach(LiveNoiseReduction.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
            }
            Text("默认关闭降噪，减少较小声音被抑制。翻译根据每段最终原文生成；录音期间不播放译音以免回声。")
              .font(.footnote).foregroundStyle(.secondary)
          } else {
            TextField("实时模型 ID", text: backend == .openAI ? $openAIModel : $geminiModel)
              .textInputAutocapitalization(.never).autocorrectionDisabled()
            if backend == .gemini && LiveBackend.isLegacyPreviewLiveModel(geminiModel) {
              Text("当前保存的是旧预览版实时模型，可能已下线或行为变化；应用不会自动改写您的选择。如连接失败，建议切换到推荐模型。")
                .font(.caption).foregroundStyle(.orange)
              Button("切换到 \(LiveBackend.recommendedGeminiLiveModel)") {
                geminiModel = LiveBackend.recommendedGeminiLiveModel
              }
            }
            TextField("OpenAI 自定义接口地址（可选）", text: $openAIEndpoint)
              .textInputAutocapitalization(.never).autocorrectionDisabled()
            if endpointInvalid(openAIEndpoint, engine: .openAI) {
              Text("OpenAI 地址无效：须以 wss:// 开头（本机调试可用 ws://localhost），且不能包含账号或密码；留空使用官方地址。")
                .font(.caption).foregroundStyle(.red)
            }
            TextField("Gemini 自定义接口地址（可选）", text: $geminiEndpoint)
              .textInputAutocapitalization(.never).autocorrectionDisabled()
            if endpointInvalid(geminiEndpoint, engine: .gemini) {
              Text("Gemini 地址无效：须以 wss:// 开头（本机调试可用 ws://localhost），且不能包含账号或密码；留空使用官方地址。")
                .font(.caption).foregroundStyle(.red)
            }
            Button("恢复官方地址") { openAIEndpoint = ""; geminiEndpoint = "" }
            Text("自定义地址仅用于旧版实时音频翻译模式；API Key 仍按官方方式通过请求头发送，请只填写可信的服务地址。")
              .font(.caption).foregroundStyle(.secondary)
            if backend == .openAI {
              Picker("麦克风降噪", selection: $noiseReduction) {
                ForEach(LiveNoiseReduction.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
              }
            }
            Toggle("播放实时译音（需耳机）", isOn: $playback)
            if playback {
              Text("有线耳机或蓝牙通话耳机且系统回声消除可用时，手动反向切换可提前收音；其他路由仍按顺序切换。回声可能残留，请核对字幕。")
                .font(.footnote).foregroundStyle(.secondary)
            }
            Toggle("网络中断或服务结束预告自动重连（最多2次）", isOn: $autoReconnect)
          }
        }
        Section("说明") {
          if fixedLanguage {
            Text("实时转写使用官方 OpenAI 接口，自动双向模式传入两种预期语言，手动模式只传入当前说话方的一种语言。最终原文发送至主页面配置的文字翻译服务：\(store.current.name)。两项服务均可能收费。语言设置是模型约束提示，不能保证绝对正确；方向不明的短句会兜底翻译并标记低置信，疑似错语种的强信号片段会保留原文并标记待核对；无原文的片段也不翻译。")
            Text("优先按自然停顿分段（最长约12秒，速度优先约8秒），原文和译文编号对应；翻译使用上一段已确认的简短上下文，但不会自动补写原文。静音时保持监听，确认语音后上传（保留开口前约0.4秒音频）。单段翻译失败保留原文，后续句子继续翻译；密钥或配额错误时暂停文字翻译。连接成功并显示已开始收音后再说话。每段定稿后自动保存到历史。")
          } else {
            Text("旧版实时音频翻译由专用模型自动识别输入语言，原文与译音独立生成。若出现串语种或漏译，请切换指定语种模式。自动重连可能额外计费，断开期间音频不会补传。")
          }
          Text("同传无固定总时长：每条连接到期前会自动续接新连接，续接期间收音本地暂存，字幕、编号与上下文不中断；早期字幕会滚动归档并已自动保存到历史。清屏只清除屏幕显示，不会断开连接。双屏打字仍使用主页面普通翻译模型。")
        }.font(.footnote)
      }.navigationTitle("高级同传设置").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showConfig = false } } }
    }
  }
  private func compactTranslation(localSide: Bool) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(language(localSide).id.hasPrefix("it") ? "Italiano · Traduzione" : language(localSide).name + " · 译文").font(.caption2).foregroundStyle(.secondary)
      ScrollView {
        Text(typedMode && typedUp != localSide && !typedTarget.isEmpty ? typedTarget : (language(localSide).id.hasPrefix("it") ? "In attesa della traduzione…" : "等待译文…"))
          .font(.subheadline).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
      }
    }.padding(8).frame(maxHeight: 70).frame(maxWidth: .infinity, alignment: .leading)
      .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 12))
      .rotationEffect(.degrees(!localSide && flip ? 180 : 0))
  }
  // The gear is a short menu, not the long form: history, this page's
  // translation engine/model, Apple offline language packs, the typing
  // auto-translate switch, and the advanced settings as a second level
  // (every advanced option stays reachable there, nothing is deleted).
  private var gearMenu: some View {
    Menu {
      Button { showHistory = true } label: { Label("历史记录", systemImage: "clock") }
        .disabled(typingBusy)
      Menu {
        Text("当前：\(store.current.name) · \(store.current.model.isEmpty ? "未配置模型" : store.current.model)")
        Button {
          if let id = store.activateAppleFoundationModels() { pageEngineID = id.uuidString }
        } label: {
          Label("苹果AI（免费）", systemImage: store.activeIsAppleFoundationModels ? "checkmark.circle.fill" : "sparkles")
        }
        // The Apple AI provider is the pinned entry above; excluding it
        // here prevents a duplicate menu row.
        ForEach(store.providers.filter { !$0.isAppleFoundationModels }) { provider in
          Section(provider.name) {
            Button { selectPageProvider(provider) } label: {
              Label(provider.model.isEmpty ? "未配置模型" : provider.model,
                systemImage: store.active == provider.id ? "checkmark.circle.fill" : "circle")
            }.disabled(provider.model.isEmpty || provider.textModelIssue != nil)
            ForEach((store.favorites[provider.id.uuidString] ?? []).filter { provider.mode != .gemini || Provider.geminiTextModelIssue($0) == nil }, id: \.self) { model in
              Button(model) { selectPageModel(provider, model: model) }
            }
          }
        }
      } label: { Label("选择本页翻译引擎 / 模型", systemImage: "cpu") }
        .disabled(activeOrLaunching || typingBusy)
      // Apple offline lives with its language packs: realtime voice
      // still needs the OpenAI transcription key plus the engine above.
      Button { showOffline = true } label: { Label("Apple 离线翻译 / 语言包", systemImage: "arrow.down.circle") }
        .disabled(typingBusy)
      Toggle("输入后自动翻译", isOn: $interpreterAutoTranslate)
      Button { showConfig = true } label: { Label("高级同传设置", systemImage: "slider.horizontal.3") }
        .disabled(activeOrLaunching || typingBusy)
    } label: {
      Image(systemName: "gearshape.fill").font(.system(size: 27, weight: .medium))
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
    }.foregroundStyle(Color.indigo).accessibilityLabel("设置菜单").disabled(editing != nil)
  }
  // 180° flip on a plain white card like its neighbours (no selected
  // tint); a small dot marks the flipped state.
  private var flipButton: some View {
    Button { flip.toggle() } label: {
      Image(systemName: "arrow.trianglehead.clockwise.rotate.90")
        .font(.system(size: 27, weight: .medium))
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 16))
        .overlay(alignment: .bottom) {
          if flip { Circle().fill(Color.indigo).frame(width: 6, height: 6).padding(.bottom, 6) }
        }
        .contentShape(Rectangle())
    }.buttonStyle(.plain).foregroundStyle(Color.indigo)
      .disabled(editing != nil)
      .accessibilityLabel(flip ? "对方屏幕180度，点击恢复0度" : "对方屏幕0度，点击旋转180度")
      .accessibilityValue(flip ? "已翻转" : "未翻转")
  }
  var body: some View {
    NavigationStack {
      VStack(spacing: 8) {
        if editing == .local { compactTranslation(localSide: false) }
        else { panel(localSide: false) }
        // Middle three rows between the panels: language choice, the
        // text-only mode switch, then swap / 180° / clear / gear.
        // Typing hides them so the inline editor gets the room.
        if editing == nil {
          LanguageSelectionBar(swapDisabled: !canChangeLanguages, swapLabel: "互换双方语言", onSwap: { swapLanguages() },
            left: { languagePicker(localSide: true) }, right: { languagePicker(localSide: false) })
          if embedded { InterpretationModePicker(mode: $mode, onSelect: onSelectMode) }
          HStack(spacing: 8) {
            TranslationActionButton(icon: "arrow.left.arrow.right", label: "互换双方语言",
              disabled: !canChangeLanguages) { swapLanguages() }
            flipButton
            TranslationActionButton(icon: "trash", label: "删除 / 清除当前屏幕字幕",
              disabled: draftComposing) { clearScreen() }
            gearMenu
          }.frame(maxWidth: .infinity, alignment: .center)
        }
        if editing == .remote { compactTranslation(localSide: true) }
        else { panel(localSide: true) }
        if editing == nil {
          if !typedMode && !resultFixedLanguage && (detectedCaptionMismatch || LiveLanguageSanity.probableMismatch(live.visibleSource, locale: from(resultUp).id) ||
            LiveLanguageSanity.probableMismatch(live.visibleTarget, locale: to(resultUp).id)) {
            Text("字幕语言可能不符，请核对原文；可使用普通同传重新识别。")
              .font(.caption2).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
          }
          HStack(spacing: 5) {
            Circle().fill(live.active ? (live.ready && !live.finishing ? Color.green : Color.orange) : Color.secondary).frame(width: 7, height: 7)
            Text(embedded && sessionState == .stopping ? "正在停止 · 保留尾音处理" : (embedded && sessionState == .connecting ? "正在连接…" : (reverseAfterFinish != nil ? (live.capturingNextTurn ? "旧方向翻译中 · 新方向本地收音" : "正在收尾，尚未切换收音") : (typingBusy ? "正在翻译文字…" : (live.active ? live.displayStatus : (typedMode ? "文字翻译" : live.displayStatus))))))
              .lineLimit(2)
            Spacer(minLength: 2)
            Text("\(from(live.active ? activeAudioUp : preferredUp).name) → \(to(live.active ? activeAudioUp : preferredUp).name)")
              .lineLimit(1).minimumScaleFactor(0.7)
          }.font(.caption2).foregroundStyle(.secondary)
          if reverseAfterFinish != nil || launching || (live.active && (!live.ready || live.finishing)) {
            VStack(alignment: .leading, spacing: 3) {
              if !live.queuedCaptureIssue.isEmpty {
                Text(live.queuedCaptureIssue)
              } else if live.capturingNextTurn {
                Text("新方向已收音，旧方向仍在翻译；本地暂存最多\(Int(LiveHandoffBudget.parallelSeconds))秒，未上传。")
                Text("Nuovo turno in registrazione locale (max \(Int(LiveHandoffBudget.parallelSeconds)) s); traduzione precedente in corso.")
                if playback {
                  Text("耳机译音与收音并行，回声仍可能残留；请核对字幕。")
                  Text("Audio in cuffia e registrazione simultanei; verifica eventuali echi.")
                }
              } else if live.bufferingHandoff {
                Text("已开始反向收音，本地暂存；连接失败需重新说。")
                Text("Registrazione locale del nuovo turno; se la connessione fallisce, ripeti.")
              } else {
                Text("请等收音指示变绿或出现本地暂存提示后再说话。")
                Text("Attendi il segnale verde o l’avviso di registrazione locale prima di parlare.")
              }
              if reverseAfterFinish != nil && live.canSkipEndingAudio {
                Button("跳过剩余译音 / Salta audio restante") { live.skipEndingAudio() }
                  .font(.caption)
              }
            }.font(.caption2).foregroundStyle(.secondary)
          }
          HStack {
            Text(!typedMode && !resultModel.isEmpty && (activeOrLaunching || !live.visibleSource.isEmpty || !live.visibleTarget.isEmpty)
              ? (resultFixedLanguage ? "指定语种 · " + resultModel : resultModel)
              : (sessionFixedLanguage ? "自动双向 · \(model)" : "\(backend == .openAI ? "OpenAI" : "Gemini") · \(model)"))
              .lineLimit(1).font(.caption2).foregroundStyle(.secondary)
            Spacer()
            if live.active {
              Button("立即断开", role: .destructive) { reverseAfterFinish = nil; live.stopByUser(); handoffPendingHistoryOnExit() }.font(.caption)
            } else if historySaving {
              ProgressView("正在保存历史…").font(.caption)
            } else if canSave {
              Button("保存实时历史") { saveVoiceHistory() }.font(.caption)
            }
          }
          if pendingHistory.isFull || pendingHistory.rejectedOverflowCount > 0 {
            // R3-01 stop state: local overflow is at its bound;
            // new finalized records are refused explicitly until
            // space frees. Retry via 保存实时历史, or export.
            Text("本地待写已满（\(pendingHistory.count) 条），已停止暂存新记录\(pendingHistory.rejectedOverflowCount > 0 ? "，另有 \(pendingHistory.rejectedOverflowCount) 条未能暂存" : "")。请清理历史后手动保存，或导出本地待写记录。")
              .font(.caption2).foregroundStyle(.orange)
              .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            ShareLink(item: pendingHistory.entries.map { "\($0.entry.original)\n\($0.entry.translated)" }.joined(separator: "\n\n——\n\n")) {
              Label("导出本地待写记录", systemImage: "square.and.arrow.up")
            }.font(.caption)
          }
          if !typedMode && !live.captureDiagnostics.isEmpty {
            Text(live.captureDiagnostics).font(.caption2).foregroundStyle(.secondary)
              .lineLimit(2).fixedSize(horizontal: false, vertical: true)
          }
          if !canStart && !activeOrLaunching {
            Button("配置实时模型与 API Key") { showConfig = true }.font(.caption)
          }
        }
      }.padding(10).background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .background { AppleFeatureTranslationHost(translator: appleTranslator) }
        .navigationTitle(embedded ? "" : "实时同传").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) {
          if !embedded { Button("关闭") {
            guard !historySaving else { return }
            if unsaved || activeOrLaunching || typingBusy || editing != nil { confirmClose = true }
            else { stopAll(); dismiss() }
          } }
        } }
        .interactiveDismissDisabled(historySaving || activeOrLaunching || typingBusy || editing != nil)
        .sheet(isPresented: $showConfig) { configuration }
        .sheet(isPresented: $showHistory) { HistoryView().environmentObject(store) }
        .sheet(isPresented: $showOffline) {
          OfflineTranslationView(initial: "", fromID: local.id, toID: remote.id).environmentObject(store)
        }
        .confirmationDialog("关闭会结束当前翻译。已定稿字幕已自动保存到历史，未发送的输入会被丢弃。", isPresented: $confirmClose, titleVisibility: .visible) {
          Button("结束并关闭", role: .destructive) { stopAll(); dismiss() }
          Button("继续", role: .cancel) {}
        }
        .alert("提示", isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } })) {
          Button("好", role: .cancel) { error = "" }
        } message: { Text(error) }
        .task(id: TextTranslationSnapshot(input: String(live.visibleSource.suffix(180)) + "\n" + String(live.visibleTarget.suffix(180)), sourceID: from(resultUp).id, targetID: to(resultUp).id)) {
          let source = live.visibleSource, target = live.visibleTarget
          let sourceID = from(resultUp).id, targetID = to(resultUp).id
          detectedCaptionMismatch = false
          guard !resultFixedLanguage else { return }
          do { try await Task.sleep(nanoseconds: 650_000_000) } catch { return }
          guard !Task.isCancelled, !resultFixedLanguage, source == live.visibleSource, target == live.visibleTarget,
            sourceID == from(resultUp).id, targetID == to(resultUp).id else { return }
          detectedCaptionMismatch = TextDirection.likelyMismatch(String(source.suffix(180)), expected: sourceID) ||
            TextDirection.likelyMismatch(String(target.suffix(180)), expected: targetID)
        }
        .onAppear {
          LiveLanguageMigration.migrate()
          LiveStreamPreference.migrate()
          let controller = live
          lifetime.onRelease = { [weak controller, weak store, pendingState = $pendingHistory] in
            if let controller { controller.stopByUser() }
            guard let store else { return }
            let overflow = pendingState.wrappedValue.entries
            Task { @MainActor in
              for submission in overflow { _ = await store.enqueueLivePending(submission) }
              store.kickLivePendingFlush(force: false)
            }
          }
          live.onSegmentFinalized = { [weak store, pendingState = $pendingHistory, dedupState = $historyDedup,
            idState = $resultID, upState = $resultUp, modelState = $resultModel,
            localState = $localID, remoteState = $remoteID,
            errorState = $error] segment in
            guard let store, store.keepHistory else { return }
            var dedup = dedupState.wrappedValue
            guard dedup.markIfNew(session: idState.wrappedValue.uuidString, number: segment.number) else { return }
            dedupState.wrappedValue = dedup
            let localLang = Language.all.first { $0.id == localState.wrappedValue } ?? Language.all[0]
            let remoteLang = Language.all.first { $0.id == remoteState.wrappedValue } ?? Language.all[1]
            let up = upState.wrappedValue
            let fromLang = segment.reverse ? (up ? remoteLang : localLang) : (up ? localLang : remoteLang)
            let toLang = segment.reverse ? (up ? localLang : remoteLang) : (up ? remoteLang : localLang)
            // R3-01: stamp the creation generation synchronously,
            // before the submission task can suspend. `entry` is
            // the Store-issued submission token; every retry
            // carries it unchanged, so a clear/off fence landing
            // while the task is suspended rejects it permanently.
            let entry = store.stampLivePendingSubmission(Entry(original: segment.original, translated: segment.translated,
              from: fromLang.name, to: toLang.name, model: modelState.wrappedValue, kind: .live))
            Task { @MainActor in
              let outcome = await store.enqueueLivePending(entry)
              if outcome.staleIDs.contains(entry.id) {
                errorState.wrappedValue = outcome.error ?? "旧待写记录已被删除操作取代，未保存。"
              } else if outcome.rejectedIDs.contains(entry.id) {
                if pendingState.wrappedValue.enqueueResult(entry) == .rejectedFull {
                  errorState.wrappedValue = "本地待写已满，已停止暂存新记录；请清理历史后手动保存，或导出本地待写记录。"
                } else {
                  errorState.wrappedValue = outcome.error ?? "待写历史已满，新记录未保存；请清理历史后手动保存。"
                }
              }
            }
          }
          _ = live.foregroundChanged(phase == .active)
          applyPageEngine()
          backend = store.current.mode == .gemini ? .gemini : .openAI
          if !Language.all.contains(where: { $0.id == localID }) { localID = "zh-CN" }
          if !Language.all.contains(where: { $0.id == remoteID }) { remoteID = "it-IT" }
          if localID == remoteID { remoteID = localID == "it-IT" ? "zh-CN" : "it-IT" }
          selectProvider()
        }.onChange(of: backend) { _, _ in selectProvider() }
        .onChange(of: fixedLanguage) { _, _ in selectProvider() }
        .onChange(of: typedRoute) { _, _ in
          let interrupted = typingBusy
          cancelTextRequest(); draftPreview = nil; draftBaseline = draft
          if interrupted { error = "文字翻译配置已变化，旧任务已取消；请手动重新提交。" }
        }
        .onChange(of: interpreterAutoTranslate) { _, enabled in
          if !enabled && editing != nil && typingBusy { cancelTextRequest() }
        }
        .onChange(of: store.keepHistory) { _, keep in
          if !keep {
            // R2-02/R3-01: explicit disposal notice; the store
            // disposes durable/volatile pending under a new
            // epoch, this view drops its local overflow the same
            // way. Already-captured submission tasks are not
            // cancelled here — their tokens carry the old epoch
            // and the store rejects them permanently.
            if unsaved { error = "历史保存已关闭，未保存的同传记录已丢弃。" }
            pendingHistory.discardAll()
          }
        }
        .onChange(of: live.active) { _, active in
          if !active { pendingAudioUp = nil }
          if !active, let next = reverseAfterFinish {
            reverseAfterFinish = nil
            preferredUp = next
            if phase == .active && live.mayStartNext { startSession(up: next, earlyHandoff: true) }
            else { live.cancelQueuedCapture(); error = "原连接或反向暂存未正常结束，请检查状态后手动开始反向翻译。" }
          }
        }.onChange(of: speech.error) { _, message in if !message.isEmpty { error = message } }
        .onChange(of: store.livePendingError) { _, message in if !message.isEmpty { error = message } }
        .onChange(of: phase) { _, p in
          let pendingLaunch = launching || reverseAfterFinish != nil
          if p != .active && pendingLaunch { cancelAudioLaunch() }
          if live.foregroundChanged(p == .active, background: p == .background, pendingLaunch: pendingLaunch) {
            cancelAudioLaunch()
          }
          if p == .background { cancelTextRequest(); speech.stopPlayback() }
        }.onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: DispatchQueue.main)) { note in
          guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
          if type == .began {
            let pendingLaunch = launching || reverseAfterFinish != nil
            cancelAudioLaunch()
            _ = live.interruptAudio("音频被系统中断，请手动重新连接", pendingLaunch: pendingLaunch)
            speech.stopPlayback()
          } else if type == .ended {
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            live.audioInterruptionEnded(shouldResume: options.contains(.shouldResume))
          }
        }.onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereLostNotification).receive(on: DispatchQueue.main)) { _ in
          let pendingLaunch = launching || reverseAfterFinish != nil
          cancelAudioLaunch()
          live.mediaServicesLost(pendingLaunch: pendingLaunch)
          speech.stopPlayback()
        }.onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification).receive(on: DispatchQueue.main)) { _ in
          let pendingLaunch = launching || reverseAfterFinish != nil
          cancelAudioLaunch()
          live.mediaServicesReset(pendingLaunch: pendingLaunch)
          speech.stopPlayback()
        }.onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: DispatchQueue.main)) { note in
          let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
            .flatMap { AVAudioSession.RouteChangeReason(rawValue: $0) }
          let lost = reason == .oldDeviceUnavailable || reason == .noSuitableRouteForCategory
          if live.audioRouteChanged(deviceLost: lost, routeNotification: true) { reverseAfterFinish = nil }
        }.onReceive(NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange).receive(on: DispatchQueue.main)) { note in
          live.audioConfigurationChanged(note.object)
        }.onDisappear { stopAll() }
    }
  }
}
