import SwiftUI
import Combine
import UIKit
import AVKit
import AVFoundation
import CoreMedia
import CoreVideo
import Translation

// MARK: - ClusterD pure PiP playback tracker (extracted by region smoke)
// Pure model of the AVPictureInPictureController playback lifecycle. The
// PiP model feeds it every delegate/user event that mutates its own
// playing/active state, so the host cross-app status follows the real
// system lifecycle instead of assuming playback. Captions flow only while
// the system confirms PiP active and playback is not paused.
struct RegionPiPPlaybackTracker: Equatable {
  enum Event: Equatable {
    case prepared, didStart, setPlaying(Bool), userPause, userResume, closed
  }
  private(set) var systemActive = false
  private(set) var playing = false
  private(set) var terminated = false
  var isFlowing: Bool { systemActive && playing && !terminated }
  mutating func apply(_ event: Event) {
    switch event {
    case .prepared:
      guard !terminated else { return }
      playing = true
    case .didStart:
      guard !terminated else { return }
      systemActive = true
    case .setPlaying(let value):
      guard !terminated else { return }
      playing = value
    case .userPause:
      guard systemActive, playing, !terminated else { return }
      playing = false
    case .userResume:
      guard systemActive, !playing, !terminated else { return }
      playing = true
    case .closed:
      systemActive = false; playing = false; terminated = true
    }
  }
}
// MARK: - ClusterD pure PiP playback tracker end

// Isolated native renderer. Demo mode is synthetic; an explicit foreground-only
// one-shot caption handoff is allowed after capture configuration is removed.
// No microphone or OCR processing enters the renderer. Dynamic cloud mode
// uses a separately approved host-only driver; the extension never receives credentials.
// Only an explicitly authorized foreground capture session may supply live text.
// Closures read the host's current state; no copied transcript or background task.
@MainActor struct RegionLivePiPInput {
  let root: UUID
  let allowed: () -> Bool
  let cue: () -> RegionLiveRenderCue?
  // Nil preserves the existing foreground-only renderer. Only the native
  // capture experiment may supply background consent and close cleanup.
  var backgroundAllowed: (() -> Bool)? = nil
  var onClose: (() -> Void)? = nil
}

// Host-side dynamic Apple or explicitly approved HTTPS translation. No API
// requests in the OCR extension, no cloud fallback, no keepalive. Only system-confirmed active PiP
// admits a request. Native availability and background scheduling are unverified.
@MainActor private final class RegionDynamicAppleDriver {
  let config: RegionCaptureConfig
  let channel: RegionCaptureChannel
  private let cloud: RegionDynamicCloudAuthorization?
  private let cloudStillAuthorized: @MainActor @Sendable () -> Bool
  private var engineAllowed: Bool {
    if config.isCloudDynamicDiagnostic {
      guard let cloud, cloud.binds(sessionID: config.id, sourceID: config.language, targetID: config.appleDynamicTarget ?? "") else { return false }
      return cloudStillAuthorized()
    }
    return cloud == nil
  }
  private let rendererID = UUID()
  private static var nativeOwner: UUID?
  private var gate = RegionDynamicAppleGate()
  private var reusePolicy = RegionDynamicReusePolicy()
  private var task: Task<Void, Never>?
  private var deadline: ContinuousClock.Instant?
  private var closed = false
  private(set) var failure: String?
  init(config: RegionCaptureConfig, channel: RegionCaptureChannel, cloud: RegionDynamicCloudAuthorization?, cloudStillAuthorized: @escaping @MainActor @Sendable () -> Bool) {
    self.config = config; self.channel = channel; self.cloud = cloud; self.cloudStillAuthorized = cloudStillAuthorized
  }
  private func current() -> RegionDynamicAppleCue? {
    let now = Date().timeIntervalSince1970
    return RegionDynamicAppleCue.current(channel.latest(for: config, now: now), config: config, now: now)
  }
  func update(allowed: @escaping @MainActor @Sendable () -> Bool) {
    guard !closed, failure == nil else { return }
    guard engineAllowed else { failure = "翻译引擎授权已失效；请重新确认"; close(); return }
    if let deadline, ContinuousClock().now >= deadline {
      failure = "动态翻译请求超时；字幕已停止，请检查引擎后重试"; close(); return
    }
    let playbackAllowed = allowed()
    if !playbackAllowed { reusePolicy.clearCache() }
    let next = playbackAllowed ? current() : nil
    reusePolicy.tick(now: ProcessInfo.processInfo.systemUptime, activeRun: next?.run)
    if gate.select(next) { task?.cancel() }
    guard allowed(), task == nil, let selected = gate.selected else { return }
    // Never consume a rate slot or start work for an already attempted cue.
    guard gate.canBegin else { return }
    let uptime = ProcessInfo.processInfo.systemUptime
    if let cached = reusePolicy.lookup(selected, now: uptime) {
      guard allowed(), engineAllowed else { return }
      _ = gate.reuse(cached, current: current())
      return
    }
    guard Self.nativeOwner == nil else {
      failure = "上一动态翻译请求仍在退出；请稍后重新打开字幕页"; close(); return
    }
    guard let pair = config.appleDynamicPair, allowed(), engineAllowed, current() == selected,
      reusePolicy.admit(cloud: cloud != nil, now: uptime), let work = gate.begin() else { return }
    Self.nativeOwner = work.id
    let limit = ContinuousClock().now.advanced(by: .seconds(10))
    deadline = limit
    task = Task { @MainActor in
      defer { if Self.nativeOwner == work.id { Self.nativeOwner = nil } }
      var result: String?
      var errorMessage: String?
      do {
        if let cloud = self.cloud {
          guard let source = Language.all.first(where: { $0.id == pair.source.rawValue }),
                let target = Language.all.first(where: { $0.id == pair.target.rawValue }) else { throw AppError(message: "无效语言组合") }
          result = try await cloud.translate(work.cue.source, from: source.english, to: target.english) {
            !self.closed && self.engineAllowed && allowed() && ContinuousClock().now < limit && self.gate.authorizes(work, current: self.current())
          }
        } else {
        result = try await AppleTranslationCallGate.shared.translate(id: work.id, deadline: limit, isCurrent: {
          !self.closed && self.engineAllowed && allowed() && self.gate.authorizes(work, current: self.current())
        }) {
          #if compiler(>=6.2)
          if #available(iOS 26.0, *) {
            let session = TranslationSession(installedSource: Locale.Language(identifier: pair.source.rawValue), target: Locale.Language(identifier: pair.target.appleID))
            // Direct sessions cannot download missing packs or present download UI.
            return try await session.translate(work.cue.source).targetText
          }
          #endif
          throw AppError(message: "当前系统或 SDK 不支持无界面 Apple 离线翻译")
        }
        }
      } catch {
        if !Task.isCancelled, !self.closed, self.engineAllowed, allowed(), self.gate.authorizes(work, current: self.current()) {
          // Do not surface potentially sensitive native error text.
          errorMessage = self.cloud == nil ? "Apple 离线翻译失败；请先在前台检查所选语言包" : "云端翻译失败；字幕已停止，不自动重试。已发送请求可能计费"
        }
      }
      if !Task.isCancelled, !self.closed, self.engineAllowed, allowed(), self.gate.authorizes(work, current: self.current()), ContinuousClock().now >= limit {
        errorMessage = "动态翻译请求超时；字幕已停止，请检查引擎后重试"
      }
      let stillCurrent = !Task.isCancelled && !self.closed && self.engineAllowed && allowed() && ContinuousClock().now < limit
      if self.gate.finish(work, result: stillCurrent ? result : nil, current: stillCurrent ? self.current() : nil),
        let caption = self.gate.caption {
        self.reusePolicy.remember(caption, now: ProcessInfo.processInfo.systemUptime)
      }
      self.deadline = nil; self.task = nil
      if let errorMessage { self.failure = errorMessage; self.close() }
    }
  }
  // P2-E: latest extension-written broadcast lifecycle for the four-state
  // product status. Polled, never pushed; nil until the extension writes.
  func broadcastState() -> RegionBroadcastState? {
    channel.broadcastStatus(for: config)?.state
  }
  // Re-read the producer mailbox at every render boundary, not just at launch.
  func visible(allowed: Bool) -> RegionDynamicAppleCaption? {
    guard allowed, engineAllowed, !closed, failure == nil else { return nil }
    return gate.visible(current: current())
  }
  func authorizeDisplay(_ caption: RegionDynamicAppleCaption, displayedText: String, allowed: Bool) -> Bool {
    guard visible(allowed: allowed) == caption, RegionDynamicPageState.safePages([displayedText]),
      let digest = RegionFeedbackLease.nativeDigest(sessionID: config.id, text: displayedText) else { return false }
    do {
      try channel.publishFeedback(.init(sessionID: config.id, rendererID: rendererID,
        created: ProcessInfo.processInfo.systemUptime, digest: digest), for: config)
      return visible(allowed: allowed) == caption
    } catch RegionMailboxLockError.timedOut {
      // The enqueue caller flushes the layer on false. Preserve the active
      // owner, but never render unprotected text or renew its lease.
      return false
    } catch { failure = "字幕反馈保护失败；字幕已停止"; close(); return false }
  }
  // Drop only optional reuse storage; do not cancel the active cue, release
  // a native worker slot, reset cloud admission timing or authorize a new call.
  func memoryWarning() { reusePolicy.clearCache() }
  func close() {
    guard !closed else { return }
    closed = true; reusePolicy.clearCache(); gate.select(nil); task?.cancel()
    // Keep ownership of any native task until its real completion; the shared
    // AppleTranslationCallGate also retains the native call slot.
    try? channel.revokeFeedback(for: config, rendererID: rendererID)
  }
}

