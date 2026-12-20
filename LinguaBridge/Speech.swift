import AVFoundation
import Combine
import ImageIO
import Speech
import SwiftUI
import UIKit
import Vision

@MainActor final class SpeechController: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
  @Published var text = ""
  @Published var recording = false
  @Published var error = ""
  @Published private(set) var warning = ""
  private var interruptedText = ""
  func takeInterruptedText() -> String { defer { interruptedText = "" }; return interruptedText }
  func clearWarning() { warning = "" }
  private var engine = AVAudioEngine()
  private var req: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var recognizer: SFSpeechRecognizer?
  private var installed = false
  private var inputGate = LiveCaptureLoss()
  private var requestRouter = SpeechRequestRouter()
  private let resourceSafety = SpeechResourceSafety()
  private var recognitionID = UUID()
  private var continuousCapture = false
  private var sessionRequiresOnDevice = false
  private var rotationPending = false
  private var userEnding = false
  private var tailOnly = false
  private var deferredFinal = false
  private var silenceInterval = 1.5
  private var sessionTier: SpeechRecognitionTier = .balanced
  private var latestRawText = ""
  private var lastPartialPublishAt: TimeInterval = 0
  private var pendingPartialText: String?
  private var partialFlushTask: Task<Void, Never>?
  private var lastAlternatives: [SpeechFinalCorrection.Alternative] = []
  private var lastSegments: [SpeechFinalCorrection.Segment] = []
  private var sessionID = UUID()
  private var speaker = AVSpeechSynthesizer()
  private var completion: ((String) -> Void)?
  private var captureWatchTask: Task<Void, Never>?
  private var activity = SpeechCaptureActivity()
  private var captureStartedAt: TimeInterval = 0
  private var textProgressAt: TimeInterval = 0
  private var stallRecoveryUsed = false
  private static let recognitionStallWarning = "语音识别文字长时间未更新，仍在收音；请核对原文或手动结束。"
  private var limitTask: Task<Void, Never>?
  private var finishTask: Task<Void, Never>?
  private var ending = false
  private var starting = false
  private var recordingSessionActive = false
  private var playing: AVSpeechUtterance?
  private var routeObserver: AnyCancellable?
  private var engineObserver: AnyCancellable?
  private var interruptionObserver: AnyCancellable?
  private var mediaResetObserver: AnyCancellable?
  override init() {
    super.init()
    speaker.delegate = self
    resourceSafety.speaker = speaker
    mediaResetObserver = NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
      .receive(on: DispatchQueue.main).sink { [weak self] _ in
        Task { @MainActor [weak self] in self?.mediaServicesReset() }
      }
  }
  // Media services may invalidate all existing native audio objects, even idle ones.
  // Do not restart the microphone or replay speech without a fresh user action.
  func mediaServicesReset() {
    let wasRecording = recording || starting
    let wasPlaying = playing != nil
    if wasRecording { interrupt(sessionID, failure: "系统音频服务已重置，请重新录音") }
    else if wasPlaying { stopPlayback(); error = "系统音频服务已重置，请手动重新朗读" }
    speaker.delegate = nil
    speaker = AVSpeechSynthesizer(); speaker.delegate = self; resourceSafety.speaker = speaker
    engine = AVAudioEngine(); resourceSafety.engine = nil
  }
  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
  ) { Task { @MainActor [weak self] in self?.finishPlayback(utterance) } }
  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
  ) { Task { @MainActor [weak self] in self?.finishPlayback(utterance) } }
  private func finishPlayback(_ utterance: AVSpeechUtterance) {
    guard playing === utterance else { return }
    playing = nil
    if !recordingSessionActive { releaseAudio() }
  }

  func start(
    locale: String, autoSegment: Bool = false, silence: Double = 1.5, requireOnDevice: Bool = false,
    tier: SpeechRecognitionTier = .balanced,
    completion: @escaping (String) -> Void
  ) async {
    guard !recording, !starting, !Task.isCancelled else { return }
    starting = true
    error = ""
    warning = ""
    interruptedText = ""
    text = ""
    sessionTier = tier
    latestRawText = ""
    lastPartialPublishAt = 0
    pendingPartialText = nil
    partialFlushTask?.cancel(); partialFlushTask = nil
    lastAlternatives = []
    lastSegments = []
    ending = false; rotationPending = false; userEnding = false; tailOnly = false; deferredFinal = false
    continuousCapture = autoSegment
    stallRecoveryUsed = false
    sessionRequiresOnDevice = InterpreterOfflinePolicy.requiresOnDevice(appleOffline: requireOnDevice,
      setting: UserDefaults.standard.bool(forKey: "onDeviceSpeech"))
    silenceInterval = min(5, max(0.5, (silence.isFinite ? silence : 1.5) * sessionTier.silenceScale))
    let id = UUID()
    sessionID = id
    defer { if sessionID == id { starting = false } }
    let authorized: Bool, mic: Bool
    do {
      authorized = try await NativePermissionDecision.request { callback in
        SFSpeechRecognizer.requestAuthorization { callback($0 == .authorized) }
      }
      guard id == sessionID, !Task.isCancelled else { return }
      guard authorized else { error = "请在系统设置中允许语音识别"; return }
      mic = try await NativePermissionDecision.request { callback in
        AVAudioApplication.requestRecordPermission { callback($0) }
      }
    } catch {
      if id == sessionID && !Task.isCancelled { self.error = error.localizedDescription }
      return
    }
    guard id == sessionID, !Task.isCancelled else { return }
    guard authorized && mic else {
      error = "请在系统设置中允许麦克风和语音识别"
      return
    }
    guard let rec = SFSpeechRecognizer(locale: Locale(identifier: locale)), rec.isAvailable else {
      error = "当前语言的系统语音识别不可用"
      return
    }
    guard !sessionRequiresOnDevice || rec.supportsOnDeviceRecognition else {
      error = "当前语言不支持本机语音识别，请更换语言或手动选择云端模式"
      return
    }
    stopPlayback()
    guard acquireAudio() else { return }
    self.completion = completion
    recognizer = rec
    do {
      let session = AVAudioSession.sharedInstance()
      let bluetooth: AVAudioSession.CategoryOptions
      #if compiler(>=6.2)
      if #available(iOS 26.0, *) { bluetooth = .allowBluetoothHFP } else { bluetooth = .allowBluetooth }
      #else
      bluetooth = .allowBluetooth
      #endif
      try session.setCategory(
        .playAndRecord, mode: .default, options: [.defaultToSpeaker, bluetooth])
      try session.setActive(true)
      recordingSessionActive = true; resourceSafety.audioActive = true
      let request = try makeRequest(rec)
      // Recreate the engine each session; voice processing must change before installing a tap.
      engine = AVAudioEngine()
      if UserDefaults.standard.bool(forKey: "voiceProcessing") {
        try session.setMode(.voiceChat)
        try engine.inputNode.setVoiceProcessingEnabled(true)
      }
      req = request
      resourceSafety.engine = engine
      let node = engine.inputNode
      let format = node.outputFormat(forBus: 0)
      guard format.sampleRate > 0, format.channelCount > 0 else {
        throw AppError(message: "麦克风音频格式不可用")
      }
      let gate = LiveCaptureLoss()
      inputGate = gate
      let router = SpeechRequestRouter()
      requestRouter = router; resourceSafety.router = router; resourceSafety.gate = gate
      router.attach(request)
      let activity = SpeechCaptureActivity()
      self.activity = activity
      captureStartedAt = ProcessInfo.processInfo.systemUptime
      node.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
        guard gate.beginInput() else { return }
        defer { gate.endInput() }
        activity.observe(buffer)
        if !router.append(buffer) {
          Task { @MainActor [weak self] in
            guard let self, self.sessionID == id else { return }
            self.interrupt(id, failure: "连续识别缓冲已满或无法复制音频；已停止，请核对原文。")
          }
        }
      }
      installed = true; resourceSafety.installed = true
      engine.prepare()
      try engine.start()
      recording = true
      routeObserver = NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
        .receive(on: DispatchQueue.main).sink { [weak self] note in
          guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
            let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
            [.oldDeviceUnavailable, .noSuitableRouteForCategory].contains(reason) else { return }
          Task { @MainActor [weak self] in
            guard let self = self, self.recording, !self.userEnding, self.sessionID == id else { return }
            self.interrupt(id, failure: "录音设备已改变，请重新录音。")
          }
        }
      engineObserver = NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange, object: engine)
        .receive(on: DispatchQueue.main).sink { [weak self] _ in
          Task { @MainActor [weak self] in
            guard let self = self, self.recording, !self.userEnding, self.sessionID == id, !self.engine.isRunning else { return }
            self.interrupt(id, failure: "录音引擎已停止，请重新录音。")
          }
        }
      interruptionObserver = NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
        .receive(on: DispatchQueue.main).sink { [weak self] note in
          guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
          Task { @MainActor [weak self] in
            guard let self, self.recording, self.sessionID == id else { return }
            self.interrupt(id, failure: "录音被系统中断，请重新录音。")
          }
        }
      beginRecognition(rec, request: request, id: id)
      startCaptureWatch(id)
    } catch {
      self.error = "录音启动失败：\(error.localizedDescription)"
      cancel()
    }
  }
  private func makeRequest(_ rec: SFSpeechRecognizer) throws -> SFSpeechAudioBufferRecognitionRequest {
    let request = SFSpeechAudioBufferRecognitionRequest()
    if sessionRequiresOnDevice {
      guard rec.supportsOnDeviceRecognition else { throw AppError(message: "当前语言不支持本机语音识别，请更换语言或关闭仅本机识别") }
      request.requiresOnDeviceRecognition = true
    }
    request.shouldReportPartialResults = true
    request.addsPunctuation = true
    request.taskHint = .dictation
    request.contextualStrings = TranslationPreferences.speechHints()
    return request
  }
  private func beginRecognition(_ rec: SFSpeechRecognizer, request: SFSpeechAudioBufferRecognitionRequest, id: UUID) {
    let token = UUID(); recognitionID = token
    textProgressAt = ProcessInfo.processInfo.systemUptime
    activity.resetQuiet()
    latestRawText = ""
    lastPartialPublishAt = 0
    pendingPartialText = nil
    partialFlushTask?.cancel(); partialFlushTask = nil
    lastAlternatives = []
    lastSegments = []
    task = rec.recognitionTask(with: request) { [weak self] result, err in
      Task { @MainActor in
        guard let self, self.sessionID == id, self.recognitionID == token, !self.deferredFinal else { return }
        if let result {
          self.storeCandidates(from: result)
          let raw = result.bestTranscription.formattedString
          let empty = raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          let keepPartial = empty && !self.latestRawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          if keepPartial && result.isFinal && !self.ending {
            self.interrupt(id, failure: "语音服务最终文字为空，未确认部分原文，请核对后重试。")
            return
          }
          if keepPartial && result.isFinal { self.warning = "语音服务最终文字为空，已保留部分原文，请核对末尾。" }
          if empty && !keepPartial && result.isFinal && self.rotationPending && self.requestRouter.bufferedCount > 0 {
            self.warning = "上一段语音未取得文字；继续识别尚未提交的后续音频，请核对遗漏。"
          }
          if !keepPartial {
            let changed = raw != self.latestRawText
            self.latestRawText = raw
            if changed && !empty {
              self.textProgressAt = ProcessInfo.processInfo.systemUptime
              self.stallRecoveryUsed = false
              self.activity.resetSignal()
              if self.warning == Self.recognitionStallWarning { self.warning = "" }
            }
            self.publishPartial(raw, id: id, token: token, final: result.isFinal)
          }
        }
        if result?.isFinal == true { self.finish(id) }
        else if err != nil { self.finishOrSalvage(id, failure: "语音识别中断，未取得最终文字，请重试") }
      }
    }
    resourceSafety.task = task
    if continuousCapture && !userEnding {
      let rotationLimit = sessionTier.rotationLimit
      limitTask = Task { [weak self] in
        do { try await Task.sleep(nanoseconds: UInt64(rotationLimit * 1_000_000_000)) } catch { return }
        guard let self, self.sessionID == id, self.recognitionID == token, !Task.isCancelled else { return }
        self.rotateSegment()
      }
    }
  }
  private func startCaptureWatch(_ id: UUID) {
    captureWatchTask?.cancel()
    captureWatchTask = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
        guard let self, self.sessionID == id, self.recording else { return }
        self.checkCapture(now: ProcessInfo.processInfo.systemUptime)
      }
    }
  }
  private func checkCapture(now: TimeInterval) {
    guard recording, !userEnding else { return }
    let state = activity.snapshot()
    if now - (state.lastCapture ?? captureStartedAt) >= 4 {
      interrupt(sessionID, failure: "麦克风连续4秒未返回音频，请重新录音。")
      return
    }
    guard !ending else { return }
    let elapsed = now - textProgressAt
    // Text callbacks alone are not evidence of silence. Require measured quiet
    // audio since the current recognition began; missing/unknown PCM is not quiet.
    if continuousCapture, !latestRawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      elapsed >= silenceInterval, state.quietDuration >= silenceInterval,
      let last = state.lastCapture, now - last < 0.5 {
      rotateSegment()
    } else {
      switch SpeechStallPolicy.action(now: now, progress: textProgressAt, lastSignal: state.lastNonQuiet, signalDuration: state.signalDuration,
                                      continuous: continuousCapture, recoveryUsed: stallRecoveryUsed) {
      case .none: break
      case .warn:
        if warning.isEmpty { warning = Self.recognitionStallWarning }
      case .rotate:
        stallRecoveryUsed = true
        warning = "语音识别长时间未更新，正在尝试恢复；请核对可能遗漏的原文。"
        rotateSegment()
      case .stop:
        interrupt(sessionID, failure: "语音识别持续无进展，已停止以避免继续漏词，请重新录音")
      }
    }
  }
  // Keep only the latest recognition event's alternatives for final review.
  private func storeCandidates(from result: SFSpeechRecognitionResult) {
    lastSegments = result.bestTranscription.segments.map { segment in
      SpeechFinalCorrection.Segment(text: segment.substring,
        confidence: segment.confidence > 0 ? Double(segment.confidence) : nil,
        alternatives: segment.alternativeSubstrings)
    }
    lastAlternatives = result.transcriptions.dropFirst().map { alternative in
      SpeechFinalCorrection.Alternative(text: alternative.formattedString,
        confidence: SpeechFinalCorrection.weightedConfidence(alternative.segments.map { segment in
          SpeechFinalCorrection.Segment(text: segment.substring,
            confidence: segment.confidence > 0 ? Double(segment.confidence) : nil,
            alternatives: segment.alternativeSubstrings)
        }))
    }
  }
  // Speed publishes every partial; balanced/accuracy merge rapid partials and
  // always flush on the final result so no tail text is lost.
  private func publishPartial(_ raw: String, id: UUID, token: UUID, final: Bool) {
    let interval = sessionTier.partialPublishInterval
    let now = ProcessInfo.processInfo.systemUptime
    if final || interval <= 0 || now - lastPartialPublishAt >= interval {
      partialFlushTask?.cancel(); partialFlushTask = nil; pendingPartialText = nil
      if text != raw { text = raw }
      lastPartialPublishAt = now
      return
    }
    pendingPartialText = raw
    guard partialFlushTask == nil else { return }
    let delay = max(0.01, interval - (now - lastPartialPublishAt))
    partialFlushTask = Task { [weak self] in
      do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
      guard let self, self.sessionID == id, self.recognitionID == token, !Task.isCancelled,
        let pending = self.pendingPartialText else { return }
      self.pendingPartialText = nil; self.partialFlushTask = nil
      if self.text != pending { self.text = pending }
      self.lastPartialPublishAt = ProcessInfo.processInfo.systemUptime
    }
  }
  private func scheduleFinalTimeout() {
    finishTask?.cancel()
    let id = sessionID, token = recognitionID
    let finalTimeout = sessionTier.finalTimeout
    finishTask = Task { [weak self] in
      do { try await Task.sleep(nanoseconds: UInt64(finalTimeout * 1_000_000_000)) } catch { return }
      guard let self, self.sessionID == id, self.recognitionID == token else { return }
      if self.deferredFinal || (self.userEnding && !self.requestRouter.captureClosed) { self.interrupt(id, failure: "麦克风尾段未能及时排空，请核对原文。") }
      else { self.finishOrSalvage(id, failure: "语音识别未返回最终结果，请重新录音以避免漏词") }
    }
  }
  private func rotateSegment() {
    guard recording, continuousCapture, !ending, !userEnding else { return }
    ending = true; rotationPending = true
    limitTask?.cancel()
    requestRouter.pause() // Keep engine and input tap alive; buffer only the handoff interval.
    scheduleFinalTimeout()
  }
  func stop() {
    guard recording, !userEnding else { return }
    userEnding = true; ending = true
    partialFlushTask?.cancel(); partialFlushTask = nil; pendingPartialText = nil
    if text != latestRawText { text = latestRawText }
    limitTask?.cancel()
    let router = requestRouter, id = sessionID
    inputGate.closeInput { [weak self] in
      router.closeCapture()
      Task { @MainActor [weak self] in
        guard let self, self.sessionID == id, self.deferredFinal else { return }
        self.deferredFinal = false
        self.finish(id)
      }
    }
    if installed { engine.inputNode.removeTap(onBus: 0); installed = false; resourceSafety.installed = false }
    if engine.isRunning { engine.stop() }
    scheduleFinalTimeout()
  }
  private func interrupt(_ id: UUID, failure: String) {
    guard sessionID == id else { return }
    let latest = latestRawText.trimmingCharacters(in: .whitespacesAndNewlines)
    interruptedText = latest.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : latest
    let buffered = requestRouter.bufferedCount > 0
    error = failure + (interruptedText.isEmpty ? "" : "；未确认的部分原文已保留供核对。") + (buffered ? "；还有未完成转写的缓冲音频。" : "")
    cancel()
  }
  private func finishOrSalvage(_ id: UUID, failure: String) {
    guard sessionID == id else { return }
    partialFlushTask?.cancel(); partialFlushTask = nil; pendingPartialText = nil
    if text != latestRawText { text = latestRawText }
    if SpeechFinalPolicy.canSalvage(ending: ending, text: text) {
      warning = "语音服务未确认最终结果，已保留部分原文，请核对末尾。"
      finish(id)
    } else if rotationPending && requestRouter.bufferedCount > 0 && !requestRouter.captureFailed {
      // Do not replay old, unconfirmed audio; continue only with PCM that was
      // collected after pause() and has never been submitted to the old request.
      warning = "上一段语音未取得文字；继续识别尚未提交的后续音频，请核对遗漏。"
      finish(id)
    } else if tailOnly && userEnding && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      // A tail request can contain actual audio. A failed tail must be reported, not silently discarded.
      interrupt(id, failure: failure)
    } else { interrupt(id, failure: failure) }
  }
  private func finish(_ id: UUID) {
    guard id == sessionID else { return }
    partialFlushTask?.cancel(); partialFlushTask = nil; pendingPartialText = nil
    let rawFinal = latestRawText.trimmingCharacters(in: .whitespacesAndNewlines)
    let baseFinal = rawFinal.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : rawFinal
    let t = SpeechFinalCorrection.corrected(final: baseFinal, alternatives: lastAlternatives, segments: lastSegments, tier: sessionTier)
    if t != baseFinal {
      text = t
      if warning.isEmpty { warning = "已按识别精度复核文字，请核对。" }
    } else if text != latestRawText {
      text = latestRawText
    }
    let cb = completion
    // Wait for admitted audio callbacks before deciding whether a tail exists.
    // The old recognizer may finish while the input gate is still draining.
    if userEnding && !requestRouter.captureClosed {
      if !rotationPending && !t.isEmpty && warning.isEmpty { warning = "最终文字先于录音尾段返回，请核对末尾。" }
      deferredFinal = true
      return
    }
    if requestRouter.captureFailed {
      interrupt(id, failure: "连续识别缓冲异常，仍可能有未识别音频，请核对原文。")
      return
    }
    let buffered = requestRouter.bufferedCount > 0
    let shouldRotate = continuousCapture && !tailOnly && (
      (!userEnding && (!t.isEmpty || (rotationPending && buffered))) ||
      (userEnding && rotationPending && buffered))
    if shouldRotate, let rec = recognizer {
      requestRouter.pause()
      limitTask?.cancel(); finishTask?.cancel()
      recognitionID = UUID(); task?.cancel(); task = nil
      do {
        let next = try makeRequest(rec)
        tailOnly = userEnding; rotationPending = false; ending = userEnding
        text = ""; latestRawText = ""; req = next
        beginRecognition(rec, request: next, id: id)
        requestRouter.attach(next)
        if userEnding { scheduleFinalTimeout() }
        if !t.isEmpty { cb?(t) }
        return
      } catch {
        interruptedText = t
        self.error = "无法交接下一段语音，已保留上一段原文。"
        cancel(); return
      }
    }
    if t.isEmpty && continuousCapture && !userEnding && requestRouter.bufferedCount > 0 {
      interrupt(id, failure: "语音分段未确认，仍有缓冲音频未识别，请重试。")
      return
    }
    cancel(); cb?(t)
  }
  func cancel() {
    sessionID = UUID(); recognitionID = UUID()
    routeObserver?.cancel(); routeObserver = nil
    engineObserver?.cancel(); engineObserver = nil
    interruptionObserver?.cancel(); interruptionObserver = nil
    starting = false
    partialFlushTask?.cancel(); partialFlushTask = nil; pendingPartialText = nil
    limitTask?.cancel(); finishTask?.cancel()
    captureWatchTask?.cancel(); captureWatchTask = nil
    limitTask = nil; finishTask = nil
    ending = false; rotationPending = false; userEnding = false; tailOnly = false; continuousCapture = false; deferredFinal = false
    let router = requestRouter
    router.cancelPending()
    inputGate.closeInput { router.closeCapture(); router.discardBuffered() }
    if installed { engine.inputNode.removeTap(onBus: 0); installed = false; resourceSafety.installed = false }
    if engine.isRunning { engine.stop() }
    task?.cancel(); task = nil; resourceSafety.task = nil
    req = nil; recognizer = nil; completion = nil; recording = false
    if recordingSessionActive || playing == nil {
      recordingSessionActive = false
      releaseAudio()
    }
  }
  private func acquireAudio() -> Bool {
    guard resourceSafety.audioOwner == nil, let owner = MediaWorkerGate.shared.acquire() else {
      error = "其他录音、同传、朗读、浮窗或音视频任务仍在处理，请先停止后重试"; return false
    }
    resourceSafety.audioOwner = owner; return true
  }
  private func releaseAudio() {
    guard let owner = resourceSafety.audioOwner else { return }
    resourceSafety.audioOwner = nil
    let activated = resourceSafety.audioActive; resourceSafety.audioActive = false
    guard MediaWorkerGate.shared.owns(owner) else { return }
    if activated { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    MediaWorkerGate.shared.release(owner)
  }
  func stopPlayback() {
    let current = playing
    speaker.stopSpeaking(at: .immediate)
    if let current = current { finishPlayback(current) }
  }
  func speak(_ text: String, locale: String) {
    guard !recording, !starting, !text.isEmpty else { return }
    stopPlayback()
    guard acquireAudio() else { return }
    do {
      try AVAudioSession.sharedInstance().setCategory(
        .playback, mode: .spokenAudio, options: [.duckOthers])
      try AVAudioSession.sharedInstance().setActive(true)
      resourceSafety.audioActive = true
    } catch {
      releaseAudio()
      self.error = "朗读音频启动失败"
      return
    }
    let u = AVSpeechUtterance(string: text)
    u.voice = SpeechVoices.selected(locale: locale)
    u.rate = Float(SafeNumericPreference.bounded(UserDefaults.standard.object(forKey: "speechRate") as? Double ?? 0.5, in: 0.35...0.65, fallback: 0.5))
    u.pitchMultiplier = Float(SafeNumericPreference.bounded(UserDefaults.standard.object(forKey: "speechPitch") as? Double ?? 1.0, in: 0.8...1.2, fallback: 1.0))
    playing = u
    speaker.speak(u)
  }
}

