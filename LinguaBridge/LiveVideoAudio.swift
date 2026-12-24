import AVFoundation
import AVKit
import Combine
import CoreImage
import CryptoKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Shared media page controls (audio/video translation page)

// Explicit extension types: ogg/opus/mkv/webm have no registered system
// UTType, so [.audio, .movie, .data] left them greyed out in the picker.
// A dynamic type per extension (conforming to .audio/.movie) makes every
// listed format selectable; native decodability is still validated after
// import, exactly as before.
enum MediaFileTypes {
  // .item makes every file selectable in the system picker. Narrower
  // type lists (even with .data) greyed real videos out on device;
  // the existing import validation still rejects a wrong kind with a
  // clear message after selection.
  static var audio: [UTType] { [.item, .data, .audio, .content] }
  static var video: [UTType] { [.item, .data, .movie, .content] }
  // Cancelling the picker is not an import failure.
  static func isUserCancellation(_ error: Error) -> Bool {
    (error as NSError).code == NSUserCancelledError
  }
}

// Present the system document picker directly through UIKit. SwiftUI's
// fileImporter silently failed to present (or greyed files out) on the
// media and file-translation pages after mode/page switches; presenting
// from the top view controller is deterministic. asCopy stays false so
// the picked URL keeps its security-scoped grant for the existing
// startAccessingSecurityScopedResource handling.
@MainActor enum DocumentPickerPresenter {
  private final class Coordinator: NSObject, UIDocumentPickerDelegate {
    var onPick: (URL) -> Void
    init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
      if let url = urls.first { onPick(url) }
      DocumentPickerPresenter.coordinator = nil
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
      DocumentPickerPresenter.coordinator = nil
    }
  }
  private static var coordinator: Coordinator?
  static func present(types: [UTType], onPick: @escaping (URL) -> Void) {
    // asCopy: the system copies the picked file into our container
    // (downloading iCloud files first). asCopy:false handed back a
    // security-scoped URL that could silently fail to read after
    // re-signing / for cloud files, which looked like "cannot select".
    // No permission is needed for the document picker itself.
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
    picker.allowsMultipleSelection = false
    picker.shouldShowFileExtensions = true
    let coordinator = Coordinator(onPick: onPick)
    self.coordinator = coordinator
    picker.delegate = coordinator
    // Present on the next run loop and retry while a menu/dialog/sheet
    // is still dismissing: presenting in the same run loop as a
    // confirmationDialog dismissal silently does nothing on device.
    present(picker, attempt: 0)
  }
  private static func present(_ picker: UIDocumentPickerViewController, attempt: Int) {
    DispatchQueue.main.asyncAfter(deadline: .now() + (attempt == 0 ? 0.05 : 0.35)) {
      guard let scene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive })
        ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
        var top = scene.windows.first(where: { $0.isKeyWindow && !$0.isHidden })?.rootViewController
          ?? scene.windows.first(where: { !$0.isHidden })?.rootViewController
      else { if attempt < 6 { present(picker, attempt: attempt + 1) } else { coordinator = nil }; return }
      while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
      if top.isBeingDismissed || top.isBeingPresented
        || top.presentedViewController?.isBeingDismissed == true {
        if attempt < 6 { present(picker, attempt: attempt + 1) } else { coordinator = nil }
        return
      }
      top.present(picker, animated: true)
    }
  }
}

// Recognition-engine picker for the media page. There is deliberately no
// "跟随全局/自动" entry: the unselected state shows 请选择 and cannot start
// a job (the legacy empty selection, which resolved to the global engine,
// is displayed as 请选择 and treated as unselected).
@MainActor struct MediaEnginePicker: View {
  static let unselectedID = "media-engine-unselected"
  // One engine choice for the whole 音视频 page (audio, video and the
  // live-playback sheet share it), so switching kind never flips the
  // picker between 请选择 and a previously chosen engine.
  static let sharedKey = "mediaEngineSharedV1"
  static var migratedSelection: String {
    let defaults = UserDefaults.standard
    for key in ["videoEngineV110", "audioEngineV110",
                "liveVideoAudioEngineV110", "liveStandaloneAudioEngineV110"] {
      if let value = defaults.string(forKey: key), !isUnselected(value) { return value }
    }
    return unselectedID
  }
  let providers: [Provider]
  @Binding var selection: String
  static func isUnselected(_ selection: String) -> Bool {
    selection.isEmpty || selection == unselectedID
  }
  var body: some View {
    let selectionBinding = $selection
    Picker("识别引擎", selection: Binding(
      get: {
        if Self.isUnselected(selection) { return Self.unselectedID }
        // A stored copy of the free engine (selected by provider ID
        // elsewhere) is the same choice as the fixed free item below.
        if selection == FeatureTranslationEngine.appleFoundationModelsID
            || providers.contains(where: { $0.isAppleFoundationModels && $0.id.uuidString == selection }) {
          return FeatureTranslationEngine.appleFoundationModelsID
        }
        return selection
      },
      set: { selectionBinding.wrappedValue = $0 })) {
      Text("请选择").tag(Self.unselectedID)
      Text("Apple 离线翻译").tag(FeatureTranslationEngine.appleID)
      Text("苹果AI（免费·端侧）").tag(FeatureTranslationEngine.appleFoundationModelsID)
      ForEach(providers.filter { !$0.isAppleFoundationModels }) {
        Text("\($0.name) · \($0.model)").tag($0.id.uuidString)
      }
      if !Self.isUnselected(selection), selection != FeatureTranslationEngine.appleID,
         selection != FeatureTranslationEngine.appleFoundationModelsID,
         !providers.contains(where: { $0.id.uuidString == selection }) {
        Text("已选引擎不可用，请重新选择").tag(selection)
      }
    }
  }
}

// Where the current sentence sits on the video page: overlaid on the
// picture or in a box below it. Tapping the toggle switches; the choice
// is shared by the live and batch players.
enum MediaCaptionPlacement: String, CaseIterable {
  case overlay, below
  static let storageKey = "mediaCaptionPlacementV1"
  var label: String { self == .overlay ? "字幕叠在视频上" : "字幕在视频下方" }
  var toggled: Self { self == .overlay ? .below : .overlay }
}

// Subtitle save format (default SRT), chosen in 音视频设置 and shared
// by the audio and video flows.
enum MediaSubtitleFormatSetting {
  static let storageKey = "mediaSubtitleFormatV1"
}

@MainActor struct MediaSubtitleFormatPicker: View {
  @Binding var format: MediaSubtitleFormat
  var body: some View {
    Picker("字幕保存格式", selection: $format) {
      ForEach(MediaSubtitleFormat.allCases) { Text($0.label).tag($0) }
    }.pickerStyle(.segmented)
  }
}

// 音视频设置 (sheet): everything that used to clutter the media pages --
// subtitle format (SRT etc.), subtitle language, recognition precision,
// on-device speech and caption display. Reached from the gear button in
// the bottom row of the 音视频 page; deliberately not in global 设置.
@MainActor struct MediaSettingsView: View {
  @Binding var format: MediaSubtitleFormat
  @Binding var language: MediaSubtitleLanguage
  var recognitionMode: Binding<MediaRecognitionMode>?
  var onDevice: Binding<Bool>?
  @Environment(\.dismiss) private var dismiss
  @AppStorage(MediaCaptionPlacement.storageKey) private var captionPlacement = MediaCaptionPlacement.overlay
  var body: some View {
    NavigationStack {
      Form {
        Section("字幕") {
          MediaSubtitleFormatPicker(format: $format)
          Picker("字幕语言", selection: $language) {
            ForEach(MediaSubtitleLanguage.allCases) { Text($0.label).tag($0) }
          }
        }
        if recognitionMode != nil || onDevice != nil {
          Section("识别") {
            if let recognitionMode {
              Picker("识别精度", selection: recognitionMode) {
                ForEach(MediaRecognitionMode.allCases) { Text($0.label).tag($0) }
              }
            }
            if let onDevice {
              Toggle("仅设备端语音识别", isOn: onDevice)
            }
          }
        }
        Section("字幕显示") {
          Picker("字幕位置", selection: $captionPlacement) {
            Text("叠在视频上").tag(MediaCaptionPlacement.overlay)
            Text("在视频下方").tag(MediaCaptionPlacement.below)
          }.pickerStyle(.segmented)
          MediaCaptionStyleControls()
        }
      }.navigationTitle("音视频设置").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
    }
  }
}

// Landscape is requested from the window scene; if a scene cannot
// rotate, the fullscreen player rotates its content as a fallback
// (see MediaFullscreenPlayerView).
@MainActor enum MediaOrientationRequest {
  static func landscape() { request(.landscape) }
  static func portrait() { request(.portrait) }
  private static func request(_ orientations: UIInterfaceOrientationMask) {
    for scene in UIApplication.shared.connectedScenes {
      guard let windowScene = scene as? UIWindowScene else { continue }
      windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations)) { _ in }
    }
  }
}

// Foreground local-file playback; does not record the microphone or other apps.
// Immutable; the security-scope grant is safe to hold/release from any queue.
private final class LiveVideoAccess: @unchecked Sendable {
  let url: URL
  private let scoped: Bool
  init(_ url: URL) { self.url = url; scoped = url.startAccessingSecurityScopedResource() }
  deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
}

// Only constructed and consumed on the main actor. Keeps the file scope alive
// even if the caller stops waiting for the native metadata operation.
@MainActor private final class LiveVideoOpenedAsset {
  let access: LiveVideoAccess
  let asset: AVURLAsset
  let durationMS: Int
  init(access: LiveVideoAccess, asset: AVURLAsset, durationMS: Int) {
    self.access = access; self.asset = asset; self.durationMS = durationMS
  }
}