private final class RegionPiPSurface: UIView {
  override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
  var videoLayer: AVSampleBufferDisplayLayer? { layer as? AVSampleBufferDisplayLayer }
  var attachmentLifetime = RegionPiPSurfaceLifetime()
  var onDismantle: (@MainActor () -> Void)?
}

// AVPictureInPictureSampleBufferPlaybackDelegate witnesses are nonisolated
// and may be called off the main actor; the paused state they report is
// mirrored into this lock-protected snapshot from the main actor.
private final class RegionPiPPausedSnapshot: @unchecked Sendable {
  private let lock = NSLock()
  private var controllerID: ObjectIdentifier?
  private var terminated = false
  private var playing = true
  func sync(controllerID: ObjectIdentifier?, terminated: Bool, playing: Bool) {
    lock.lock(); self.controllerID = controllerID; self.terminated = terminated; self.playing = playing; lock.unlock()
  }
  func isPaused(controllerID: ObjectIdentifier) -> Bool {
    lock.lock(); defer { lock.unlock() }
    return self.controllerID != controllerID || terminated || !playing
  }
}

@MainActor private final class RegionPiPModel: NSObject, ObservableObject,
  AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
  @Published private(set) var possible = false
  @Published private(set) var canPrepare = false
  @Published private(set) var active = false
  @Published private(set) var prepared = false
  @Published private(set) var starting = false
  // Real PiP playback lifecycle for the host cross-app status; fed by the
  // same delegate/user events that mutate playing/active below.
  @Published private(set) var playbackTracker = RegionPiPPlaybackTracker()
  @Published private(set) var status = "未启动：点“开始”准备画中画字幕"
  private var controller: AVPictureInPictureController?
  // The media gate admits only one prepared PiP owner. Retain the retiring
  // model (delegate is weak) after SwiftUI dismissal until native acknowledgement.
  private static var retiringOwner: RegionPiPModel?
  private var retiringController: AVPictureInPictureController?
  private var retiringLayer: AVSampleBufferDisplayLayer?
  private var retiringAwaitingStartFailure = false
  private var retiringHandledLateStart = false
  private var retirementTask: Task<Void, Never>?
  @Published private(set) var retirementNeedsAttention = false
  @Published private(set) var retiring = false
  private weak var videoLayer: AVSampleBufferDisplayLayer?
  private var playing = true
  private var audioOwner: UUID?
  private var audioRoot: UUID?
  private var oldAudio: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
  private var audioResetFence = RegionPiPAudioResetFence()
  private var audioResetObservation: AnyCancellable?
  private var startDeadline: TimeInterval?
  private var origin = ProcessInfo.processInfo.systemUptime
  private var lastPTS = CMTime.invalid
  private var generation = UUID()
  private var captionAuthorization: RegionNativeCaptionAuthorization?
  private var captureStopped: (() -> Bool)?
  private var realMode = false
  private var liveInput: RegionLivePiPInput?
  private var livePollTask: Task<Void, Never>?
  private var liveRaster = RegionLiveRasterCache<Raster>()
  private var liveRenderGate = RegionLiveRenderGate()
  private var staticRaster = RegionLiveRasterCache<Raster>()
  private var preferredCaptionMaximum = RegionPiPCaptionLayout.standardMaximum
  private var captionStyle = RegionPiPCaptionStyle.standard
  private var previewPages = RegionPiPPreviewPages()
  private var renderRecovery = RegionPiPRenderRecovery()
  private var dynamicDriver: RegionDynamicAppleDriver?
  private var dynamicRaster = RegionDynamicRasterCache<Raster>()
  private var dynamicPages = RegionDynamicPageState()
  private var hasAttached = false
  private var terminated = false
  private let pausedSnapshot = RegionPiPPausedSnapshot()
  private func syncPausedSnapshot() {
    pausedSnapshot.sync(controllerID: controller.map { ObjectIdentifier($0) }, terminated: terminated, playing: playing)
  }
  private var probeLifecycle = RegionPiPProbeLifecycle()
  private var probeLabel: ((inout RegionPiPProbeLifecycle) -> String?)?
  private var probeCleanup: (() -> Void)?
  @Published private(set) var probeStatus = "尚未收到广播帧"

  private func configure(caption: RegionPiPCaption?, captureStopped: @escaping () -> Bool,
                 probeLabel: ((inout RegionPiPProbeLifecycle) -> String?)? = nil, probeCleanup: (() -> Void)? = nil) {
    self.probeLabel = probeLabel; self.probeCleanup = probeCleanup
    self.captionAuthorization = caption.map { RegionNativeCaptionAuthorization(caption: $0) }; self.realMode = caption != nil; self.captureStopped = captureStopped
    if realMode { status = "真实译文已交接，请在有效期内准备画中画" }
  }

  func attach(_ layer: AVSampleBufferDisplayLayer, caption: RegionPiPCaption?,
              captureStopped: @escaping () -> Bool,
              probeLabel: ((inout RegionPiPProbeLifecycle) -> String?)?, probeCleanup: (() -> Void)?,
              liveInput: RegionLivePiPInput? = nil, dynamicConfig: RegionCaptureConfig? = nil, dynamicChannel: RegionCaptureChannel? = nil, dynamicCloud: RegionDynamicCloudAuthorization? = nil, cloudStillAuthorized: @escaping @MainActor @Sendable () -> Bool = { false }) {
    guard !terminated else { return }
    guard !hasAttached else {
      if videoLayer !== layer { close(); status = "显示界面已重建，请重新打开字幕页" }
      return
    }
    hasAttached = true
    configure(caption: caption, captureStopped: captureStopped, probeLabel: probeLabel, probeCleanup: probeCleanup)
    self.liveInput = liveInput
    if let dynamicConfig, dynamicConfig.isAppleDynamicDiagnostic, let dynamicChannel {
      dynamicDriver = RegionDynamicAppleDriver(config: dynamicConfig, channel: dynamicChannel, cloud: dynamicCloud, cloudStillAuthorized: cloudStillAuthorized)
    }
    realMode = realMode || liveInput != nil
    videoLayer = layer
    layer.videoGravity = .resizeAspect
    guard AVPictureInPictureController.isPictureInPictureSupported() else {
      close(); status = "本机不支持系统画中画"; return
    }
    let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer, playbackDelegate: self)
    let pip = AVPictureInPictureController(contentSource: source)
    pip.delegate = self
    pip.requiresLinearPlayback = true
    pip.canStartPictureInPictureAutomaticallyFromInline = false
    controller = pip; canPrepare = true; syncPausedSnapshot()
    status = "准备后检查系统是否允许启动画中画"
  }
  func detach(_ layer: AVSampleBufferDisplayLayer) {
    // An obsolete surface cannot stop a different model/controller.
    guard videoLayer === layer, !terminated else { return }
    close()
  }
  // Observe for the audio token lifetime, not the SwiftUI view lifetime.
  // Apple posts media reset on the main thread. The fallback handles any
  // unexpected off-main delivery without capturing the Notification itself.
  private func observeAudioReset(owner: UUID) {
    audioResetFence.bind(owner)
    audioResetObservation = NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
      .sink { @Sendable [weak self] _ in
        if Thread.isMainThread {
          MainActor.assumeIsolated { self?.receiveAudioReset(owner: owner) }
        } else {
          Task { @MainActor [weak self] in self?.receiveAudioReset(owner: owner) }
        }
      }
  }
  private func receiveAudioReset(owner: UUID) {
    guard audioResetFence.accepts(owner), audioOwner == owner else { return }
    mediaServicesReset()
  }
  // Explicit opt-in; mix with other audio rather than intentionally silence a
  // user's player. Do not start a silent audio stream to keep a process alive.
  func prepare() {
    guard controller != nil, !prepared, !starting, !active, UIApplication.shared.applicationState == .active else { return }
    guard captureStopped?() == true else { status = liveInput != nil ? "当前连续字幕会话已失效" : "请先停止系统录屏或投屏，并清理区域识别配置"; return }
    if realMode, !realAllowed(foreground: true, requireText: false) {
      close(); status = "译文预览已过期"; return
    }
    guard validateProbe() else { return }
    let session = AVAudioSession.sharedInstance()
    // A deactivated microphone may leave its category behind. The explicit
    // app-wide owner, not category equality, arbitrates known features.
    if let old = Self.retiringOwner {
      if old.retirementNeedsAttention {
        old.retryRetirement()
        status = "已重新请求旧画中画退出；确认系统画中画关闭后再准备，若仍卡住请重启 App"
      } else { status = "等待旧画中画退出；系统确认后再准备" }
      return
    }
    let acquired: UUID?
    if let liveInput { acquired = MediaWorkerGate.shared.acquireRenderer(of: liveInput.root) }
    else { acquired = MediaWorkerGate.shared.acquire() }
    guard let owner = acquired else {
      status = "其他录音、同传、朗读或音视频任务仍在处理，请先停止后重试"; return
    }
    audioOwner = owner; audioRoot = liveInput?.root
    oldAudio = (session.category, session.mode, session.categoryOptions)
    observeAudioReset(owner: owner)
    do {
      try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
      guard !terminated, audioOwner == owner else { return }
      try session.setActive(true)
      guard !terminated, audioOwner == owner else { return }
      prepared = true; playing = true; playbackTracker.apply(.prepared); syncPausedSnapshot(); origin = ProcessInfo.processInfo.systemUptime
      if realMode, liveInput == nil, captionAuthorization?.authorize(at: origin, foreground: UIApplication.shared.applicationState == .active,
                                                    captureStopped: captureStopped?() == true) != true {
        close(); status = "译文预览授权失效"; return
      }
      status = "已准备，等待系统画中画可用"
      tick(foreground: true)
      if liveInput?.backgroundAllowed != nil, !terminated { startLivePolling() }
    } catch { close(); status = "音频会话准备失败：\(error.localizedDescription)；请重新打开字幕页" }
  }
  func start(foreground: Bool) {
    guard validateAudioConfiguration() else { return }
    guard foreground, UIApplication.shared.applicationState == .active, captureStopped?() == true else { close(); status = "前台或采集授权条件已失效"; return }
    if realMode, !realAllowed(foreground: foreground, requireText: true) {
      close(); status = "译文预览已过期"; return
    }
    let now = ProcessInfo.processInfo.systemUptime
    guard let controller, RegionPiPStartPolicy.canRequest(prepared: prepared, starting: starting, active: active,
      foreground: foreground && UIApplication.shared.applicationState == .active, captureAllowed: captureStopped?() == true,
      possible: controller.isPictureInPicturePossible, uptime: now) else {
      status = "系统暂未允许启动画中画"; return
    }
    guard validateProbe() else { return }
    starting = true; startDeadline = now + RegionPiPStartPolicy.timeout
    status = "正在请求系统启动画中画"
    controller.startPictureInPicture()
  }
  // Model-owned loop for native PiP; SwiftUI scene tasks are not a reliable
  // background clock. The OS can still suspend this loop.
  private func startLivePolling() {
    livePollTask?.cancel()
    livePollTask = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        do {
          guard let self, !self.terminated else { return }
          self.tick(foreground: UIApplication.shared.applicationState == .active)
        }
        do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
      }
    }
  }
  private var nativeBackgroundActive: Bool {
    liveInput?.backgroundAllowed?() == true && active && controller?.isPictureInPictureActive == true
  }
  func tick(foreground: Bool) {
    guard let controller, validateAudioConfiguration() else { return }
    if prepared, !realMode, captureStopped?() != true { close(); status = "采集授权条件已失效，浮窗已停止"; return }
    if realMode, !realAllowed(foreground: foreground, requireText: false) {
      close(); status = "真实译文已过期或离开前台，预览已停止"; return
    }
    // Check probe lifecycle even when paused, not yet prepared, or the layer
    // is backpressured. The diagnostic renderer never renews its own lease.
    guard validateProbe() else { return }
    guard prepared else { return }
    if possible != controller.isPictureInPicturePossible { possible = controller.isPictureInPicturePossible }
    if starting, let deadline = startDeadline, ProcessInfo.processInfo.systemUptime >= deadline {
      close(); status = "启动超时；关闭后重新打开字幕页再试"; return
    }
    let allowedDynamic = { [weak self] in self?.dynamicAllowed() == true }
    if let dynamicDriver {
      dynamicDriver.update(allowed: allowedDynamic)
      if let failure = dynamicDriver.failure { close(); status = failure; return }
      let current = dynamicDriver.visible(allowed: allowedDynamic())
      if dynamicRaster.select(current) { dynamicPages.clear(); videoLayer?.flushAndRemoveImage() }
    }
    // In the background, only a system-confirmed PiP playback can produce
    // these synthetic frames. This is not a background execution guarantee.
    // Revoke a changed/expired image even if playback is paused or the layer is full.
    let liveCue = liveInput?.cue()
    let liveText = liveCue?.text
    if liveInput != nil {
      let changed = liveRenderGate.select(liveCue)
      let pixelsChanged = liveRaster.select(liveText)
      if changed || pixelsChanged { videoLayer?.flushAndRemoveImage() }
    }
    // Style invalidation must precede pause and queue-backpressure checks.
    // Never leave old styled pixels in the layer while waiting for a new frame.
    updateCaptionStyle(RegionPiPCaptionStyle.load())
    guard (foreground || (active && controller.isPictureInPictureActive)), playing, let layer = videoLayer else { return }
    if layer.status == .failed { renderFault(layer); return }
    guard layer.isReadyForMoreMediaData else { return }
    let now = CMClockGetTime(CMClockGetHostTimeClock())
    guard !lastPTS.isValid || CMTimeCompare(now, lastPTS) > 0 else { return }
    let index = Int(max(0, ProcessInfo.processInfo.systemUptime - origin) / 3) % 3
    let captions = ["你好，欢迎使用画中画字幕。", "这是一条演示中文字幕。", "画中画不代表后台翻译已完成。"]
    let currentGeneration = generation
    let renderedProbeStatus = probeStatus
    let renderedDynamic = dynamicRaster.caption
    let display: String
    if dynamicDriver != nil {
      display = renderedDynamic?.text ?? "等待有效字幕"
    } else if probeLabel != nil {
      // A changing synthetic clock helps distinguish live rendering from a frozen last frame.
      let elapsed = Int(max(0, ProcessInfo.processInfo.systemUptime - origin))
      display = "并行诊断 · 测试\n\(probeStatus)\n刷新：\(elapsed)s"
    } else if liveInput != nil {
      display = liveText ?? ""
    } else if realMode {
      guard let authorized = captionAuthorization?.text(at: ProcessInfo.processInfo.systemUptime,
        foreground: foreground && UIApplication.shared.applicationState == .active,
        captureStopped: captureStopped?() == true) else { close(); status = "译文预览授权已结束"; return }
      display = authorized
    } else { display = captions[index] }
    guard !display.isEmpty || liveInput != nil else { return }
    let effectiveMaximum = captionStyle.maximum(renderHint: preferredCaptionMaximum)
    let theme = captionStyle.theme
    // Foreground live capture keeps whole-cue rendering. Dynamic diagnostic
    // paging retains full cue authorization and leases only the actual page.
    let oneShot = realMode && liveInput == nil && dynamicDriver == nil && probeLabel == nil
    let pageTime = ProcessInfo.processInfo.systemUptime
    var pageIndex: Int? = nil
    var rasterText = display
    if oneShot {
      let readable = min(32, effectiveMaximum)
      previewPages.select(display, font: effectiveMaximum) { value in
        Self.captionLayout(value, maximum: readable, minimum: readable, theme: theme) != nil
      }
      let selected = previewPages.proposedIndex(at: pageTime)
      if previewPages.pages.indices.contains(selected) {
        pageIndex = selected; rasterText = previewPages.pages[selected]
      }
    }
    var dynamicPageIndex: Int?
    if dynamicDriver != nil {
      let readable = min(32, effectiveMaximum)
      dynamicPages.select(renderedDynamic, font: effectiveMaximum) { value in
        Self.captionLayout(value, maximum: readable, minimum: readable, theme: theme) != nil
      }
      if let proposed = dynamicPages.proposed(at: pageTime) {
        dynamicPageIndex = proposed.0; rasterText = proposed.1
      }
    }
    // Bound temporary UIKit/CoreGraphics objects to one render iteration.
    autoreleasepool {
      // Keep the sample cadence and timestamps. Only the immutable pixels
      // and format are reusable, never the authorization or timed sample.
      let raster: Raster?
      let draw: (String) -> Raster? = { Self.draw($0, preferred: effectiveMaximum, theme: theme) }
      if dynamicDriver != nil { raster = dynamicRaster.image(text: rasterText, make: draw) }
      else if liveInput != nil { raster = liveRaster.image(make: draw) }
      else {
        _ = staticRaster.select(rasterText)
        raster = staticRaster.image(make: draw)
      }
      guard generation == currentGeneration, videoLayer === layer else { return }
      guard let raster, let sample = Self.frame(raster, pts: now) else {
        renderFault(layer); return
      }
      if let liveInput {
        // Drawing and sample allocation may take long enough for the
        // broadcast mailbox to change. Re-read immediately before enqueue.
        guard realAllowed(foreground: foreground, requireText: false) else {
          close(); status = "连续字幕授权已结束"; return
        }
        let current = liveInput.cue()
        guard liveRenderGate.permits(liveCue, current: current, allowed: true) else {
          liveRenderGate.select(current)
          _ = liveRaster.select(current?.text)
          layer.flushAndRemoveImage(); return
        }
      } else if let dynamicDriver {
        guard validateProbe(), dynamicDriver.visible(allowed: allowedDynamic()) == renderedDynamic else {
          dynamicRaster.clear(); layer.flushAndRemoveImage(); return
        }
        // The overflow notice is not the translated text; do not renew a
        // feedback digest for a caption that is not actually drawn.
        if raster.showsCaption, let renderedDynamic {
          guard let dynamicPageIndex,
            dynamicPages.permits(renderedDynamic, index: dynamicPageIndex, text: rasterText, at: pageTime),
            dynamicDriver.authorizeDisplay(renderedDynamic, displayedText: rasterText, allowed: allowedDynamic()) else {
            dynamicRaster.clear(); dynamicPages.clear(); layer.flushAndRemoveImage(); return
          }
        }
      } else if probeLabel != nil {
        // Re-read after drawing; never enqueue a superseded diagnostic cue.
        guard validateProbe(), renderedProbeStatus == probeStatus else { return }
      } else if realMode {
        guard captionAuthorization?.text(at: ProcessInfo.processInfo.systemUptime,
          foreground: foreground && UIApplication.shared.applicationState == .active,
          captureStopped: captureStopped?() == true) == display else {
          close(); status = "译文预览授权已结束"; return
        }
      }
      guard playing, videoLayer === layer, generation == currentGeneration,
        layer.isReadyForMoreMediaData else { return }
      layer.enqueue(sample); lastPTS = now
      if let pageIndex { previewPages.didEnqueue(pageIndex, at: pageTime, enqueuedAt: ProcessInfo.processInfo.systemUptime) }
      if raster.showsCaption, let dynamicPageIndex {
        dynamicPages.didEnqueue(dynamicPageIndex, at: pageTime, enqueuedAt: ProcessInfo.processInfo.systemUptime)
      }
    }
  }
  // Do not retry endlessly if the system renderer or pixel allocation fails.
  // Flush stale pixels, retain the monotonic sample clock, and retry only on
  // a later tick. No extra tasks, no authorization extension.
  private func renderFault(_ layer: AVSampleBufferDisplayLayer) {
    guard !terminated, videoLayer === layer else { return }
    previewPages.suspend(); dynamicPages.suspend()
    clearRasterCaches()
    layer.flushAndRemoveImage()
    if renderRecovery.recordFailure(at: ProcessInfo.processInfo.systemUptime) {
      close(); status = "字幕渲染连续失败，画中画已停止；请重新打开字幕页"
    }
  }
  private func clearRasterCaches() {
    staticRaster.clear(); liveRaster.clear(); dynamicRaster.clear()
  }
  func memoryWarning() {
    // Evict recreatable pixel storage, not the selected cue or page clock.
    // A real cue change still clears pages and flushes the display in tick().
    // The next enqueue must pass all existing live authorization checks.
    invalidateCaptionPixels()
    dynamicDriver?.memoryWarning()
  }
  private func dynamicAllowed() -> Bool {
    !terminated && prepared && active && playing && controller?.isPictureInPictureActive == true &&
      captureStopped?() == true && audioOwner.map { MediaWorkerGate.shared.owns($0) } == true &&
      matchesAudioConfiguration(AVAudioSession.sharedInstance())
  }
  private func realAllowed(foreground: Bool, requireText: Bool) -> Bool {
    let inForeground = foreground && UIApplication.shared.applicationState == .active
    if let liveInput {
      guard RegionNativePiPPolicy.canKeep(foreground: inForeground, sessionAllowed: liveInput.allowed(),
        backgroundGranted: liveInput.backgroundAllowed?() == true, systemActive: active && controller?.isPictureInPictureActive == true) else { return false }
      if prepared {
        guard let audioOwner else { return false }
        return MediaWorkerGate.shared.ownsRenderer(audioOwner, of: liveInput.root)
      }
      return MediaWorkerGate.shared.owns(liveInput.root)
    }
    guard inForeground, captureStopped?() == true else { return false }
    let now = ProcessInfo.processInfo.systemUptime
    if requireText { return captionAuthorization?.text(at: now, foreground: true, captureStopped: true) != nil }
    return captionAuthorization?.validate(at: now, foreground: true, captureStopped: true) == true
  }
  private func validateProbe() -> Bool {
    guard let probeLabel else { return true }
    guard let label = probeLabel(&probeLifecycle) else {
      close(); status = "并行诊断已结束、超时或配置失效；请确认系统广播已停止"; return false
    }
    if label != probeStatus {
      probeStatus = label
      videoLayer?.flushAndRemoveImage()
    }
    return true
  }
  // P2-E: formal four-state product status （未启动/运行中/已暂停/已结束）.
  var captionState: RegionCrossAppCaptionState {
    RegionCrossAppCaptionState.derive(active: active, playing: playbackTracker.playing,
      sessionExists: prepared || starting || active, ended: terminated,
      broadcast: dynamicDriver?.broadcastState())
  }
  var isPlaying: Bool { playing }
  // User-requested pause: stop enqueueing frames and clear the visible
  // caption immediately; the system is told playback is paused so its own
  // controls agree. Broadcast/OCR keep their own lifecycle untouched.
  func pausePlayback() {
    guard active, playing, !terminated else { return }
    playing = false; playbackTracker.apply(.userPause); syncPausedSnapshot()
    dynamicDriver?.update(allowed: { false })
    previewPages.suspend(); dynamicPages.suspend()
    clearRasterCaches()
    if realMode || dynamicDriver != nil { videoLayer?.flushAndRemoveImage() }
    controller?.invalidatePlaybackState()
    status = "字幕已暂停"
  }
  func resumePlayback() {
    guard active, !playing, !terminated else { return }
    playing = true; playbackTracker.apply(.userResume); syncPausedSnapshot()
    controller?.invalidatePlaybackState()
    status = "字幕运行中"
  }
  // 结束： close() stops the PiP window, cancels frame polling and the
  // dynamic translation driver, clears every caption raster, and runs the
  // probe cleanup that revokes the broadcast configuration.
  func stop() {
    close(); if !retiring { status = "字幕已结束；关闭后可重新打开" }
  }
  func close() { close(nativeTerminal: false) }
  private func close(nativeTerminal: Bool, nativeStopping: Bool = false) {
    guard !terminated else { return }
    terminated = true; syncPausedSnapshot(); generation = UUID(); startDeadline = nil
    livePollTask?.cancel(); livePollTask = nil
    let closeLiveCapture = liveInput?.onClose
    dynamicDriver?.close(); dynamicDriver = nil; dynamicRaster.clear()
    captionAuthorization?.revoke(); captionAuthorization = nil; captureStopped = nil
    liveInput = nil; previewPages.clear(); dynamicPages.clear(); clearRasterCaches(); liveRenderGate = RegionLiveRenderGate()
    let closingController = controller
    let waits = closingController != nil && !nativeTerminal && (nativeStopping || RegionPiPRetirementPolicy.requiresAcknowledgement(
      starting: starting, active: active, systemActive: closingController?.isPictureInPictureActive == true || closingController?.isPictureInPictureSuspended == true,
      terminalCallback: nativeTerminal))
    controller = nil; syncPausedSnapshot() // Revoke rendering and publication before stopping.
    if waits, let closingController {
      retiringController = closingController; retiringLayer = videoLayer
      retiringAwaitingStartFailure = starting && !active && !nativeStopping && !closingController.isPictureInPictureActive && !closingController.isPictureInPictureSuspended
      retiringHandledLateStart = false
      Self.retiringOwner = self; retiring = true
    } else { closingController?.delegate = nil }
    canPrepare = false; active = false; starting = false; possible = false; playing = false; playbackTracker.apply(.closed); syncPausedSnapshot()
    videoLayer?.flushAndRemoveImage(); videoLayer = nil; lastPTS = .invalid
    if probeLabel != nil { probeStatus = "诊断已停止" }
    let cleanup = probeCleanup; probeCleanup = nil; probeLabel = nil
    cleanup?(); closeLiveCapture?()
    if waits {
      // Even if stop is issued before start completes, a late didStart is
      // handled below. Never release audio ownership on a guessed timeout.
      if let closingController, retiringController === closingController {
        status = "正在等待系统确认画中画退出"
        beginRetirementRecovery(closingController)
        if !nativeStopping { closingController.stopPictureInPicture() }
      }
    } else { restoreAudio(); prepared = false }
  }
  // This task belongs to the retained retirement owner, NOT the view's .task.
  // It cannot release ownership, even on an inactive/suspended snapshot or timeout.
  private func beginRetirementRecovery(_ candidate: AVPictureInPictureController) {
    guard retiringController === candidate, retirementTask == nil else { return }
    retirementNeedsAttention = false
    retirementTask = Task { @MainActor [weak self, weak candidate] in
      var policy = RegionPiPRetirementRecovery(now: ProcessInfo.processInfo.systemUptime)
      while !Task.isCancelled {
        do { try await Task.sleep(nanoseconds: 500_000_000) } catch { return }
        guard let self, let candidate, self.retiringController === candidate else { return }
        if !self.matchesAudioConfiguration(AVAudioSession.sharedInstance()) { self.oldAudio = nil }
        switch policy.poll(now: ProcessInfo.processInfo.systemUptime,
          active: candidate.isPictureInPictureActive, suspended: candidate.isPictureInPictureSuspended) {
        case .wait: continue
        case .retryStop:
          self.status = "系统画中画退出尚未确认，正在重试"
          candidate.stopPictureInPicture()
        case .needsAttention:
          self.retirementTask = nil
          self.retirementNeedsAttention = true
          self.status = "系统未确认画中画退出；请关闭系统画中画后重试，仍失败请重启 App"
          return
        }
      }
    }
  }
  func retryRetirement() {
    guard retirementNeedsAttention, let candidate = retiringController, retirementTask == nil else { return }
    status = "重新检查系统画中画退出状态"
    beginRetirementRecovery(candidate)
  }
  private func finishRetirement(_ candidate: AVPictureInPictureController) {
    guard retiringController === candidate else { return }
    retirementTask?.cancel(); retirementTask = nil; retirementNeedsAttention = false
    candidate.delegate = nil
    retiringLayer?.flushAndRemoveImage(); retiringLayer = nil
    retiringController = nil; retiringAwaitingStartFailure = false; retiringHandledLateStart = false
    restoreAudio(); prepared = false; retiring = false
    if Self.retiringOwner === self { Self.retiringOwner = nil }
    status = "系统已确认结束画中画；字幕资源已释放"
  }
  func audioInterrupted() {
    guard prepared || starting || active else { return }
    close(); status = "音频会话已中断，字幕已停止；请重新打开后手动准备"
  }
  func mediaServicesReset() {
    if retiring { oldAudio = nil; return }
    guard !terminated else { return }
    // The old system audio configuration is no longer reliable after reset.
    oldAudio = nil
    close(); status = "系统媒体服务已重置，请重新打开字幕页"
  }
  func enteredBackground() {
    guard !nativeBackgroundActive else { return }
    guard !terminated, RegionPiPStartPolicy.closeInBackground(realCaption: realMode,
      systemConfirmedActive: active && controller?.isPictureInPictureActive == true) else { return }
    close(); status = "进入后台时画中画尚未确认启动或译文授权已结束；请重新打开字幕页"
  }
  func foregroundLost() {
    guard realMode, !terminated else { return }
    if nativeBackgroundActive {
      // Do not retain the last foreground pixels during the inactive handoff.
      // A fresh background cue must pass the normal enqueue checks again.
      liveRenderGate.select(nil); _ = liveRaster.select(nil); videoLayer?.flushAndRemoveImage()
      return
    }
    close(); status = "真实译文预览已离开前台，授权已撤销"
  }
  private func matchesAudioConfiguration(_ session: AVAudioSession) -> Bool {
    session.category == .playback && session.mode == .default && session.categoryOptions == [.mixWithOthers]
  }
  // AVAudioSession is shared within the app. A changed category/mode/options
  // is evidence we no longer own the configuration; do not restore over it.
  // Matching values alone do not prove exclusive ownership or active state.
  @discardableResult private func validateAudioConfiguration() -> Bool {
    guard prepared else { return true }
    guard let owner = audioOwner,
          (audioRoot != nil ? MediaWorkerGate.shared.holdsRenderer(owner) : MediaWorkerGate.shared.owns(owner)),
          matchesAudioConfiguration(AVAudioSession.sharedInstance()) else {
      oldAudio = nil
      close(); status = "音频配置已被其他功能改变，字幕已停止；请重新打开字幕页"
      return false
    }
    return true
  }
  private func restoreAudio() {
    guard let owner = audioOwner else { return }; audioOwner = nil
    audioResetFence.clear(); audioResetObservation?.cancel(); audioResetObservation = nil
    let previous = oldAudio; oldAudio = nil
    let root = audioRoot; audioRoot = nil
    // Child may still be retiring after the parent has been cancelled. Its
    // token remains exclusive until release; never leak it on parent loss.
    defer { MediaWorkerGate.shared.release(owner) }
    if root != nil { guard MediaWorkerGate.shared.holdsRenderer(owner) else { return } }
    else { guard MediaWorkerGate.shared.owns(owner) else { return } }
    guard let previous else { return }
    let session = AVAudioSession.sharedInstance()
    // Do not overwrite another feature's different audio configuration.
    guard matchesAudioConfiguration(session) else { return }
    if prepared { try? session.setActive(false, options: .notifyOthersOnDeactivation) }
    try? session.setCategory(previous.0, mode: previous.1, options: previous.2)
  }
  func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
    if retiringController === pictureInPictureController {
      retiringAwaitingStartFailure = false
      guard !retiringHandledLateStart else { return }
      retiringHandledLateStart = true
      retiringLayer?.flushAndRemoveImage()
      beginRetirementRecovery(pictureInPictureController)
      pictureInPictureController.stopPictureInPicture(); return
    }
    guard controller === pictureInPictureController else { return }
    guard validateAudioConfiguration() else { return }
    // Duplicate callbacks for a confirmed current controller are harmless.
    if active && !starting { return }
    guard RegionPiPStartPolicy.canComplete(prepared: prepared, starting: starting,
      foreground: UIApplication.shared.applicationState != .background,
      captureAllowed: captureStopped?() == true, uptime: ProcessInfo.processInfo.systemUptime,
      deadline: startDeadline) else {
      close(); status = "画中画启动超时、进入后台或采集状态变化；请重新打开字幕页"; return
    }
    if realMode, !realAllowed(foreground: UIApplication.shared.applicationState == .active, requireText: true) { close(); status = "真实译文预览已结束"; return }
    guard validateProbe() else { return }
    active = true; starting = false; startDeadline = nil; playbackTracker.apply(.didStart); status = dynamicDriver != nil ? "系统已启动画中画（跨应用字幕翻译中）" : liveInput != nil ? (liveInput?.backgroundAllowed != nil ? "新版字幕浮窗已启动（后台实验）" : "前台连续译文字幕已启动") : probeLabel != nil ? "系统已启动画中画（并行诊断，仅状态）" : realMode ? "系统已启动画中画（前台真实译文预览）" : "系统已启动画中画（仅演示字幕）"
  }
  func pictureInPictureControllerWillStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
    if retiringController === pictureInPictureController {
      retiringAwaitingStartFailure = false
      return
    }
    guard controller === pictureInPictureController else { return }
    // Revoke caption authority at the beginning of the native stop animation.
    // Do not request stop again inside the native willStop callback.
    close(nativeTerminal: false, nativeStopping: true)
  }
  func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
    if retiringController === pictureInPictureController { finishRetirement(pictureInPictureController); return }
    guard controller === pictureInPictureController else { return }
    close(nativeTerminal: true); status = "已退出画中画并释放字幕资源；关闭后可重新打开"
  }
  func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
    if retiringController === pictureInPictureController {
      if retiringAwaitingStartFailure && !pictureInPictureController.isPictureInPictureActive && !pictureInPictureController.isPictureInPictureSuspended { finishRetirement(pictureInPictureController) }
      return
    }
    guard controller === pictureInPictureController, starting, !active else { return }
    let terminal = RegionPiPRetirementPolicy.canReleaseFailedStart(pending: starting,
      active: pictureInPictureController.isPictureInPictureActive,
      suspended: pictureInPictureController.isPictureInPictureSuspended)
    close(nativeTerminal: terminal)
    if !retiring { status = "系统拒绝启动：\(error.localizedDescription)；重新打开字幕页再试" }
  }
  // AVPictureInPictureSampleBufferPlaybackDelegate witnesses are
  // nonisolated; state changes hop to the main actor, and the synchronous
  // paused query reads the lock-protected snapshot.
  nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {
    Task { @MainActor [weak self] in self?.applySetPlaying(playing, controller: pictureInPictureController) }
  }
  private func applySetPlaying(_ playing: Bool, controller pictureInPictureController: AVPictureInPictureController) {
    guard controller === pictureInPictureController else { return }
    guard self.playing != playing else { return }
    self.playing = playing; playbackTracker.apply(.setPlaying(playing)); syncPausedSnapshot()
    if !playing {
      dynamicDriver?.update(allowed: { false })
      previewPages.suspend(); dynamicPages.suspend()
      clearRasterCaches()
      // A paused real/dynamic subtitle must not leave the prior text visible.
      // Synthetic demo/diagnostic modes retain their existing pause behavior.
      if realMode || dynamicDriver != nil { videoLayer?.flushAndRemoveImage() }
    }
    pictureInPictureController.invalidatePlaybackState()
  }
  nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
    CMTimeRange(start: .zero, duration: .positiveInfinity)
  }
  nonisolated func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
    pausedSnapshot.isPaused(controllerID: ObjectIdentifier(pictureInPictureController))
  }
  nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
    Task { @MainActor [weak self] in self?.applyRenderSize(newRenderSize, controller: pictureInPictureController) }
  }
  private func applyRenderSize(_ newRenderSize: CMVideoDimensions, controller pictureInPictureController: AVPictureInPictureController) {
    guard controller === pictureInPictureController, !terminated,
      let preferred = RegionPiPCaptionLayout.preferredMaximum(width: Int(newRenderSize.width), height: Int(newRenderSize.height)),
      preferred != preferredCaptionMaximum else { return }
    let previous = preferredCaptionMaximum
    preferredCaptionMaximum = preferred
    // Only invalidate pixels if the effective font maximum changes.
    if !captionStyle.samePixels(as: captionStyle, renderHint: previous, otherHint: preferred) {
      invalidateCaptionPixels(); videoLayer?.flushAndRemoveImage()
    }
  }
  private func updateCaptionStyle(_ next: RegionPiPCaptionStyle) {
    if captionStyle.replace(with: next, renderHint: preferredCaptionMaximum) { invalidateCaptionPixels(); videoLayer?.flushAndRemoveImage() }
  }
  private func invalidateCaptionPixels() {
    staticRaster.invalidateImage(); liveRaster.invalidateImage(); dynamicRaster.invalidateImage()
  }
  // The region PiP surface is a live subtitle stream with no seekable
  // timeline (time range is positive infinity), so a skip request has no
  // target to seek to; acknowledge it and keep the stream state unchanged.
  nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping @Sendable () -> Void) { completionHandler() }

  private struct Raster {
    let buffer: CVPixelBuffer
    let format: CMVideoFormatDescription
    let showsCaption: Bool
  }
  private static let captionBody = CGRect(x: 32, y: 62, width: 576, height: 254)
  private static let captionOptions: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
  private static func captionColor(_ rgb: UInt32) -> UIColor {
    UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
      blue: CGFloat(rgb & 255) / 255, alpha: 1)
  }
  private static func captionLayout(_ value: String, maximum: Int, minimum: Int = RegionPiPCaptionLayout.minimum,
                                    theme: RegionPiPCaptionStyle.Theme) -> (String, CGRect, [NSAttributedString.Key: Any])? {
    let body = captionBody, options = captionOptions
    func attributes(_ choice: RegionPiPCaptionLayout.Choice) -> [NSAttributedString.Key: Any] {
      let paragraph = NSMutableParagraphStyle()
      paragraph.alignment = .center
      paragraph.lineBreakMode = choice.wrapping == .words ? .byWordWrapping : .byCharWrapping
      return [.font: UIFont.systemFont(ofSize: CGFloat(choice.size), weight: .semibold),
              .foregroundColor: captionColor(theme.foreground), .paragraphStyle: paragraph]
    }
    if value.isEmpty { return nil }
    let string = value as NSString
    var result: (String, CGRect, [NSAttributedString.Key: Any])?
    _ = RegionPiPCaptionLayout.choose(text: value, preferred: maximum) { choice in
      guard choice.size >= minimum else { return false }
      let attrs = attributes(choice)
      let measured = string.boundingRect(with: CGSize(width: body.width, height: CGFloat.greatestFiniteMagnitude),
        options: options, attributes: attrs, context: nil)
      let measuredHeight = ceil(measured.height)
      let measuredWidth = ceil(measured.width)
      guard measuredHeight.isFinite, measuredWidth.isFinite, measuredHeight > 0, measuredWidth > 0,
        measuredHeight <= body.height - 4, measuredWidth <= body.width else { return false }
      let rect = CGRect(x: body.minX, y: body.minY + floor((body.height - measuredHeight) / 2),
        width: body.width, height: measuredHeight + 4)
      result = (value, rect, attrs); return true
    }
    return result
  }
  private static func draw(_ text: String, preferred: Int, theme: RegionPiPCaptionStyle.Theme) -> Raster? {
    let width = 640, height = 360
    let size = CGSize(width: width, height: height)
    let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
    // Keep the 640x360 stream and marker geometry stable; only the body
    // layout changes. Measure and draw with identical options and attributes.
    let body = captionBody, options = captionOptions
    let fullLayout = captionLayout(text, maximum: preferred, theme: theme)
    let showsCaption = text.isEmpty || fullLayout != nil
    // Never draw a partially clipped real translation. A non-sensitive notice
    // is rendered instead (or markers only if even the notice cannot fit).
    let visibleLayout = showsCaption ? fullLayout : captionLayout(RegionPiPCaptionLayout.overflowNotice, maximum: 32, theme: theme)
    let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
      UIColor.black.setFill(); context.fill(CGRect(origin: .zero, size: size))
      let style = NSMutableParagraphStyle(); style.alignment = .center; style.lineBreakMode = .byWordWrapping
      (RegionOverlayGuard.marker as NSString).draw(in: CGRect(x: 18, y: 18, width: 604, height: 36), withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 24, weight: .semibold), .foregroundColor: UIColor.lightGray, .paragraphStyle: style])
      // Repeat the same marker at the opposite edge. A cropped OCR region
      // may still miss both; this is not sufficient protection by itself.
      (RegionOverlayGuard.marker as NSString).draw(in: CGRect(x: 18, y: 324, width: 604, height: 30), withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 24, weight: .semibold), .foregroundColor: UIColor.lightGray, .paragraphStyle: style])
      if let (value, rect, attrs) = visibleLayout {
        // Keep both original anti-feedback marker bands black; only style
        // the caption body. Empty/cleared cues never retain a colored panel.
        captionColor(theme.background).setFill(); context.fill(body)
        context.cgContext.saveGState()
        context.cgContext.clip(to: body)
        (value as NSString).draw(with: rect, options: options, attributes: attrs, context: nil)
        context.cgContext.restoreGState()
      }
    }
    guard let cg = image.cgImage else { return nil }
    var buffer: CVPixelBuffer?
    let attrs: [String: Any] = [kCVPixelBufferCGImageCompatibilityKey as String: true, kCVPixelBufferCGBitmapContextCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
    let bufferAttributes = attrs as CFDictionary
    guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, bufferAttributes, &buffer) == kCVReturnSuccess, let buffer else { return nil }
    guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return nil }
    let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
    context?.draw(cg, in: CGRect(origin: .zero, size: size))
    CVPixelBufferUnlockBaseAddress(buffer, [])
    guard context != nil else { return nil }
    var description: CMVideoFormatDescription?
    guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &description) == noErr, let description else { return nil }
    return Raster(buffer: buffer, format: description, showsCaption: showsCaption)
  }
  private static func frame(_ raster: Raster, pts: CMTime) -> CMSampleBuffer? {
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 2), presentationTimeStamp: pts, decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: raster.buffer, formatDescription: raster.format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr, let sample else { return nil }
    if let array = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(array) > 0, let rawDictionary = CFArrayGetValueAtIndex(array, 0) {
      let dictionary = unsafeBitCast(rawDictionary, to: CFMutableDictionary.self)
      CFDictionarySetValue(dictionary, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
    }
    return sample
  }
}

