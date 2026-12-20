import AVFoundation
import AVKit
import Combine
import CoreImage
import CoreVideo
import CoreMedia
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Vision

// Foreground experiment for the OCR pipeline. This reads video frames, NOT audio,
// and does not claim to capture other apps or overlay their screens.
private final class RegionVideoLease {
  let url: URL
  private let scoped: Bool
  init(_ url: URL) { self.url = url; scoped = url.startAccessingSecurityScopedResource() }
  deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
}

// One output on the existing player item. No rendering suppression, no
// second player. Restrict initial experiment to unrotated square-pixel video
// whose encoded, clean-aperture and presentation dimensions agree.
private struct RegionDirectFrameGeometry {
  let width: Int
  let height: Int
  static func load(_ tracks: [AVAssetTrack]) async -> Self? {
    guard tracks.count == 1, let track = tracks.first,
          let transform = try? await track.load(.preferredTransform),
          let size = try? await track.load(.naturalSize),
          RegionVideoFrameRoute.eligible(width: Double(size.width), height: Double(size.height),
                                        identityTransform: transform.isIdentity, plainGeometry: true),
          let formats = try? await track.load(.formatDescriptions), !formats.isEmpty else { return nil }
    let width = Int(size.width), height = Int(size.height)
    for format in formats {
      let encoded = CMVideoFormatDescriptionGetDimensions(format)
      let aperture = CMVideoFormatDescriptionGetCleanAperture(format, originIsAtTopLeft: true)
      let presentation = CMVideoFormatDescriptionGetPresentationDimensions(format, usePixelAspectRatio: true, useCleanAperture: true)
      guard Int(encoded.width) == width, Int(encoded.height) == height,
            aperture == CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)),
            presentation == size else { return nil }
    }
    return Self(width: width, height: height)
  }
}

// Main-actor result retains the file scope throughout metadata loading and handoff.
@MainActor private final class RegionOpenedVideo {
  let lease: RegionVideoLease
  let asset: AVURLAsset
  let geometry: RegionDirectFrameGeometry?
  init(lease: RegionVideoLease, asset: AVURLAsset, geometry: RegionDirectFrameGeometry?) {
    self.lease = lease; self.asset = asset; self.geometry = geometry
  }
}

// A single awaited render on a private serial queue. Cancellation retains the
// scan owner until this native operation actually returns (same as OCR).
private final class RegionDirectFrameRenderer: @unchecked Sendable {
  private let queue = DispatchQueue(label: "LinguaBridge.regionVideo.directFrame", qos: .userInitiated)
  private let context = CIContext(options: [.cacheIntermediates: false])
  func render(_ buffer: CVPixelBuffer, width: Int, height: Int) async -> CGImage? {
    await withCheckedContinuation { continuation in
      queue.async { [self] in
        let image = autoreleasepool {
          context.createCGImage(CIImage(cvPixelBuffer: buffer), from: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        }
        continuation.resume(returning: image)
      }
    }
  }
}

@MainActor private final class RegionDirectFrameSource {
  enum Sample { case frame(CGImage, CMTime), missing, invalid }
  private let item: AVPlayerItem
  private let geometry: RegionDirectFrameGeometry
  private let output: AVPlayerItemVideoOutput
  private var renderer: RegionDirectFrameRenderer? = RegionDirectFrameRenderer()
  private var attached = true
  init(item: AVPlayerItem, geometry: RegionDirectFrameGeometry) {
    self.item = item; self.geometry = geometry
    output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    output.suppressesPlayerRendering = false
    item.add(output)
  }
  func detach() {
    guard attached else { return }; attached = false; item.remove(output); renderer = nil
  }
  func sample(at time: CMTime) async -> Sample {
    guard attached, let renderer else { return .invalid }
    guard output.hasNewPixelBuffer(forItemTime: time) else { return .missing }
    var presented = CMTime.invalid
    guard let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: &presented) else { return .missing }
    guard RegionVideoFrameRoute.validTime(requested: time.seconds, presented: presented.seconds),
          CVPixelBufferGetWidth(buffer) == geometry.width, CVPixelBufferGetHeight(buffer) == geometry.height,
          CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
          let image = await renderer.render(buffer, width: geometry.width, height: geometry.height),
          attached else { return .invalid }
    return .frame(image, presented)
  }
}

// Full-resolution, tightly packed 8-bit sRGB RGBA comparison. No resize or
// perceptual threshold. Native conversion may hide sub-8-bit/HDR differences;
// experimental only, bounded to one skip, with original image still used by OCR.
private final class RegionOCRPixelRenderer: @unchecked Sendable {
  private let queue = DispatchQueue(label: "LinguaBridge.regionVideo.ocrPixels", qos: .userInitiated)
  func snapshot(_ image: CGImage) async -> RegionVideoOCRPixels? {
    await withCheckedContinuation { continuation in
      queue.async {
        let result: RegionVideoOCRPixels? = autoreleasepool {
          let w = image.width, h = image.height
          guard let count = RegionVideoOCRPixels.byteCount(width: w, height: h),
                let space = CGColorSpace(name: CGColorSpace.sRGB),
                let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                  bytesPerRow: w * 4, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                ctx.bytesPerRow == w * 4, let data = ctx.data else { return nil }
          ctx.interpolationQuality = .none
          ctx.setBlendMode(.copy)
          ctx.clear(CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)))
          ctx.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)))
          return RegionVideoOCRPixels(width: w, height: h, bytes: Data(bytes: data, count: count))
        }
        continuation.resume(returning: result)
      }
    }
  }
}