@MainActor private final class LiveVideoAudioJob: ObservableObject {
  @Published private(set) var player: AVPlayer?
  @Published private(set) var durationMS = 0
  @Published private(set) var positionMS = 0
  @Published private(set) var fileName = ""
  @Published private(set) var caption: MediaSubtitleCue?
  @Published private(set) var running = false {
    didSet { if running { seekState.startRunning() } }
  }
  @Published private(set) var opening = false {
    didSet { seekState.setOpening(opening) }
  }
  @Published private(set) var draining = false
  @Published private(set) var status: String
  let kind: LiveMediaKind
  init(kind: LiveMediaKind) { self.kind = kind; status = "请选择\(kind.label)文件" }
  @Published private(set) var error = ""
  @Published private(set) var canPlayWithoutCaption = false
  @Published private(set) var transcript = LiveAudioTranscript()
  @Published private(set) var transcriptDirty = false
  private var transcriptID = UUID()
  private(set) var transcriptRevision = UUID()
  private var transcriptIndex = 0
  private var transcriptPlan: Plan?
  let apple = AppleFeatureTranslator()
  private var access: LiveVideoAccess?
  private var asset: AVURLAsset?
  private var work: Task<Void, Never>?
  private var ticker: Task<Void, Never>?
  private var generation = UUID()
  private var visibleWindow: LiveVideoWindow?
  private var visibleCues: [MediaSubtitleCue] = []
  // Read-only snapshot for PiP/fullscreen caption lookup via cueAt.
  var currentWindowCues: [MediaSubtitleCue] { visibleCues }
  private var requestedPosition: Int?
  private var sessionCache = LiveVideoSessionCache<LiveMediaCacheScope>()
  private var resumeContext = LiveVideoResumeContext<LiveMediaCacheScope>()
  private var activeScope: LiveMediaCacheScope?
  // Seek-while-running and interruption resume restart through the exact
  // parameters of the last explicit start; nothing restarts on its own.
  private struct StartRequest {
    let source: Language; let target: Language; let engine: FeatureTranslationEngine
    let localSpeech: Bool; let cloudConsent: Bool; let custom: String
    let currentEngine: @MainActor () -> FeatureTranslationEngine?
  }
  private var lastStart: StartRequest?
  // Seek/drain decisions run through MediaSeekState (single pending-target
  // source); this job executes the returned actions on the real worker.
  private var seekState = MediaSeekState()
  private var pendingSeekMS: Int? { seekState.pendingSeekMS }
  private var wasRunningBeforeInterruption = false
  @Published private(set) var identifyingLanguage = false
  @Published private(set) var autoLanguageID: String?
  @Published private(set) var languageIDNote = ""
  private var languageIDGeneration = UUID()
  private var languageIDTask: Task<Void, Never>?
  private struct Plan {
    let source: Language; let target: Language; let engine: FeatureTranslationEngine
    let key: String; let localSpeech: Bool; let custom: String
    let preferences: TranslationPreferences.Snapshot
    let authorized: @MainActor @Sendable () -> Bool
  }
  private func time(_ ms: Int) -> CMTime { CMTime(value: Int64(ms), timescale: 1000) }
  private func check(_ id: UUID) throws {
    try Task.checkCancellation()
    guard generation == id else { throw CancellationError() }
  }
  private func clock() -> Int {
    guard let player, let item = player.currentItem,
      let observed = MediaPlaybackClock.confirmedPosition(seconds: player.currentTime().seconds,
        ready: item.status == .readyToPlay, durationMS: durationMS) else { return positionMS }
    return observed
  }
  private func playbackPosition(_ window: LiveVideoWindow) -> Int {
    guard let player, let item = player.currentItem, item.status == .readyToPlay else { return positionMS }
    let end = item.forwardPlaybackEndTime, now = player.currentTime()
    let reached = item.status == .readyToPlay && end.isNumeric && now.isNumeric && CMTimeCompare(now, end) >= 0
    guard let observed = MediaPlaybackClock.confirmedPosition(seconds: now.seconds, ready: item.status == .readyToPlay, durationMS: durationMS) else { return positionMS }
    return window.resumePosition(observed: observed, reachedNativeEnd: reached)
  }
  private func rememberContext(at position: Int) {
    guard let activeScope, visibleWindow != nil else { return }
    resumeContext.remember(scope: activeScope, position: position, cues: visibleCues)
  }
  func report(_ message: String) { error = message }
  func invalidateConfiguration() {
    if running { stop() }
    sessionCache.reset(); resumeContext.clear(); canPlayWithoutCaption = false
  }
  func open(_ url: URL) {
    // A new selection always wins: close() cancels and clears the old
    // job (running, opening or draining) before the new file opens.
    close(); opening = true; status = "正在检查\(kind.label)和音轨"; error = ""
    let retained = LiveVideoAccess(url)
    access = retained
    let id = generation, selectedKind = kind
    work = Task {
      defer { if generation == id { opening = false; work = nil } }
      do {
        try check(id)
        // If the abandoned file's metadata read is still retiring, wait
        // for its admission slot instead of failing the new selection.
        let admissionDeadline = ContinuousClock.now.advanced(by: .seconds(180))
        var opened: LiveVideoOpenedAsset?
        while opened == nil {
          do {
            opened = try await NativeProviderWait.playbackMetadata.run(timeout: .seconds(120)) {
              defer { withExtendedLifetime(retained) {} }
              let asset = AVURLAsset(url: retained.url)
              let seconds = try await asset.load(.duration).seconds
              try Task.checkCancellation()
              let playable = try await asset.load(.isPlayable)
              let audio = try await asset.loadTracks(withMediaType: .audio)
              let video = try await asset.loadTracks(withMediaType: .video)
              try Task.checkCancellation()
              guard playable, let total = LiveVideoWindow.duration(seconds), !audio.isEmpty,
                    let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A), exporter.supportedFileTypes.contains(.m4a) else {
                throw AppError(message: "原生播放器无法读取该文件或转换其音轨；请选择兼容的本地文件")
              }
              guard selectedKind.accepts(audioTracks: audio.count, videoTracks: video.count) else {
                throw AppError(message: "请选择单音轨\(selectedKind.label)文件；音频和视频翻译入口独立")
              }
              return LiveVideoOpenedAsset(access: retained, asset: asset, durationMS: total)
            }
          } catch {
            guard generation == id, !Task.isCancelled,
                  ContinuousClock.now < admissionDeadline,
                  (error as? AppError)?.message.contains("仍在读取") == true else { throw error }
            try await Task.sleep(for: .seconds(2))
            try check(id)
          }
        }
        guard let opened else { throw CancellationError() }
        try check(id)
        self.access = opened.access; self.asset = opened.asset; durationMS = opened.durationMS; fileName = opened.access.url.lastPathComponent
        let player = AVPlayer(playerItem: AVPlayerItem(asset: opened.asset)); player.allowsExternalPlayback = false
        self.player = player; positionMS = 0; status = "可播放；开始后先准备首段字幕"
      } catch {
        if generation == id && !Task.isCancelled {
          self.error = error.localizedDescription; status = "打开失败"; access = nil; asset = nil
        }
      }
    }
  }
  private func collectTranscript(through ms: Int) {
    guard let plan = transcriptPlan, !transcript.full else { return }
    while transcriptIndex < visibleCues.count, visibleCues[transcriptIndex].endMS <= ms {
      let cue = visibleCues[transcriptIndex]; transcriptIndex += 1
      let oldCount = transcript.records.count, wasFull = transcript.full
      transcript.append(cue, playedThrough: ms, source: plan.source.name, target: plan.target.name, engine: plan.engine.displayName)
      if transcript.records.count != oldCount || transcript.full != wasFull { transcriptDirty = true; transcriptRevision = UUID() }
      if transcript.full { break }
    }
  }
  func clearTranscript() {
    transcript = LiveAudioTranscript(); transcriptDirty = false; transcriptID = UUID(); transcriptRevision = UUID()
  }
  func markTranscriptSaved(revision: UUID) { if transcriptRevision == revision { transcriptDirty = false } }
  func transcriptEntry() -> Entry? {
    guard !transcript.isEmpty else { return nil }
    let original = transcript.text(language: .original), translated = transcript.text(language: .translation)
    let textBytes = original.utf8.count + translated.utf8.count
    guard textBytes <= 256_000 else { return nil }
    let first = transcript.records[0]
    let sameLanguages = transcript.records.allSatisfy { $0.source == first.source && $0.target == first.target }
    let historyCues = transcript.records.map {
      HistoryCue(startMS: $0.startMS, endMS: $0.endMS, original: $0.original, translated: $0.translated)
    }
    let cueBytes = historyCues.reduce(0) { $0 + $1.original.utf8.count + $1.translated.utf8.count }
    // Playback order is preserved, including replay alternatives; see mediaEntry.
    return HistoryTools.mediaEntry(
      id: transcriptID, original: original, translated: translated,
      from: sameLanguages ? first.source : "多语言", to: sameLanguages ? first.target : "多语言",
      model: kind.transcriptModel, isVideo: kind == .video,
      cues: textBytes + cueBytes <= 512_000 ? historyCues : [])
  }
  func stop() {
    if running && requestedPosition == nil {
      player?.pause(); positionMS = visibleWindow.map { playbackPosition($0) } ?? clock()
      collectTranscript(through: positionMS); rememberContext(at: positionMS)
    }
    // A canceled HTTP request can still be unwinding. Do not start a second
    // playback worker until the previous one actually returns.
    let retiring = work
    seekState.setWorkerRetiring(retiring != nil); seekState.stop()
    generation = UUID(); sessionCache.endRun(); work?.cancel(); work = nil; ticker?.cancel(); ticker = nil
    if let retiring {
      draining = true
      Task { [weak self] in
        await retiring.value
        guard let self else { return }
        self.draining = false
        // A seek or interruption resume queued during the drain restarts
        // only now, after the retired worker has fully exited.
        if case .restart(let target) = self.seekState.drainCompleted() {
          self.requestedPosition = target; self.positionMS = target; self.caption = nil
          self.restartLastStart()
        }
      }
    }
    player?.pause(); player?.currentItem?.cancelPendingSeeks(); apple.cancel()
    running = false; opening = false; canPlayWithoutCaption = false; caption = nil; visibleCues = []; visibleWindow = nil
    transcriptPlan = nil; transcriptIndex = 0; activeScope = nil
    status = "已暂停；可继续或跳转"
  }
  func mediaServicesReset() {
    guard running || opening || player != nil else { return }
    // Use the last published checkpoint rather than a potentially invalid native clock.
    let checkpoint = requestedPosition ?? positionMS
    if running { collectTranscript(through: checkpoint); rememberContext(at: checkpoint) }
    requestedPosition = checkpoint
    stop()
    player?.replaceCurrentItem(with: nil); player = nil
    if let asset {
      let replacement = AVPlayer(playerItem: AVPlayerItem(asset: asset))
      replacement.allowsExternalPlayback = false; player = replacement
      positionMS = checkpoint
      status = "系统音频服务已重置；已保留播放位置，请手动继续"
    } else {
      status = "系统音频服务已重置，请重新选择文件"
    }
  }
  func close() {
    languageIDGeneration = UUID(); languageIDTask?.cancel(); languageIDTask = nil
    identifyingLanguage = false; autoLanguageID = nil; languageIDNote = ""; lastStart = nil; seekState.close(); wasRunningBeforeInterruption = false
    stop(); sessionCache.reset(); resumeContext.clear(); player?.replaceCurrentItem(with: nil); player = nil; asset = nil; access = nil
    clearTranscript(); durationMS = 0; positionMS = 0; fileName = ""; requestedPosition = nil; error = ""; status = "请选择\(kind.label)文件"
  }
  func setPosition(_ ms: Int) {
    guard !running, !opening, !draining, durationMS > 0 else { return }
    resumeContext.clear(); positionMS = min(max(0, ms), durationMS); requestedPosition = positionMS; caption = nil; canPlayWithoutCaption = false
    seekState.setPosition(positionMS)
    status = "已选择新位置；继续后重新准备字幕"
  }
  private func restartLastStart() {
    guard let lastStart, !running, !opening, !draining else { return }
    start(source: lastStart.source, target: lastStart.target, engine: lastStart.engine,
          localSpeech: lastStart.localSpeech, cloudConsent: lastStart.cloudConsent,
          custom: lastStart.custom, currentEngine: lastStart.currentEngine)
  }
  // Dragging during playback: cancel the in-flight window preparation,
  // re-prepare at the new position, and resync the caption immediately.
  func seek(toMS ms: Int) {
    guard durationMS > 0, !opening else { return }
    let wasDraining = draining
    let action = seekState.seek(toMS: ms, durationMS: durationMS)
    resumeContext.clear(); caption = nil; canPlayWithoutCaption = false
    switch action {
    case .ignored, .none:
      return
    case .positionSet(let target):
      setPosition(target)
    case .queued(let target):
      requestedPosition = target; positionMS = target
      status = "正在跳转并重新准备字幕"
      // Queued from the running state: retire the worker now; the drain
      // completion consumes the target exactly once. If no worker was
      // actually retiring, consume immediately instead of stranding it.
      if !wasDraining {
        stop()
        if !draining, case .restart(let consumed) = seekState.drainCompleted() {
          requestedPosition = consumed; positionMS = consumed; restartLastStart()
        }
      }
    case .restart(let target):
      status = "正在跳转并重新准备字幕"
      stop()
      requestedPosition = target; positionMS = target
      if draining {
        // A worker was retiring after all: re-queue so the drain
        // completion performs the restart.
        _ = seekState.seek(toMS: target, durationMS: durationMS)
      } else {
        restartLastStart()
      }
    }
  }
  func handleInterruptionBegan() {
    // A scene-phase pause may have raced ahead of this notification; keep
    // its record instead of overwriting it with the already-paused state.
    if running { wasRunningBeforeInterruption = true; stop() }
    report("系统音频中断，已暂停")
  }
  // Scene deactivation pauses playback; remember whether it was running so
  // a following interruption-ended can still resume it.
  func noteScenePause() {
    if running { wasRunningBeforeInterruption = true }
  }
  func pauseByUser() {
    wasRunningBeforeInterruption = false
    stop()
  }
  func handleInterruptionEnded(shouldResume: Bool) {
    let action = MediaSubtitle.interruptionAction(wasPlaying: wasRunningBeforeInterruption, shouldResume: shouldResume)
    wasRunningBeforeInterruption = false
    guard action == .resume else {
      if error.isEmpty { status = "已暂停；可继续或跳转" }
      return
    }
    error = ""
    // A seek target queued during the drain wins over the position at
    // interruption time; resumeAfterInterruption preserves it.
    if case .restart(let target) = seekState.resumeAfterInterruption(currentPositionMS: positionMS) {
      requestedPosition = target; positionMS = target; restartLastStart()
    }
  }
  func handleRouteChange(oldDeviceUnavailable: Bool) {
    if MediaSubtitle.routeChangeAction(oldDeviceUnavailable: oldDeviceUnavailable, isPlaying: running) == .pause {
      stop(); report("音频输出设备已断开，已暂停；请手动继续")
    }
  }
  // Run once per opened file; the view applies the result only when the
  // user has not chosen a source language manually meanwhile.
  func identifyLanguage(preferred: [String], onDevice: Bool) {
    guard let asset, durationMS > 0, !running, !opening, !identifyingLanguage, autoLanguageID == nil else { return }
    let id = languageIDGeneration
    let total = durationMS
    identifyingLanguage = true; languageIDNote = ""
    languageIDTask = Task { [weak self] in
      let outcome = await MediaLanguageIdentifier.identify(asset: asset, durationMS: total, preferred: preferred, onDevice: onDevice)
      guard let self, self.languageIDGeneration == id, !Task.isCancelled else { return }
      self.identifyingLanguage = false; self.languageIDTask = nil
      self.autoLanguageID = outcome.localeID; self.languageIDNote = outcome.note
    }
  }
  // Starting playback preempts identification so it never blocks the gate.
  func cancelLanguageIdentification() {
    guard identifyingLanguage else { return }
    languageIDGeneration = UUID(); languageIDTask?.cancel(); languageIDTask = nil
    identifyingLanguage = false
    if autoLanguageID == nil { languageIDNote = "已开始播放，未自动识别源语言" }
  }
  func start(source: Language, target: Language, engine: FeatureTranslationEngine, localSpeech: Bool, cloudConsent: Bool, custom: String, skipFirst: Bool = false,
             currentEngine: @escaping @MainActor () -> FeatureTranslationEngine?) {
    guard !running, !opening, !draining, let player, let asset, let access else { return }
    cancelLanguageIdentification()
    guard source.id != target.id else { error = "原始语音和翻译语言不能相同"; return }
    guard !skipFirst || canPlayWithoutCaption else { error = "当前片段的跳过授权已失效，请重新尝试"; return }
    var key = ""
    if case .cloud(let provider) = engine {
      // The free on-device engine sends nothing out, so it needs no
      // cloud consent; real cloud providers still do.
      guard cloudConsent || provider.isAppleFoundationModels else { error = "请先确认允许发送识别文字至所选服务商"; return }
      guard let available = KeyStore.availableKey(provider), TranslationAPI.canAuthenticate(provider, key: available), provider.textModelIssue == nil, !provider.model.isEmpty else { error = "请先配置可用的文字翻译服务商及密钥"; return }
      key = available
    }
    let preferences = TranslationPreferences.Snapshot()
    let boundedCustom = String(custom.prefix(2000))
    let frozenKey = key
    let authorized: @MainActor @Sendable () -> Bool = {
      let current = currentEngine()
      let currentKey: String?
      if case .cloud(let provider)? = current { currentKey = KeyStore.availableKey(provider) }
      else { currentKey = nil }
      return MediaTranslationAuthorization.matches(engine: engine, key: frozenKey, current: current, currentKey: currentKey)
    }
    let effectiveLocalSpeech = engine.requiresOnDeviceSpeech(preference: localSpeech)
    let plan = Plan(source: source, target: target, engine: engine, key: frozenKey, localSpeech: effectiveLocalSpeech, custom: boundedCustom, preferences: preferences, authorized: authorized)
    guard authorized() else { error = "翻译服务商或密钥已变化，请重新授权"; return }
    let scope = LiveMediaCacheScope(sourceID: source.id, targetID: target.id, engine: engine,
      credentialDigest: Data(CryptoKit.SHA256.hash(data: Data(key.utf8))), localSpeech: effectiveLocalSpeech,
      custom: boundedCustom, preferences: preferences)
    guard let owner = MediaWorkerGate.shared.acquire() else { error = "其他音视频任务仍在处理或清理，请稍后重试"; return }
    // A failed native item cannot be reused by an ordinary retry. Rebuild only
    // after explicit Start and authorization, never automatically send requests.
    if player.currentItem == nil || player.currentItem?.status == .failed {
      player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
    }
    guard let item = player.currentItem else { MediaWorkerGate.shared.release(owner); return }
    let cacheRun = sessionCache.begin(scope); activeScope = scope
    let selected = requestedPosition ?? positionMS
    let start = selected == durationMS ? 0 : selected
    if selected == durationMS { resumeContext.clear() }
    let resumeCue = resumeContext.previous(scope: scope, position: start)
    let skip = skipFirst && canPlayWithoutCaption
    canPlayWithoutCaption = false
    lastStart = StartRequest(source: source, target: target, engine: engine, localSpeech: localSpeech,
                             cloudConsent: cloudConsent, custom: custom, currentEngine: currentEngine)
    wasRunningBeforeInterruption = false
    let id = UUID(); generation = id; running = true; error = ""; status = "正在准备语音识别和翻译"
    requestedPosition = start; positionMS = start
    ticker = Task {
      while generation == id && !Task.isCancelled {
        if player.currentItem !== item || item.status == .failed {
          // Do not sample a failed or replaced player's clock as evidence of playback.
          if requestedPosition == nil { rememberContext(at: positionMS) }
          requestedPosition = requestedPosition ?? positionMS
          stop(); error = "媒体播放失败或播放项目已改变，请重试"; return
        }
        if requestedPosition == nil {
          let ms = visibleWindow.map { playbackPosition($0) } ?? clock(); positionMS = ms; collectTranscript(through: ms)
          let nativeMS = MediaPlaybackClock.displayMS(seconds: player.currentTime().seconds,
            ready: player.currentItem === item && item.status == .readyToPlay, durationMS: durationMS)
          // Binary-search resync: the caption always reflects the current
          // playback millisecond, including right after a seek.
          let next = nativeMS.flatMap { atMS -> MediaSubtitleCue? in
            guard let window = visibleWindow, atMS >= window.startMS, atMS < window.endMS else { return nil }
            return MediaSubtitle.cueAt(in: visibleCues, atMS: atMS)
          }
          if caption != next { caption = next }
        }
        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
      }
    }
    work = Task {
      defer { MediaWorkerGate.shared.release(owner) }
      defer {
        withExtendedLifetime(access) {}
        if generation == id {
          sessionCache.endRun(); player.pause(); ticker?.cancel(); ticker = nil; work = nil; running = false
          caption = nil; visibleWindow = nil; visibleCues = []; transcriptPlan = nil; transcriptIndex = 0; activeScope = nil; apple.cancel()
        }
      }
      do {
        if case .apple = plan.engine { try await apple.requireInstalled(from: source.id, to: target.id) }
        try check(id); try await MediaFileSpeech.authorize(); try check(id)
        // An explicitly skipped excerpt does not need a recognizer; later
        // excerpts still validate recognition capability before processing.
        if !skip { _ = try MediaFileSpeech.checkAvailability(locale: plan.source.id, onDevice: plan.localSpeech) }
        try verifyAuthorization(plan)
        var cursor = start
        var previousCue = resumeCue
        while let window = LiveVideoWindow.next(at: cursor, total: durationMS) {
          try check(id); try verifyAuthorization(plan)
          status = "正在准备 \(LiveVideoWindow.clock(window.startMS)) – \(LiveVideoWindow.clock(window.endMS)) 的字幕"
          // While the previous window plays, prepare exactly one following window.
          let next: [MediaSubtitleCue]
          let uncaptioned = skip && cursor == start
          do {
            if uncaptioned { next = [] }
            else { next = try await prepare(asset: asset, window: window, plan: plan, id: id, previous: previousCue, cacheRun: cacheRun, owner: owner) }
          } catch {
            try check(id)
            // Let the already translated window finish; the next window is
            // never played without consent or silently jumped over.
            if let previous = visibleWindow {
              try await waitForEnd(previous, item: item, id: id)
              rememberContext(at: previous.endMS)
            }
            try check(id)
            requestedPosition = window.startMS; positionMS = window.startMS
            canPlayWithoutCaption = true
            throw error
          }
          try check(id)
          if let previous = visibleWindow {
            try await waitForEnd(previous, item: item, id: id)
            rememberContext(at: previous.endMS)
          }
          try check(id); try verifyAuthorization(plan); player.pause()
          let adjacent = visibleWindow?.endMS == window.startMS && CMTimeCompare(player.currentTime(), time(window.startMS)) == 0
          // Freeze the intended resume point until the seek completes. A stop
          // during asynchronous transition must not sample a stale player clock.
          requestedPosition = window.startMS; positionMS = window.startMS
          caption = nil; visibleWindow = nil; visibleCues = []; transcriptPlan = nil; transcriptIndex = 0
          let assetDuration = try await asset.load(.duration)
          try check(id)
          item.forwardPlaybackEndTime = CMTimeMinimum(time(window.endMS), assetDuration)
          if !adjacent {
            let seeked = await player.seek(to: time(window.startMS), toleranceBefore: .zero, toleranceAfter: .zero)
            try check(id); guard seeked else { throw AppError(message: "播放跳转未完成，请重试") }
          }
          try verifyAuthorization(plan)
          requestedPosition = nil; positionMS = window.startMS; visibleWindow = window; visibleCues = next
          transcriptPlan = plan; transcriptIndex = 0
          caption = MediaPlaybackClock.displayMS(seconds: player.currentTime().seconds,
            ready: player.currentItem === item && item.status == .readyToPlay, durationMS: durationMS)
            .flatMap { atMS -> MediaSubtitleCue? in
              guard atMS >= window.startMS, atMS < window.endMS else { return nil }
              return MediaSubtitle.cueAt(in: next, atMS: atMS)
            }
          player.play(); status = uncaptioned ? "已授权此段无字幕播放" : next.isEmpty ? "已确认静音；继续播放" : "播放并预处理下一段字幕"
          previousCue = next.last
          cursor = window.endMS
        }
        if let previous = visibleWindow { try await waitForEnd(previous, item: item, id: id) }
        try check(id); resumeContext.clear(); requestedPosition = nil; positionMS = durationMS; status = "播放结束"
      } catch {
        if generation == id && !Task.isCancelled {
          if requestedPosition == nil {
            if player.currentItem === item && item.status == .readyToPlay {
              positionMS = visibleWindow.map { playbackPosition($0) } ?? clock()
              collectTranscript(through: positionMS)
            }
            rememberContext(at: positionMS)
            requestedPosition = positionMS
          }
          self.error = error.localizedDescription; status = "已暂停；可重试或手动选择其他位置"
        }
      }
    }
  }
  private func waitForEnd(_ window: LiveVideoWindow, item: AVPlayerItem, id: UUID) async throws {
    var watchdog = LiveVideoProgressWatchdog(position: clock(), uptime: ProcessInfo.processInfo.systemUptime)
    while playbackPosition(window) < window.endMS {
      try check(id)
      if player?.currentItem !== item || item.status == .failed { throw AppError(message: "媒体播放失败") }
      let now = clock()
      guard watchdog.observe(position: now, uptime: ProcessInfo.processInfo.systemUptime) else { throw AppError(message: "播放器长时间无进展，请重试") }
      try await Task.sleep(for: .milliseconds(100))
    }
    try check(id)
    guard player?.currentItem === item, item.status == .readyToPlay else { throw AppError(message: "媒体播放失败") }
    player?.pause(); collectTranscript(through: window.endMS)
  }
  private func verifyAuthorization(_ plan: Plan) throws {
    guard plan.authorized() else { throw AppError(message: "翻译授权或密钥已变化，已停止后续请求。已发送部分可能计费。", recovery: .pause) }
  }
  private func prepare(asset: AVURLAsset, window: LiveVideoWindow, plan: Plan, id: UUID, previous: MediaSubtitleCue?, cacheRun: UUID, owner: UUID) async throws -> [MediaSubtitleCue] {
    try verifyAuthorization(plan)
    let scratch = try MediaRecognitionScratch.make()
    defer { withExtendedLifetime(scratch) {} }
    let url = scratch.url
    guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A), exporter.supportedFileTypes.contains(.m4a) else { throw AppError(message: "无法提取该文件的音轨") }
    let range = window.recognitionRange(total: durationMS)
    let end = CMTimeMinimum(time(range.upperBound), try await asset.load(.duration))
    try check(id); exporter.timeRange = CMTimeRange(start: time(range.lowerBound), end: end)
    try await exporter.export(to: url, as: .m4a); try check(id)
    try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
    let silent: Bool
    do { silent = try await Self.checkSilence(url, expectedSeconds: end.seconds - time(range.lowerBound).seconds) }
    catch { try check(id); silent = false } // Decoder failure is not proof of silence.
    try check(id)
    if silent { return [] }
    try verifyAuthorization(plan)
    let words = try await MediaFileSpeech.recognize(scratch, locale: plan.source.id, onDevice: plan.localSpeech, owner: owner) {
      try check(id); try verifyAuthorization(plan)
    }
    try check(id); try verifyAuthorization(plan)
    let owned = try words.compactMap { word -> MediaFileSpeech.Word? in
      guard let timing = try window.ownedWord(start: word.start, duration: word.duration, extraction: range) else { return nil }
      return .init(text: word.text, start: timing.start, duration: timing.duration, confidence: word.confidence)
    }
    var cues = try MediaFileSpeech.cues(owned, startMS: window.startMS, endMS: window.endMS, locale: plan.source.id).map(\.cue)
    // No silent failure: an empty final recognition needs an explicit user decision.
    guard !cues.isEmpty else { throw AppError(message: "该片段没有识别到文字；可重试或确认无字幕播放") }
    guard cues.count <= 256 else { throw MediaSubtitleError.tooManyCues }
    var budget = MediaPayloadBudget(maxItems: 512, maxBytes: 128_000)
    for cue in cues { try budget.add(cue.original) }
    for i in cues.indices {
      try check(id); try verifyAuthorization(plan)
      let context = LiveVideoTranslationCache.context(previous: i > 0 ? cues[i - 1] : previous, next: cues[i])
      let key: LiveVideoTranslationCache.Key
      switch plan.engine {
      case .apple: key = .init(text: cues[i].original, previousSource: "", previousTranslation: "")
      case .cloud: key = .init(text: cues[i].original, previousSource: context?.original ?? "", previousTranslation: context?.translated ?? "")
      }
      if let cached = sessionCache.get(key, run: cacheRun) { try budget.add(cached); cues[i].translated = cached; continue }
      let text: String
      switch plan.engine {
      case .apple: text = try await apple.translate(cues[i].original, from: plan.source.id, to: plan.target.id)
      case .cloud(let provider):
        text = try await TranslationAPI(provider: provider, key: plan.key).translate(cues[i].original, from: plan.source.english, to: plan.target.english, custom: plan.custom, contextSource: key.previousSource, contextTranslation: key.previousTranslation, preferenceSnapshot: plan.preferences, authorizePart: plan.authorized)
      }
      try check(id); try verifyAuthorization(plan)
      guard text.utf8.count <= 128_000 else { throw MediaSubtitleError.tooManyCues }
      let cleaned = MediaSubtitle.clean(text)
      try budget.add(cleaned); cues[i].translated = cleaned
      guard !cues[i].translated.isEmpty else { throw MediaSubtitleError.incompleteTranslation }
      sessionCache.put(key, cues[i].translated, run: cacheRun)
    }
    try window.validate(cues); return cues
  }
  // Scan only the short exported excerpt, off the UI actor. Fail closed on
  // unsupported PCM, partial decode, NaN, or cancellation.
  private nonisolated static func checkSilence(_ url: URL, expectedSeconds: Double) async throws -> Bool {
    let worker = Task.detached(priority: .utility) { () throws -> Bool in
      let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
      let format = file.processingFormat
      guard format.channelCount > 0, format.channelCount <= 32, format.sampleRate.isFinite, format.sampleRate > 0, format.sampleRate <= 384_000,
            expectedSeconds.isFinite, expectedSeconds > 0, expectedSeconds <= 16,
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else { return false }
      var frames: Int64 = 0, peak: Float = 0
      let totalFrames = file.length
      guard totalFrames > 0 else { return false }
      while file.framePosition < totalFrames {
        try Task.checkCancellation()
        let remaining = totalFrames - file.framePosition
        try file.read(into: buffer, frameCount: AVAudioFrameCount(min(4096, remaining)))
        let count = Int(buffer.frameLength)
        guard count > 0 else { return false }
        guard let channels = buffer.floatChannelData else { return false }
        frames += Int64(count)
        guard Double(frames) / format.sampleRate <= expectedSeconds + 0.100 else { return false }
        for channel in 0..<Int(format.channelCount) {
          for i in 0..<count {
            let sample = abs(channels[channel][i]); guard sample.isFinite else { return false }
            peak = max(peak, sample)
            if peak > 0.000001 { return false }
          }
        }
      }
      guard frames == totalFrames else { return false }
      return LiveVideoWindow.isDigitalSilence(peak: peak, decodedFrames: frames, sampleRate: format.sampleRate, expectedSeconds: expectedSeconds)
    }
    return try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
  }
}