@MainActor private struct RegionPiPInline: UIViewRepresentable {
  let model: RegionPiPModel
  let caption: RegionPiPCaption?
  let captureStopped: () -> Bool
  var probeLabel: ((inout RegionPiPProbeLifecycle) -> String?)? = nil
  var probeCleanup: (() -> Void)? = nil
  var liveInput: RegionLivePiPInput? = nil
  var dynamicConfig: RegionCaptureConfig? = nil
  var dynamicChannel: RegionCaptureChannel? = nil
  var dynamicCloud: RegionDynamicCloudAuthorization? = nil
  var cloudStillAuthorized: @MainActor @Sendable () -> Bool = { false }
  func makeUIView(context: Context) -> RegionPiPSurface {
    let view = RegionPiPSurface(); view.backgroundColor = .black
    view.onDismantle = { [weak model = model, weak view] in
      guard let model, let layer = view?.videoLayer else { return }
      // Hold the model until cleanup actually runs, without retaining the view.
      Task { @MainActor in model.detach(layer) }
    }
    // Avoid publishing ObservableObject changes during SwiftUI view creation.
    Task { @MainActor [weak view, weak model = model] in
      if let view, view.attachmentLifetime.valid, let model, let layer = view.videoLayer { model.attach(layer, caption: caption, captureStopped: captureStopped,
        probeLabel: probeLabel, probeCleanup: probeCleanup, liveInput: liveInput, dynamicConfig: dynamicConfig, dynamicChannel: dynamicChannel, dynamicCloud: dynamicCloud, cloudStillAuthorized: cloudStillAuthorized) }
    }
    return view
  }
  func updateUIView(_ uiView: RegionPiPSurface, context: Context) {}
  static func dismantleUIView(_ uiView: RegionPiPSurface, coordinator: ()) {
    uiView.attachmentLifetime.invalidate()
    let cleanup = uiView.onDismantle; uiView.onDismantle = nil
    cleanup?()
  }
}