@MainActor struct RegionLiveVideoView: View {
  @EnvironmentObject private var store: Store
  @Environment(\.scenePhase) private var phase
  @Environment(\.dismiss) private var dismiss
  let crop: ScreenCropRegion
  let fromID: String
  let toID: String
  let engineID: String
  @StateObject private var apple = AppleFeatureTranslator()
  @State private var importing = false
  @State private var lifecycle = RegionVideoLifecycle()
  @State private var player: AVPlayer?
  @State private var generator: AVAssetImageGenerator?
  @State private var directGeometry: RegionDirectFrameGeometry?
  @State private var directSource: RegionDirectFrameSource?
  @State private var preferDirectFrames = false
  @State private var preferIdenticalCropSkip = false
  @State private var frameRouteLabel = "兼容取帧"
  @State private var lease: RegionVideoLease?
  @State private var openTask: Task<Void, Never>?
  @State private var scanTask: Task<Void, Never>?
  @State private var watchdogTask: Task<Void, Never>?
  @State private var operationWatch = RegionVideoOperationWatch()
  @State private var translationTask: Task<Void, Never>?
  @State private var session = UUID()
  @State private var gate = RegionSubtitleGate(strictRevision: true)
  @State private var frameEvidence = RegionVideoFrameEvidence()
  @State private var scanItem: AVPlayerItem?
  @State private var playbackEpoch: RegionVideoPlaybackEpoch?
  @State private var evidenceTicket: UUID?
  @State private var status = "请选择本机视频"
  @State private var error = ""
  @State private var preview: UIImage?
  @State private var engine: FeatureTranslationEngine?
  @State private var cloud: RegionCloudConfiguration?
  @AppStorage(RegionVideoPresentationKeys.language) private var captionLanguageRaw = MediaSubtitleLanguage.translation.rawValue
  @AppStorage(RegionVideoPresentationKeys.visible) private var subtitlesOnVideo = RegionVideoPresentationKeys.defaultVisible
  @AppStorage(RegionVideoPresentationKeys.top) private var subtitlesAtTop = RegionVideoPresentationKeys.defaultTop
  @AppStorage(RegionVideoPresentationKeys.font) private var captionFontSize = RegionVideoCaptionStyle.defaultFont
  @AppStorage(RegionVideoPresentationKeys.opacity) private var captionOpacity = RegionVideoCaptionStyle.defaultOpacity
  @State private var expandedPlayer = false
  private var language: MediaSubtitleLanguage { .regionVideoPreference(captionLanguageRaw) }
  private var captionStyle: RegionVideoCaptionStyle { .init(fontSize: captionFontSize, opacity: captionOpacity) }
  private var languageBinding: Binding<MediaSubtitleLanguage> {
    Binding(get: { language }, set: { captionLanguageRaw = $0.rawValue })
  }
  private var fontBinding: Binding<Double> {
    Binding(get: { captionStyle.fontSize }, set: { captionFontSize = RegionVideoCaptionStyle(fontSize: $0, opacity: captionOpacity).fontSize })
  }
  private var opacityBinding: Binding<Double> {
    Binding(get: { captionStyle.opacity }, set: { captionOpacity = RegionVideoCaptionStyle(fontSize: captionFontSize, opacity: $0).opacity })
  }
  private func normalizePresentation() {
    let style = captionStyle
    if captionFontSize != style.fontSize { captionFontSize = style.fontSize }
    if captionOpacity != style.opacity { captionOpacity = style.opacity }
    if captionLanguageRaw != language.rawValue { captionLanguageRaw = language.rawValue }
  }
  private func resetPresentation() {
    captionLanguageRaw = MediaSubtitleLanguage.translation.rawValue
    subtitlesOnVideo = RegionVideoPresentationKeys.defaultVisible
    subtitlesAtTop = RegionVideoPresentationKeys.defaultTop
    captionFontSize = RegionVideoCaptionStyle.defaultFont
    captionOpacity = RegionVideoCaptionStyle.defaultOpacity
  }
  private static let seekingStatus = "播放位置已改变；播放恢复后自动识别字幕"
  private var active: Bool { scanTask != nil && engine != nil }
  private var draining: Bool { !active && (scanTask != nil || translationTask != nil) }