// AVPlayerLayer avoids native scrub/transport controls bypassing the subtitle gate.
// Internal (not private): LiveVideoCanvas is an internal UIViewRepresentable
// used across files, so its UIViewType and witnesses must be internal.
final class LiveVideoSurface: UIView {
  override class var layerClass: AnyClass { AVPlayerLayer.self }
  var videoLayer: AVPlayerLayer? { layer as? AVPlayerLayer }
}
struct LiveVideoCanvas: UIViewRepresentable {
  let player: AVPlayer
  func makeUIView(context: Context) -> LiveVideoSurface {
    let view = LiveVideoSurface(); view.backgroundColor = .black
    view.videoLayer?.videoGravity = .resizeAspect; view.videoLayer?.player = player; return view
  }
  func updateUIView(_ view: LiveVideoSurface, context: Context) { view.videoLayer?.player = player }
  static func dismantleUIView(_ view: LiveVideoSurface, coordinator: ()) { view.videoLayer?.player = nil }
}

// MARK: - Shared caption style UI (P2-B)

extension MediaCaptionStyle {
  // Fresh read for non-view consumers (the PiP rasterizer) so style edits
  // apply without recreating the controller.
  static func stored() -> MediaCaptionStyle {
    let defaults = UserDefaults.standard
    return MediaCaptionStyle(
      position: MediaCaptionPosition(rawValue: defaults.string(forKey: positionKey) ?? "") ?? .bottom,
      fontSize: defaults.object(forKey: fontSizeKey) as? Double ?? standard.fontSize,
      backgroundOpacity: defaults.object(forKey: opacityKey) as? Double ?? standard.backgroundOpacity)
  }
}

