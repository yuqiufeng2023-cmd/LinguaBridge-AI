import Foundation

// Portable state policy for the opt-in iOS 27 migration probe. A request to
// stop during startup must drain startup before stop; failure never opens a
// second capture while the first might still be owned by the system.
struct RegionNativeProbeLifecycle {
  enum Phase: Equatable { case idle, picking, starting, running, stopping, quarantined }
  enum StopAction: Equatable { case none, dismissPicker, waitForStart, stopStream }
  private(set) var phase: Phase = .idle
  private(set) var ticket: UUID?
  private(set) var stopPending = false
  private var terminalObserved = false
  mutating func begin(_ id: UUID) -> Bool {
    guard phase == .idle else { return false }
    phase = .picking; ticket = id; stopPending = false; terminalObserved = false; return true
  }
  mutating func selected(_ id: UUID) -> Bool {
    guard ticket == id, phase == .picking else { return false }
    phase = .starting; return true
  }
  mutating func pickerEnded(_ id: UUID) {
    guard ticket == id, phase == .picking else { return }; reset()
  }
  mutating func requestStop() -> StopAction {
    switch phase {
    case .idle, .stopping, .quarantined: return .none
    case .picking: reset(); return .dismissPicker
    case .starting: stopPending = true; return .waitForStart
    case .running: phase = .stopping; return .stopStream
    }
  }
  mutating func startReturned(_ id: UUID, success: Bool) -> StopAction {
    guard ticket == id, phase == .starting else { return .none }
    if !success || stopPending { phase = .stopping; return .stopStream }
    phase = .running; return .none
  }
  mutating func stopReturned(_ id: UUID, confirmed: Bool) {
    guard ticket == id, phase == .stopping else { return }
    if confirmed || terminalObserved { reset() } else { phase = .quarantined }
  }
  mutating func systemEnded(_ id: UUID) {
    guard ticket == id else { return }
    switch phase {
    case .starting: terminalObserved = true; stopPending = true
    case .stopping: terminalObserved = true // wait for in-flight stop to return
    case .running, .quarantined: reset()
    case .idle, .picking: break
    }
  }
  private mutating func reset() { phase = .idle; ticket = nil; stopPending = false; terminalObserved = false }
}

// Only a user-authorized continuous full-display session may translate in
// background. A frame gap is sticky: even a fresh frame after suspension
// cannot silently revive old consent. The policy does not prove OS scheduling.
struct RegionNativeBackgroundPolicy {
  static let maximumGap: TimeInterval = 15
  enum AppState { case active, inactive, background }
  private(set) var activatedAt: TimeInterval?
  private(set) var lastFrameAt: TimeInterval?
  private(set) var gapLost = false
  mutating func activate(now: TimeInterval) {
    guard activatedAt == nil, now.isFinite, now >= 0 else { gapLost = true; return }
    activatedAt = now
  }
  mutating func observeFrame(now: TimeInterval) {
    guard !gapLost, let start = activatedAt else { return }
    let previous = lastFrameAt ?? start
    guard now.isFinite, now >= previous, now - previous <= Self.maximumGap else { gapLost = true; return }
    lastFrameAt = now
  }
  func healthy(now: TimeInterval) -> Bool {
    guard !gapLost, let lastFrameAt, now.isFinite, now >= lastFrameAt else { return false }
    return now - lastFrameAt <= Self.maximumGap
  }
  static func canContinue(requested: Bool, declared: Bool, continuous: Bool, running: Bool, protectedData: Bool, authorized: Bool, healthy: Bool) -> Bool {
    requested && declared && continuous && running && protectedData && authorized && healthy
  }
  static func permits(state: AppState, foregroundAuthorized: Bool, backgroundAuthorized: Bool) -> Bool {
    switch state {
    case .active: return foregroundAuthorized
    case .inactive: return false
    case .background: return foregroundAuthorized && backgroundAuthorized
    }
  }
}

// Opt-in native PiP may survive loss of foreground only after the system
// confirms that PiP is active and the independently authorized capture is healthy.
// This grants no extra background execution and admits no extra network work.
enum RegionNativePiPPolicy {
  static func canKeep(foreground: Bool, sessionAllowed: Bool, backgroundGranted: Bool, systemActive: Bool) -> Bool {
    sessionAllowed && (foreground || (backgroundGranted && systemActive))
  }
}

// A one-shot, in-memory handoff. This path remains foreground-only.
// A cancellation invalidates publication immediately but does not free a native
// translation slot until its matching completion actually returns.
struct RegionNativeTranslationCue: Equatable {
  let id = UUID()
  let sessionID: UUID
  let pair: RegionDynamicApplePair
  let source: String
  let capturedAt: TimeInterval
  func fresh(now: TimeInterval) -> Bool {
    now.isFinite && capturedAt.isFinite && capturedAt >= 0 && now >= capturedAt && now - capturedAt <= RegionNativeOCRPolicy.maxAge
  }
}
struct RegionNativeTranslationGate {
  static let timeout: TimeInterval = 10
  struct Work: Equatable { let cue: RegionNativeTranslationCue; let startedAt: TimeInterval }
  private(set) var pending: RegionNativeTranslationCue?
  private(set) var running: Work?
  private var authorized = false
  private var consumedSession: UUID?
  mutating func offer(_ cue: RegionNativeTranslationCue, sessionID: UUID, now: TimeInterval) -> Bool {
    guard pending == nil, running == nil, consumedSession != sessionID, cue.sessionID == sessionID, cue.fresh(now: now),
      RegionDynamicAppleText.source(cue.source) == cue.source else { return false }
    consumedSession = sessionID; pending = cue; return true
  }
  mutating func begin(stopped: Bool, drained: Bool, foreground: Bool, now: TimeInterval) -> Work? {
    guard running == nil, let pending else { return nil }
    self.pending = nil // an attempt is consumed, never replayed
    guard stopped, drained, foreground, pending.fresh(now: now) else { return nil }
    let work = Work(cue: pending, startedAt: now); running = work; authorized = true; return work
  }
  func permits(_ work: Work, foreground: Bool, now: TimeInterval) -> Bool {
    authorized && running == work && foreground && now.isFinite && now >= work.startedAt && now - work.startedAt < Self.timeout
  }
  mutating func cancel() { pending = nil; authorized = false }
  mutating func finish(_ work: Work, output: String?, foreground: Bool, now: TimeInterval) -> String? {
    guard running == work else { return nil }
    let allowed = permits(work, foreground: foreground, now: now)
    running = nil; authorized = false
    guard allowed, let output, output.utf8.prefix(4097).count <= 4096 else { return nil }
    let value = RegionFrameStability.normalized(output)
    guard !value.isEmpty, RegionDynamicAppleText.hasCJK(value), !RegionOverlayGuard.containsMarker(value) else { return nil }
    return value
  }
}