  var body: some View {
    NavigationStack {
      GeometryReader { geometry in
        VStack(spacing: 0) {
          // Same VideoPlayer identity, AVPlayer and translation host in both
          // layouts. No modal presentation or second decoder is created.
          if let player {
            let caption = visibleCaption
            VideoPlayer(player: player)
              .frame(height: expandedPlayer ? nil : min(270, max(80, geometry.size.height * 0.48)))
              .frame(maxWidth: .infinity, maxHeight: expandedPlayer ? .infinity : nil)
              .overlay(alignment: subtitlesAtTop ? .top : .bottom) {
                if subtitlesOnVideo && !caption.isEmpty {
                  videoCaptionOverlay(caption)
                    .padding(.horizontal, 12)
                    .padding(subtitlesAtTop ? .top : .bottom, subtitlesAtTop ? 12 : 52)
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
              }
            HStack {
              Button {
                expandedPlayer.toggle()
              } label: {
                Label(expandedPlayer ? "退出全屏" : "全屏播放", systemImage: expandedPlayer ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
              }
              Spacer()
              if expandedPlayer {
                presentationMenu
                if active { Button("停止 OCR", role: .destructive) { stop(); status = "已停止识别" } }
                else { Button("开始 OCR") { start() }.disabled(draining || openTask != nil || phase != .active) }
              }
            }.padding(.horizontal).padding(.vertical, 8)
          }
          if !expandedPlayer {
            ScrollView {
              VStack(spacing: 12) {
                Text("本 App 内视频区域 OCR 实验版。只识别画面中已有的字幕，不读取声音；不支持其他 App 或系统画中画。")
                  .font(.caption).foregroundStyle(.secondary)
                Button("从文件选择视频") {
                  if lifecycle.requestSelection(active: phase == .active) { importing = true }
                }.disabled(active || draining || openTask != nil || lifecycle.pendingSelection || phase != .active)
                if openTask != nil {
                  ProgressView()
                  Button("取消读取视频") { close(); status = "已取消读取，可重新选择视频" }
                }
                if player != nil {
                  let caption = visibleCaption
                  if let preview, hasFreshFrame, configurationStillAuthorized { Image(uiImage: preview).resizable().scaledToFit().frame(maxHeight: 75).accessibilityLabel("实际 OCR 裁剪区域") }
                  Picker("显示", selection: languageBinding) {
                    ForEach(MediaSubtitleLanguage.allCases) { Text($0.label).tag($0) }
                  }.pickerStyle(.segmented)
                  Toggle("在视频画面显示字幕", isOn: $subtitlesOnVideo)
                  if subtitlesOnVideo {
                    Picker("字幕位置", selection: $subtitlesAtTop) {
                      Text("下方").tag(false); Text("上方").tag(true)
                    }.pickerStyle(.segmented)
                    HStack {
                      Text("字幕大小")
                      Slider(value: fontBinding, in: RegionVideoCaptionStyle.fontRange, step: 1).accessibilityLabel("字幕大小")
                      Text("\(Int(captionStyle.fontSize)) pt").monospacedDigit()
                    }
                    HStack {
                      Text("背景不透明度")
                      Slider(value: opacityBinding, in: RegionVideoCaptionStyle.opacityRange, step: 0.01).accessibilityLabel("背景不透明度")
                      Text("\(Int((captionStyle.opacity * 100).rounded()))%").monospacedDigit()
                    }
                  }
                  Toggle("原生播放器取帧（实验）", isOn: $preferDirectFrames)
                    .disabled(active || draining || openTask != nil || directGeometry == nil)
                  Text(directGeometry == nil ? "此视频使用兼容取帧（包括旋转、超高清或特殊画面几何）" : "取帧方式：\(frameRouteLabel)；实验模式异常时自动回退，下次启动生效。")
                    .font(.caption).foregroundStyle(.secondary)
                  Toggle("相同字幕画面减少 OCR（实验）", isOn: $preferIdenticalCropSkip)
                    .disabled(active || draining || openTask != nil)
                  Text("仅在已有稳定译文且裁剪像素一致时跳过一次；下次新帧强制识别。默认关闭，启动 OCR 时生效。")
                    .font(.caption).foregroundStyle(.secondary)
                  Button("恢复默认字幕设置") { resetPresentation() }.font(.caption)
                  // Preserve full text outside the player, including accessibility.
                  VStack(spacing: 4) {
                    if language != .translation { Text(caption.original).font(.subheadline) }
                    if language != .original { Text(caption.translated).font(.title3.bold()) }
                  }.frame(maxWidth: .infinity, minHeight: 64).padding(8)
                    .foregroundStyle(.white).background(.black, in: RoundedRectangle(cornerRadius: 8))
                  if active { Button("停止 OCR", role: .destructive) { stop(); status = "已停止识别" } }
                  else { Button("开始区域 OCR 翻译") { start() }.buttonStyle(.borderedProminent).disabled(draining || openTask != nil || phase != .active) }
                }
                Text("源语言：\(fromID)；目标：\(toID)。云端模式仅提交裁剪区域识别出的文字，可能产生费用。拖动进度后继续识别；停止或离开本页时停止识别。")
                  .font(.caption).foregroundStyle(.secondary)
              }.padding()
            }
          }
          if draining { Text("正在等待上一次识别或翻译退出…").font(.caption) }
          Text(status).font(.caption).foregroundStyle(.secondary).padding(.horizontal)
          if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red).padding(.horizontal) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      }.background { AppleFeatureTranslationHost(translator: apple) }
        .navigationTitle("视频区域 OCR（实验）").navigationBarTitleDisplayMode(.inline)
        .toolbar(expandedPlayer ? .hidden : .visible, for: .navigationBar)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { lifecycle.disappear(); close(); dismiss() } } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.movie, .data], allowsMultipleSelection: false, onCompletion: { result in
          guard lifecycle.consumeSelection(active: phase == .active) else { return }
          switch result {
          case .success(let urls): if let url = urls.first, urls.count == 1 { open(url) }
          case .failure: error = "无法选择视频"
          }
        }, onCancellation: { lifecycle.revokeSelection() })
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.timeJumpedNotification).receive(on: DispatchQueue.main)) { note in
          guard active, let item = player?.currentItem, let changed = note.object as? AVPlayerItem, item === changed else { return }
          // The scan's synchronous observer rotates the epoch even before
          // this main-thread update. Revoke the cue/request, but retain the
          // single scan owner and wait for any old translation to drain.
          // A delayed main-queue notification must not discard evidence
          // that already belongs to the new playback epoch.
          guard playbackEpoch?.permits(evidenceTicket) != true else { return }
          invalidateFrameEvidence(); status = Self.seekingStatus
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification).receive(on: DispatchQueue.main)) { note in
          guard active, let item = player?.currentItem, let ended = note.object as? AVPlayerItem, item === ended else { return }
          stop(); status = "视频播放结束，已停止 OCR"
        }
        .onChange(of: phase) { _, value in
          if value != .active { stop(); openTask?.cancel(); player?.pause(); status = "离开前台，已停止 OCR" }
          if value == .background { lifecycle.revokeSelection(); importing = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification).receive(on: DispatchQueue.main)) { _ in
          guard lifecycle.visible else { return }
          // Release the player too under explicit OS memory pressure. The scan
          // closure retains its own generator/lease until native work returns.
          close(); error = ""; status = "系统内存不足，已停止视频及 OCR；任务清理后请重新选择视频"
        }
        .onAppear { lifecycle.appear(); normalizePresentation() }
        .onDisappear { lifecycle.disappear(); close() }
    }
  }
  private func open(_ url: URL) {
    guard lifecycle.permitsWork(active: phase == .active), openTask == nil, scanTask == nil, translationTask == nil else { return }
    close(); error = ""; status = "正在读取视频"; let id = session
    openTask = Task {
      defer { openTask = nil }
      do {
        let opened = try await NativeProviderWait.playbackMetadata.run(timeout: .seconds(120)) {
          let retained = RegionVideoLease(url)
          defer { withExtendedLifetime(retained) {} }
          let asset = AVURLAsset(url: retained.url)
          let playable = try await asset.load(.isPlayable)
          try Task.checkCancellation()
          let duration = try await asset.load(.duration).seconds
          let tracks = try await asset.loadTracks(withMediaType: .video)
          try Task.checkCancellation()
          guard playable, duration.isFinite, duration > 0, !tracks.isEmpty else { throw AppError(message: "苹果原生播放器不支持这个视频或无法读取视频轨") }
          let geometry = await RegionDirectFrameGeometry.load(tracks)
          try Task.checkCancellation()
          return RegionOpenedVideo(lease: retained, asset: asset, geometry: geometry)
        }
        try Task.checkCancellation()
        guard session == id, lifecycle.permitsWork(active: phase == .active) else { return }
        directGeometry = opened.geometry
        if opened.geometry == nil { preferDirectFrames = false }
        lease = opened.lease; player = AVPlayer(playerItem: AVPlayerItem(asset: opened.asset)); status = "可播放；按开始启动 OCR"
      } catch { if session == id && !Task.isCancelled { self.error = error.localizedDescription; status = "打开失败" } }
    }
  }
  private func start() {
    guard !lifecycle.pendingSelection, scanTask == nil, translationTask == nil, openTask == nil, let player, let item = player.currentItem, let lease, lifecycle.permitsWork(active: phase == .active) else { return }
    guard fromID != toID, let target = Language.all.first(where: { $0.id == toID }) else { error = "请选择不同的目标语言"; return }
    let source = Language.all.first { $0.id == fromID }
    let selected: FeatureTranslationEngine
    do { selected = try FeatureTranslationEngine.resolve(engineID, providers: store.providers, current: store.current) }
    catch { self.error = error.localizedDescription; return }
    switch selected {
    case .apple: guard source != nil else { error = "Apple 翻译需要指定原文语言"; return }; cloud = nil
    case .cloud(let provider):
      do {
        guard store.configurationWritable, let key = KeyStore.availableKey(provider) else { throw AppError(message: "配置或密钥不可用，请解锁设备并检查设置后重试") }
        cloud = try RegionCloudConfiguration(provider: provider, key: key)
      }
      catch { self.error = error.localizedDescription; return }
    }
    guard let owner = MediaWorkerGate.shared.acquire() else { cloud = nil; error = "其他任务仍在处理或清理，请稍后重试"; return }
    // A decoder belongs to one scan, not the idle player. Keep only the
    // cancellation reference in view state; the task retains its local owner.
    let generator = AVAssetImageGenerator(asset: item.asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 1920, height: 1920)
    generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
    generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
    self.generator = generator
    let pixelRenderer = preferIdenticalCropSkip ? RegionOCRPixelRenderer() : nil
    let direct = preferDirectFrames ? directGeometry.map { RegionDirectFrameSource(item: item, geometry: $0) } : nil
    directSource = direct
    frameRouteLabel = direct == nil ? "兼容取帧" : "播放器直接取帧"
    gate.reset(); frameEvidence.reset(); engine = selected; error = ""; preview = nil; status = "正在启动 OCR"; let id = UUID(); session = id
    let epoch = RegionVideoPlaybackEpoch()
    scanItem = item; playbackEpoch = epoch; evidenceTicket = nil
    // Observe actual playback, not merely the requested playback rate.
    // The callback touches only the thread-safe epoch, never SwiftUI state.
    let observation = player.observe(\.timeControlStatus, options: [.initial, .new]) { _, change in
      epoch.update(playing: change.newValue == .playing)
    }
    let seekObservation = NotificationCenter.default.addObserver(forName: AVPlayerItem.timeJumpedNotification,
      object: item, queue: nil) { _ in epoch.discontinuity() }
    scanTask = Task {
      // Retain security scope until async frame/OCR operations really finish.
      defer {
        direct?.detach()
        if session == id { directSource = nil }
        NotificationCenter.default.removeObserver(seekObservation)
        observation.invalidate(); epoch.update(playing: false)
        withExtendedLifetime(lease) {}
        scanTask = nil
        if session == id { watchdogTask?.cancel(); watchdogTask = nil; operationWatch.reset(); self.generator = nil }
        if session == id { translationTask?.cancel(); apple.cancel(); gate.reset(); frameEvidence.reset(); evidenceTicket = nil; playbackEpoch = nil; scanItem = nil; preview = nil; cloud = nil; engine = nil }
        MediaWorkerGate.shared.release(owner)
      }
      do {
        if case .apple = selected, let source { try await apple.requireInstalled(from: source.id, to: target.id) }
        try Task.checkCancellation(); guard session == id else { return }
        status = "播放时持续识别区域字幕"
        var recovery = RegionVideoRecovery()
        var reuse = RegionVideoOCRReuse()
        var route = RegionVideoFrameRoute(direct: direct != nil)
        var previousTicket: UUID?
        while !Task.isCancelled, session == id, phase == .active {
          guard configurationStillAuthorized else { throw AppError(message: "翻译服务、密钥或偏好已变化，请重新启动 OCR") }
          guard player.currentItem === item, item.status != .failed else { throw AppError(message: "播放项目已改变或失败，已停止 OCR") }
          let iterationStarted = ProcessInfo.processInfo.systemUptime
          var accepted = false
          var duplicate = false
          var isOCR = false
          let sampleTicket = epoch.ticket()
          if previousTicket != sampleTicket {
            invalidateFrameEvidence(); recovery.interruptEvidence(); reuse.reset(); route.newEpoch(); previousTicket = sampleTicket
          }
          do {
            if epoch.permits(sampleTicket), hasReadyPlaybackItem, player.timeControlStatus == .playing, player.rate > 0 {
              let time = player.currentTime()
              if time.seconds.isFinite, time.seconds >= 0 {
                var directFrame: (image: CGImage, actualTime: CMTime)?
                if route.direct, let direct {
                  let sample = try await watched(.frame, session: id) { await direct.sample(at: time) }
                  guard epoch.permits(sampleTicket), hasReadyPlaybackItem, player.timeControlStatus == .playing, player.rate > 0 else {
                    invalidateFrameEvidence(); recovery.interruptEvidence()
                    try await Task.sleep(nanoseconds: RegionVideoScanCadence.minimumRest)
                    continue
                  }
                  switch sample {
                  case .frame(let image, let actualTime):
                    route.observe(.fresh); directFrame = (image, actualTime)
                  case .missing:
                    route.observe(.missing)
                  case .invalid:
                    route.observe(.invalid)
                  }
                  if !route.direct {
                    // A change of decoder is a change of evidence source.
                    // Never confirm a subtitle with one frame from each route.
                    direct.detach(); directSource = nil; frameRouteLabel = "已自动回退兼容取帧"
                    invalidateFrameEvidence(); recovery.interruptEvidence(); reuse.reset()
                  } else if directFrame == nil {
                    // No new buffer: do not OCR, advance evidence, or ask the
                    // compatibility decoder to decode on every missing frame.
                    if hasFreshFrame { launchTranslation(id: id, owner: owner, source: source, target: target) }
                    else { invalidateFrameEvidence(); recovery.interruptEvidence() }
                    let rest = gate.awaitingConfirmation && hasFreshFrame ? RegionVideoScanCadence.minimumRest : RegionVideoScanCadence.standard
                    try await Task.sleep(nanoseconds: rest)
                    continue
                  }
                }
                let frame: (image: CGImage, actualTime: CMTime)
                if let directFrame { frame = directFrame }
                else { frame = try await watched(.frame, session: id) { try await generator.image(at: time) } }
                try Task.checkCancellation(); guard session == id else { return }
                let pts = frame.actualTime.seconds
                let sampledAt = ProcessInfo.processInfo.systemUptime
                let delta = abs(player.currentTime().seconds - pts)
                if epoch.permits(sampleTicket), hasReadyPlaybackItem, player.timeControlStatus == .playing, player.rate > 0, delta.isFinite, delta <= 1.0 {
                  let decision = frameEvidence.classify(pts: pts, uptime: sampledAt)
                  switch decision {
                  case .invalid:
                    invalidateFrameEvidence()
                  case .duplicate:
                    // Reusing an already-decoded frame never counts as another OCR observation.
                    // A previously stable cue may launch after the old worker has drained.
                    if hasFreshFrame { duplicate = true; launchTranslation(id: id, owner: owner, source: source, target: target) }
                    else { invalidateFrameEvidence() }
                  case .newFrame, .newSequence:
                    if decision == .newSequence { invalidateFrameEvidence(); recovery.interruptEvidence(); reuse.reset() }
                    if let bounds = crop.pixelBounds(width: frame.image.width, height: frame.image.height), let cg = frame.image.cropping(to: bounds) {
                      let image = UIImage(cgImage: cg)
                      isOCR = true
                      var pixels: RegionVideoOCRPixels?
                      // Never skip the two independent OCR observations or an
                      // in-flight translation. The old evidence lease is NOT renewed.
                      if let pixelRenderer, decision == .newFrame, hasFreshFrame,
                         !gate.source.isEmpty, !gate.translation.isEmpty, !gate.awaitingConfirmation, gate.outstanding == nil {
                        pixels = try await watched(.ocr, session: id) { await pixelRenderer.snapshot(cg) }
                        try Task.checkCancellation(); guard session == id else { return }
                        let now = ProcessInfo.processInfo.systemUptime
                        let currentDelta = abs(player.currentTime().seconds - pts)
                        let stable = epoch.permits(sampleTicket) && hasReadyPlaybackItem && hasFreshFrame && currentDelta.isFinite && currentDelta <= 1 &&
                          !gate.source.isEmpty && !gate.translation.isEmpty && !gate.awaitingConfirmation && gate.outstanding == nil
                        if reuse.shouldSkip(pixels, epoch: sampleTicket, previousPTS: frameEvidence.pts,
                                            pts: pts, uptime: now, stableAndFresh: stable) {
                          // Do not call record, observeSubtitle, or launchTranslation.
                          // The next distinct frame must pass real OCR, even if identical.
                          try await Task.sleep(nanoseconds: RegionVideoScanCadence.standard)
                          continue
                        }
                        guard epoch.permits(sampleTicket), hasReadyPlaybackItem, player.timeControlStatus == .playing, player.rate > 0 else {
                          reuse.reset(); invalidateFrameEvidence(); recovery.interruptEvidence()
                          try await Task.sleep(nanoseconds: RegionVideoScanCadence.minimumRest)
                          continue
                        }
                      } else { reuse.reset() }
                      let lines = try await watched(.ocr, session: id) {
                        try await ImageOCR.positioned(image, languages: [source?.id, target.id].compactMap { $0 }, allowEmpty: true)
                      }
                      try Task.checkCancellation(); guard session == id else { return }
                      let currentDelta = abs(player.currentTime().seconds - pts)
                      let age = ProcessInfo.processInfo.systemUptime - sampledAt
                      if epoch.permits(sampleTicket), hasReadyPlaybackItem, player.timeControlStatus == .playing, player.rate > 0, currentDelta.isFinite, currentDelta <= 1.5,
                         age.isFinite, age >= 0, age <= RegionVideoFrameEvidence.maximumGap {
                        let recorded = frameEvidence.record(pts: pts, uptime: sampledAt)
                        if recorded == .newFrame || recorded == .newSequence {
                          if recorded == .newSequence { observeSubtitle("") }
                          accepted = true; evidenceTicket = sampleTicket
                          preview = image; observeSubtitle(lines.map(\.text).joined(separator: "\n"))
                          reuse.record(pixels, epoch: sampleTicket, pts: pts, uptime: sampledAt)
                          launchTranslation(id: id, owner: owner, source: source, target: target)
                        } else { invalidateFrameEvidence() }
                      } else { invalidateFrameEvidence() }
                    } else { invalidateFrameEvidence() }
                  }
                } else { invalidateFrameEvidence() }
              } else { invalidateFrameEvidence() }
            } else if hasRetainedFrameState { invalidateFrameEvidence() }
          } catch {
            // Never revive a stopped or backgrounded session. Cancellation is
            // not a transient decoding failure, even if SDK error codes overlap.
            try Task.checkCancellation()
            guard session == id, phase == .active else { return }
            invalidateFrameEvidence(); reuse.reset()
            // Errors from interrupted playback cannot spend the recovery budget.
            if !epoch.permits(sampleTicket), player.currentItem?.status != .failed,
               Self.isRecoverableLocalError(error, isOCR: isOCR) {
              recovery.interruptEvidence()
              try await Task.sleep(nanoseconds: 450_000_000)
              continue
            }
            guard player.currentItem?.status != .failed,
                  let delay = recovery.retryDelay(recoverable: Self.isRecoverableLocalError(error, isOCR: isOCR)) else { throw error }
            status = "视频取帧或 OCR 暂时失败，正在恢复（\(recovery.failures)/3）"
            try await Task.sleep(nanoseconds: delay)
            try Task.checkCancellation()
            // Loop rechecks provider, playback and session before
            // taking a NEW frame. No stale image or cloud request is retried.
            continue
          }
          if accepted {
            let recovered = recovery.acceptedFrame()
            if recovered || (status == Self.seekingStatus && !recovery.recovering) { status = "播放时持续识别区域字幕" }
          } else if !duplicate { recovery.interruptEvidence(); reuse.reset() }
          let delay = RegionVideoScanCadence.delay(started: iterationStarted,
            finished: ProcessInfo.processInfo.systemUptime,
            awaitingConfirmation: gate.awaitingConfirmation && (accepted || duplicate) && hasFreshFrame,
            playing: epoch.permits(sampleTicket) && player.timeControlStatus == .playing && player.rate > 0,
            recovering: recovery.recovering)
          try await Task.sleep(nanoseconds: delay)
        }
      } catch { if session == id && !Task.isCancelled { self.error = error.localizedDescription; status = "OCR 已停止" } }
    }
    // Independent of the potentially suspended native call. All state remains
    // on MainActor; neither a timeout nor a stop releases the scan owner early.
    watchdogTask = Task {
      while !Task.isCancelled, session == id, phase == .active {
        let now = ProcessInfo.processInfo.systemUptime
        if operationWatch.expired(uptime: now) {
          stop(); error = "视频取帧或 OCR 超时；等待原生任务退出后可重新启动"; status = "OCR 已停止"
          return
        }
        if !hasFreshFrame && hasRetainedFrameState {
          invalidateFrameEvidence()
        }
        do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
      }
    }
  }
  private func watched<T>(_ kind: RegionVideoOperationWatch.Kind, session id: UUID,
                          work: () async throws -> T) async throws -> T {
    try Task.checkCancellation()
    guard session == id, phase == .active,
          let ticket = operationWatch.begin(kind, uptime: ProcessInfo.processInfo.systemUptime) else { throw CancellationError() }
    defer { operationWatch.finish(ticket) }
    do {
      let result = try await work()
      try Task.checkCancellation()
      guard session == id, phase == .active else { throw CancellationError() }
      guard operationWatch.permits(ticket, uptime: ProcessInfo.processInfo.systemUptime) else {
        throw AppError(message: "视频取帧或 OCR 超时，请重新启动")
      }
      return result
    } catch {
      try Task.checkCancellation()
      guard session == id, phase == .active else { throw CancellationError() }
      // A late native error must not enter the 9R transient retry path.
      guard operationWatch.permits(ticket, uptime: ProcessInfo.processInfo.systemUptime) else {
        throw AppError(message: "视频取帧或 OCR 超时，请重新启动")
      }
      throw error
    }
  }
  private static func isRecoverableLocalError(_ error: Error, isOCR: Bool) -> Bool {
    guard !(error is CancellationError) else { return false }
    let native = error as NSError
    if isOCR {
      // Vision internal failure only; invalid inputs, memory and cancellation
      // remain terminal. Do not retry unknown or wrapped error domains.
      return native.domain == VNErrorDomain && native.code == VNErrorCode.internalError.rawValue
    }
    guard native.domain == AVFoundationErrorDomain else { return false }
    return [AVError.Code.noImageAtTime, .operationInterrupted, .decoderTemporarilyUnavailable]
      .contains { $0.rawValue == native.code }
  }
  private var hasReadyPlaybackItem: Bool {
    guard let item = scanItem, player?.currentItem === item else { return false }
    return item.status == .readyToPlay
  }
  private var configurationStillAuthorized: Bool {
    guard let engine,
          (try? FeatureTranslationEngine.resolve(engineID, providers: store.providers, current: store.current)) == engine else { return false }
    switch engine {
    case .apple: return true
    case .cloud(let provider):
      guard store.configurationWritable, let cloud, let key = KeyStore.availableKey(provider) else { return false }
      return cloud.matches(provider: provider, key: key)
    }
  }
  private var hasFreshFrame: Bool {
    guard phase == .active, hasReadyPlaybackItem, let player, player.timeControlStatus == .playing,
          playbackEpoch?.permits(evidenceTicket) == true else { return false }
    return frameEvidence.permits(playbackTime: player.currentTime().seconds,
      uptime: ProcessInfo.processInfo.systemUptime, playing: player.rate > 0)
  }
  private var visibleCaption: RegionVideoCaption {
    let configured = active && hasFreshFrame && configurationStillAuthorized
    return gate.videoCaption(authorized: active && lifecycle.visible && hasFreshFrame && configured,
      showOriginal: language != .translation, showTranslation: language != .original)
  }
  private var presentationMenu: some View {
    Menu {
      Picker("显示语言", selection: languageBinding) {
        ForEach(MediaSubtitleLanguage.allCases) { Text($0.label).tag($0) }
      }
      Toggle("显示画内字幕", isOn: $subtitlesOnVideo)
      Picker("位置", selection: $subtitlesAtTop) {
        Text("下方").tag(false); Text("上方").tag(true)
      }
      Menu("字号：\(Int(captionStyle.fontSize)) pt") {
        Button("增大 2 pt") { fontBinding.wrappedValue = captionStyle.fontSize + 2 }
          .disabled(captionStyle.fontSize >= RegionVideoCaptionStyle.fontRange.upperBound)
        Button("缩小 2 pt") { fontBinding.wrappedValue = captionStyle.fontSize - 2 }
          .disabled(captionStyle.fontSize <= RegionVideoCaptionStyle.fontRange.lowerBound)
      }
      Menu("背景不透明度：\(Int((captionStyle.opacity * 100).rounded()))%") {
        Button("增加 10%") { opacityBinding.wrappedValue = ((captionStyle.opacity * 100).rounded() + 10) / 100 }
          .disabled(captionStyle.opacity >= 1)
        Button("减少 10%") { opacityBinding.wrappedValue = ((captionStyle.opacity * 100).rounded() - 10) / 100 }
          .disabled(captionStyle.opacity <= 0)
      }
      Button("恢复默认字幕设置") { resetPresentation() }
    } label: {
      Image(systemName: "textformat.size").accessibilityLabel("字幕显示设置")
    }
  }
  private func videoCaptionOverlay(_ caption: RegionVideoCaption) -> some View {
    let style = captionStyle
    return VStack(spacing: 3) {
      if !caption.original.isEmpty {
        Text(caption.original).font(.system(size: CGFloat(style.originalFontSize), weight: .medium)).lineLimit(2)
      }
      if !caption.translated.isEmpty {
        Text(caption.translated).font(.system(size: CGFloat(style.fontSize), weight: .semibold)).lineLimit(2)
      }
    }
    .multilineTextAlignment(.center)
    .foregroundStyle(.white)
    .padding(.horizontal, 10).padding(.vertical, 6)
    .background(.black.opacity(style.opacity), in: RoundedRectangle(cornerRadius: 8))
  }
  // An idle poll must not repeatedly write empty SwiftUI state. Include
  // evidence-only frames (even when OCR found no text) in the revocation test.
  private var hasRetainedFrameState: Bool {
    frameEvidence.pts != nil || evidenceTicket != nil || preview != nil ||
      !gate.source.isEmpty || !gate.translation.isEmpty
  }
  private func invalidateFrameEvidence() {
    frameEvidence.reset(); evidenceTicket = nil; observeSubtitle(""); preview = nil
  }
  private func observeSubtitle(_ text: String) {
    gate.observe(text)
    if gate.needsCancellation, let task = translationTask { task.cancel() }
  }
  private func launchTranslation(id: UUID, owner: UUID, source: Language?, target: Language) {
    guard hasFreshFrame, translationTask == nil, let engine, configurationStillAuthorized else { return }
    let isCloud: Bool
    if case .cloud = engine { isCloud = true } else { isCloud = false }
    guard let request = gate.nextVideoRequest(cloud: isCloud, uptime: ProcessInfo.processInfo.systemUptime) else { return }
    guard let child = MediaWorkerGate.shared.acquireChild(of: owner) else { gate.fail(request); stop(); error = "任务所有权失效，请重新启动 OCR"; return }
    let configuration = cloud
    translationTask = Task {
      defer {
        if session == id { gate.fail(request) }
        translationTask = nil; MediaWorkerGate.shared.release(child)
      }
      do {
        try Task.checkCancellation()
        guard session == id else { return }
        guard gate.isCurrent(request) else { gate.fail(request); return }
        guard hasFreshFrame else { invalidateFrameEvidence(); gate.fail(request); return }
        guard (try? FeatureTranslationEngine.resolve(engineID, providers: store.providers, current: store.current)) == engine else { throw AppError(message: "翻译服务已变化，请重新启动 OCR") }
        let output: String
        switch engine {
        case .apple:
          guard let source else { throw AppError(message: "原文语言缺失") }
          output = try await apple.translate(request.source, from: source.id, to: target.id)
        case .cloud(let provider):
          guard store.configurationWritable, let configuration, KeyStore.availableKey(provider).map({ configuration.matches(provider: provider, key: $0) }) == true else { throw AppError(message: "云端密钥或翻译偏好已变化，请重新启动 OCR") }
          output = try await configuration.translate(request.source, from: source?.english ?? "the automatically detected source language", to: target.english) {
            self.session == id && self.phase == .active && !Task.isCancelled && self.hasFreshFrame && self.gate.isCurrent(request) && self.store.configurationWritable &&
              KeyStore.availableKey(provider).map({ configuration.matches(provider: provider, key: $0) }) == true &&
              (try? FeatureTranslationEngine.resolve(self.engineID, providers: self.store.providers, current: self.store.current)) == engine
          }
          try Task.checkCancellation()
          guard store.configurationWritable, KeyStore.availableKey(provider).map({ configuration.matches(provider: provider, key: $0) }) == true else { throw AppError(message: "云端密钥或翻译偏好已变化，请重新启动 OCR") }
        }
        try Task.checkCancellation(); guard session == id, gate.isCurrent(request) else { return }
        guard hasFreshFrame else { invalidateFrameEvidence(); return }
        guard (try? FeatureTranslationEngine.resolve(engineID, providers: store.providers, current: store.current)) == engine else { throw AppError(message: "翻译服务已变化，请重新启动 OCR") }
        guard !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, output.utf8.count <= RegionSubtitleGate.byteLimit else { throw AppError(message: "译文无效，已停止以避免重复请求") }
        gate.finish(request, output: output)
      } catch {
        guard session == id, !Task.isCancelled else { return }
        if !gate.isCurrent(request) { gate.fail(request); return }
        if !hasFreshFrame { invalidateFrameEvidence(); gate.fail(request); return }
        gate.fail(request); stop(); self.error = error.localizedDescription; status = "翻译失败，已停止；不会自动切换引擎"
      }
    }
  }
  private func stop() {
    session = UUID(); playbackEpoch?.update(playing: false); playbackEpoch = nil; evidenceTicket = nil; scanItem = nil
    watchdogTask?.cancel(); watchdogTask = nil; operationWatch.reset()
    scanTask?.cancel(); translationTask?.cancel()
    directSource?.detach(); directSource = nil; frameRouteLabel = "兼容取帧"
    generator?.cancelAllCGImageGeneration(); generator = nil; apple.cancel(); gate.reset(); frameEvidence.reset(); preview = nil; engine = nil; cloud = nil
  }
  private func close() {
    lifecycle.revokeSelection(); importing = false; expandedPlayer = false
    stop(); openTask?.cancel(); player?.pause(); player?.replaceCurrentItem(with: nil); player = nil; lease = nil; directGeometry = nil
  }
}