// Mutable caption source shared with escaping closures (PiP) so language
// switches apply without rebuilding the controller.
@MainActor final class MediaCaptionTextBox {
  var cues: [MediaSubtitleCue] = []
  var language: MediaSubtitleLanguage = .translation
  func text(atMS ms: Int) -> String? {
    MediaSubtitle.cueAt(in: cues, atMS: ms).map { MediaSubtitle.playbackText($0, language: language) }
  }
}

@MainActor struct MediaCaptionOverlay: View {
  let text: String
  let style: MediaCaptionStyle
  var body: some View {
    VStack {
      if style.position == .bottom { Spacer(minLength: 0) }
      if !text.isEmpty {
        Text(text)
          .font(.system(size: style.fontSize, weight: .semibold))
          .multilineTextAlignment(.center)
          .foregroundStyle(.white)
          .padding(.horizontal, 12).padding(.vertical, 6)
          .background(Color.black.opacity(style.backgroundOpacity), in: RoundedRectangle(cornerRadius: 8))
          .padding(.horizontal, 12)
      }
      if style.position == .top { Spacer(minLength: 0) }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .padding(.vertical, 10)
      .allowsHitTesting(false)
  }
}

@MainActor struct MediaCaptionStyleControls: View {
  @AppStorage(MediaCaptionStyle.positionKey) private var positionRaw = MediaCaptionPosition.bottom.rawValue
  @AppStorage(MediaCaptionStyle.fontSizeKey) private var fontSize = MediaCaptionStyle.standard.fontSize
  @AppStorage(MediaCaptionStyle.opacityKey) private var opacity = MediaCaptionStyle.standard.backgroundOpacity
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("字幕样式").font(.caption).foregroundStyle(.secondary)
      Picker("字幕位置", selection: $positionRaw) {
        ForEach(MediaCaptionPosition.allCases) { Text($0.label).tag($0.rawValue) }
      }.pickerStyle(.segmented)
      Stepper("字号 \(Int(fontSize))", value: $fontSize, in: MediaCaptionStyle.fontSizeRange, step: 1)
      HStack {
        Text("背景透明度").font(.caption)
        Slider(value: $opacity, in: MediaCaptionStyle.opacityRange)
        Text("\(Int(opacity * 100))%").font(.caption.monospacedDigit())
      }
    }
  }
}