// Latest-only continuous translation: at most one running call, no pending
// backlog, one attempt per stable producer cue. Same cue may refresh its age,
// but cannot change source or language. Cancellation never frees a running slot.
struct RegionNativeLiveCue: Equatable {
  let id: UUID
  let sessionID: UUID
  let pair: RegionDynamicApplePair
  let source: String
  let capturedAt: TimeInterval
  func fresh(now: TimeInterval) -> Bool {
    now.isFinite && capturedAt.isFinite && capturedAt >= 0 && now >= capturedAt && now - capturedAt <= RegionNativeOCRPolicy.maxAge
  }
  func matches(_ other: Self) -> Bool {
    id == other.id && sessionID == other.sessionID && pair == other.pair && source == other.source
  }
}
struct RegionNativeLiveGate {
  static let timeout: TimeInterval = 10
  struct Work: Equatable { let id = UUID(); let cue: RegionNativeLiveCue; let startedAt: TimeInterval }
  private(set) var running: Work?
  private(set) var caption: (cue: RegionNativeLiveCue, text: String)?
  private var sessionID: UUID?
  private var lastAttempt: UUID?
  private var revokedWork = false
  private var admission = RegionDynamicReusePolicy()
  mutating func activate(_ id: UUID) -> Bool {
    guard running == nil, sessionID == nil else { return false }
    sessionID = id; lastAttempt = nil; caption = nil; revokedWork = false; admission = .init(); return true
  }
  mutating func revoke() {
    sessionID = nil; caption = nil; revokedWork = true
  }
  func valid(_ cue: RegionNativeLiveCue?, foreground: Bool, now: TimeInterval) -> RegionNativeLiveCue? {
    guard foreground, let cue, cue.sessionID == sessionID, cue.fresh(now: now),
      RegionDynamicAppleText.source(cue.source) == cue.source else { return nil }
    return cue
  }
  mutating func observe(_ cue: RegionNativeLiveCue?, foreground: Bool, now: TimeInterval) {
    let current = valid(cue, foreground: foreground, now: now)
    if let caption, current.map({ caption.cue.matches($0) }) != true { self.caption = nil }
    if let running, current.map({ running.cue.matches($0) }) != true || now < running.startedAt || now - running.startedAt >= Self.timeout { revokedWork = true }
  }
  mutating func begin(_ cue: RegionNativeLiveCue?, foreground: Bool, now: TimeInterval, cloud: Bool = false) -> Work? {
    observe(cue, foreground: foreground, now: now)
    guard running == nil, let current = valid(cue, foreground: foreground, now: now), lastAttempt != current.id, admission.admit(cloud: cloud, now: now) else { return nil }
    lastAttempt = current.id; revokedWork = false
    let work = Work(cue: current, startedAt: now); running = work; return work
  }
  func permits(_ work: Work, current: RegionNativeLiveCue?, foreground: Bool, now: TimeInterval) -> Bool {
    guard !revokedWork, running == work, let current = valid(current, foreground: foreground, now: now), work.cue.matches(current),
      now >= work.startedAt, now - work.startedAt < Self.timeout else { return false }
    return true
  }
  // Read the latest producer cue at render time, not the last @Published
  // string. Same text from a different cue/session cannot lease old pixels.
  func renderCue(current: RegionNativeLiveCue?, session: UUID, renderer: UUID, allowed: Bool, now: TimeInterval) -> RegionLiveRenderCue? {
    guard sessionID == session, let current = valid(current, foreground: allowed, now: now),
      let caption, caption.cue.matches(current),
      RegionDynamicAppleText.target(caption.text) == caption.text else { return nil }
    return .init(run: .init(sessionID: session, segmentID: session), generation: session,
      rendererID: renderer, cueID: current.id, text: caption.text)
  }
  @discardableResult mutating func finish(_ work: Work, current: RegionNativeLiveCue?, output: String?, foreground: Bool, now: TimeInterval) -> String? {
    guard running == work else { return nil }
    observe(current, foreground: foreground, now: now)
    let allowed = permits(work, current: current, foreground: foreground, now: now)
    running = nil; revokedWork = false
    guard allowed, let output, output.utf8.prefix(4097).count <= 4096,
      let text = RegionDynamicAppleText.target(output), let current else { return nil }
    caption = (current, text); return text
  }
}

// Local OCR. The default diagnostic remains status-only; an explicitly
// enabled one-shot handoff can take one stable cue, atomically revoking OCR.
struct RegionNativeOCRPolicy {
  static let interval: TimeInterval = 0.75
  static let maxAge: TimeInterval = 4
  private(set) var active = false
  private(set) var inFlight: UUID?
  private var lastStart: TimeInterval?
  private var lastPTS: TimeInterval?
  private var stability = RegionFrameStability()
  private var stableAt: TimeInterval?
  private var stableSource: String?
  private let translationAllowed: Bool
  init(translationAllowed: Bool = false) { self.translationAllowed = translationAllowed }
  private(set) var completed = 0
  private(set) var rejected = 0
  mutating func activate() { active = true }
  mutating func revoke() { active = false; stability.reset(); stableAt = nil; stableSource = nil }
  mutating func rejectFrame() { stability.reset(); stableAt = nil; stableSource = nil; rejected = min(rejected + 1, 1_000_000) }
  mutating func reserve(now: TimeInterval, pts: TimeInterval) -> UUID? {
    guard active, inFlight == nil else { return nil }
    guard now.isFinite, now >= 0, pts.isFinite, pts >= 0,
      lastStart.map({ now >= $0 }) ?? true, lastPTS.map({ pts > $0 }) ?? true else { rejectFrame(); return nil }
    guard lastStart.map({ now - $0 >= Self.interval }) ?? true else { return nil }
    let ticket = UUID(); inFlight = ticket; lastStart = now; lastPTS = pts; return ticket
  }
  mutating func finish(_ ticket: UUID, text: String?, now: TimeInterval) {
    guard inFlight == ticket else { return }; inFlight = nil
    guard active, let start = lastStart, let pts = lastPTS, now.isFinite, now >= start,
      now - start <= Self.maxAge, let text else { rejectFrame(); return }
    completed = min(completed + 1, 1_000_000)
    stableAt = stability.observe(text: text, time: start, pts: pts) == nil ? nil : start
    stableSource = translationAllowed && stableAt != nil ? RegionDynamicAppleText.source(text) : nil
  }
  func stable(now: TimeInterval) -> Bool {
    active && now.isFinite && stableAt.map { now >= $0 && now - $0 <= Self.maxAge } == true
  }
  func liveCue(sessionID: UUID, pair: RegionDynamicApplePair, now: TimeInterval) -> RegionNativeLiveCue? {
    guard translationAllowed, stable(now: now), let source = stableSource, let at = stableAt, let id = stability.cueID else { return nil }
    return .init(id: id, sessionID: sessionID, pair: pair, source: source, capturedAt: at)
  }
  mutating func takeTranslation(sessionID: UUID, pair: RegionDynamicApplePair, now: TimeInterval) -> RegionNativeTranslationCue? {
    guard translationAllowed, inFlight == nil, stable(now: now), let source = stableSource, let at = stableAt else { return nil }
    let cue = RegionNativeTranslationCue(sessionID: sessionID, pair: pair, source: source, capturedAt: at)
    revoke() // once consumed, neither another frame nor another take can authorize text
    return cue
  }
  // Only an unambiguous full-raster rectangle is admitted. No guessed scaling,
  // letterbox offsets or orientation inference from aspect ratio.
  static func crop(config: RegionCaptureConfig, width: Int, height: Int, bytes: Int,
                   contentRect: CGRect, orientation: UInt32) -> CGRect? {
    guard RegionBroadcastRasterBudget.allows(width: width, height: height, dataSize: bytes),
      (1...8).contains(orientation), contentRect == CGRect(x: 0, y: 0, width: width, height: height) else { return nil }
    let swap = orientation >= 5
    return RegionCaptureGeometry.crop(config: config, extent: CGRect(x: 0, y: 0,
      width: swap ? height : width, height: swap ? width : height))
  }
}