// Recognition precision tiers for the main interpreter. The tier is snapshotted
// at capture start; changing it applies to the next recording.
enum SpeechRecognitionTier: String, CaseIterable, Identifiable, Sendable {
  case speed, balanced, accuracy
  var id: String { rawValue }
  var label: String {
    switch self { case .speed: return "速度优先"; case .balanced: return "智能平衡（默认）"; case .accuracy: return "准确度优先" }
  }
  var explanation: String {
    switch self {
    case .speed: return "字幕立即显示，分段更快，定稿不做二次复核。"
    case .balanced: return "字幕略作合并显示，定稿时复核低置信度片段。"
    case .accuracy: return "等待更完整的尾段，定稿时复核每个片段；延迟更高。"
    }
  }
  var partialPublishInterval: TimeInterval {
    switch self { case .speed: return 0; case .balanced: return 0.08; case .accuracy: return 0.15 }
  }
  var finalTimeout: TimeInterval {
    switch self { case .speed: return 4; case .balanced: return 8; case .accuracy: return 12 }
  }
  var rotationLimit: TimeInterval {
    switch self { case .speed: return 25; case .balanced: return 45; case .accuracy: return 50 }
  }
  var silenceScale: Double {
    switch self { case .speed: return 0.7; case .balanced: return 1.0; case .accuracy: return 1.35 }
  }
  var correctionConfidenceGap: Double {
    switch self { case .speed: return 1; case .balanced: return 0.10; case .accuracy: return 0.05 }
  }
  var segmentCorrectionThreshold: Double {
    switch self { case .speed: return 0; case .balanced: return 0.45; case .accuracy: return 0.60 }
  }
  static func resolved(_ raw: String?) -> SpeechRecognitionTier {
    raw.flatMap { SpeechRecognitionTier(rawValue: $0) } ?? .balanced
  }
}