// MARK: - Picture in picture with burned-in captions (P2-B)
//
// Video frames are sampled from AVPlayerItemVideoOutput at about 10 fps,
// composited with the current caption (MediaCaptionStyle + cueAt) and fed
// to an AVSampleBufferDisplayLayer backing AVPictureInPictureController.
// Audio-only media renders a plain background with the caption. All layer
// work stays on the main actor.
//
// AVPictureInPictureSampleBufferPlaybackDelegate witnesses are nonisolated
// and may be called off the main actor, so the paused state they report is
// mirrored into this lock-protected snapshot from the main actor.
private final class MediaPiPPausedSnapshot: @unchecked Sendable {
  private let lock = NSLock()
  private var paused = true
  func setPaused(_ value: Bool) { lock.lock(); paused = value; lock.unlock() }
  func isPaused() -> Bool { lock.lock(); defer { lock.unlock() }; return paused }
}

@MainActor final class MediaPiPController: NSObject, AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
  static var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }
  private let player: AVPlayer
  private let durationMS: Int
  private let captionText: @MainActor (Int) -> String?
  private let setPlayingAction: @MainActor (Bool) -> Void
  private let onActiveChange: @MainActor (Bool) -> Void
  private let displayLayer = AVSampleBufferDisplayLayer()
  private let ciContext = CIContext()
  private var controller: AVPictureInPictureController?
  private var videoOutput: AVPlayerItemVideoOutput?
  private var renderTask: Task<Void, Never>?
  private var renderSizeOverride: CGSize?
  private var timebase: CMTimebase?
  private let pausedSnapshot = MediaPiPPausedSnapshot()
  private(set) var isActive = false

  init(player: AVPlayer, durationMS: Int,
       captionText: @escaping @MainActor (Int) -> String?,
       setPlaying: @escaping @MainActor (Bool) -> Void,
       onActiveChange: @escaping @MainActor (Bool) -> Void) {
    self.player = player
    self.durationMS = durationMS
    self.captionText = captionText
    self.setPlayingAction = setPlaying
    self.onActiveChange = onActiveChange
    super.init()
    displayLayer.videoGravity = .resizeAspect
    displayLayer.backgroundColor = UIColor.black.cgColor
    var base: CMTimebase?
    if CMTimebaseCreateWithMasterClock(allocator: kCFAllocatorDefault, masterClock: CMClockGetHostTimeClock(), timebaseOut: &base) == noErr {
      timebase = base
      displayLayer.controlTimebase = base
    }
  }

  func start() {
    guard Self.isSupported, !isActive else { return }
    if let item = player.currentItem {
      let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
      ])
      item.add(output)
      videoOutput = output
    }
    syncTimebase(force: true)
    let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: displayLayer, playbackDelegate: self)
    let controller = AVPictureInPictureController(contentSource: source)
    controller.delegate = self
    controller.canStartPictureInPictureAutomaticallyFromInline = false
    self.controller = controller
    renderFrame()
    // Periodic ~10 fps rendering on the main actor; cancelled on stop.
    renderTask = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(100))
        guard !Task.isCancelled else { return }
        self?.renderFrame()
      }
    }
    controller.startPictureInPicture()
  }

  func stop() {
    controller?.stopPictureInPicture()
    cleanup()
  }

  private func cleanup() {
    renderTask?.cancel(); renderTask = nil
    if let videoOutput, let item = player.currentItem { item.remove(videoOutput) }
    videoOutput = nil
    displayLayer.flushAndRemoveImage()
    controller = nil
    if isActive { isActive = false; onActiveChange(false) }
  }

  private func syncTimebase(force: Bool = false) {
    guard let timebase else { return }
    let mediaTime = player.currentTime()
    guard mediaTime.isNumeric else { return }
    let drift = abs(CMTimeGetSeconds(CMTimebaseGetTime(timebase)) - mediaTime.seconds)
    if force || !drift.isFinite || drift > 0.5 {
      CMTimebaseSetTime(timebase, time: mediaTime)
    }
    let rate = player.rate
    if CMTimebaseGetRate(timebase) != Double(rate) { CMTimebaseSetRate(timebase, rate: Double(rate)) }
  }

  private func renderFrame() {
    syncTimebase()
    pausedSnapshot.setPaused(player.rate == 0)
    let itemTime = videoOutput?.itemTime(forHostTime: CACurrentMediaTime()) ?? player.currentTime()
    var videoImage: CGImage?
    var frameSize = renderSizeOverride ?? CGSize(width: 640, height: 360)
    if let videoOutput, itemTime.isNumeric, videoOutput.hasNewPixelBuffer(forItemTime: itemTime),
       let buffer = videoOutput.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil) {
      let ciImage = CIImage(cvPixelBuffer: buffer)
      videoImage = ciContext.createCGImage(ciImage, from: ciImage.extent)
      frameSize = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
    }
    let maxDimension: CGFloat = 1280
    let scale = min(1, maxDimension / max(frameSize.width, frameSize.height))
    let size = CGSize(width: max(2, (frameSize.width * scale).rounded()), height: max(2, (frameSize.height * scale).rounded()))
    let positionMS = MediaPlaybackClock.displayMS(seconds: itemTime.seconds,
      ready: player.currentItem?.status == .readyToPlay, durationMS: max(1, durationMS)) ?? 0
    let text = captionText(positionMS) ?? ""
    let style = MediaCaptionStyle.stored()
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
      UIColor.black.setFill()
      context.fill(CGRect(origin: .zero, size: size))
      if let videoImage {
        let imageSize = CGSize(width: videoImage.width, height: videoImage.height)
        let fit = min(size.width / imageSize.width, size.height / imageSize.height)
        let rect = CGRect(x: (size.width - imageSize.width * fit) / 2, y: (size.height - imageSize.height * fit) / 2,
                          width: imageSize.width * fit, height: imageSize.height * fit)
        UIImage(cgImage: videoImage).draw(in: rect)
      }
      guard !text.isEmpty else { return }
      let fontSize = MediaPiPLayout.scaledFontSize(renderWidth: Double(size.width), baseFontSize: style.fontSize)
      let font = UIFont.systemFont(ofSize: CGFloat(fontSize), weight: .semibold)
      let paragraph = NSMutableParagraphStyle()
      paragraph.alignment = .center
      paragraph.lineBreakMode = .byWordWrapping
      let attributed = NSAttributedString(string: text, attributes: [
        .font: font, .foregroundColor: UIColor.white, .paragraphStyle: paragraph,
      ])
      let padding = CGFloat(max(6, fontSize * 0.35))
      let probe = MediaPiPLayout.captionRect(renderWidth: Double(size.width), renderHeight: Double(size.height),
                                             position: style.position, textHeight: Double(size.height))
      let measured = attributed.boundingRect(
        with: CGSize(width: max(1, CGFloat(probe.width) - 2 * padding), height: .greatestFiniteMagnitude),
        options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
      let layout = MediaPiPLayout.captionRect(renderWidth: Double(size.width), renderHeight: Double(size.height),
                                              position: style.position, textHeight: Double(ceil(measured.height) + 2 * padding))
      let box = CGRect(x: layout.x, y: layout.y, width: layout.width, height: layout.height)
      UIColor.black.withAlphaComponent(CGFloat(style.backgroundOpacity)).setFill()
      UIBezierPath(roundedRect: box, cornerRadius: padding).fill()
      attributed.draw(with: box.insetBy(dx: padding, dy: padding),
                      options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
    }
    guard let cgImage = image.cgImage, let sample = makeSampleBuffer(cgImage: cgImage, size: size, pts: itemTime.isNumeric ? itemTime : player.currentTime()) else { return }
    if displayLayer.status == .failed { displayLayer.flush() }
    displayLayer.enqueue(sample)
  }

  private func makeSampleBuffer(cgImage: CGImage, size: CGSize, pts: CMTime) -> CMSampleBuffer? {
    var pixelBuffer: CVPixelBuffer?
    let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
    guard CVPixelBufferCreate(kCFAllocatorDefault, Int(size.width), Int(size.height),
                              kCVPixelFormatType_32BGRA, attributes as CFDictionary, &pixelBuffer) == kCVReturnSuccess,
          let pixelBuffer else { return nil }
    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
    guard let base = CVPixelBufferGetBaseAddress(pixelBuffer),
          let context = CGContext(data: base, width: Int(size.width), height: Int(size.height),
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
    context.draw(cgImage, in: CGRect(origin: .zero, size: size))
    var formatDescription: CMVideoFormatDescription?
    guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer,
                                                       formatDescriptionOut: &formatDescription) == noErr,
          let formatDescription else { return nil }
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 10),
                                    presentationTimeStamp: pts.isNumeric ? pts : .zero,
                                    decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer,
                                                   formatDescription: formatDescription, sampleTiming: &timing,
                                                   sampleBufferOut: &sample) == noErr else { return nil }
    return sample
  }

  // AVPictureInPictureSampleBufferPlaybackDelegate. The witnesses are
  // nonisolated; state changes hop to the main actor, and the synchronous
  // paused query reads the lock-protected snapshot.
  nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
    Task { @MainActor [weak self] in
      guard let self else { return }
      setPlayingAction(playing)
      syncTimebase(force: true)
      pausedSnapshot.setPaused(player.rate == 0)
    }
  }
  nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
    durationMS > 0 ? CMTimeRange(start: .zero, duration: CMTime(value: Int64(durationMS), timescale: 1000))
      : CMTimeRange(start: .zero, duration: .indefinite)
  }
  nonisolated func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
    pausedSnapshot.isPaused()
  }
  nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
    Task { @MainActor [weak self] in
      guard let self, newRenderSize.width > 0, newRenderSize.height > 0 else { return }
      renderSizeOverride = CGSize(width: CGFloat(newRenderSize.width), height: CGFloat(newRenderSize.height))
    }
  }
  nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping @Sendable () -> Void) {
    Task { @MainActor [weak self] in
      guard let self else { completionHandler(); return }
      skip(by: skipInterval, completion: completionHandler)
    }
  }
  // PiP skip controls seek the underlying player by the requested interval,
  // clamped to the media bounds; captions resync from the player clock on
  // the next rendered frame.
  private func skip(by interval: CMTime, completion: @escaping @Sendable () -> Void) {
    let current = player.currentTime()
    guard current.isNumeric, interval.isNumeric else { completion(); return }
    var target = CMTimeAdd(current, interval)
    if CMTimeCompare(target, .zero) < 0 { target = .zero }
    if durationMS > 0 {
      let end = CMTime(value: Int64(durationMS), timescale: 1000)
      if CMTimeCompare(target, end) > 0 { target = end }
    }
    player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
      Task { @MainActor [weak self] in
        self?.syncTimebase(force: true)
        self?.controller?.invalidatePlaybackState()
        completion()
      }
    }
  }
  // AVPictureInPictureControllerDelegate
  func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
    isActive = true; onActiveChange(true)
  }
  func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
    cleanup()
  }
  func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
    cleanup()
  }
}