// Shared by the independent experiment and the embedded live controls.
// The system PiP window does not provide custom settings controls.
private struct RegionPiPStyleControls: View {
  let refresh: () -> Void
  @AppStorage(RegionPiPCaptionStyle.sizeKey) private var sizeRaw = RegionPiPCaptionStyle.Size.automatic.rawValue
  @AppStorage(RegionPiPCaptionStyle.themeKey) private var themeRaw = RegionPiPCaptionStyle.Theme.whiteOnBlack.rawValue
  private var style: RegionPiPCaptionStyle { .init(sizeRaw: sizeRaw, themeRaw: themeRaw) }
  var body: some View {
    Picker("字幕字号上限", selection: Binding(get: { style.size.rawValue }, set: { sizeRaw = $0 })) {
      ForEach(RegionPiPCaptionStyle.Size.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
    }
    Picker("字幕配色", selection: Binding(get: { style.theme.rawValue }, set: { themeRaw = $0 })) {
      ForEach(RegionPiPCaptionStyle.Theme.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
    }
    Button("恢复浮窗默认样式") {
      sizeRaw = RegionPiPCaptionStyle.Size.automatic.rawValue
      themeRaw = RegionPiPCaptionStyle.Theme.whiteOnBlack.rawValue
    }
    Text("自动保存于本机。字号为内部画布上限，长句仍会缩小；系统浮窗大小影响实际显示。样式变化会清除旧画面，并请求刷新；暂停时保持暂停，恢复播放后显示新样式。仅采集停止后的一次性译文预览支持长句自动分页；动态字幕仍整句显示。")
      .font(.caption).foregroundStyle(.secondary)
      .onChange(of: style) { _, _ in refresh() }
  }
}

@MainActor struct RegionPiPPreview: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @Environment(\.isSceneCaptured) private var sceneCaptured
  @StateObject private var model = RegionPiPModel()
  @State private var cleanupError = ""
  var caption: RegionPiPCaption? = nil
  var probeConfig: RegionCaptureConfig? = nil
  var probeChannel: RegionCaptureChannel? = nil
  let dynamicCloud: RegionDynamicCloudAuthorization?
  let cloudStillAuthorized: @MainActor @Sendable () -> Bool
  let captureStopped: () -> Bool
  // Reports the real PiP playback lifecycle to the host cross-app status.
  var onPlaybackChange: ((RegionPiPPlaybackTracker) -> Void)? = nil
  init(caption: RegionPiPCaption? = nil, probeConfig: RegionCaptureConfig? = nil,
       probeChannel: RegionCaptureChannel? = nil, dynamicCloud: RegionDynamicCloudAuthorization? = nil, cloudStillAuthorized: @escaping @MainActor @Sendable () -> Bool = { false }, captureStopped: @escaping () -> Bool, onPlaybackChange: ((RegionPiPPlaybackTracker) -> Void)? = nil) {
    self.caption = caption; self.probeConfig = probeConfig
    self.probeChannel = probeChannel; self.dynamicCloud = dynamicCloud; self.cloudStillAuthorized = cloudStillAuthorized; self.captureStopped = captureStopped; self.onPlaybackChange = onPlaybackChange
  }
  var body: some View {
    NavigationStack { previewLifecycle }
      .onChange(of: model.playbackTracker) { _, tracker in onPlaybackChange?(tracker) }
  }
  private var previewForm: some View {
    Form {
      previewStyleSection
      previewExperimentSection
    }
  }
  private var previewStyleSection: some View {
    Section("浮窗字幕样式") { RegionPiPStyleControls { model.tick(foreground: phase == .active) } }
  }
  private var previewExperimentSection: some View {
    Section {
      previewSurface
      previewProbeDescription
      previewPlaybackControls
      previewBroadcastControls
      previewStatusControls
    } header: {
      Text(probeConfig?.isAppleDynamicDiagnostic == true ? "跨应用区域翻译（画中画字幕）" : "画中画字幕")
    }
  }
  private var previewSurface: some View {
    let label: ((inout RegionPiPProbeLifecycle) -> String?)?
    let cleanup: (() -> Void)?
    if probeConfig != nil {
      label = { lifecycle in self.probeLabel(&lifecycle) }
      cleanup = { self.cleanupProbe() }
    } else {
      label = nil
      cleanup = nil
    }
    let config: RegionCaptureConfig? = probeConfig?.isAppleDynamicDiagnostic == true ? probeConfig : nil
    let surface = RegionPiPInline(model: model, caption: caption, captureStopped: captureStopped,
      probeLabel: label, probeCleanup: cleanup, dynamicConfig: config, dynamicChannel: probeChannel,
      dynamicCloud: dynamicCloud, cloudStillAuthorized: cloudStillAuthorized)
    return surface.aspectRatio(CGFloat(16.0 / 9.0), contentMode: .fit)
  }
  @ViewBuilder private var previewPlaybackControls: some View {
    Text("状态：\(model.captionState.label)").font(.caption)
    if model.captionState == .notStarted {
      Text("点“开始”后按提示授权系统广播，再切到其他 App，译文字幕会以画中画小窗显示；点“结束”停止字幕，并请在控制中心停止系统广播。").font(.caption)
    }
    // 开始 covers the two system steps: prepare (audio session + readiness)
    // then start once the system reports PiP possible.
    Button(model.prepared ? "开始画中画字幕" : "开始（先准备画中画）") {
      if model.prepared { model.start(foreground: phase == .active) } else { model.prepare() }
    }.disabled(model.retiring || model.active || model.starting || (model.prepared && !model.possible) || (!model.prepared && !model.canPrepare) || model.captionState == .ended)
    Button("暂停") { model.pausePlayback() }.disabled(!model.active || !model.isPlaying)
    Button("继续") { model.resumePlayback() }.disabled(!model.active || model.isPlaying)
    Button("结束", role: .destructive) { model.stop(); dismiss() }.disabled(model.retiring || (!model.prepared && !model.starting && !model.active))
  }
  private var broadcastAuthorizationLabel: String {
    if probeConfig?.isCloudDynamicDiagnostic == true { return "授权系统广播（跨应用云端字幕）" }
    if probeConfig?.isAppleDynamicDiagnostic == true { return "授权系统广播（Apple 离线字幕）" }
    if probeConfig?.isFixtureDiagnostic == true { return "授权系统广播（固定词表）" }
    if probeConfig?.isOCRDiagnostic == true { return "授权系统广播（区域 OCR，仅状态）" }
    return "授权系统广播（无 OCR）"
  }
  private func broadcastPickerRow(bundle: String) -> some View {
    HStack {
      Text(broadcastAuthorizationLabel)
      Spacer()
      RegionSystemPicker(extensionID: bundle + ".BroadcastOCR").frame(width: 50, height: 50)
    }
  }
  @ViewBuilder private var previewBroadcastControls: some View {
    if probeConfig != nil {
      if model.active, let bundle = Bundle.main.bundleIdentifier {
        broadcastPickerRow(bundle: bundle)
      }
      Text(model.probeStatus).font(.caption)
      if !cleanupError.isEmpty { Text(cleanupError).font(.caption).foregroundStyle(.red) }
      Text("若画中画启动后无法点击系统按钮，可尝试控制中心长按屏幕录制并选择本 App 的广播扩展。结束后请在控制中心确认广播已停止。若画中画计时冻结，说明刷新未持续；这不是后台翻译成功证明。").font(.caption)
    }
  }
  @ViewBuilder private var previewStatusControls: some View {
    Text(model.status).font(.caption)
    if model.retiring {
      Text("正在等待系统确认画中画退出，相关音频资源暂不释放。若系统长期无响应，请先确认浮窗已关闭，再重启本 App。")
        .font(.caption).foregroundStyle(.orange)
      if model.retirementNeedsAttention { Button("重试系统画中画退出") { model.retryRetirement() } }
    }
  }
  @ViewBuilder private var previewProbeDescription: some View {
          if probeConfig?.isCloudDynamicDiagnostic == true {
            Text("跨应用云端字幕翻译：\(dynamicCloud?.cloud.provider.name ?? "未授权") · \(probeConfig?.appleDynamicPair?.label ?? "无效语言组合")。发送稳定 OCR 原文及翻译请求参数，不发送图像或音频，可能计费，不自动重试或切换。相同稳定原文在本次连续采集内最多缓存 5 分钟；新云端翻译任务启动间隔至少 1 秒（不是费用上限）。请勿使用敏感画面；系统可能挂起主 App。") .font(.footnote)
          } else if probeConfig?.isAppleDynamicDiagnostic == true {
            Text("跨应用 Apple 离线字幕翻译（\(probeConfig?.appleDynamicPair?.label ?? "无效语言组合")）。先在前台下载两种语言包。只在系统确认画中画播放时翻译校准区域内的稳定原文；原文暂存于本机 App Group 最新值邮箱，译文仅在内存中；相同稳定原文在本次连续采集内最多缓存 5 分钟，不调用云端服务。使用非隐私画面，画中画不要遮挡字幕识别区。系统可能挂起主 App，不能保证后台持续刷新。") .font(.footnote)
          } else if probeConfig?.isFixtureDiagnostic == true {
            Text("固定测试词表：请在其他 App 的校准区域显示以下任意一整句，至少连续两次不同视频帧。浮窗显示预设中文，不是 Apple 或云端实时翻译。只传测试句编号；其他文字、混合内容及浮窗标记不匹配。使用非隐私画面。") .font(.footnote)
            Text(RegionFixtureCue.allCases.map { $0.source }.joined(separator: " / ")).font(.caption).textSelection(.enabled)
          } else {
          Text(probeConfig?.isOCRDiagnostic == true ? "真实区域 OCR 并行诊断：只显示本机 OCR 完成状态，不读取识别结果、不共享文字、不翻译或录音。先启动浮窗再授权广播；请使用非隐私测试画面。两分钟内完成首个 OCR，之后 12 秒未收到新的有效 OCR 完成状态则停止。系统可能拒绝并行运行。" : probeConfig != nil ? "并行诊断仅显示广播帧状态和刷新计时，不执行 OCR、翻译或录音。先准备并启动浮窗，再点击下方系统按钮授权广播。两分钟内收到首个视频帧；之后若 12 秒未收到新视频帧，诊断会停止。正常持续刷新不限制时长；系统可能拒绝并行运行。" : caption == nil ? "仅播放三句循环演示字幕，不读取屏幕、不使用翻译 API。先停止系统录屏及 App 内语音功能。系统可能拒绝启动或暂停后台播放。" : "当前真实译文的一次性预览，不再识别或翻译。20 秒有效，仅限前台；离开前台会请求停止浮窗。不保证系统暂停时立即清除最后一帧，请勿使用敏感内容。") .font(.footnote)
          }
  }
  private var previewToolbar: some ToolbarContent {
    ToolbarItem(placement: .confirmationAction) { Button("完成") { model.close(); dismiss() } }
  }
  private var previewPresentation: some View {
    previewForm
      .navigationTitle(probeConfig?.isAppleDynamicDiagnostic == true ? "跨应用区域翻译（画中画字幕）" : "画中画字幕")
      .toolbar { previewToolbar }
      .task(id: phase) {
        while !Task.isCancelled {
          model.tick(foreground: phase == .active)
          do { try await Task.sleep(nanoseconds: 500_000_000) } catch { break }
        }
      }
      .onChange(of: phase) { _, value in
        if caption != nil && value != .active { model.foregroundLost(); model.close() }
        if value == .background { model.enteredBackground(); if !model.active { cleanupProbe() } }
      }
  }
  private var previewLifecycle: some View {
    previewPresentation
      .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification).receive(on: RunLoop.main)) { _ in
        model.enteredBackground(); if !model.active { cleanupProbe() }
      }
      .onChange(of: sceneCaptured) { _, _ in
        model.tick(foreground: phase == .active)
      }
      .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification).receive(on: RunLoop.main)) { _ in
        model.foregroundLost()
      }
      .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: RunLoop.main)) { notification in
        if let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
           AVAudioSession.InterruptionType(rawValue: raw) == .began { model.audioInterrupted() }
      }
      .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { _ in
        model.tick(foreground: phase == .active)
      }
      .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification).receive(on: RunLoop.main)) { _ in
        model.memoryWarning()
        if probeConfig?.isAppleDynamicDiagnostic == true { model.close(); cleanupProbe() }
      }
      .onDisappear { model.close(); cleanupProbe() }
  }
  private func probeLabel(_ lifecycle: inout RegionPiPProbeLifecycle) -> String? {
    guard let config = probeConfig, let channel = probeChannel else { return nil }
    let now = Date().timeIntervalSince1970
    return lifecycle.label(expected: config, actual: channel.config(),
      snapshot: channel.latest(for: config, now: now), now: now, uptime: ProcessInfo.processInfo.systemUptime)
  }
  private func cleanupProbe() {
    guard let config = probeConfig, let channel = probeChannel else { return }
    // Never delete a replacement session. User still confirms system stop.
    do {
      try channel.stop(ifMatching: config)
      if channel.config() == config || (channel.config() == nil && !channel.configurationIsAbsent) {
        cleanupError = "未能确认诊断配置已清理，请在控制中心停止广播并返回清理。"
      }
    } catch { cleanupError = "诊断清理失败，请在控制中心停止广播：\(error.localizedDescription)" }
  }
}