// Conservative second-pass review of a finalized transcript, mirroring the
// media-batch rules (confidence gap, digits unchanged, bounded edit distance)
// with the minimum-length gate relaxed so short replies can be reviewed.
// Sources are limited to the latest recognition event's own alternatives;
// without usable alternatives the finalized text is returned unchanged.
enum SpeechFinalCorrection {
  struct Segment: Equatable, Sendable {
    let text: String
    let confidence: Double?
    let alternatives: [String]
  }
  struct Alternative: Equatable, Sendable {
    let text: String
    let confidence: Double?
  }
  static func weightedConfidence(_ segments: [Segment]) -> Double? {
    var weighted = 0.0, weights = 0.0
    for segment in segments {
      guard let confidence = segment.confidence, confidence.isFinite, confidence > 0, confidence <= 1 else { continue }
      let weight = Double(max(1, segment.text.count))
      weighted += confidence * weight; weights += weight
    }
    return weights > 0 ? weighted / weights : nil
  }
  static func corrected(final: String, alternatives: [Alternative], segments: [Segment], tier: SpeechRecognitionTier) -> String {
    let base = normalized(final)
    guard tier != .speed, !base.isEmpty, base.count <= 512 else { return final }
    let baseConfidence = weightedConfidence(segments)
    if let baseConfidence {
      let ranked = alternatives
        .map { Alternative(text: normalized($0.text), confidence: $0.confidence) }
        .filter { !$0.text.isEmpty && $0.text != base }
        .sorted { ($0.confidence ?? 0) > ($1.confidence ?? 0) }
      for alternative in ranked {
        guard let confidence = alternative.confidence, confidence >= 0.85,
          confidence - baseConfidence >= tier.correctionConfidenceGap else { continue }
        if passes(base: base, candidate: alternative.text) { return alternative.text }
      }
    }
    let reviewNeeded = tier == .accuracy || (baseConfidence.map { $0 < 0.85 } ?? false)
    guard reviewNeeded else { return final }
    var candidate = ""
    var searchFrom = base.startIndex
    var changed = false
    for segment in segments {
      guard let range = base.range(of: segment.text, range: searchFrom..<base.endIndex) else { return final }
      candidate += base[searchFrom..<range.lowerBound]
      if let confidence = segment.confidence, confidence < tier.segmentCorrectionThreshold,
        let replacement = segment.alternatives.first(where: { !$0.isEmpty && $0 != segment.text }) {
        candidate += replacement
        changed = true
      } else {
        candidate += segment.text
      }
      searchFrom = range.upperBound
    }
    candidate += base[searchFrom...]
    guard changed else { return final }
    let reviewed = normalized(candidate)
    return passes(base: base, candidate: reviewed) ? reviewed : final
  }
  private static func normalized(_ text: String) -> String {
    text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
  }
  private static func passes(base: String, candidate: String) -> Bool {
    guard !candidate.isEmpty, candidate != base, candidate.count <= 512,
      base.filter(\.isNumber) == candidate.filter(\.isNumber) else { return false }
    let lhs = Array(base.lowercased()), rhs = Array(candidate.lowercased())
    let limit = max(lhs.count, rhs.count) <= 4 ? 1 : min(8, max(1, max(lhs.count, rhs.count) / 5))
    guard abs(lhs.count - rhs.count) <= limit else { return false }
    return distance(lhs, rhs) <= limit
  }
  private static func distance(_ a: [Character], _ b: [Character]) -> Int {
    var row = Array(0...b.count)
    for (i, c) in a.enumerated() {
      var next = [i + 1]
      for (j, d) in b.enumerated() { next.append(min(next[j] + 1, row[j + 1] + 1, row[j] + (c == d ? 0 : 1))) }
      row = next
    }
    return row[b.count]
  }
}
// A per-recording monitor, fed synchronously by the mic tap. It never retains PCM.
// A deliberately low peak threshold is a quiet-audio test, not a speech classifier.
private final class SpeechCaptureActivity: @unchecked Sendable {
  struct Snapshot {
    var lastCapture: TimeInterval? = nil
    var lastNonQuiet: TimeInterval? = nil
    var quietDuration: TimeInterval = 0
    var signalDuration: TimeInterval = 0
  }
  private let lock = NSLock()
  private var state = Snapshot()
  func snapshot() -> Snapshot { lock.lock(); defer { lock.unlock() }; return state }
  func resetQuiet() { lock.lock(); state.quietDuration = 0; state.signalDuration = 0; lock.unlock() }
  func resetSignal() { lock.lock(); state.signalDuration = 0; lock.unlock() }
  func record(now: TimeInterval, duration: TimeInterval, quiet: Bool) {
    guard now.isFinite, duration.isFinite, duration > 0, duration <= 1 else { return }
    lock.lock(); defer { lock.unlock() }
    if let previous = state.lastCapture, now < previous { return }
    if let previous = state.lastCapture, now - previous > max(0.5, duration * 3) {
      state.quietDuration = 0; state.signalDuration = 0
    }
    state.lastCapture = now
    if quiet {
      state.quietDuration = min(10, state.quietDuration + duration)
      if state.quietDuration >= 2 { state.signalDuration = 0 }
    } else {
      state.quietDuration = 0; state.lastNonQuiet = now
      state.signalDuration = min(10, state.signalDuration + duration)
    }
  }
  func observe(_ buffer: AVAudioPCMBuffer) {
    let sampleRate = buffer.format.sampleRate
    let frames = Int(buffer.frameLength)
    guard sampleRate.isFinite, sampleRate >= 1, frames > 0 else { return }
    let quiet = Self.isQuiet(buffer, channels: Int(buffer.format.channelCount))
    record(now: ProcessInfo.processInfo.systemUptime, duration: Double(frames) / sampleRate, quiet: quiet)
  }
  static func isQuiet(_ buffer: AVAudioPCMBuffer, channels: Int) -> Bool {
    let count = Int(buffer.frameLength), stride = buffer.stride
    guard count > 0, count <= 32_768, (1...8).contains(channels), (1...8).contains(stride) else { return false }
    if let samples = buffer.floatChannelData {
      for channel in 0..<channels { for index in 0..<count {
        let x = samples[channel][index * stride]
        if !x.isFinite || abs(x) > 0.001 { return false }
      } }
      return true
    }
    if let samples = buffer.int16ChannelData {
      for channel in 0..<channels { for index in 0..<count {
        if abs(Int(samples[channel][index * stride])) > 32 { return false }
      } }
      return true
    }
    return false // Unsupported audio format is never assumed to be silence.
  }
}
// A single mic tap owns one router. Only audio received between requests is
// copied (owned PCM), in order, within a bounded 10-second handoff buffer.
private final class SpeechRequestRouter: @unchecked Sendable {
  private let lock = NSLock()
  private var current: SFSpeechAudioBufferRecognitionRequest?
  private var pending: [AVAudioPCMBuffer] = []
  private var pendingFrames = 0
  private var pendingBytes = 0
  private var cancelled = false
  private var closed = false
  private var failed = false
  var bufferedCount: Int { lock.lock(); defer { lock.unlock() }; return pending.count }
  var captureClosed: Bool { lock.lock(); defer { lock.unlock() }; return closed }
  var captureFailed: Bool { lock.lock(); defer { lock.unlock() }; return failed }
  func append(_ buffer: AVAudioPCMBuffer) -> Bool {
    lock.lock(); defer { lock.unlock() }
    // A failure is reported once to the owning session. Cancellation is explicit.
    guard !failed, !closed, !cancelled else { return true }
    if let current { current.append(buffer); return true }
    let frames = Int(buffer.frameLength)
    #if canImport(AVFoundation)
    let limit = Int(min(1_920_000, max(1, buffer.format.sampleRate * 10)))
    let byteCount = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList).reduce(0) { $0 + Int($1.mDataByteSize) }
    #else
    let limit = 480_000
    let byteCount = frames * 4
    #endif
    guard frames > 0, pending.count < 1000, pendingFrames <= limit - frames,
      byteCount > 0, pendingBytes <= 8 * 1024 * 1024 - byteCount, let copy = Self.copy(buffer) else { failed = true; return false }
    pending.append(copy); pendingFrames += frames; pendingBytes += byteCount; return true
  }
  func pause() {
    lock.lock(); let old = current; current = nil; lock.unlock()
    old?.endAudio()
  }
  func attach(_ request: SFSpeechAudioBufferRecognitionRequest) {
    lock.lock()
    for buffer in pending { request.append(buffer) }
    pending.removeAll(); pendingFrames = 0; pendingBytes = 0
    let ended = closed || failed || cancelled
    if !ended { current = request }
    lock.unlock()
    if ended { request.endAudio() }
  }
  func closeCapture() {
    lock.lock(); closed = true; let old = current; current = nil; lock.unlock(); old?.endAudio()
  }
  func discardBuffered() { lock.lock(); pending.removeAll(); pendingFrames = 0; pendingBytes = 0; lock.unlock() }
  func cancelPending() { lock.lock(); cancelled = true; pending.removeAll(); pendingFrames = 0; pendingBytes = 0; lock.unlock() }
  private static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
    #if canImport(AVFoundation)
    guard let owned = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return nil }
    owned.frameLength = buffer.frameLength
    let src = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
    let dst = UnsafeMutableAudioBufferListPointer(owned.mutableAudioBufferList)
    guard src.count == dst.count else { return nil }
    for index in src.indices {
      let a = src[index], b = dst[index]
      guard a.mDataByteSize <= b.mDataByteSize, let from = a.mData, let to = b.mData else { return nil }
      memcpy(to, from, Int(a.mDataByteSize))
    }
    return owned
    #else
    return buffer // Only the Linux fixture uses non-recycled synthetic buffers.
    #endif
  }
}
private final class SpeechResourceSafety {
  var engine: AVAudioEngine?
  var installed = false
  var gate: LiveCaptureLoss?
  var router: SpeechRequestRouter?
  var task: SFSpeechRecognitionTask?
  var speaker: AVSpeechSynthesizer?
  var audioOwner: UUID?
  var audioActive = false
  deinit {
    let router = router
    router?.cancelPending()
    gate?.closeInput { router?.closeCapture(); router?.discardBuffered() }
    if installed { engine?.inputNode.removeTap(onBus: 0) }
    if engine?.isRunning == true { engine?.stop() }
    task?.cancel()
    let speaker = speaker, owner = audioOwner, activated = audioActive
    Task { @MainActor in
      speaker?.stopSpeaking(at: .immediate)
      guard let owner, MediaWorkerGate.shared.owns(owner) else { return }
      if activated { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
      MediaWorkerGate.shared.release(owner)
    }
  }
}

enum ImageOCR {
  // Normal work is serial. A stalled lane can be quarantined once, with a
  // separate fixed recovery lane and a hard total of two retained native jobs.
  private static let imageWorkers = (0..<OCRWorkAdmission.capacity).map {
    DispatchQueue(label: "LinguaBridge.OCR.preprocess.\($0)", qos: .userInitiated)
  }
  private static let admission = OCRWorkAdmission()
  private final class VisionCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var request: VNRecognizeTextRequest?
    private let ticket: UUID
    init(ticket: UUID) { self.ticket = ticket }
    func install(_ value: VNRecognizeTextRequest) throws {
      lock.lock(); defer { lock.unlock() }
      guard !cancelled else { throw CancellationError() }
      request = value
    }
    func check() throws {
      lock.lock(); defer { lock.unlock() }
      if cancelled { throw CancellationError() }
    }
    func cancel() {
      lock.lock()
      guard !cancelled else { lock.unlock(); return }
      cancelled = true
      let needsNativeCancel = request != nil
      // Mark before unlocking: the worker cannot clear its request and release
      // the ticket ahead of a scheduled native cancellation.
      ImageOCR.admission.abandon(ticket, nativeCancel: needsNativeCancel)
      lock.unlock()
      if needsNativeCancel {
        DispatchQueue.global(qos: .utility).async { [self] in cancelNative() }
      }
    }
    private func cancelNative() {
      defer { ImageOCR.admission.nativeCancelFinished(ticket) }
      lock.lock(); let value = request; lock.unlock()
      value?.cancel()
    }
    func clear() { lock.lock(); request = nil; lock.unlock() }
  }
  private static func recognize<T: Sendable>(waitForDrain: Bool = false,
      _ work: @escaping @Sendable (VisionCancellation) throws -> T) async throws -> T {
    try Task.checkCancellation()
    guard let ticket = admission.reserve() else { throw AppError(message: "文字识别任务繁忙或系统仍在清理，请稍后重试；长期无响应请重新打开 App") }
    guard let lane = admission.lane(for: ticket) else {
      admission.release(ticket); throw AppError(message: "文字识别任务已失效，请重试")
    }
    let imageWorker = imageWorkers[lane]
    let cancellation = VisionCancellation(ticket: ticket)
    let deadline = ContinuousClock().now.advanced(by: .seconds(30))
    let message = "文字识别或图片处理超时，请重试；系统任务可能仍在清理"
    let reply = NativeDeadlineReply<T>()
    // FileRepresentation's borrowed URL must remain valid until native reading
    // really ends. That special path cannot return early, even on cancellation.
    if waitForDrain {
      let timer = Task.detached {
        do { try await ContinuousClock().sleep(until: deadline) } catch { return }
        cancellation.cancel()
      }
      defer { timer.cancel() }
      do {
        return try await withTaskCancellationHandler(operation: {
        let result = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
          imageWorker.async {
            let result: Result<T, Error> = autoreleasepool {
              defer { cancellation.clear() }
              return Result {
                try cancellation.check()
                guard ContinuousClock().now < deadline else { throw AppError(message: message) }
                let value = try work(cancellation)
                guard ContinuousClock().now < deadline else { throw AppError(message: message) }
                try cancellation.check(); return value
              }
            }
            admission.release(ticket)
            continuation.resume(with: result)
          }
        }
        try Task.checkCancellation()
        return result
        }, onCancel: { cancellation.cancel() })
      } catch {
        try Task.checkCancellation()
        if ContinuousClock().now >= deadline { throw AppError(message: message) }
        throw error
      }
    }
    imageWorker.async {
      let result: Result<T, Error> = autoreleasepool {
        defer { cancellation.clear() }
        return Result {
          try cancellation.check()
          guard ContinuousClock().now < deadline else { throw AppError(message: message) }
          let value = try work(cancellation)
          try cancellation.check()
          guard ContinuousClock().now < deadline else { throw AppError(message: message) }
          return value
        }
      }
      // A timed-out caller never releases this slot. Only the worker does.
      admission.release(ticket)
      reply.finish(result)
    }
    return try await reply.wait(until: deadline, message: message, onAbandon: { cancellation.cancel() })
  }
  private static func preprocess<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T? {
    try? await recognize { cancellation in try cancellation.check(); return work() }
  }
  @MainActor static func read(_ original: UIImage, languages: [String] = []) async throws -> String
  {
    let image = try await upright(original)
    try Task.checkCancellation()
    guard let cg = image.cgImage else { throw AppError(message: "无法读取图片") }
    let orientations: [UIImage.Orientation: CGImagePropertyOrientation] = [
      .up: .up, .down: .down, .left: .left, .right: .right, .upMirrored: .upMirrored,
      .downMirrored: .downMirrored, .leftMirrored: .leftMirrored, .rightMirrored: .rightMirrored,
    ]
    let orientation = orientations[image.imageOrientation] ?? .up
    return try await recognize { cancellation in
      let r = VNRecognizeTextRequest()
      r.recognitionLevel = .accurate
      r.recognitionLanguages = try Self.supportedLanguages(languages, request: r)
      r.automaticallyDetectsLanguage = true
      r.usesLanguageCorrection = true
      try cancellation.install(r)
      try cancellation.check()
      try VNImageRequestHandler(cgImage: cg, orientation: orientation).perform([r])
      let candidates = try OCRPostprocess.compactMap(r.results ?? [], check: cancellation.check) {
        $0.topCandidates(1).first?.string
      }
      let t = candidates.joined(separator: "\n")
      guard !t.isEmpty else { throw AppError(message: "未识别到文字") }
      return t
    }
  }
}