// MARK: - Landscape fullscreen with captions (scheme 1, immersive)
//
// Video only. Tapping 横屏 presents this view and requests landscape;
// the subtitle sits near the bottom over the picture and can be dragged
// up/down to reposition it (the offset is remembered). A small box in
// the bottom-right corner exits back to portrait. There is deliberately
// no history/save UI here. When the scene itself cannot rotate, the
// content is rotated 90 degrees so it still fills the screen in
// landscape; if the scene does rotate, the
// size check avoids rotating twice.
@MainActor struct MediaFullscreenPlayerView: View {
  let player: AVPlayer
  let durationMS: Int
  let isVideo: Bool
  let captionText: @MainActor (Int) -> String?
  let isPlaying: Bool
  let onTogglePlay: @MainActor () -> Void
  let onSeek: @MainActor (Int) -> Void
  let onClose: @MainActor () -> Void
  @State private var scrubbing = false
  @State private var scrubMS = 0.0
  @AppStorage("mediaLandscapeCaptionOffsetY") private var captionOffsetY = 0.0
  @State private var dragStartOffsetY: Double?
  @AppStorage(MediaCaptionStyle.fontSizeKey) private var captionFontSize = MediaCaptionStyle.standard.fontSize
  @AppStorage(MediaCaptionStyle.opacityKey) private var captionOpacity = MediaCaptionStyle.standard.backgroundOpacity
  var body: some View {
    GeometryReader { geometry in
      let size = geometry.size
      if size.width > size.height {
        landscapeContent(size: size, exitAlignment: .bottomTrailing)
      } else {
        // Rotated fallback: local top-right lands on the visual
        // bottom-right once the content turns clockwise.
        landscapeContent(size: CGSize(width: size.height, height: size.width), exitAlignment: .topTrailing)
          .frame(width: size.height, height: size.width)
          .rotationEffect(.degrees(90))
          .position(x: size.width / 2, y: size.height / 2)
      }
    }
    .background(Color.black.ignoresSafeArea())
    .statusBarHidden(true)
    .onAppear { MediaOrientationRequest.landscape() }
    .onDisappear { MediaOrientationRequest.portrait() }
  }
  private func landscapeContent(size: CGSize, exitAlignment: Alignment) -> some View {
    ZStack(alignment: exitAlignment) {
      Color.black
      if isVideo {
        LiveVideoCanvas(player: player)
      } else {
        Image(systemName: "waveform").font(.system(size: 64)).foregroundStyle(.white.opacity(0.7))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      VStack(spacing: 0) {
        Spacer(minLength: 0)
        captionArea(height: size.height)
        transportControls
      }
      exitBox
    }.frame(width: size.width, height: size.height)
  }
  // Subtitle near the bottom (scheme 1); drag vertically to move it.
  private func captionArea(height: CGFloat) -> some View {
    VStack(spacing: 4) {
      Capsule().fill(Color.white.opacity(0.55)).frame(width: 44, height: 5)
      TimelineView(.periodic(from: .now, by: 0.1)) { _ in
        let ms = MediaPlaybackClock.displayMS(seconds: player.currentTime().seconds,
          ready: player.currentItem?.status == .readyToPlay, durationMS: max(1, durationMS)) ?? 0
        let text = captionText(scrubbing ? Int(scrubMS) : ms) ?? ""
        Text(text.isEmpty ? " " : text)
          .font(.system(size: captionFontSize, weight: .semibold))
          .multilineTextAlignment(.center)
          .foregroundStyle(.white)
          .padding(.horizontal, 12).padding(.vertical, 6)
          .background(Color.black.opacity(text.isEmpty ? 0 : captionOpacity),
                      in: RoundedRectangle(cornerRadius: 8))
      }
    }
    .padding(.horizontal, 24)
    .offset(y: CGFloat(captionOffsetY))
    .contentShape(Rectangle())
    .gesture(DragGesture(minimumDistance: 0)
      .onChanged { value in
        if dragStartOffsetY == nil { dragStartOffsetY = captionOffsetY }
        let start = dragStartOffsetY ?? captionOffsetY
        captionOffsetY = min(24, max(-Double(height) * 0.62, start + Double(value.translation.height)))
      }
      .onEnded { _ in dragStartOffsetY = nil })
    .accessibilityLabel("字幕，可上下拖动调整位置")
  }
  private var transportControls: some View {
    TimelineView(.periodic(from: .now, by: 0.1)) { _ in
      let ms = MediaPlaybackClock.displayMS(seconds: player.currentTime().seconds,
        ready: player.currentItem?.status == .readyToPlay, durationMS: max(1, durationMS)) ?? 0
      VStack(spacing: 6) {
        Slider(value: Binding(get: { scrubbing ? scrubMS : Double(ms) }, set: { scrubMS = $0 }),
               in: 0...Double(max(1, durationMS))) { editing in
          scrubbing = editing
          if !editing, let target = MediaPlaybackClock.seekPosition(milliseconds: scrubMS, durationMS: durationMS) {
            onSeek(target)
          }
        }.tint(.white)
        HStack {
          Text(MediaSubtitle.clock(scrubbing ? Int(scrubMS) : ms, separator: ".")).font(.caption.monospacedDigit())
          Spacer()
          Button { onTogglePlay() } label: {
            Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 44))
          }.accessibilityLabel(isPlaying ? "暂停" : "播放")
          Spacer()
          Text(MediaSubtitle.clock(durationMS, separator: ".")).font(.caption.monospacedDigit())
        }.foregroundStyle(.white).padding(.trailing, 118)
      }.padding(.horizontal, 20).padding(.bottom, 14)
    }
  }
  // Small bottom-right box: exit landscape back to portrait.
  private var exitBox: some View {
    Button { onClose() } label: {
      HStack(spacing: 4) {
        Image(systemName: "rectangle.portrait")
        Text("退出竖屏").font(.caption.weight(.semibold))
      }
      .foregroundStyle(.white)
      .padding(.horizontal, 10).padding(.vertical, 7)
      .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
      .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.7), lineWidth: 1))
    }
    .padding(14)
    .accessibilityLabel("退出横屏，回到竖屏")
  }
}