// Full-display capture is an iOS device API, not a simulator capture backend.
// The simulator still builds the entire experimental app and portable policies;
// only the unavailable platform integration is excluded. Device builds must
// fail if the required framework cannot be imported.
enum RegionNativeCaptureAdmission {
  static func permits(microphoneEnabled: Bool, cameraEnabled: Bool) -> Bool {
    !microphoneEnabled && !cameraEnabled
  }
}

#if os(iOS) && !targetEnvironment(simulator) && LINGUABRIDGE_SCK_PROBE && !canImport(ScreenCaptureKit)
#error("The experimental native capture probe requires the iOS 27 device SDK with ScreenCaptureKit.")
#endif
#if os(iOS) && !targetEnvironment(simulator) && canImport(ScreenCaptureKit) && LINGUABRIDGE_SCK_PROBE
import ScreenCaptureKit
import CoreMedia
import CoreVideo
import CoreImage
import ImageIO
import Vision
import SwiftUI
import UIKit
import Translation
import Combine

// Frame count is default. Explicit OCR opt-in uses local synchronous Vision;
// no pixels, audio, disk output or network leaves the callback. Explicit
// translation opt-in supplies stable cues to the host, never to the network
// from the frame callback itself.
@available(iOS 27.0, *)
private final class RegionNativeProbeCallbacks: NSObject, SCContentSharingPickerObserver, SCStreamOutput, SCStreamDelegate {
  let id: UUID
  weak var owner: RegionNativeCaptureProbe?
  private let lock = NSLock()
  private var frames = 0
  private var enabled = true
  private var unexpectedTermination = false
  private var policy: RegionNativeOCRPolicy
  private var backgroundHealth = RegionNativeBackgroundPolicy()
  private let config: RegionCaptureConfig?
  private let translationPair: RegionDynamicApplePair?
  private let continuous: Bool
  init(id: UUID, owner: RegionNativeCaptureProbe, config: RegionCaptureConfig?, translationPair: RegionDynamicApplePair?, continuous: Bool) {
    self.continuous = continuous
    self.id = id; self.owner = owner; self.config = config; self.translationPair = translationPair
    policy = .init(translationAllowed: translationPair != nil)
  }
  func takeTranslation() -> RegionNativeTranslationCue? {
    lock.lock(); defer { lock.unlock() }
    guard enabled, !continuous, let translationPair, let cue = policy.takeTranslation(sessionID: id, pair: translationPair,
      now: ProcessInfo.processInfo.systemUptime) else { return nil }
    enabled = false; return cue
  }
  func liveCue() -> RegionNativeLiveCue? {
    lock.lock(); defer { lock.unlock() }
    guard enabled, continuous, let translationPair else { return nil }
    return policy.liveCue(sessionID: id, pair: translationPair, now: ProcessInfo.processInfo.systemUptime)
  }
  var ocrLandscape: Bool? { config?.landscape }
  func activateOCR() {
    lock.lock(); defer { lock.unlock() }
    if enabled { policy.activate(); backgroundHealth.activate(now: ProcessInfo.processInfo.systemUptime) }
  }
  func backgroundHealthy(now: TimeInterval) -> Bool {
    lock.lock(); defer { lock.unlock() }
    return enabled && backgroundHealth.healthy(now: now)
  }
  func diagnostics() -> (Int, Int, Bool) {
    lock.lock(); defer { lock.unlock() }
    return (policy.completed, policy.rejected, policy.stable(now: ProcessInfo.processInfo.systemUptime))
  }
  func count() -> Int { lock.lock(); defer { lock.unlock() }; return frames }
  func revoke() { lock.lock(); enabled = false; policy.revoke(); lock.unlock() }
  private func invalidate() { lock.lock(); unexpectedTermination = true; enabled = false; policy.revoke(); lock.unlock() }
  func handoffInvalidated() -> Bool { lock.lock(); defer { lock.unlock() }; return unexpectedTermination }
  func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
    Task { @MainActor [weak self] in guard let self else { return }; self.owner?.pickerEnded(self.id) }
  }
  func contentSharingPickerStartDidFailWithError(_ error: Error) {
    Task { @MainActor [weak self] in guard let self else { return }; self.owner?.pickerEnded(self.id) }
  }
  func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
    // Never adopt changes for an already active stream. Revoke on the callback
    // thread before the MainActor can process the selection change.
    if stream != nil { invalidate() }
    Task { @MainActor [weak self] in
      guard let self else { return }
      if stream == nil { self.owner?.selected(self.id, filter: filter) }
      else { self.owner?.selectionChanged(self.id) }
    }
  }
  func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
    guard type == .screen, CMSampleBufferIsValid(sampleBuffer), let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    lock.lock()
    if enabled { frames = min(frames + 1, 1_000_000) }
    guard enabled, let config, policy.active else { lock.unlock(); return }
    let now = ProcessInfo.processInfo.systemUptime
    backgroundHealth.observeFrame(now: now)
    let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
    // Only complete frames with a full-raster content rectangle and explicit
    // ImageIO orientation are admitted. Do not reinterpret undocumented SCK
    // orientation numeric values as EXIF orientation. Device validation pending.
    guard let metadata = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
      let rawStatus = metadata[.status] as? Int, SCFrameStatus(rawValue: rawStatus) == .complete,
      let rectDictionary = metadata[.contentRect] as? NSDictionary,
      let rect = CGRect(dictionaryRepresentation: rectDictionary as CFDictionary),
      let rawOrientation = CMGetAttachment(sampleBuffer, key: kCGImagePropertyOrientation, attachmentModeOut: nil) as? NSNumber,
      rawOrientation.doubleValue.isFinite, (1...8).contains(rawOrientation.intValue),
      rawOrientation.doubleValue == Double(rawOrientation.intValue),
      let orientation = CGImagePropertyOrientation(rawValue: rawOrientation.uint32Value),
      let crop = RegionNativeOCRPolicy.crop(config: config, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
        bytes: CVPixelBufferGetDataSize(buffer), contentRect: rect, orientation: orientation.rawValue) else {
      policy.rejectFrame(); lock.unlock(); return
    }
    guard let ticket = policy.reserve(now: now, pts: pts) else { lock.unlock(); return }
    lock.unlock()
    // Run synchronously on the existing serial output queue; never enqueue or
    // retain a pixel buffer. Revocation does not release a running request early.
    let text: String? = autoreleasepool {
      let image = CIImage(cvPixelBuffer: buffer).oriented(orientation).cropped(to: crop)
        .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
      let scale = min(1, 1280 / max(crop.width, crop.height))
      let reduced = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
      let request = VNRecognizeTextRequest()
      let plan = RegionOCRLanguagePlan.resolve(for: config) { level in
        request.recognitionLevel = level == .fast ? .fast : .accurate
        return try? request.supportedRecognitionLanguages()
      }
      guard let plan else { return nil }
      request.usesLanguageCorrection = true
      switch plan {
      case .automatic: request.recognitionLevel = .fast; request.automaticallyDetectsLanguage = true
      case .fast(let code): request.recognitionLevel = .fast; request.recognitionLanguages = [code]
      case .accurate(let code): request.recognitionLevel = .accurate; request.recognitionLanguages = [code]
      case .bilingual: return nil // not a translation or PiP session
      }
      if !request.automaticallyDetectsLanguage {
        guard let supported = try? request.supportedRecognitionLanguages(),
          request.recognitionLanguages.allSatisfy({ supported.contains($0) }) else { return nil }
      }
      do {
        try VNImageRequestHandler(ciImage: reduced, orientation: .up, options: [:]).perform([request])
        guard let observations = request.results else { return nil }
        return RegionOCRTextCollector.collect(count: observations.count, requireComplete: true,
          candidate: { observations[$0].topCandidates(1).first?.string })
      } catch { return nil }
    }
    lock.lock(); policy.finish(ticket, text: text, now: ProcessInfo.processInfo.systemUptime); lock.unlock()
  }
  func stream(_ stream: SCStream, didStopWithError error: Error) {
    invalidate()
    Task { @MainActor [weak self] in guard let self else { return }; self.owner?.systemEnded(self.id, stream: stream) }
  }
}