// Voice identifiers are stored per language; unavailable voices fall back to the system default.
enum SpeechVoices {
  static func key(_ locale: String) -> String { "speechVoice." + locale }
  static func available(locale: String) -> [AVSpeechSynthesisVoice] {
    let prefix = locale.split(separator: "-").first.map(String.init) ?? locale
    return AVSpeechSynthesisVoice.speechVoices().filter {
      $0.language == locale || $0.language.hasPrefix(prefix + "-")
    }.sorted { ($0.language, $0.name, $0.identifier) < ($1.language, $1.name, $1.identifier) }
  }
  static func selected(locale: String) -> AVSpeechSynthesisVoice? {
    if let id = UserDefaults.standard.string(forKey: key(locale)),
      let voice = available(locale: locale).first(where: { $0.identifier == id })
    {
      return voice
    }
    return AVSpeechSynthesisVoice(language: locale)
  }
}

extension ImageOCR {
  // ImageIO decodes a bounded thumbnail directly instead of rasterizing the entire photo first.
  @MainActor static func downsample(_ data: Data) async -> UIImage? {
    guard !Task.isCancelled else { return nil }
    let image = await preprocess { Self.decodeThumbnail(data) }
    return Task.isCancelled ? nil : (image ?? nil)
  }
  // The transferred file is valid only inside the FileRepresentation importer.
  // Read and decode it there, on the same bounded worker used by other OCR.
  static func importedPhoto(_ url: URL, limit: Int) async throws -> UIImage {
    try await recognize(waitForDrain: true) { cancellation in
      let data = try OCRPhotoImport.read(url, limit: limit, check: cancellation.check)
      try cancellation.check()
      guard let image = Self.decodeThumbnail(data) else { throw OCRPhotoImport.Failure.invalid }
      return image
    }
  }
  private static func boundedSource(_ data: Data) -> CGImageSource? {
    guard !data.isEmpty, data.count <= OCRPhotoImport.photoLimit,
      let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
      let width = properties[kCGImagePropertyPixelWidth as String] as? NSNumber,
      let height = properties[kCGImagePropertyPixelHeight as String] as? NSNumber,
      OCRRasterBudget.sourceAllowed(width: width.doubleValue, height: height.doubleValue)
    else { return nil }
    return source
  }
  static func validEncodedImage(_ data: Data) -> Bool { boundedSource(data) != nil }
  private static func decodeThumbnail(_ data: Data) -> UIImage? {
    guard let source = boundedSource(data),
      let thumb = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: OCRRasterBudget.uprightLimit, kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary),
      thumb.width <= OCRRasterBudget.uprightLimit, thumb.height <= OCRRasterBudget.uprightLimit
    else { return nil }
    return UIImage(cgImage: thumb)
  }
  static func supportedLanguages(_ selected: [String], request: VNRecognizeTextRequest) throws -> [String] {
    guard let supported = try? request.supportedRecognitionLanguages(), !supported.isEmpty else {
      throw AppError(message: "无法查询系统支持的文字识别语言，请稍后重试")
    }
    let result = ImageOCRLanguagePolicy.select(selected, supported: supported)
    guard !result.isEmpty else { throw AppError(message: "当前系统不支持所选文字识别语言") }
    return result
  }

  // Normalize orientation and cap resolution before OCR, so boxes match the displayed image.
  @MainActor static func upright(_ image: UIImage) async throws -> UIImage {
    try Task.checkCancellation()
    let width = Double(image.size.width * image.scale), height = Double(image.size.height * image.scale)
    guard OCRRasterBudget.sourceAllowed(width: width, height: height) else {
      throw AppError(message: "图片尺寸超出文字识别安全范围")
    }
    // ImageIO thumbnails are already normalized. Avoid another bitmap for
    // opaque, scale-one images; transparent images still use white compositing.
    if image.imageOrientation == .up, image.scale == 1, let cg = image.cgImage,
       cg.width <= OCRRasterBudget.uprightLimit, cg.height <= OCRRasterBudget.uprightLimit,
       [.none, .noneSkipFirst, .noneSkipLast].contains(cg.alphaInfo) {
      return image
    }
    let prepared = try await recognize { cancellation in
      try cancellation.check()
      return Self.rasterizeUpright(image)
    }
    try Task.checkCancellation()
    guard let cg = prepared.cgImage, OCRRasterBudget.positionedAllowed(width: cg.width, height: cg.height),
          prepared.imageOrientation == .up else { throw AppError(message: "无法安全预处理图片") }
    return prepared
  }
  private static func rasterizeUpright(_ image: UIImage) -> UIImage {
    let scale = min(
      1, CGFloat(OCRRasterBudget.uprightLimit) / max(1, max(image.size.width * image.scale, image.size.height * image.scale)))
    let size = CGSize(
      width: max(1, image.size.width * image.scale * scale),
      height: max(1, image.size.height * image.scale * scale))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    return UIGraphicsImageRenderer(size: size, format: format).image { context in
      UIColor.white.setFill()
      context.fill(CGRect(origin: .zero, size: size))
      image.draw(in: CGRect(origin: .zero, size: size))
    }
  }
  static func positioned(_ image: UIImage, languages: [String] = [], allowEmpty: Bool = false) async throws
    -> [PositionedLine]
  {
    guard let cg = image.cgImage, image.imageOrientation == .up,
          OCRRasterBudget.positionedAllowed(width: cg.width, height: cg.height) else {
      throw AppError(message: "图片未完成预处理或尺寸超出文字识别安全范围")
    }
    try Task.checkCancellation()
    return try await recognize { cancellation in
      let r = VNRecognizeTextRequest()
      r.recognitionLevel = .accurate
      r.recognitionLanguages = try Self.supportedLanguages(languages, request: r)
      r.automaticallyDetectsLanguage = true
      r.usesLanguageCorrection = true
      try cancellation.install(r)
      try cancellation.check()
      try VNImageRequestHandler(cgImage: cg, orientation: .up).perform([r])
      try cancellation.check()
      let candidates: [(box: OCRNormalizedBox, text: String)] = try OCRPostprocess.compactMap(r.results ?? [], check: cancellation.check) { observation in
        let b = observation.boundingBox
        guard let box = OCRNormalizedBox(x: Double(b.origin.x), bottom: Double(b.origin.y),
          width: Double(b.size.width), height: Double(b.size.height)),
          let text = observation.topCandidates(1).first?.string, !text.isEmpty else { return nil }
        return (box, text)
      }
      let observations = candidates.sorted { a, b in
        if a.box.row != b.box.row { return a.box.row > b.box.row }
        return a.box.x < b.box.x
      }
      let lines: [PositionedLine] = try OCRPostprocess.compactMap(observations.enumerated(), check: cancellation.check) { (i, o) in
        .init(id: i, text: o.text, x: o.box.x, y: o.box.y, width: o.box.width, height: o.box.height)
      }
      guard allowEmpty || !lines.isEmpty else { throw AppError(message: "未识别到文字") }
      return lines
    }
  }
}