@MainActor struct LiveVideoAudioView: View {
  @EnvironmentObject private var store: Store
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  private let kind: LiveMediaKind
  @StateObject private var job: LiveVideoAudioJob
  @AppStorage private var fromID: String
  @AppStorage private var toID: String
  @AppStorage private var engineID: String
  @AppStorage private var localSpeech: Bool
  init(kind: LiveMediaKind = .video) {
    self.kind = kind
    _job = StateObject(wrappedValue: LiveVideoAudioJob(kind: kind))
    _fromID = AppStorage(wrappedValue: "it-IT", kind.settingKey("From"))
    _toID = AppStorage(wrappedValue: "zh-CN", kind.settingKey("To"))
    _engineID = AppStorage(wrappedValue: MediaEnginePicker.migratedSelection, MediaEnginePicker.sharedKey)
    _localSpeech = AppStorage(wrappedValue: true, kind.settingKey("LocalSpeech"))
  }
  @State private var consent = false
  @State private var consentedEngine: FeatureTranslationEngine?
  @State private var importing = false
  @State private var language = MediaSubtitleLanguage.translation
  @State private var showPacks = false
  @State private var confirmUncaptioned = false
  @State private var showMediaSettings = false
  @State private var showRegionVideo = false
  @AppStorage("regionEngineV110") private var regionEngine = ""
  @AppStorage("screenCropWidthV110") private var cropWidth = 0.90
  @AppStorage("screenCropHeightV110") private var cropHeight = 0.16
  @AppStorage("screenCropXV110") private var cropX = 0.5
  @AppStorage("screenCropYV110") private var cropY = 0.82
  private var regionCrop: ScreenCropRegion {
    .init(width: cropWidth, height: cropHeight, horizontal: cropX, vertical: cropY)
  }
  @State private var confirmExit = false
  @State private var confirmClear = false
  @State private var exportingTranscript = false
  @State private var languageManuallyChosen = false
  @State private var identifiedFileName = ""
  @State private var scrubbing = false
  @State private var scrubMS = 0.0
  @State private var showFullscreen = false
  @State private var piPController: MediaPiPController?
  @State private var piPActive = false
  @State private var captionBox = MediaCaptionTextBox()
  @AppStorage(MediaCaptionStyle.positionKey) private var captionPositionRaw = MediaCaptionPosition.bottom.rawValue
  @AppStorage(MediaCaptionStyle.fontSizeKey) private var captionFontSize = MediaCaptionStyle.standard.fontSize
  @AppStorage(MediaCaptionStyle.opacityKey) private var captionOpacity = MediaCaptionStyle.standard.backgroundOpacity
  private var captionStyle: MediaCaptionStyle {
    MediaCaptionStyle(position: MediaCaptionPosition(rawValue: captionPositionRaw) ?? .bottom,
                      fontSize: captionFontSize, backgroundOpacity: captionOpacity)
  }
  @AppStorage(MediaSubtitleFormatSetting.storageKey) private var subtitleFormat = MediaSubtitleFormat.srt
  @AppStorage(MediaCaptionPlacement.storageKey) private var captionPlacement = MediaCaptionPlacement.overlay
  @State private var transcriptDocument: MediaSubtitleDocument?
  @State private var transcriptExportRevision: UUID?
  @State private var transcriptExportType: UTType = .plainText
  @State private var transcriptExportName = "LinguaBridge-transcript.txt"
  private var resolvedEngine: FeatureTranslationEngine? { try? FeatureTranslationEngine.resolve(engineID, providers: store.providers, current: store.current) }
  private var source: Language { Language.all.first { $0.id == fromID } ?? Language.all[1] }
  private var target: Language { Language.all.first { $0.id == toID } ?? Language.all[0] }
  var body: some View {
    NavigationStack { mediaLifecycle }
  }
  private func presentPicker() {
    let job = job, kind = kind
    DocumentPickerPresenter.present(types: kind == .video ? MediaFileTypes.video : MediaFileTypes.audio) {
      job.open($0)
    }
  }
  private var mediaContent: some View {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          fileControls
          playbackControls
          translationControls
          runControls
          transcriptControls
          bottomRow
        }.padding()
      }.navigationBarTitleDisplayMode(.inline)
  }
  private var mediaToolbar: some ToolbarContent {
    ToolbarItem(placement: .confirmationAction) { Button("完成") { job.stop(); if job.transcriptDirty { confirmExit = true } else { job.close(); dismiss() } }.disabled(exportingTranscript) }
  }
  private var mediaPresentation: some View {
    mediaContent
        .toolbar { mediaToolbar }
        .interactiveDismissDisabled(job.transcriptDirty || job.running || exportingTranscript)
        .confirmationDialog("本次字幕尚未保存，确定退出？", isPresented: $confirmExit, titleVisibility: .visible) {
          Button("放弃并退出", role: .destructive) { job.close(); dismiss() }
        }
        .confirmationDialog("清空本次字幕记录？未保存的内容会丢失。", isPresented: $confirmClear, titleVisibility: .visible) {
          Button("清空", role: .destructive) { job.clearTranscript() }
        }
        .fileExporter(isPresented: $exportingTranscript, document: transcriptDocument, contentType: transcriptExportType, defaultFilename: transcriptExportName) { result in
          switch result {
          case .success: if let revision = transcriptExportRevision { job.markTranscriptSaved(revision: revision) }
          case .failure: job.report("文字导出失败，请检查存储权限")
          }
          transcriptDocument = nil; transcriptExportRevision = nil
        }
        .background { AppleFeatureTranslationHost(translator: job.apple) }
        .sheet(isPresented: $showPacks) { OfflineTranslationView(initial: "", fromID: fromID, toID: toID).environmentObject(store) }
        .sheet(isPresented: $showMediaSettings) {
          MediaSettingsView(format: $subtitleFormat, language: $language, onDevice: $localSpeech)
        }
        .sheet(isPresented: $showRegionVideo) {
          RegionLiveVideoView(crop: regionCrop, fromID: fromID, toID: toID,
                              engineID: MediaEnginePicker.isUnselected(engineID) ? regionEngine : engineID)
            .environmentObject(store)
        }
        .fullScreenCover(isPresented: $showFullscreen) {
          if let player = job.player {
            MediaFullscreenPlayerView(player: player, durationMS: job.durationMS, isVideo: kind == .video,
              captionText: { ms in MediaSubtitle.cueAt(in: job.currentWindowCues, atMS: ms).map { MediaSubtitle.playbackText($0, language: language) } },
              isPlaying: job.running,
              onTogglePlay: { if job.running { job.pauseByUser() } else { start() } },
              onSeek: { ms in job.seek(toMS: ms) },
              onClose: { showFullscreen = false })
          }
        }
        .confirmationDialog("仅当前片段不显示译文，仍播放原声；后续片段继续翻译。确定？", isPresented: $confirmUncaptioned, titleVisibility: .visible) {
          Button("无字幕播放当前片段") { start(skipFirst: true) }
        }
  }
  private var mediaConfiguration: some View {
    mediaPresentation
        .onChange(of: engineID) { _, _ in consent = false; consentedEngine = nil; job.invalidateConfiguration(); confirmUncaptioned = false }
        .onChange(of: resolvedEngine) { _, _ in consent = false; consentedEngine = nil; job.invalidateConfiguration(); confirmUncaptioned = false }
        .onChange(of: fromID) { _, value in
          if value != job.autoLanguageID { languageManuallyChosen = true }
          job.invalidateConfiguration(); confirmUncaptioned = false
        }
        .onChange(of: toID) { _, _ in job.invalidateConfiguration(); confirmUncaptioned = false }
        .onChange(of: localSpeech) { _, _ in job.invalidateConfiguration(); confirmUncaptioned = false }
        .onChange(of: language) { _, value in captionBox.language = value }
        .onChange(of: job.fileName) { _, name in
          // Identify the source language once per opened file.
          if name.isEmpty { identifiedFileName = ""; return }
          guard name != identifiedFileName, job.durationMS > 0 else { return }
          identifiedFileName = name
          languageManuallyChosen = false
          job.identifyLanguage(preferred: [fromID, toID], onDevice: localSpeech)
        }
        .onChange(of: job.autoLanguageID) { _, autoID in
          guard let autoID, !languageManuallyChosen, autoID != toID else { return }
          fromID = autoID
        }
        .onChange(of: phase) { _, value in if value != .active && (job.running || job.opening) { job.noteScenePause(); job.stop() } }
  }
  private var mediaLifecycle: some View {
    mediaConfiguration
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: DispatchQueue.main)) { note in
          guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
          switch type {
          case .began: job.handleInterruptionBegan()
          case .ended:
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map { AVAudioSession.InterruptionOptions(rawValue: $0) } ?? []
            job.handleInterruptionEnded(shouldResume: options.contains(.shouldResume))
          @unknown default: break
          }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification).receive(on: DispatchQueue.main)) { _ in
          job.mediaServicesReset()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: DispatchQueue.main)) { note in
          if let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
             let reason = AVAudioSession.RouteChangeReason(rawValue: raw) {
            job.handleRouteChange(oldDeviceUnavailable: [.oldDeviceUnavailable, .noSuitableRouteForCategory].contains(reason))
          }
        }
        // Presenting the landscape fullScreenCover must never tear the
        // player down; only a real disappearance closes the job.
        .onDisappear { if !showFullscreen { piPController?.stop(); piPController = nil; job.close() } }
  }
  @ViewBuilder private var fileControls: some View {
          // Always selectable: picking a new file clears the old job and
          // starts fresh, even if the previous task is stuck.
          Button { presentPicker() } label: {
            HStack(spacing: 12) {
              Image(systemName: kind == .video ? "film.fill" : "waveform").font(.system(size: 34))
              Text(kind == .video ? "选择视频文件" : "选择音频文件").font(.title3.weight(.semibold))
            }.frame(maxWidth: .infinity).padding(.vertical, 14)
          }.buttonStyle(.borderedProminent)
            .disabled(exportingTranscript)
          if job.opening { ProgressView(); Button("取消导入") { job.close() } }
  }
  // Bottom row: 本机视频区域翻译 + 音视频设置 (gear), one line.
  private var bottomRow: some View {
    HStack(spacing: 12) {
      Button { showRegionVideo = true } label: {
        Label("本机视频区域翻译", systemImage: "play.rectangle")
          .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 12)
          .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
      }.buttonStyle(.plain)
      Button { showMediaSettings = true } label: {
        Label("音视频设置", systemImage: "gearshape.fill")
          .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 12)
          .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
      }.buttonStyle(.plain)
    }.padding(.top, 8)
  }
  @ViewBuilder private var playbackControls: some View {
          if let player = job.player {
            Text(job.fileName).font(.caption).textSelection(.enabled)
            if kind == .video {
              // One sentence at a time, never accumulated: either overlaid
              // on the picture or in a box below it (tap to switch).
              ZStack(alignment: .bottomTrailing) {
                LiveVideoCanvas(player: player).frame(height: 240)
                if captionPlacement == .overlay {
                  MediaCaptionOverlay(text: job.caption.map { MediaSubtitle.playbackText($0, language: language) } ?? "", style: captionStyle)
                }
                Button { showFullscreen = true } label: {
                  Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .padding(8).background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
                }.padding(8).accessibilityLabel("横屏播放")
              }.frame(maxWidth: .infinity)
              if captionPlacement == .below {
                Text(job.caption.map { MediaSubtitle.playbackText($0, language: language) } ?? " ")
                  .frame(maxWidth: .infinity, minHeight: 52)
                  .multilineTextAlignment(.center)
                  .padding(.horizontal, 10).padding(.vertical, 6)
                  .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                  .textSelection(.enabled)
              }
            } else {
              Image(systemName: "waveform").font(.system(size: 44)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 72).accessibilityHidden(true)
            }
            Picker("字幕", selection: $language) { ForEach(MediaSubtitleLanguage.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
            Text("\(LiveVideoWindow.clock(job.positionMS)) / \(LiveVideoWindow.clock(job.durationMS))").monospacedDigit().font(.caption)
            if job.durationMS > 0 {
              // Dragging works during playback too: the job cancels the
              // in-flight window, re-prepares at the target and resyncs.
              Slider(value: Binding<Double>(get: { scrubbing ? scrubMS : Double(job.positionMS) }, set: { scrubMS = $0 }),
                     in: 0...Double(job.durationMS)) { editing in
                scrubbing = editing
                if !editing, let ms = MediaPlaybackClock.seekPosition(milliseconds: scrubMS, durationMS: job.durationMS) {
                  job.seek(toMS: ms)
                }
              }.disabled(job.opening)
              HStack {
                Button("后退 15 秒") { job.seek(toMS: job.positionMS - 15_000) }
                Spacer()
                Button { togglePiP(player) } label: { Label(piPActive ? "退出画中画" : "画中画", systemImage: "pip") }
                  .disabled(!MediaPiPController.isSupported)
                Spacer(); Button("前进 15 秒") { job.seek(toMS: job.positionMS + 15_000) }
              }.disabled(job.opening)
            }
          }
  }
  private func togglePiP(_ player: AVPlayer) {
    if let piPController, piPActive { piPController.stop(); return }
    captionBox.language = language
    let box = captionBox
    let job = self.job
    let controller = MediaPiPController(player: player, durationMS: job.durationMS,
      captionText: { ms in MediaSubtitle.cueAt(in: job.currentWindowCues, atMS: ms).map { MediaSubtitle.playbackText($0, language: box.language) } },
      setPlaying: { playing in
        if playing { if !job.running { start() } } else { job.stop() }
      },
      onActiveChange: { active in piPActive = active })
    piPController = controller
    controller.start()
  }
  @ViewBuilder private var transcriptControls: some View {
          if kind == .audio ? job.player != nil : (!job.transcript.isEmpty || job.transcript.full) { transcriptPanel }
  }
  @ViewBuilder private var translationControls: some View {
          Group {
            // Engine first; there is no automatic/global option.
            MediaEnginePicker(providers: store.providers, selection: $engineID)
            if MediaEnginePicker.isUnselected(engineID) {
              Text("请选择识别引擎后再开始。").font(.caption).foregroundStyle(.secondary)
            }
            Picker("原始语音", selection: $fromID) { ForEach(Language.all.filter { $0.id != toID }) { Text($0.name).tag($0.id) } }
            if job.identifyingLanguage {
              HStack { ProgressView(); Text("正在自动识别源语言…").font(.caption) }
            } else if let autoID = job.autoLanguageID, fromID == autoID, let name = Language.all.first(where: { $0.id == autoID })?.name {
              Text("已自动识别源语言：\(name)（可修改）").font(.caption).foregroundStyle(.secondary)
            } else if !job.languageIDNote.isEmpty {
              Text(job.languageIDNote).font(.caption).foregroundStyle(.secondary)
            }
            Picker("翻译语言", selection: $toID) { ForEach(Language.all.filter { $0.id != fromID }) { Text($0.name).tag($0.id) } }
            if resolvedEngine?.isOnDevice == true {
              Label("仅设备端语音识别", systemImage: "lock.shield").font(.caption)
            }
            if engineID == FeatureTranslationEngine.appleID {
              Button("检查 / 下载 Apple 语言包") { showPacks = true }
            } else if !MediaEnginePicker.isUnselected(engineID), resolvedEngine?.isOnDevice != true {
              Toggle("允许发送识别文字至所选云端服务商（可能计费）", isOn: Binding<Bool>(get: { consent && consentedEngine == resolvedEngine && resolvedEngine != nil }, set: { allowed in
                consent = allowed && resolvedEngine != nil; consentedEngine = consent ? resolvedEngine : nil
              }))
            }
          }.disabled(job.running || job.opening)
  }
  @ViewBuilder private var runControls: some View {
          if job.running { Button("暂停", role: .destructive) { job.pauseByUser() } }
          else { Button("开始 / 继续翻译播放") {
            start()
          }.buttonStyle(.borderedProminent).disabled(job.player == nil || job.opening || job.draining || phase != .active || exportingTranscript) }
          if job.canPlayWithoutCaption && !job.running && !job.draining {
            Button("确认后无字幕播放当前片段") { confirmUncaptioned = true }
              .disabled(phase != .active)
          }
          if job.draining { Text("正在清理上一任务…").font(.caption).foregroundStyle(.secondary) }
          Text(job.status).font(.caption)
          if !job.error.isEmpty { Text(job.error).foregroundStyle(.red).font(.caption) }
  }
  // Audio: one box where the translation keeps accumulating; when
  // playback finishes, save it as a subtitle file in the format chosen
  // above. Video: sentences are not accumulated here (the current one
  // shows on/below the picture); this area below is history + save.
  private var accumulatedTranslation: String {
    var parts = job.transcript.records.map(\.translated)
    if let caption = job.caption, parts.last != caption.translated, !caption.translated.isEmpty {
      parts.append(caption.translated)
    }
    return parts.joined(separator: "\n")
  }
  private var transcriptPanel: some View {
    VStack(alignment: .leading, spacing: 8) {
      if kind == .audio {
        Text("译文").font(.headline)
        ScrollViewReader { proxy in
          ScrollView {
            Text(accumulatedTranslation.isEmpty ? "播放后译文会在这里连续累加显示。" : accumulatedTranslation)
              .frame(maxWidth: .infinity, alignment: .leading)
              .textSelection(.enabled)
              .id("accumulatedTranslationEnd")
          }.frame(minHeight: 120, maxHeight: 260)
            .padding(10)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            .onChange(of: job.transcript.records.count) { _, _ in
              withAnimation { proxy.scrollTo("accumulatedTranslationEnd", anchor: .bottom) }
            }
        }
      } else {
        Text("历史 / 保存").font(.headline)
      }
      Text("已收录 \(job.transcript.records.count) 条字幕" + (job.transcriptDirty ? "，有未保存的内容" : "，当前记录已保存"))
        .font(.caption).foregroundStyle(.secondary)
      if job.transcript.full { Text("记录已达上限；播放仍可继续。请保存后清空记录，才能收录后续内容。").font(.caption).foregroundStyle(.orange) }
      else if job.transcript.bytes >= LiveAudioTranscript.maxBytes * 85 / 100 || job.transcript.records.count >= LiveAudioTranscript.maxRecords * 85 / 100 {
        Text("记录接近容量上限，建议暂停后保存。").font(.caption).foregroundStyle(.orange)
      }
      Button("保存到历史记录") {
        guard store.keepHistory else { job.report("历史保存已关闭，请在设置启用或保存字幕文件"); return }
        guard let entry = job.transcriptEntry() else { job.report("无法保存到历史记录，请保存字幕文件"); return }
        let revision = job.transcriptRevision
        Task {
          if await store.recordMediaEntry(entry) { job.markTranscriptSaved(revision: revision) }
          else if job.transcriptRevision == revision { job.report("历史记录保存失败") }
        }
      }.disabled(job.running || job.transcript.isEmpty || exportingTranscript || store.pendingHistoryWrites > 0)
      Button("保存字幕文件（\(subtitleFormat.label)）") { saveSubtitleFile() }
        .disabled(job.running || job.transcript.isEmpty || exportingTranscript)
      Button("清空本次字幕记录", role: .destructive) { confirmClear = true }.disabled(job.running || exportingTranscript)
    }
  }
  private func saveSubtitleFile() {
    do {
      let cues = job.transcript.records.sorted { $0.startMS < $1.startMS }.map {
        MediaSubtitleCue(startMS: $0.startMS, endMS: $0.endMS, original: $0.original, translated: $0.translated)
      }
      let text: String
      do {
        text = try MediaSubtitle.export(cues, durationMS: job.durationMS, format: subtitleFormat, language: language)
      } catch where subtitleFormat == .txt {
        // Replayed/overlapping ranges cannot form a strict timeline;
        // TXT keeps the full playback-order record instead.
        text = job.transcript.text(language: language)
      }
      transcriptExportRevision = subtitleFormat == .txt ? job.transcriptRevision : nil
      transcriptExportType = UTType(filenameExtension: subtitleFormat.rawValue, conformingTo: .plainText) ?? .data
      transcriptExportName = "LinguaBridge-\(kind.rawValue)-\(language.rawValue).\(subtitleFormat.rawValue)"
      transcriptDocument = MediaSubtitleDocument(data: Data(text.utf8)); exportingTranscript = true
    } catch {
      job.report("无法保存 \(subtitleFormat.label) 字幕：时间段重叠或时间轴无效，请改选 TXT 保存全部记录。")
    }
  }
  private func start(skipFirst: Bool = false) {
    guard phase == .active, !exportingTranscript else { return }
    guard !MediaEnginePicker.isUnselected(engineID) else { job.report("请选择识别引擎"); return }
    do {
      let selection = engineID
      let engine = try FeatureTranslationEngine.resolve(selection, providers: store.providers, current: store.current)
      job.start(source: source, target: target, engine: engine, localSpeech: localSpeech, cloudConsent: engine.isOnDevice || (consent && consentedEngine == engine), custom: UserDefaults.standard.string(forKey: "translationPrompt") ?? "", skipFirst: skipFirst, currentEngine: { [store] in
        guard let current = try? FeatureTranslationEngine.resolve(selection, providers: store.providers, current: store.current),
                      current.isOnDevice || store.configurationWritable else { return nil }
                return current
      })
    } catch { job.report(error.localizedDescription) }
  }
}