@available(iOS 27.0, *)
@MainActor final class RegionNativeCaptureProbe: ObservableObject {
  static let shared = RegionNativeCaptureProbe()
  @Published private(set) var lifecycle = RegionNativeProbeLifecycle()
  @Published private(set) var status = "尚未启动"
  @Published private(set) var frames = 0
  @Published private(set) var ocrCompleted = 0
  @Published private(set) var ocrRejected = 0
  @Published private(set) var stableCue = false
  @Published private var drainingOCR = false
  private var callbacks: RegionNativeProbeCallbacks?
  private var stream: SCStream?
  private var pickerTimeout: Task<Void, Never>?
  private var savedPickerConfiguration: SCContentSharingPickerConfiguration?
  private var pickerWasActive = false
  private var releaseLease: (() -> Void)?
  private var mediaRoot: UUID?
  private var handoff = RegionNativeTranslationGate()
  private var liveGate = RegionNativeLiveGate()
  private var liveTask: Task<Void, Never>?
  @Published private(set) var liveCaption = ""
  @Published private(set) var liveMessage = ""
  private var continuous = false
  private var backgroundRequested = false
  private var backgroundEntered = false
  private var pollTask: Task<Void, Never>?
  private var appleStillAuthorized: (@MainActor @Sendable (RegionDynamicApplePair) -> Bool)?
  private var activePair: RegionDynamicApplePair?
  var polling: Bool { pollTask != nil }
  static var backgroundModeAvailable: Bool {
    (Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String])?.contains("screen-capture") == true &&
      Bundle.main.object(forInfoDictionaryKey: "LinguaBridgeExperimentalScreenBackground") as? Bool == true
  }
  private var cloudAuthorization: RegionDynamicCloudAuthorization?
  private var cloudStillAuthorized: (@MainActor @Sendable (RegionDynamicCloudAuthorization) -> Bool)?
  private var translationTask: Task<Void, Never>?
  @Published private(set) var translatedCue = ""
  private var translationExpires: TimeInterval?
  private let sampleQueue = DispatchQueue(label: "linguabridge.sck.probe.frames")
  var busy: Bool { lifecycle.phase != .idle || drainingOCR || translationTask != nil || liveTask != nil }
  func begin(ocrConfig: RegionCaptureConfig?, translationPair: RegionDynamicApplePair? = nil, continuous: Bool = false, cloud: RegionDynamicCloudAuthorization? = nil,
    cloudStillAuthorized: (@MainActor @Sendable (RegionDynamicCloudAuthorization) -> Bool)? = nil,
    allowBackground: Bool = false, appleStillAuthorized: (@MainActor @Sendable (RegionDynamicApplePair) -> Bool)? = nil, acquireLease: () -> (root: UUID, release: () -> Void)?) {
    guard UIApplication.shared.applicationState == .active, !busy else { return }
    guard ocrConfig.map({ $0.valid && $0.isOCRDiagnostic && !$0.isAppleDynamicDiagnostic && !$0.isFixtureDiagnostic }) ?? true else { status = "OCR 配置无效"; return }
    guard translationPair.map({ ocrConfig?.language == $0.source.rawValue }) ?? true else { status = "Apple 语言组合不匹配"; return }
    guard !continuous || (translationPair != nil && ocrConfig != nil) else { status = "连续翻译配置无效"; return }
    guard !allowBackground || (Self.backgroundModeAvailable && continuous && UIApplication.shared.isProtectedDataAvailable) else {
      status = "后台实验不可用或未授权连续翻译"; return
    }
    if allowBackground, cloud == nil {
      guard let translationPair, appleStillAuthorized?(translationPair) == true else { status = "离线翻译配置已变化"; return }
    }
    if let cloud {
      guard continuous, let translationPair,
        cloud.binds(sessionID: cloud.sessionID, sourceID: translationPair.source.rawValue, targetID: translationPair.target.rawValue),
        cloudStillAuthorized?(cloud) == true else { status = "在线翻译授权无效，请重新确认"; return }
    }
    clearTranslation()
    let picker = SCContentSharingPicker.shared
    guard picker.isAvailable else { status = "系统采集选择器不可用"; return }
    guard let lease = acquireLease() else { status = "其他采集或媒体任务仍在运行"; return }
    let id = cloud?.sessionID ?? UUID(); guard lifecycle.begin(id) else { lease.release(); return }
    mediaRoot = lease.root; releaseLease = lease.release
    self.continuous = continuous
    backgroundRequested = allowBackground; backgroundEntered = false
    activePair = translationPair; self.appleStillAuthorized = appleStillAuthorized
    cloudAuthorization = cloud; self.cloudStillAuthorized = cloudStillAuthorized
    if continuous, !liveGate.activate(id) { _ = lifecycle.requestStop(); releaseOwnership(); return }
    frames = 0; ocrCompleted = 0; ocrRejected = 0; stableCue = false; status = "等待系统授权"
    let observer = RegionNativeProbeCallbacks(id: id, owner: self, config: ocrConfig, translationPair: translationPair, continuous: continuous); callbacks = observer
    savedPickerConfiguration = picker.defaultConfiguration; pickerWasActive = picker.isActive
    // On iOS, present() is the system full-display picker. The desktop
    // mode/count properties are unavailable. The lifecycle and media lease
    // above enforce one stream; an update to an active stream revokes consent.
    var config = SCContentSharingPickerConfiguration()
    config.showsCameraControl = false; config.showsMicrophoneControl = false
    picker.defaultConfiguration = config
    picker.add(observer); picker.isActive = true; picker.present()
    pickerTimeout = Task { [weak self] in
      do { try await Task.sleep(nanoseconds: 120_000_000_000) } catch { return }
      guard let self, self.lifecycle.ticket == id, self.lifecycle.phase == .picking else { return }
      self.stop()
    }
  }
  fileprivate func pickerEnded(_ id: UUID) {
    guard lifecycle.ticket == id, lifecycle.phase == .picking else { return }
    lifecycle.pickerEnded(id); cleanupPicker(); callbacks = nil; releaseOwnership(); status = "未授权或已取消"
  }
  fileprivate func selectionChanged(_ id: UUID) {
    if handoff.pending?.sessionID == id || handoff.running?.cue.sessionID == id { clearTranslation() }
    guard lifecycle.ticket == id else { return }; stop()
  }
  fileprivate func selected(_ id: UUID, filter: SCContentFilter) {
    guard lifecycle.ticket == id, lifecycle.phase == .picking else { return }
    // The system picker may briefly inactivate the scene. Never start in background.
    guard UIApplication.shared.applicationState != .background, let callbacks else { stop(); return }
    // The iOS picker returns the actual consent flags. Reject unexpected
    // camera/microphone selection before any stream or output is created.
    guard RegionNativeCaptureAdmission.permits(microphoneEnabled: filter.isMicrophoneEnabled,
      cameraEnabled: filter.isCameraEnabled) else {
      stop(); status = "选择包含麦克风或摄像头，已取消采集"; return
    }
    guard lifecycle.selected(id) else { return }
    pickerTimeout?.cancel(); pickerTimeout = nil
    let config = SCStreamConfiguration()
    config.capturesAudio = false
    // The count-only probe keeps its original geometry. For OCR, request the
    // calibrated orientation; actual metadata must still pass the strict gate.
    if let ocr = callbacks.ocrLandscape {
      config.width = ocr ? 1280 : 720; config.height = ocr ? 720 : 1280
    } else { config.width = 720; config.height = 720 }
    // iOS controls delivery rate/queue depth. Keep the existing serial
    // sample queue, raster budget, single in-flight OCR and 0.75 s admission
    // interval instead of using unavailable desktop stream properties.
    let candidate = SCStream(filter: filter, configuration: config, delegate: callbacks)
    do { try candidate.addStreamOutput(callbacks, type: .screen, sampleHandlerQueue: sampleQueue) }
    catch { _ = lifecycle.startReturned(id, success: false); lifecycle.stopReturned(id, confirmed: true); cleanupPicker(); self.callbacks = nil; releaseOwnership(); status = "无法注册屏幕帧输出"; return }
    stream = candidate; status = "正在建立原生采集"
    Task {
      var success = false
      do { try await candidate.startCapture(); success = true } catch { }
      guard lifecycle.ticket == id, stream === candidate else { return }
      let action = lifecycle.startReturned(id, success: success)
      if action == .stopStream { retire(candidate, id: id) }
      else if lifecycle.phase == .running {
        callbacks.activateOCR()
        status = continuous ? (backgroundRequested ? "原生采集运行中（后台连续实验已授权）" : (cloudAuthorization == nil ? "原生采集运行中（前台连续离线实验）" : "原生采集运行中（前台连续在线实验）")) : "原生采集运行中（本机诊断）"
        if continuous { startPolling(id: id) }
        if UIApplication.shared.applicationState == .background { sceneBackgrounded() }
      }
    }
  }
  func stopAndTranslate() {
    guard !continuous, UIApplication.shared.applicationState == .active, lifecycle.phase == .running,
      let id = lifecycle.ticket, let callbacks, let cue = callbacks.takeTranslation() else {
      status = "暂时没有可交接的稳定文字；请重试或停止采集"; return
    }
    // A take already revoked capture; retire even if its cue has just expired.
    if !handoff.offer(cue, sessionID: id, now: ProcessInfo.processInfo.systemUptime) { handoff.cancel() }
    requestCaptureStop()
  }
  private func clearTranslation() {
    handoff.cancel(); translationTask?.cancel(); translatedCue = ""; translationExpires = nil
    liveGate.revoke(); liveTask?.cancel(); liveCaption = ""; liveMessage = ""
  }
  func stop() {
    pollTask?.cancel(); pollTask = nil
    backgroundRequested = false; backgroundEntered = false
    clearTranslation()
    requestCaptureStop()
  }
  private func requestCaptureStop() {
    stableCue = false
    let id = lifecycle.ticket
    let action = lifecycle.requestStop()
    switch action {
    case .dismissPicker: cleanupPicker(); callbacks?.revoke(); callbacks = nil; releaseOwnership(); status = "已取消"
    case .waitForStart: callbacks?.revoke(); status = "正在等待启动退出"
    case .stopStream: if let stream, let id { retire(stream, id: id) }
    case .none: break
    }
  }
  private func retire(_ candidate: SCStream, id: UUID) {
    callbacks?.revoke(); status = "正在停止原生采集"
    Task {
      var confirmed = false
      do { try await candidate.stopCapture(); confirmed = true } catch { }
      guard lifecycle.ticket == id, stream === candidate else { return }
      if !confirmed { clearTranslation() }
      lifecycle.stopReturned(id, confirmed: confirmed)
      if lifecycle.phase == .idle { clearStream(finalStatus: "原生采集已停止") }
      else { status = "系统未确认停止；请从系统录屏入口结束，必要时重启 App" }
    }
  }
  fileprivate func systemEnded(_ id: UUID, stream candidate: SCStream) {
    if handoff.pending?.sessionID == id || handoff.running?.cue.sessionID == id { clearTranslation() }
    guard lifecycle.ticket == id, stream === candidate else { return }
    clearTranslation() // abnormal terminal callback cannot authorize the pending cue
    // A terminal callback during start must not race a second start operation.
    lifecycle.systemEnded(id)
    if lifecycle.phase == .idle { clearStream(finalStatus: "系统已结束采集") }
  }
  // Model-owned loop, not tied to SwiftUI view task lifetime. iOS may still
  // suspend execution; this cannot grant background time on its own.
  private func startPolling(id: UUID) {
    pollTask?.cancel()
    pollTask = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        guard let self, self.lifecycle.ticket == id, self.lifecycle.phase == .running else { return }
        self.refreshCount()
        do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
      }
    }
  }
  private func backgroundCanContinue(now: TimeInterval) -> Bool {
    RegionNativeBackgroundPolicy.canContinue(requested: backgroundRequested, declared: Self.backgroundModeAvailable,
      continuous: continuous, running: lifecycle.phase == .running, protectedData: UIApplication.shared.isProtectedDataAvailable,
      authorized: liveEngineAuthorized, healthy: callbacks?.backgroundHealthy(now: now) == true)
  }
  func sceneBackgrounded() {
    guard backgroundCanContinue(now: ProcessInfo.processInfo.systemUptime) else { stop(); return }
    backgroundEntered = true
    status = "后台连续翻译实验运行中；可从系统采集入口停止"
  }
  func refreshCount() {
    let now = ProcessInfo.processInfo.systemUptime
    if UIApplication.shared.applicationState == .background && lifecycle.phase == .running && !backgroundEntered {
      sceneBackgrounded()
    }
    if backgroundEntered && !backgroundCanContinue(now: now) {
      stop(); status = "后台采集授权、设备保护或视频帧连续性失效；请重新开始"; return
    }
    if backgroundRequested && !UIApplication.shared.isProtectedDataAvailable {
      stop(); status = "设备保护状态不可用，已停止采集"; return
    }
    if let expires = translationExpires, UIApplication.shared.applicationState != .active || !now.isFinite || now >= expires || now < expires - 20 {
      translatedCue = ""; translationExpires = nil
    }
    if let pending = handoff.pending, !pending.fresh(now: now) || UIApplication.shared.applicationState != .active { handoff.cancel() }
    if let work = handoff.running, !handoff.permits(work, foreground: UIApplication.shared.applicationState == .active, now: now) {
      handoff.cancel(); translationTask?.cancel(); status = "翻译已取消或超时，等待系统任务退出"
    }
    if let callbacks {
      frames = callbacks.count(); let result = callbacks.diagnostics()
      ocrCompleted = result.0; ocrRejected = result.1; stableCue = lifecycle.phase == .running && result.2
    } else { stableCue = false }
    refreshLive()
  }
  private var liveEngineAuthorized: Bool {
    guard let cloudAuthorization else {
      if let activePair, let appleStillAuthorized { return appleStillAuthorized(activePair) }
      return !backgroundRequested
    }
    return lifecycle.ticket == cloudAuthorization.sessionID && cloudStillAuthorized?(cloudAuthorization) == true
  }
  // The portable live gate's legacy `foreground` parameter represents
  // execution authorization, not a way to bypass foreground-only one-shot work.
  private var liveExecutionAllowed: Bool {
    let state: RegionNativeBackgroundPolicy.AppState
    switch UIApplication.shared.applicationState {
    case .active: state = .active
    case .background: state = .background
    default: state = .inactive
    }
    let now = ProcessInfo.processInfo.systemUptime
    let ready = lifecycle.phase == .running && continuous && liveEngineAuthorized &&
      (!backgroundRequested || UIApplication.shared.isProtectedDataAvailable) &&
      (!backgroundEntered || backgroundCanContinue(now: now))
    return RegionNativeBackgroundPolicy.permits(state: state, foregroundAuthorized: ready,
      backgroundAuthorized: backgroundEntered && backgroundCanContinue(now: now))
  }
  // Only the already-authorized continuous background session owns a
  // renderer child. The renderer never starts another translation request.
  private func pipSessionAllowed(session: UUID, root: UUID) -> Bool {
    lifecycle.ticket == session && mediaRoot == root && MediaWorkerGate.shared.owns(root) &&
      backgroundCanContinue(now: ProcessInfo.processInfo.systemUptime)
  }
  func nativePiPInput() -> RegionLivePiPInput? {
    guard backgroundRequested, continuous, lifecycle.phase == .running,
      let session = lifecycle.ticket, let root = mediaRoot else { return nil }
    return .init(root: root, allowed: { [weak self] in
      self?.pipSessionAllowed(session: session, root: root) == true
    }, cue: { [weak self] in
      guard let self, self.pipSessionAllowed(session: session, root: root) else { return nil }
      return self.liveGate.renderCue(current: self.callbacks?.liveCue(), session: session, renderer: root,
        allowed: self.liveExecutionAllowed, now: ProcessInfo.processInfo.systemUptime)
    }, backgroundAllowed: { [weak self] in
      self?.pipSessionAllowed(session: session, root: root) == true
    }, onClose: { [weak self] in
      guard let self, self.lifecycle.ticket == session, self.mediaRoot == root else { return }
      self.stop() // closing the experimental renderer also revokes capture/cloud consent
    })
  }
  private func refreshLive() {
    guard continuous else { return }
    if lifecycle.phase == .running && !liveEngineAuthorized {
      stop(); status = "翻译配置或授权已变化，正在停止采集；已发送请求可能计费"; return
    }
    let current = callbacks?.liveCue()
    let now = ProcessInfo.processInfo.systemUptime
    liveGate.observe(current, foreground: liveExecutionAllowed, now: now)
    liveCaption = liveGate.caption?.text ?? ""
    if let work = liveGate.running, !liveGate.permits(work, current: current, foreground: liveExecutionAllowed, now: now) {
      liveTask?.cancel()
    }
    guard liveTask == nil, let work = liveGate.begin(current, foreground: liveExecutionAllowed, now: now, cloud: cloudAuthorization != nil) else { return }
    translateLive(work)
  }
  private func livePermits(_ work: RegionNativeLiveGate.Work) -> Bool {
    liveGate.permits(work, current: callbacks?.liveCue(), foreground: liveExecutionAllowed, now: ProcessInfo.processInfo.systemUptime)
  }
  private func translateLive(_ work: RegionNativeLiveGate.Work) {
    liveMessage = "正在翻译最新稳定文字"
    liveTask = Task { @MainActor in
      defer { liveTask = nil; if lifecycle.phase == .idle && !drainingOCR { releaseOwnership() } }
      var output: String?
      if !Task.isCancelled, livePermits(work) {
        do {
          if let cloud = cloudAuthorization {
            let pair = work.cue.pair
            output = try await cloud.translateBound(work.cue.source, sessionID: work.cue.sessionID,
              sourceID: pair.source.rawValue, targetID: pair.target.rawValue) {
              !Task.isCancelled && self.livePermits(work)
            }
          } else {
            output = try await AppleTranslationCallGate.shared.translate(id: work.id,
              deadline: ContinuousClock().now.advanced(by: .seconds(10)), isCurrent: { self.livePermits(work) }) {
              let pair = work.cue.pair
              let session = TranslationSession(installedSource: Locale.Language(identifier: pair.source.rawValue),
                target: Locale.Language(identifier: pair.target.appleID))
              return try await session.translate(work.cue.source).targetText
            }
          }
        } catch {
          // A current paid failure stops the experiment; superseded cues never
          // replay. Don't surface provider errors containing private OCR text.
          if cloudAuthorization != nil, !Task.isCancelled, livePermits(work) {
            stop(); status = "在线翻译失败，已停止；不自动重试，已发送请求可能计费"
          }
        }
      }
      let result = liveGate.finish(work, current: callbacks?.liveCue(), output: Task.isCancelled ? nil : output,
        foreground: liveExecutionAllowed, now: ProcessInfo.processInfo.systemUptime)
      liveCaption = liveGate.caption?.text ?? ""
      if liveExecutionAllowed { liveMessage = result != nil ? "已生成当前译文" : "未生成当前译文（文字变化、过期或引擎不可用）；等待下一段" }
    }
  }
  private func clearStream(finalStatus: String) {
    pollTask?.cancel(); pollTask = nil; backgroundRequested = false; backgroundEntered = false
    callbacks?.revoke(); refreshCount(); cleanupPicker(); stream = nil
    // System stop confirmation is not proof that synchronous Vision already
    // returned. Keep the media lease and busy UI until the serial queue drains.
    drainingOCR = true; status = "等待本机识别任务退出"
    sampleQueue.async { [weak self] in
      Task { @MainActor [weak self] in
        guard let self, self.drainingOCR else { return }
        self.refreshCount()
        if self.callbacks?.handoffInvalidated() != false { self.clearTranslation() }
        self.callbacks = nil
        self.drainingOCR = false
        if let work = self.handoff.begin(stopped: self.lifecycle.phase == .idle && self.stream == nil,
          drained: !self.drainingOCR, foreground: UIApplication.shared.applicationState == .active,
          now: ProcessInfo.processInfo.systemUptime) {
          self.translate(work)
        } else {
          self.releaseOwnership(); self.status = finalStatus
        }
      }
    }
  }
  private func translate(_ work: RegionNativeTranslationGate.Work) {
    status = "使用已安装的 Apple 语言包翻译"
    translationTask = Task { @MainActor in
      defer { translationTask = nil; releaseOwnership() }
      let pair = work.cue.pair
      var output: String?
      if !Task.isCancelled, handoff.permits(work, foreground: UIApplication.shared.applicationState == .active,
        now: ProcessInfo.processInfo.systemUptime) {
        do {
          // Share the existing process-wide Apple native call capacity. A
          // cancelled call keeps both the media lease and the native slot.
          output = try await AppleTranslationCallGate.shared.translate(id: work.cue.id,
            deadline: ContinuousClock().now.advanced(by: .seconds(10)), isCurrent: {
              self.handoff.permits(work, foreground: UIApplication.shared.applicationState == .active,
                now: ProcessInfo.processInfo.systemUptime)
            }) {
            // Direct installed-source sessions cannot request language downloads.
            let session = TranslationSession(installedSource: Locale.Language(identifier: pair.source.rawValue),
              target: Locale.Language(identifier: pair.target.appleID))
            return try await session.translate(work.cue.source).targetText
          }
        } catch { } // never expose OCR text or raw provider errors in diagnostics
      }
      let now = ProcessInfo.processInfo.systemUptime
      if let value = handoff.finish(work, output: Task.isCancelled ? nil : output,
        foreground: UIApplication.shared.applicationState == .active, now: now) {
        translatedCue = value; translationExpires = now + 20; status = "离线翻译完成（20 秒后清除）"
      } else {
        status = "未生成有效译文；请检查语言包或重新采集"
      }
    }
  }
  private func releaseOwnership() {
    guard lifecycle.phase == .idle, !drainingOCR, translationTask == nil, liveTask == nil else { return }
    liveGate.revoke(); continuous = false; liveCaption = ""; liveMessage = ""
    cloudAuthorization = nil; cloudStillAuthorized = nil
    activePair = nil; appleStillAuthorized = nil; backgroundRequested = false; backgroundEntered = false
    pollTask?.cancel(); pollTask = nil
    let release = releaseLease; releaseLease = nil; mediaRoot = nil; release?()
  }
  private func cleanupPicker() {
    pickerTimeout?.cancel(); pickerTimeout = nil
    let picker = SCContentSharingPicker.shared
    if let callbacks { picker.remove(callbacks) }
    if let savedPickerConfiguration { picker.defaultConfiguration = savedPickerConfiguration }
    picker.isActive = pickerWasActive
    savedPickerConfiguration = nil
  }
}