// Embedded in the capture form so the original translation host remains mounted.
@MainActor struct RegionLivePiPControls: View {
  @Environment(\.scenePhase) private var phase
  @Environment(\.isSceneCaptured) private var sceneCaptured
  @StateObject private var model = RegionPiPModel()
  let input: RegionLivePiPInput
  var body: some View {
    VStack(alignment: .leading) {
      RegionPiPInline(model: model, caption: nil, captureStopped: input.allowed, liveInput: input)
        .aspectRatio(16.0/9.0, contentMode: .fit)
      RegionPiPStyleControls { model.tick(foreground: phase == .active) }
      Text("状态：\(model.captionState.label)").font(.caption)
      // The backgroundAllowed branch is the ScreenCaptureKit experiment
      // build and keeps its experiment label; the foreground path is formal.
      Button(model.prepared ? (input.backgroundAllowed == nil ? "开始连续字幕画中画（仅本 App 前台）" : "开始新版字幕画中画（后台实验）") : "开始（先准备画中画）") {
        if model.prepared { model.start(foreground: phase == .active) } else { model.prepare() }
      }.disabled(model.retiring || model.active || model.starting || (model.prepared && !model.possible) || (!model.prepared && !model.canPrepare) || model.captionState == .ended)
      Button("暂停") { model.pausePlayback() }.disabled(!model.active || !model.isPlaying)
      Button("继续") { model.resumePlayback() }.disabled(!model.active || model.isPlaying)
      Button("结束连续字幕", role: .destructive) { model.close() }
      Text(model.status).font(.caption)
      if model.retiring {
        Text("等待系统退出确认；请勿强行启动其他任务。 ").font(.caption)
        if model.retirementNeedsAttention { Button("重试系统画中画退出") { model.retryRetirement() } }
      }
    }
    .buttonStyle(.borderless)
    .task(id: phase) {
      // Before preparation the view drives readiness. Once prepared, the
      // native renderer owns its independent polling task.
      while !Task.isCancelled {
        if input.backgroundAllowed == nil || !model.prepared { model.tick(foreground: phase == .active) }
        do { try await Task.sleep(nanoseconds: 300_000_000) } catch { break }
      }
    }
    .onChange(of: phase) { _, value in
      if value != .active {
        if input.backgroundAllowed == nil { model.close() }
        else if value == .background { model.enteredBackground() }
        else { model.foregroundLost() }
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification).receive(on: RunLoop.main)) { _ in
      if input.backgroundAllowed == nil { model.close() } else { model.foregroundLost() }
    }
    .onChange(of: sceneCaptured) { _, _ in model.tick(foreground: phase == .active) }
    .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: RunLoop.main)) { notification in
      if let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
         AVAudioSession.InterruptionType(rawValue: raw) == .began { model.audioInterrupted() }
    }
    .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { _ in model.tick(foreground: phase == .active) }
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification).receive(on: RunLoop.main)) { _ in model.memoryWarning() }
    .onDisappear { model.close() }
  }
}