@available(iOS 27.0, *)
@MainActor struct RegionNativeCaptureProbeView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @ObservedObject private var model = RegionNativeCaptureProbe.shared
  let ocrConfig: RegionCaptureConfig
  let translationPair: RegionDynamicApplePair?
  let cloudPair: RegionDynamicApplePair?
  let makeCloudAuthorization: @MainActor () throws -> RegionDynamicCloudAuthorization
  let cloudStillAuthorized: @MainActor @Sendable (RegionDynamicCloudAuthorization) -> Bool
  let appleStillAuthorized: @MainActor @Sendable (RegionDynamicApplePair) -> Bool
  let acquireLease: () -> (root: UUID, release: () -> Void)?
  @State private var enableOCR = false
  @State private var enableTranslation = false
  @State private var enableContinuous = false
  @State private var enableBackground = false
  @State private var pendingBackground = false
  @State private var showNativePiP = false
  @State private var cloudPending: RegionDynamicCloudAuthorization?
  @State private var cloudConfirmation = false
  @State private var cloudMessage = ""
  var body: some View {
    NavigationStack {
      Form {
        Text("实验诊断：默认仅统计屏幕帧；OCR 在本机识别已校准区域，不保存画面、不录音。可单独授权 Apple 离线翻译或选定 HTTPS 服务的在线连续翻译。在线模式仅发送稳定文字与必要翻译参数，可能计费。默认进入后台即停止；实验构建可另行授权后台连续翻译，系统可能中断；另可启用新版系统字幕浮窗实验。")
        Toggle("启用本机区域 OCR 诊断", isOn: $enableOCR).disabled(model.busy)
        if let translationPair {
          Toggle("授权 Apple 离线翻译（\(translationPair.label)）", isOn: $enableTranslation)
            .disabled(model.busy || !enableOCR)
          Toggle("连续离线翻译（实验）", isOn: $enableContinuous)
            .disabled(model.busy || !enableOCR || !enableTranslation)
        } else { Text("当前区域引擎或语言组合不支持本实验的离线接译；不会自动切换引擎。") }
        if RegionNativeCaptureProbe.backgroundModeAvailable {
          Toggle("允许本次连续翻译切换到其他 App 后继续（实验）", isOn: $enableBackground)
            .disabled(model.busy || !enableOCR || cloudConfirmation)
          Text("后台也会识别选区中的文字；在线模式可能继续产生费用。请避免隐私页面。帧中断超过 15 秒或设备保护失效会停止；无录音或静默音频保活。")
            .font(.caption)
        }
        if let cloudPair {
          Button("授权并开始在线连续翻译（\(cloudPair.label)）") {
            cloudPending = nil; cloudMessage = ""; pendingBackground = enableBackground
            do { cloudPending = try makeCloudAuthorization(); cloudConfirmation = true }
            catch { cloudMessage = "在线引擎或密钥不可用，请检查设置" }
          }.disabled(model.busy || !enableOCR || phase != .active || cloudConfirmation)
            .confirmationDialog("允许本次采集将稳定 OCR 文字发送至所选服务？", isPresented: $cloudConfirmation,
              titleVisibility: .visible, presenting: cloudPending) { ticket in
                Button("允许并开始") {
                  guard cloudPending == ticket else { return }; cloudPending = nil
                  guard enableOCR, phase == .active, !model.busy, pendingBackground == enableBackground, cloudStillAuthorized(ticket) else {
                    cloudMessage = "授权已变化，请重新确认"; return
                  }
                  model.begin(ocrConfig: ocrConfig, translationPair: cloudPair, continuous: true,
                    cloud: ticket, cloudStillAuthorized: cloudStillAuthorized, allowBackground: pendingBackground, acquireLease: acquireLease)
                }
                Button("取消", role: .cancel) { cloudPending = nil }
              } message: { ticket in
                Text("\(ticket.cloud.provider.name) · \(ticket.cloud.provider.model)\n\(ticket.cloud.provider.base)\n\(cloudPair.label)。只发送稳定 OCR 原文和翻译参数，可能产生费用；已发送请求无法撤回。不发送图片或音频，不自动切换服务，不重试同一 cue。\(pendingBackground ? "本次明确允许后台继续发送稳定文字。" : "仅在前台发送文字。")请避免采集隐私页面。")
              }
        }
        if !cloudMessage.isEmpty { Text(cloudMessage).font(.caption) }
        Text("识别语言：\(ocrConfig.language)；\(ocrConfig.landscape ? "横屏" : "竖屏")")
        Text("识别完成：\(model.ocrCompleted)；拒绝或过期：\(model.ocrRejected)；稳定文字：\(model.stableCue ? "有" : "无")")
        Text(model.status); Text("收到帧数：\(model.frames)")
        Button("通过系统选择器开始") { model.begin(ocrConfig: enableOCR ? ocrConfig : nil, translationPair: enableOCR && enableTranslation ? translationPair : nil, continuous: enableOCR && enableTranslation && enableContinuous && translationPair != nil, allowBackground: enableBackground && enableOCR && enableTranslation && enableContinuous && translationPair != nil, appleStillAuthorized: appleStillAuthorized, acquireLease: acquireLease) }.disabled(model.busy || phase != .active)
        if enableOCR && enableTranslation && !enableContinuous && translationPair != nil {
          Button("停止采集并翻译最新稳定文字") { model.stopAndTranslate() }
            .disabled(model.lifecycle.phase != .running || !model.stableCue || phase != .active)
        }
        if !model.liveMessage.isEmpty { Text(model.liveMessage).font(.caption) }
        if !model.liveCaption.isEmpty {
          Text(RegionOverlayGuard.marker + " " + model.liveCaption).privacySensitive()
        }
        if !model.translatedCue.isEmpty { Text(model.translatedCue).privacySensitive() }
        if let input = model.nativePiPInput() {
          Section("新版跨 App 字幕浮窗（实验）") {
            Text("仅在已授权的后台连续翻译中启用；浮窗不另发翻译请求。请将浮窗移出识别区，避免遮挡和回读。关闭浮窗会停止本次采集和翻译；系统可能拒绝或暂停浮窗，不能保证后台刷新。请勿使用敏感画面。 ").font(.caption)
            if showNativePiP {
              RegionLivePiPControls(input: input).id(input.root)
            } else {
              Button("启用新版字幕浮窗实验") { showNativePiP = true }
                .disabled(phase != .active || !input.allowed())
            }
          }
        }
        Button("停止采集", role: .destructive) { model.stop() }.disabled(!model.busy)
      }
      .navigationTitle("iOS 27 原生采集诊断")
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() }.disabled(model.busy) } }
    }
    .interactiveDismissDisabled(model.busy)
    .onChange(of: phase) { _, value in
      if value == .background { model.sceneBackgrounded() }
      if value == .background { cloudPending = nil; cloudConfirmation = false }
    }
    .onChange(of: model.busy) { _, busy in if !busy { enableBackground = false; pendingBackground = false; showNativePiP = false } }
    .onChange(of: translationPair) { _, _ in model.stop(); enableTranslation = false; enableContinuous = false }
    .onChange(of: cloudPair) { _, _ in model.stop(); cloudPending = nil; cloudConfirmation = false }
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in model.stop() }
    .onDisappear { cloudPending = nil; cloudConfirmation = false; model.stop() }
    .task { while !Task.isCancelled { if !model.polling { model.refreshCount() }; do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return } } }
  }
}
#endif
