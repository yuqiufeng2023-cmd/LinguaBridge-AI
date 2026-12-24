import SwiftUI
import ReplayKit
import UIKit
import Combine

// MARK: - ClusterD pure cross-app support text (extracted by region smoke)
// Cross-app PiP subtitles support Latin-script sources translated to
// Chinese only (RegionDynamicApplePair). The UI states that range up front
// and names the current pair when it falls outside it, instead of leaving
// disabled buttons unexplained or substituting another language silently.
enum RegionCrossAppSupportText {
  static var supportRange: String {
    let sources = RegionDynamicApplePair.Source.allCases.map(\.label).joined(separator: "、")
    let targets = RegionDynamicApplePair.Target.allCases.map(\.label).joined(separator: "、")
    return "跨应用字幕当前支持：\(sources)（拉丁文字）原文 → \(targets)。其他语言组合暂不支持，不会自动替换语言。"
  }
  static func unsupported(sourceName: String, targetName: String) -> String {
    "当前区域语言（\(sourceName) → \(targetName)）不在跨应用字幕支持范围内：暂限拉丁文字原文译为中文。请把区域语言改到受支持组合，或关闭“跨应用字幕跟随区域语言及引擎”后在下方明确选择受支持的原文与译文；不会自动替换语言。"
  }
}
// MARK: - ClusterD pure cross-app support text end

// Always read current UIKit traits at the authorization boundary. Unlike a
// captured SwiftUI value, this remains current inside an attached PiP callback.
// This is an app-scene check, not a system-wide recording detector.
@MainActor private enum RegionSceneCaptureStatus {
  static var permitsIndependentCapture: Bool {
    let states: [RegionSceneCaptureEvidence] = UIApplication.shared.connectedScenes.compactMap { scene in
      guard let windowScene = scene as? UIWindowScene else { return nil }
      switch windowScene.traitCollection.sceneCaptureState {
      case .inactive: return .inactive
      case .active: return .active
      case .unspecified: return .unknown
      @unknown default: return .unknown
      }
    }
    return RegionSceneCapturePolicy.permitsIndependentCapture(states)
  }
}

struct RegionSystemPicker: UIViewRepresentable {
  let extensionID: String
  func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
    let view = RPSystemBroadcastPickerView(frame: .zero)
    view.preferredExtension = extensionID
    view.showsMicrophoneButton = false
    return view
  }
  func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) { uiView.preferredExtension = extensionID }
}
private enum RegionPiPSelection: Identifiable {
  case demo(UUID)
  case caption(RegionPiPCaption)
  case probe(RegionCaptureConfig, RegionDynamicCloudAuthorization?)
  var id: UUID { switch self { case .demo(let id): return id; case .caption(let caption): return caption.id; case .probe(let config, _): return config.id } }
}
private struct RegionCapturePollKey: Equatable {
  let id: UUID?
  let phase: ScenePhase
}
@MainActor struct RegionCaptureView: View {
  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var store: Store
  @Environment(\.scenePhase) private var phase
  @Environment(\.isSceneCaptured) private var sceneCaptured
  let crop: ScreenCropRegion
  @AppStorage("regionSourceV110") private var sourceID = "it-IT"
  @AppStorage("regionTargetV110") private var targetID = "zh-CN"
  @AppStorage("regionEngineV110") private var regionEngineID = FeatureTranslationEngine.currentID
  @AppStorage("broadcastRegionEngineV110") private var independentEngineID = FeatureTranslationEngine.appleID
  @AppStorage("broadcastFollowsRegionV110") private var followsRegion = true
  // Subtitle settings are adjusted on the region page; same keys as the
  // region mode page so both places stay in sync.
  @AppStorage("screenSubtitleSizeV110") private var subtitleSize = 20.0
  @AppStorage("screenSubtitleWidthV110") private var subtitleWidth = 0.94
  @AppStorage("screenSubtitleHeightV110") private var subtitleHeight = 0.13
  @AppStorage("screenSubtitleOpacityV110") private var subtitleOpacity = 0.8
  @AppStorage(RegionPiPCaptionStyle.sizeKey) private var pipSubtitleSize = RegionPiPCaptionStyle.Size.automatic.rawValue
  @AppStorage(RegionPiPCaptionStyle.themeKey) private var pipSubtitleTheme = RegionPiPCaptionStyle.Theme.whiteOnBlack.rawValue
  private var engineID: String {
    RegionEngineLink.selection(region: regionEngineID, independent: independentEngineID, followsRegion: followsRegion)
  }
  private var resolvedEngine: FeatureTranslationEngine? {
    try? FeatureTranslationEngine.resolve(engineID, providers: store.providers, current: store.current)
  }
  private var engineDescription: String { resolvedEngine?.displayName ?? "已选引擎不可用，请重新选择" }
  @StateObject private var apple = AppleFeatureTranslator()
  @State private var consumer = RegionCaptureConsumer(requireCueID: true)
  @State private var relay = RegionCaptionRelay()
  @State private var captionRenderer = RegionForegroundCaptionRenderer()
  @State private var translationTask: Task<Void, Never>?
  @State private var translationDeadline: RegionForegroundRequestDeadline?
  @State private var translationRetiring = false
  @State private var returnTicket: RegionOfflineReturn?
  @State private var returnText: String?
  @State private var returnMessage = ""
  @State private var translationOwner: UUID?
  @State private var translationGeneration = UUID()
  @State private var translationEnabled = false
  @State private var selectedEngine: FeatureTranslationEngine?
  @State private var selectedTargetID: String?
  @State private var selectedCloud: RegionCloudConfiguration?
  @State private var pendingCloud: RegionCloudConfiguration?
  @State private var status = "翻译未启动"
  @State private var cloudConfirmation = false
  @State private var pendingCloudEngine: FeatureTranslationEngine?
  @State private var pendingCloudTargetID: String?
  @State private var pendingCloudRun: RegionCaptureRun?
  @State private var translationRun: RegionCaptureRun?
  @State private var lastRegionHistoryKey = ""
  private var foregroundActive: Bool {
    phase == .active && UIApplication.shared.applicationState == .active
  }
  @State private var pendingCloudTicket: UUID?
  @State private var pipSelection: RegionPiPSelection?
  @State private var dynamicCloudProviderID = ""
  @State private var dynamicCloudPending: RegionDynamicCloudAuthorization?
  @State private var dynamicCloudConfirmation = false
  @State private var dynamicSource = RegionDynamicApplePair.Source.italian
  @State private var dynamicTarget = RegionDynamicApplePair.Target.simplified
  @State private var dynamicPackRequest: RegionDynamicPackTicket?
  @State private var dynamicPackStatus = ""
  @State private var showDynamicPacks = false
  @State private var dynamicFollowsRegion = true
  private var dynamicPair: RegionDynamicApplePair? {
    if dynamicFollowsRegion { return RegionDynamicApplePair.resolve(source: sourceID, target: targetID) }
    return .init(source: dynamicSource, target: dynamicTarget)
  }
  private var dynamicProvider: Provider? {
    RegionEngineLink.dynamicProvider(followsRegion: dynamicFollowsRegion, inherited: resolvedEngine,
      independentID: dynamicCloudProviderID, providers: store.providers)
  }
  private var dynamicAppleAllowed: Bool {
    RegionEngineLink.allowsDynamicApple(followsRegion: dynamicFollowsRegion, inherited: resolvedEngine)
  }
  private var canCheckDynamicPacks: Bool {
    foregroundActive && !sceneCaptured && armed == nil && !translationEnabled && translationTask == nil && pipSelection == nil && !showDynamicPacks && channel?.configurationIsAbsent == true && RegionSceneCaptureStatus.permitsIndependentCapture
  }
  @State private var livePiPRequested = false
  @State private var landscape = true
  @State private var contentDeduplication = false
  #if !targetEnvironment(simulator) && canImport(ScreenCaptureKit) && LINGUABRIDGE_SCK_PROBE
  @State private var showNativeProbe = false
  #endif
  @State private var armed: RegionCaptureConfig?
  @State private var snapshot: RegionCaptureSnapshot?
  @State private var captureStatus = "未启动"
  @State private var lifecycle = RegionCaptureLifecycle()
  @State private var seenCapture = false
  @State private var error = ""
  // P2-E: nil keeps the screenshot-calibrated crop; a preset overrides it
  // for the next armed session only (the screenshot page is untouched).
  @State private var cropPreset: RegionCropPreset?
  // Dragged frame (move inside / resize by corners) overrides presets.
  @State private var customCropRect: CGRect?
  private var effectiveCropRect: CGRect {
    customCropRect ?? cropPreset?.rect ?? CGRect(x: crop.x, y: crop.y, width: crop.width, height: crop.height)
  }
  private var cropRectBinding: Binding<CGRect> {
    Binding(get: { effectiveCropRect },
            set: { customCropRect = PhotoCropGeometry.clampedNormalized($0); cropPreset = nil })
  }
  // P2-E: host-side broadcast lifecycle sync + bounded frame consumption.
  @State private var broadcastTracker = RegionBroadcastStateTracker()
  @State private var crossAppEnded = false
  // Real PiP playback lifecycle reported by the PiP sheet's model; reset
  // whenever the sheet is dismissed so a stale session cannot read as live.
  @State private var pipPlayback = RegionPiPPlaybackTracker()
  @State private var frameQueue = RegionFrameGate<RegionCaptureSnapshot>(capacity: 2)
  @State private var lastOfferedFrameTime: TimeInterval?
  private var crossAppState: RegionCrossAppCaptionState {
    RegionCrossAppCaptionState.derive(
      active: armed != nil && broadcastTracker.state == .running && snapshot?.state == .running,
      playing: pipPlayback.isFlowing, sessionExists: armed != nil || pipSelection != nil,
      ended: crossAppEnded || pipPlayback.terminated, broadcast: broadcastTracker.state)
  }
  private func regionLanguageName(_ id: String) -> String {
    Language.all.first(where: { $0.id == id })?.name ?? id
  }
  private var channel: RegionCaptureChannel? {
    let configured = Bundle.main.object(forInfoDictionaryKey: "RegionCaptureGroup") as? String
    return RegionCaptureChannel.sharedContainer(configured: configured, lookup: {
      FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
    }).map { RegionCaptureChannel(directory: $0) }
  }
  var body: some View {
    NavigationStack { captureLifecycle }
  }
  private var captureForm: some View {
      Form {
        captureSection
        foregroundSection
        subtitleSection
        offlineReturnSection
        livePiPSection
        independentPiPSection
        channelSection
      }.background { AppleFeatureTranslationHost(translator: apple) }
        .navigationTitle("跨应用区域翻译")
        .onAppear {
          if independentEngineID.isEmpty { independentEngineID = FeatureTranslationEngine.appleID }
        }
        .safeAreaInset(edge: .bottom) {
          HStack(spacing: 12) {
            Button { if armed == nil { prepare() } } label: {
              Label("开始区域翻译", systemImage: "crop")
                .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 12)
            }.buttonStyle(.borderedProminent)
              .disabled(channel == nil || !foregroundActive || sceneCaptured || pipSelection != nil)
            if armed != nil, let bundle = Bundle.main.bundleIdentifier {
              RegionSystemPicker(extensionID: bundle + ".BroadcastOCR").frame(width: 50, height: 50)
            }
          }.padding(.horizontal, 16).padding(.vertical, 8).background(.bar)
        }
  }
  private var capturePresentation: some View {
    captureForm
        .sheet(item: $pipSelection, onDismiss: { pipPlayback = RegionPiPPlaybackTracker() }) { selection in
          switch selection {
          case .demo: RegionPiPPreview(captureStopped: { channel?.configurationIsAbsent == true && RegionSceneCaptureStatus.permitsIndependentCapture }, onPlaybackChange: { pipPlayback = $0 })
          case .caption(let caption): RegionPiPPreview(caption: caption, captureStopped: { channel?.configurationIsAbsent == true && RegionSceneCaptureStatus.permitsIndependentCapture }, onPlaybackChange: { pipPlayback = $0 })
          case .probe(let config, let cloud):
            if let channel {
              RegionPiPPreview(probeConfig: config, probeChannel: channel, dynamicCloud: cloud, cloudStillAuthorized: {
                dynamicAuthorizationCurrent(config, cloud: cloud)
              }, captureStopped: {
                RegionPiPProbe.allows(expected: config, actual: channel.config()) &&
                  (!config.isAppleDynamicDiagnostic || dynamicAuthorizationCurrent(config, cloud: cloud))
              }, onPlaybackChange: { pipPlayback = $0 })
            } else { Text("共享容器不可用，请返回重试") }
          }
        }
        .sheet(isPresented: $showDynamicPacks) {
          if let pair = dynamicPair, dynamicAppleAllowed {
            OfflineTranslationView(initial: "", fromID: pair.source.rawValue, toID: pair.target.rawValue).environmentObject(store)
          } else { Text("所选离线语言组合已失效，请返回重新选择") }
        }
  }
  private var captureConfiguration: some View {
    capturePresentation
        .task(id: dynamicPackRequest) {
          guard let ticket = dynamicPackRequest else { return }
          await checkDynamicPacks(ticket)
        }
        .onChange(of: dynamicPair) { _, _ in invalidateDynamicApproval() }
        .onChange(of: dynamicProvider) { _, _ in invalidateDynamicApproval() }
        .onChange(of: dynamicAppleAllowed) { _, _ in invalidateDynamicApproval() }
        .onChange(of: dynamicFollowsRegion) { _, _ in invalidateDynamicApproval() }
        .onChange(of: sourceID) { _, _ in invalidateRegionLanguages() }
        .onChange(of: targetID) { _, _ in invalidateRegionLanguages() }
        .confirmationDialog("允许将识别区域的文字发送到选定云端翻译服务？", isPresented: $cloudConfirmation, titleVisibility: .visible, presenting: pendingCloudTicket) { ticket in
          Button("允许本次前台翻译") { confirmCloudTranslation(ticket: ticket) }
          Button("取消", role: .cancel) { if pendingCloudTicket == ticket { cancelTranslation() } }
        } message: { _ in
          Text("\(pendingCloudEngine?.displayName ?? "翻译服务已失效") · \(armed?.language ?? "—") → \(pendingCloudTargetID ?? "—")")
        }
        .onChange(of: engineID) { _, _ in
          clearReturn(); invalidateDynamicApproval()
          if pendingCloudRun != nil || translationEnabled {
            cancelTranslation(); status = "翻译服务已变化；请重新启用翻译"
          }
        }
  }
  private var captureToolbar: some ToolbarContent {
    ToolbarItem(placement: .confirmationAction) { Button("完成") { stop(); dismiss() } }
  }
  private var captureLifecycle: some View {
    captureConfiguration
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
          // SwiftUI can deliver scenePhase after a provider continuation.
          cancelDynamicPackCheck(); dynamicCloudPending = nil; dynamicCloudConfirmation = false
          lifecycle.suspend()
          if returnTicket?.claimed == true { clearReturn() }
          if translationEnabled || pendingCloudRun != nil { cancelTranslation() }
          snapshot = nil
        }
        .onChange(of: phase) { old, value in
          if value != .active, returnTicket?.claimed == true { clearReturn() }
          if value == .background { returnTicket?.depart(at: Date().timeIntervalSince1970) }
          if old == .background {
            let now = Date().timeIntervalSince1970
            let tick = ProcessInfo.processInfo.systemUptime
            // No translation or display until foregroundActive. Reading once
            // here can beat the next portrait frame from the host itself.
            if value == .inactive, returnTicket?.away == true, let armed,
              engineID == FeatureTranslationEngine.appleID {
              let frame = channel?.latest(for: armed, now: now)
              returnTicket?.reenter(at: now, uptime: tick, config: armed, frame: frame)
            } else {
              returnTicket?.reenter(at: now, uptime: tick)
            }
          }
          if value != .active { cancelDynamicPackCheck(); dynamicCloudPending = nil; dynamicCloudConfirmation = false; lifecycle.suspend(); cancelTranslation(); snapshot = nil; captureStatus = "前台翻译已暂停；系统广播可能仍在运行" }
        }
        .toolbar { captureToolbar }
        .task(id: RegionCapturePollKey(id: armed?.id, phase: phase)) { await pollCurrentCapture() }
        .onChange(of: sceneCaptured) { _, _ in
          if phase == .active, let armed, let channel { pollCapture(armed, channel: channel) }
        }
        .onDisappear { stop() }
  }
  private func pollCurrentCapture() async {
          if phase == .inactive, let id = returnTicket?.id {
            do { try await Task.sleep(nanoseconds: 4_000_000_000) } catch { return }
            if !Task.isCancelled, returnTicket?.id == id { returnTicket?.discardTransitionFrame() }
            return
          }
          guard phase == .active, let armed, let channel else { return }
          while !Task.isCancelled {
            guard phase == .active, self.armed == armed else { return }
            pollCapture(armed, channel: channel)
            let interval = RegionForegroundPollPolicy.intervalNanoseconds(enabled: translationEnabled,
              awaitingConfirmation: consumer.gate.awaitingConfirmation, workerActive: translationTask != nil)
            do { try await Task.sleep(nanoseconds: interval) } catch { return }
          }
  }
  @ViewBuilder private var captureSection: some View {
        Section("跨应用区域翻译 · 系统广播") {
          Text("系统广播可采集其他 App 的画面。采集扩展仅对选定区域执行本机 OCR，不保存屏幕图像、不处理音频、扩展本身不发送网络请求。避免打开含隐私信息的页面。开始后切到其他 App，译文字幕可以画中画小窗显示（见下方“跨应用区域翻译（画中画字幕）”）；结束时请在本页停止并在控制中心停止系统广播。连续前台翻译离开本 App 即停止。")
            .font(.footnote)
          Text("跨应用字幕状态：\(crossAppState.label)").font(.caption)
          if #available(iOS 27.0, *) {
            Text("默认仍使用兼容广播扩展。iOS 27 的 ScreenCaptureKit 实验路径默认关闭；后台连续翻译与新版字幕浮窗仅在显式实验构建中可选，尚未通过真机验证。")
              .font(.caption).foregroundStyle(.secondary)
          }
          #if !targetEnvironment(simulator) && canImport(ScreenCaptureKit) && LINGUABRIDGE_SCK_PROBE
          if #available(iOS 27.0, *) {
            Button("原生采集与本机 OCR / 离线或在线接译（实验）") {
              guard foregroundActive, armed == nil, pipSelection == nil, translationTask == nil,
                channel?.configurationIsAbsent == true, RegionSceneCaptureStatus.permitsIndependentCapture else { return }
              showNativeProbe = true
            }.disabled(!foregroundActive || sceneCaptured || armed != nil || pipSelection != nil || translationTask != nil)
            .sheet(isPresented: $showNativeProbe) {
              RegionNativeCaptureProbeView(ocrConfig: RegionCaptureConfig(id: UUID(), armedAt: Date().timeIntervalSince1970,
                x: crop.x, y: crop.y, width: crop.width, height: crop.height, landscape: landscape, language: sourceID,
                diagnosticsOnly: true, ocrDiagnostic: true), translationPair: resolvedEngine == .apple ? RegionDynamicApplePair.resolve(source: sourceID, target: targetID) : nil,
                cloudPair: nativeCloudProvider == nil ? nil : RegionDynamicApplePair.resolve(source: sourceID, target: targetID),
                makeCloudAuthorization: { try makeNativeCloudAuthorization() },
                cloudStillAuthorized: { [store] ticket in
                  // Read live settings at each request boundary rather than a
                  // snapshot captured when the SwiftUI sheet was presented.
                  let defaults = UserDefaults.standard
                  let source = defaults.string(forKey: "regionSourceV110") ?? "it-IT"
                  let target = defaults.string(forKey: "regionTargetV110") ?? "zh-CN"
                  let follows = defaults.object(forKey: "broadcastFollowsRegionV110") == nil || defaults.bool(forKey: "broadcastFollowsRegionV110")
                  let selection = RegionEngineLink.selection(region: defaults.string(forKey: "regionEngineV110") ?? FeatureTranslationEngine.currentID,
                    independent: defaults.string(forKey: "broadcastRegionEngineV110") ?? FeatureTranslationEngine.appleID, followsRegion: follows)
                  guard store.configurationWritable,
                    case .cloud(let provider)? = try? FeatureTranslationEngine.resolve(selection, providers: store.providers, current: store.current),
                    let key = KeyStore.availableKey(provider) else { return false }
                  return ticket.matches(sessionID: ticket.sessionID, sourceID: source, targetID: target, provider: provider, key: key)
                }, appleStillAuthorized: { [store] pair in
                  let defaults = UserDefaults.standard
                  let source = defaults.string(forKey: "regionSourceV110") ?? "it-IT"
                  let target = defaults.string(forKey: "regionTargetV110") ?? "zh-CN"
                  let follows = defaults.object(forKey: "broadcastFollowsRegionV110") == nil || defaults.bool(forKey: "broadcastFollowsRegionV110")
                  let selection = RegionEngineLink.selection(region: defaults.string(forKey: "regionEngineV110") ?? FeatureTranslationEngine.currentID,
                    independent: defaults.string(forKey: "broadcastRegionEngineV110") ?? FeatureTranslationEngine.appleID, followsRegion: follows)
                  guard store.configurationWritable,
                    case .apple? = try? FeatureTranslationEngine.resolve(selection, providers: store.providers, current: store.current) else { return false }
                  return RegionDynamicApplePair.resolve(source: source, target: target) == pair
                }, acquireLease: {
                guard foregroundActive, armed == nil, pipSelection == nil, translationTask == nil,
                  channel?.configurationIsAbsent == true, RegionSceneCaptureStatus.permitsIndependentCapture,
                  let lease = MediaWorkerGate.shared.acquire() else { return nil }
                return (root: lease, release: { MediaWorkerGate.shared.release(lease) })
              })
            }
          }
          #elseif targetEnvironment(simulator) && LINGUABRIDGE_SCK_PROBE
          Text("原生 ScreenCaptureKit 采集需要 iOS 27 或更新版本的实体设备；当前模拟器仅验证应用、扩展和兼容路径。")
            .font(.caption).foregroundStyle(.secondary)
          #endif
          Text("采集状态只能检测本 App 的场景，不代表其他 App 未在录屏。准备或清理前请在控制中心确认没有其他广播。")
            .font(.caption).foregroundStyle(.secondary)
          if channel == nil {
            Text("共享容器不可用：请检查主 App 与广播扩展的全能签 App Group 权限是否一致。跨应用广播暂不可用；返回屏幕翻译页仍可使用截图区域翻译。")
              .font(.footnote).foregroundStyle(.secondary)
          }
          Toggle("目标画面为横屏", isOn: $landscape).disabled(armed != nil)
          Toggle("相同画面减少识别", isOn: $contentDeduplication)
            .disabled(armed != nil || pipSelection != nil || dynamicPackRequest != nil || dynamicCloudConfirmation)
          Text("仅用于普通区域和跨应用字幕的快速识别。字幕稳定且选区像素摘要相同时，最多跳过一次识别。画面持续变化时，暂停比对最长 2 秒，照常识别。摘要仅留在扩展内存中。").font(.caption)
          Text("识别区域预设").font(.caption)
          HStack {
            Button("沿用校准") { cropPreset = nil; customCropRect = nil }
              .disabled(armed != nil || pipSelection != nil)
            ForEach(RegionCropPreset.allCases, id: \.self) { preset in
              Button(preset.label) { cropPreset = preset; customCropRect = nil }
                .disabled(armed != nil || pipSelection != nil)
            }
          }.buttonStyle(.borderless)
          Text(cropPreset.map { "当前预设：\($0.label)（区域 \(Int(effectiveCropRect.width * 100))% × \(Int(effectiveCropRect.height * 100))%）。方向不匹配时暂停识别。原文：\(sourceID)" } ?? "区域沿用截图校准；方向不匹配时暂停识别。原文：\(sourceID)").font(.caption)
          DragCropFrameView(normalizedRect: cropRectBinding, aspectRatio: landscape ? 16.0 / 9.0 : 9.0 / 16.0, maxHeight: 320) {
            ZStack {
              RoundedRectangle(cornerRadius: 12).fill(Color.gray.opacity(0.16))
              VStack(spacing: 6) {
                Image(systemName: landscape ? "rectangle" : "iphone").font(.largeTitle).foregroundStyle(.secondary)
                Text("目标画面示意 · 框内为识别区域").font(.caption).foregroundStyle(.secondary)
              }
            }
          }.disabled(armed != nil || pipSelection != nil)
          Text("拖动框内移动位置，拖动四角缩放。区域 \(Int(effectiveCropRect.width * 100))% × \(Int(effectiveCropRect.height * 100))%。")
            .font(.caption).foregroundStyle(.secondary)
          Button("准备系统广播") { prepare() }.disabled(channel == nil || !foregroundActive || sceneCaptured || armed != nil || pipSelection != nil)
          if armed != nil, let bundle = Bundle.main.bundleIdentifier {
            HStack {
              Text("点击系统按钮，确认开始广播")
              Spacer()
              RegionSystemPicker(extensionID: bundle + ".BroadcastOCR").frame(width: 50, height: 50)
            }
            Text("准备后两分钟内启动广播；扩展异常重启需停止并重新准备。持续收到视频帧时无固定时长限制；超过 120 秒无视频回调，恢复时需重新准备。锁屏时共享字幕文件不可读取，可能需要重新开启广播。前台监测连续 12 秒未收到新回调会结束本次识别；离开前台后需重新启用连续翻译。即使主 App 被系统关闭，广播扩展仍可能继续识别；结束时务必在控制中心停止屏幕广播。") .font(.caption)
            Button("停止识别 / 清理", role: .destructive) { stop() }
          }
        }
  }
  @ViewBuilder private var foregroundSection: some View {
        Section("前台区域翻译 · 语言和引擎") {
          Picker("原文语言", selection: $sourceID) {
            Text("自动检测").tag("auto")
            ForEach(Language.all.filter { $0.id != targetID }) { Text($0.name).tag($0.id) }
          }.disabled(armed != nil || translationEnabled || translationTask != nil)
          Picker("目标语言", selection: $targetID) {
            ForEach(Language.all.filter { $0.id != sourceID }) { Text($0.name).tag($0.id) }
          }.disabled(armed != nil || translationEnabled || translationTask != nil)
          if sourceID == "auto" {
            Text("自动检测适用于截图区域翻译；跨应用广播识别需要明确的原文语言，启动前请改选具体语言。")
              .font(.caption).foregroundStyle(.orange)
          }
          Toggle("跟随区域翻译引擎", isOn: $followsRegion)
            .disabled(returnTicket != nil || translationEnabled || cloudConfirmation || translationTask != nil || pipSelection != nil)
          if !followsRegion {
            IndependentEnginePicker(providers: store.providers, selection: $independentEngineID)
              .disabled(returnTicket != nil || translationEnabled || cloudConfirmation || translationTask != nil || pipSelection != nil)
          }
          Text("实际引擎：\(engineDescription)").font(.caption)
          Text("默认继承区域页的引擎；关闭跟随后可独立选择。云端仍需单独授权，不会自动切换服务。").font(.caption)
          Text("\(sourceID) → \(targetID)。Apple 模式使用已下载语言包；云端模式会发送识别文字并可能产生费用。返回此页时可能识别本页内容；当前显示译文的短期摘要用于本机防重复识别，请仅在非隐私画面测试。")
            .font(.caption).foregroundStyle(.secondary)
          Text("每条实时字幕翻译最多等待 15 秒；超时停止本轮翻译，需手动重新启用，不限制广播总时长。")
            .font(.caption).foregroundStyle(.secondary)
          if translationEnabled {
            Button("停止翻译", role: .destructive) { cancelTranslation() }
          } else {
            Button("启用前台翻译") { requestTranslation() }.disabled(returnTicket != nil || armed == nil || snapshot?.state != .running || phase != .active || cloudConfirmation || translationTask != nil)
          }
          if returnTicket == nil && !translationEnabled && translationTask != nil { Text("正在等待上一次翻译退出…").font(.caption) }
          if pendingCloudRun != nil && !cloudConfirmation && !translationEnabled {
            Button("清除待确认的云端授权", role: .cancel) { cancelTranslation() }
          }
          Text(status).font(.caption)
          if let displayText = currentForegroundDisplay {
            VStack(alignment: .leading, spacing: 5) {
              Text(RegionOverlayGuard.marker).font(.caption2).foregroundStyle(.secondary)
              Text(displayText).font(.title3).textSelection(.enabled)
            }
          } else if translationEnabled { Text("等待新鲜译文").font(.caption).foregroundStyle(.secondary) }
        }
  }
  @ViewBuilder private var subtitleSection: some View {
        Section("字幕设置") {
          Text("字幕字号 \(Int(SafeNumericPreference.bounded(subtitleSize, in: 10...36, fallback: 20.0)))")
          Slider(value: $subtitleSize.boundedPreference(in: 10...36, fallback: 20.0), in: 10...36, step: 1)
          Text("字幕窗口宽度 \(Int(SafeNumericPreference.bounded(subtitleWidth, in: 0.5...1, fallback: 0.94) * 100))%")
          Slider(value: $subtitleWidth.boundedPreference(in: 0.5...1, fallback: 0.94), in: 0.5...1)
          Text("字幕窗口高度 \(Int(SafeNumericPreference.bounded(subtitleHeight, in: 0.13...0.35, fallback: 0.13) * 100))%")
          Slider(value: $subtitleHeight.boundedPreference(in: 0.13...0.35, fallback: 0.13), in: 0.13...0.35)
          Text("背景不透明度 \(Int(SafeNumericPreference.bounded(subtitleOpacity, in: 0.1...1, fallback: 0.8) * 100))%")
          Slider(value: $subtitleOpacity.boundedPreference(in: 0.1...1, fallback: 0.8), in: 0.1...1)
          Picker("画中画字幕字号上限", selection: $pipSubtitleSize) {
            ForEach(RegionPiPCaptionStyle.Size.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
          }
          Picker("画中画字幕配色", selection: $pipSubtitleTheme) {
            ForEach(RegionPiPCaptionStyle.Theme.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
          }
          Button("恢复默认字幕设置") {
            subtitleSize = 20; subtitleWidth = 0.94; subtitleHeight = 0.13; subtitleOpacity = 0.8
            pipSubtitleSize = RegionPiPCaptionStyle.Size.automatic.rawValue
            pipSubtitleTheme = RegionPiPCaptionStyle.Theme.whiteOnBlack.rawValue
          }
          Text("字幕设置全部在区域翻译页调整并自动保存。").font(.caption).foregroundStyle(.secondary)
        }
  }
  @ViewBuilder private var livePiPSection: some View {
        Section("连续字幕浮窗 · 仅限本 App 前台") {
          Text("与当前前台 OCR 会话共用字幕及翻译请求，浮窗本身不另发翻译请求。请将浮窗移出识别区，避免遮挡和重复识别。离开前台即停止；系统可能拒绝并行浮窗。请勿使用敏感画面。 ").font(.caption)
          if livePiPRequested, let armed, let root = translationOwner, let run = translationRun {
            let generation = translationGeneration
            RegionLivePiPControls(input: makeLivePiPInput(armed: armed, root: root, run: run, generation: generation)).id(generation)
            Button("关闭连续字幕浮窗", role: .destructive) { livePiPRequested = false }
          } else {
            Button("开启连续字幕浮窗") { livePiPRequested = true }
              .disabled(!translationEnabled || currentCaption == nil || phase != .active || translationOwner == nil)
          }
        }
  }
  private func makeLivePiPInput(armed: RegionCaptureConfig, root: UUID, run: RegionCaptureRun, generation: UUID) -> RegionLivePiPInput {
    RegionLivePiPInput(root: root, allowed: {
              livePiPRequested && translationEnabled && self.armed == armed && translationGeneration == generation &&
              translationOwner == root && translationRun == run && UIApplication.shared.applicationState == .active && channel?.config() == armed
            }, cue: {
              let uptime = ProcessInfo.processInfo.systemUptime
              guard let owner = captionRenderer.owner, let caption = currentCaption,
                let text = RegionLivePiPPolicy.display(caption: caption, published: captionRenderer.text,
                sessionID: armed.id, generation: generation, now: Date().timeIntervalSince1970,
                uptime: uptime, authorized: livePiPRequested && translationEnabled &&
                  self.armed == armed && translationGeneration == generation && UIApplication.shared.applicationState == .active),
                let channel, let cueID = consumer.currentCueID, let digest = RegionFeedbackLease.nativeDigest(sessionID: armed.id, text: text),
                channel.permitsLiveDisplay(digest: digest, rendererID: owner, for: armed,
                  run: run, source: caption.source, frameTime: caption.frameTime,
                  now: Date().timeIntervalSince1970, uptime: ProcessInfo.processInfo.systemUptime, cueID: cueID),
                currentCaption == caption else { return nil }
              return RegionLiveRenderCue(run: run, generation: generation, rendererID: owner, cueID: cueID, text: text)
            })
  }
  @ViewBuilder private var independentPiPSection: some View {
        Section("跨应用区域翻译（画中画字幕）") {
          Text("开始前请确认：启动画中画字幕并授权系统广播后，切到其他 App，选定区域的译文字幕会以画中画小窗显示；点“结束”或关闭画中画小窗即可停止字幕，并请在控制中心停止系统广播。App 在后台时，广播状态以下次回到本页读取为准。").font(.caption)
          Text("状态：\(crossAppState.label)").font(.caption)
          Button("预览画中画字幕样式") {
            stop()
            if error.isEmpty, let channel, channel.configurationIsAbsent { pipSelection = .demo(UUID()) }
            else if error.isEmpty { error = "无法确认识别配置已清理" }
          }.disabled(armed != nil || translationEnabled)
          Button("用当前译文预览画中画（停止识别）") { previewTranslation() }
            .disabled(armed == nil || !translationEnabled || currentCaption == nil || phase != .active)
          Button("系统广播 + 浮窗并行诊断（不识别）") { prepareProbe() }
            .disabled(armed != nil || translationEnabled)
          Button("真实区域 OCR + 浮窗并行诊断（仅状态）") { prepareProbe(ocr: true) }
            .disabled(armed != nil || translationEnabled || pipSelection != nil)
          Button("意大利语测试句 → 中文浮窗（固定词表实验）") { prepareProbe(ocr: true, fixture: true) }
            .disabled(armed != nil || translationEnabled || pipSelection != nil)
          dynamicPiPOptions
          Text("云端翻译仅在系统画中画确认播放时发起请求；不保证后台持续执行。") .font(.caption)
          Text("固定词表实验仅传测试句编号，非通用翻译；不同于 Apple 离线跨应用字幕。") .font(.caption)
          Text("并行诊断（非正式翻译）：仅在所选区域执行本机 OCR，浮窗只显示完成状态，不共享识别文字、不翻译、不访问网络。请使用非隐私测试画面。") .font(.caption)
          Text("三种并行诊断分别交换视频帧状态、OCR 完成状态或固定测试句编号，不共享任意识别文字、不调用翻译引擎。Apple 离线跨应用字幕单独授权。演示模式可预览系统后台画中画；一次性真实译文预览仍限前台，20 秒后清除。演示及一次性真实译文仍不允许与区域录屏并行；连续前台字幕使用独立入口。请在控制中心结束系统广播。") .font(.caption)
        }
  }
  @ViewBuilder private var dynamicPiPOptions: some View {
          Text(RegionCrossAppSupportText.supportRange).font(.caption)
          Toggle("跨应用字幕跟随区域语言及引擎", isOn: $dynamicFollowsRegion)
            .disabled(!canCheckDynamicPacks || dynamicPackRequest != nil || dynamicCloudConfirmation)
          if dynamicFollowsRegion {
            Text("实际语言：\(dynamicPair?.label ?? "所选区域语言暂不支持跨应用字幕")").font(.caption)
            Text("实际引擎：\(engineDescription)").font(.caption)
            if dynamicPair == nil { Text(RegionCrossAppSupportText.unsupported(sourceName: regionLanguageName(sourceID), targetName: regionLanguageName(targetID))).font(.caption).foregroundStyle(.orange) }
          } else {
            Picker("跨应用字幕原文", selection: $dynamicSource) {
              ForEach(RegionDynamicApplePair.Source.allCases, id: \.self) { Text($0.label).tag($0) }
            }.disabled(!canCheckDynamicPacks || dynamicPackRequest != nil || dynamicCloudConfirmation)
            Picker("跨应用字幕译文", selection: $dynamicTarget) {
              ForEach(RegionDynamicApplePair.Target.allCases, id: \.self) { Text($0.label).tag($0) }
            }.disabled(!canCheckDynamicPacks || dynamicPackRequest != nil || dynamicCloudConfirmation)
          }
          #if compiler(>=6.2)
          if #available(iOS 26.0, *) {
            Button("下载或管理所选语言包") { showDynamicPacks = true }
              .disabled(!canCheckDynamicPacks || dynamicPackRequest != nil || dynamicPair == nil || !dynamicAppleAllowed || dynamicCloudConfirmation)
            Button("准备跨应用字幕（Apple 离线翻译）") {
              guard let pair = dynamicPair, dynamicAppleAllowed else { return }
              dynamicPackStatus = "正在检查所选语言包…"; dynamicPackRequest = .init(pair: pair)
            }.disabled(!canCheckDynamicPacks || dynamicPackRequest != nil || dynamicPair == nil || !dynamicAppleAllowed || dynamicCloudConfirmation)
            if dynamicPackRequest != nil {
              Button("取消语言包检查", role: .cancel) { cancelDynamicPackCheck() }
            }
            if !dynamicPackStatus.isEmpty { Text(dynamicPackStatus).font(.caption) }
            Text("仅使用已安装的 Apple 语言包，支持组合以系统检查为准；本机共享最新稳定原文，关闭后清理。暂限拉丁文字原文译为中文，降低浮窗反馈风险。无收费 API；需真机验证后台持续运行。") .font(.caption)
          }
          #endif
          if !dynamicFollowsRegion {
          Picker("跨应用字幕云端引擎", selection: $dynamicCloudProviderID) {
            Text("请选择服务商").tag("")
            ForEach(store.providers.filter { TranslationAPI.endpoint($0)?.scheme == "https" && $0.mode != .localChat }) {
              Text("\($0.name) · \($0.model)").tag($0.id.uuidString)
            }
            if !dynamicCloudProviderID.isEmpty && !store.providers.contains(where: { $0.id.uuidString == dynamicCloudProviderID && TranslationAPI.endpoint($0)?.scheme == "https" && $0.mode != .localChat }) {
              Text("已选引擎不可用").tag(dynamicCloudProviderID)
            }
          }.disabled(!canCheckDynamicPacks || dynamicPackRequest != nil || dynamicCloudConfirmation)
          }
          if dynamicFollowsRegion && !dynamicAppleAllowed && dynamicProvider == nil {
            Text("当前区域引擎不能用于跨应用字幕；请选择有效 HTTPS 云端服务或 Apple 离线翻译。不会自动回退。").font(.caption)
          }
          Button("准备跨应用字幕（云端翻译）") { requestDynamicCloud() }
            .disabled(!canCheckDynamicPacks || dynamicPackRequest != nil || dynamicPair == nil || dynamicProvider == nil || dynamicCloudConfirmation)
            .confirmationDialog("允许本次画中画字幕向所选服务发送区域识别文字？", isPresented: $dynamicCloudConfirmation, titleVisibility: .visible, presenting: dynamicCloudPending) { ticket in
              Button("允许本次云端字幕") { confirmDynamicCloud(ticket) }
              Button("取消", role: .cancel) { dynamicCloudPending = nil }
            } message: { ticket in
              Text("\(ticket.cloud.provider.name) · \(ticket.cloud.provider.model)\n\(ticket.cloud.provider.base)\n\(RegionDynamicApplePair.resolve(source: ticket.sourceID, target: ticket.targetID)?.label ?? "无效语言组合")。发送 OCR 原文及翻译请求参数（可能包含匹配的术语设置），不发送屏幕图片或音频，可能产生费用；已发送请求无法撤回。不自动切换服务。同一连续采集内相同原文及译文最多缓存 5 分钟，仅内存；停止时清理。新翻译任务限速不代表费用上限。请勿识别隐私内容。")
            }
  }
  @ViewBuilder private var channelSection: some View {
        Section("共享通道诊断") {
          Text(captureStatus).font(.caption)
          if armed == nil, pipSelection == nil, let channel, !channel.configurationIsAbsent {
            Button("清理遗留配置（先停止系统广播）", role: .destructive) { clearOrphanedConfiguration() }
              .disabled(!foregroundActive || sceneCaptured)
          }
          if let snapshot {
            Text(snapshot.state == .overlayDetected ? "检测到画中画字幕标记，已丢弃该帧" : snapshot.state.rawValue).font(.caption)
            if !translationEnabled && !snapshot.text.isEmpty { Text(snapshot.text).textSelection(.enabled) }
          } else { Text("无新鲜字幕（App 回到前台时读取；可能采集到本页面）").foregroundStyle(.secondary) }
          if !error.isEmpty { Text(error).foregroundStyle(.red) }
        }
  }
  @ViewBuilder private var offlineReturnSection: some View {
    if engineID == FeatureTranslationEngine.appleID, armed != nil {
      Section("跨应用返回接译 · Apple 离线") {
        Text("仅本次生效。请先下载语言包，再切到其他 App，保持字幕稳定片刻后返回。返回时可在内存中暂留一条稳定字幕，仅在前台激活后翻译，超过 4 秒不采用。不会保存历史或发送到云端。系统无法确认文字来自哪个 App，请避开敏感内容。")
          .font(.caption).foregroundStyle(.secondary)
        if let ticket = returnTicket {
          if ticket.claimed {
            if foregroundActive, let result = returnText {
              Text(RegionOverlayGuard.marker).font(.caption2).foregroundStyle(.secondary)
              Text("返回前的单条译文 · 非实时").font(.caption)
              Text(result).textSelection(.enabled)
            } else { ProgressView("正在本机翻译…") }
            Text("从返回时起最多显示 30 秒，离开前台清除。").font(.caption)
          } else { Text("已准备。请切换到目标 App 后再回来。").font(.caption) }
          Button(returnText == nil ? "取消接译" : "清除接译", role: .cancel) { clearReturn() }
        } else {
          Button("下次返回时翻译一条字幕") { armReturn() }
            .disabled(!foregroundActive || snapshot?.run == nil || translationEnabled ||
              translationTask != nil || pendingCloudRun != nil || cloudConfirmation)
        }
        if !returnMessage.isEmpty { Text(returnMessage).font(.caption) }
      }
    }
  }

  private func armReturn() {
    guard foregroundActive, let armed, !translationEnabled, translationTask == nil,
      pendingCloudRun == nil, !cloudConfirmation, returnTicket == nil else { return }
    let now = Date().timeIntervalSince1970
    guard Language.all.contains(where: { $0.id == sourceID }),
      Language.all.contains(where: { $0.id == targetID }),
      let frame = channel?.latest(for: armed, now: now), frame.run == snapshot?.run,
      let ticket = RegionOfflineReturn(config: armed, frame: frame, now: now, source: sourceID,
        target: targetID, appleSelected: engineID == FeatureTranslationEngine.appleID) else {
      returnMessage = "需要有效的广播及明确、不同的原文和目标语言。"; return
    }
    error = ""; returnMessage = ""; returnTicket = ticket
  }
  private func clearReturn(_ message: String = "") {
    if returnTicket?.claimed == true {
      translationTask?.cancel()
      apple.cancel()
    }
    returnTicket = nil; returnText = nil; returnMessage = message
  }
  private func returnIsCurrent(_ id: UUID, config: RegionCaptureConfig, channel: RegionCaptureChannel) -> Bool {
    guard foregroundActive, armed == config, let ticket = returnTicket, ticket.id == id,
      ticket.claimed, !Task.isCancelled else { return false }
    let now = Date().timeIntervalSince1970
    return ticket.valid(config: config, frame: channel.latest(for: config, now: now), now: now,
      uptime: ProcessInfo.processInfo.systemUptime, source: sourceID, target: targetID,
      appleSelected: engineID == FeatureTranslationEngine.appleID)
  }
  private func pollReturn(config: RegionCaptureConfig, channel: RegionCaptureChannel,
                          frame: RegionCaptureSnapshot?, now: TimeInterval) {
    guard var ticket = returnTicket, !ticket.away, foregroundActive else { return }
    let uptime = ProcessInfo.processInfo.systemUptime
    let appleSelected = engineID == FeatureTranslationEngine.appleID
    guard ticket.valid(config: config, frame: frame, now: now, uptime: uptime,
      source: sourceID, target: targetID, appleSelected: appleSelected) else {
      clearReturn("接译已到期或广播已中断。"); return
    }
    guard ticket.ready else { return }
    guard let input = ticket.take(config: config, frame: frame, now: now, uptime: uptime,
      source: sourceID, target: targetID, appleSelected: appleSelected, foreground: foregroundActive) else {
      clearReturn("未读到返回前 4 秒内的稳定字幕。请重新开启接译，等字幕稳定后再返回。"); return
    }
    guard !translationEnabled, translationTask == nil, pendingCloudRun == nil,
      let owner = MediaWorkerGate.shared.acquire() else {
      clearReturn("其他任务仍在处理，本次未翻译。"); return
    }
    returnTicket = ticket
    let id = ticket.id
    translationTask = Task {
      // Hold the root through actual task exit, including a cancelled probe.
      defer { translationTask = nil; MediaWorkerGate.shared.release(owner) }
      do {
        guard returnIsCurrent(id, config: config, channel: channel) else { throw CancellationError() }
        try await apple.requireInstalled(from: sourceID, to: targetID)
        guard returnIsCurrent(id, config: config, channel: channel) else { throw CancellationError() }
        let output = try await apple.translate(input, from: sourceID, to: targetID)
        guard returnIsCurrent(id, config: config, channel: channel) else { throw CancellationError() }
        guard !output.isEmpty, output.utf8.count <= RegionSubtitleGate.byteLimit,
          !RegionOverlayGuard.containsMarker(output) else {
          throw AppError(message: "未取得可显示的离线译文。")
        }
        returnText = output
      } catch {
        guard returnTicket?.id == id else { return }
        clearReturn((error as? AppError)?.message ?? "接译已取消或失效。")
      }
    }
  }
  private func pollCapture(_ expected: RegionCaptureConfig, channel: RegionCaptureChannel) {
    guard foregroundActive, armed == expected else { return }
    let now = Date().timeIntervalSince1970
    let value = channel.latest(for: expected, now: now)
    let actual = channel.config()
    let tick = ProcessInfo.processInfo.systemUptime
    // P2-E: sync the extension-written broadcast lifecycle on every poll.
    // A backgrounded host only observes this on its next foreground poll;
    // nothing here promises instant background delivery.
    if let broadcastStatus = channel.broadcastStatus(for: expected) {
      switch broadcastTracker.apply(broadcastStatus) {
      case .finished:
        stop()
        crossAppEnded = true
        captureStatus = "已结束"
        error = "系统广播已结束；如需继续，请重新准备系统广播"
        return
      case .paused:
        frameQueue.clear(); lastOfferedFrameTime = nil; relay.clear()
        captureStatus = "广播已暂停"
      case .resumed:
        frameQueue.clear(); lastOfferedFrameTime = nil; relay.clear()
        captureStatus = "广播已恢复，等待新鲜帧"
      case .started, .updated, .none:
        break
      }
    }
    if let pinned = returnTicket?.recoveryFrame(config: expected, latest: value, now: now, uptime: tick) {
      // Feed the older callback first. A fresh landscape frame may resume
      // monitoring after a long absence even if the host is now portrait.
      _ = lifecycle.observe(expected: expected, actual: actual, snapshot: pinned, now: now, uptime: tick)
    }
    let outcome = lifecycle.observe(expected: expected, actual: actual, snapshot: value,
      now: now, uptime: tick)
    if outcome == .ended {
      stop(); crossAppEnded = true; captureStatus = "已结束"
      if error.isEmpty { error = "采集已结束、超时或配置失效，请重新准备系统广播" }; return
    }
    snapshot = value
    if let value {
      seenCapture = true
      switch value.state {
      case .running: captureStatus = value.text.isEmpty ? "采集运行中，等待文字" : "已收到新鲜识别帧"
      case .paused: captureStatus = "广播已暂停"
      case .wrongOrientation: captureStatus = "画面方向不匹配"
      case .unavailable: captureStatus = "当前帧不可识别"
      case .overlayDetected: captureStatus = "检测到画中画字幕，已过滤"
      case .stopped: return // terminal state handled above
      }
    } else { captureStatus = seenCapture ? "暂无新鲜识别帧" : "等待系统广播启动" }
    if returnTicket != nil {
      pollReturn(config: expected, channel: channel, frame: value, now: now)
      return
    }
    // Do not keep a provider request or cloud approval alive across a pause
    // or lost mailbox. Explicit user action is required to resume translation.
    // A pending approval is only valid during continuously observed live
    // capture with the same resolved service. An orientation or OCR failure
    // also invalidates a pending dialog, without stopping an active session.
    if let run = translationRun ?? pendingCloudRun, value?.run != run {
      cancelTranslation(); status = "广播中断或识别帧失效；请重新启用翻译"; return
    }
    let resolved = try? FeatureTranslationEngine.resolve(engineID, providers: store.providers, current: store.current)
    if let pendingCloudEngine, !RegionTranslationAuthorization.matches(expected: pendingCloudEngine,
      current: resolved, live: outcome == .live, foreground: phase == .active) {
      cancelTranslation(); status = "采集或翻译服务已变化；请重新确认"; return
    }
    if translationEnabled, !activeEngineAuthorized {
      cancelTranslation(); status = "翻译服务、密钥或偏好已变化；请重新启用翻译"; return
    }
    if let selectedEngine, !RegionTranslationAuthorization.matches(expected: selectedEngine,
      current: resolved, live: true, foreground: phase == .active) {
      cancelTranslation(); status = "翻译服务已变化；请重新启用翻译"; return
    }
    if outcome == .stale || (outcome == .paused && value?.state == .paused) {
      frameQueue.clear(); lastOfferedFrameTime = nil
      if translationEnabled || pendingCloudRun != nil { cancelTranslation(); status = "采集暂停或失去新鲜帧；请重新启用翻译" }
    } else if translationEnabled {
      // P2-E: frame consumption goes through the bounded gate. Each
      // distinct snapshot is offered once and consumed via next(), so a
      // burst of polls can never queue more than the gate capacity.
      if let value {
        if lastOfferedFrameTime != value.time {
          lastOfferedFrameTime = value.time
          _ = frameQueue.offer(value)
        }
        consume(frameQueue.next() ?? value)
      } else { consume(nil) }
    }
  }
  // The published raster text may lag the current relay by one UI update.
  // Reuse the same lease and exact-text check as the native live PiP path.
  private var currentForegroundDisplay: String? {
    guard let armed, captionRenderer.owner != nil else { return nil }
    return RegionLivePiPPolicy.display(caption: currentCaption, published: captionRenderer.text,
      sessionID: armed.id, generation: translationGeneration, now: Date().timeIntervalSince1970,
      uptime: ProcessInfo.processInfo.systemUptime, authorized: foregroundActive && phase == .active && translationEnabled)
  }
  private var currentCaption: RegionCaptionRelay.Caption? {
    guard foregroundActive, translationEnabled, activeEngineAuthorized, let armed,
      let latest = channel?.latest(for: armed, now: Date().timeIntervalSince1970),
      translationRun?.allows(latest, for: armed, now: Date().timeIntervalSince1970) == true,
      consumer.matchesCue(latest.cueID), RegionSubtitleGate.normalized(latest.text) == consumer.gate.source,
      !RegionOverlayGuard.containsMarker(latest.text),
      !relay.rejectsFeedback(latest.text, uptime: ProcessInfo.processInfo.systemUptime) else { return nil }
    return relay.visible(sessionID: armed.id, generation: translationGeneration,
      now: Date().timeIntervalSince1970, uptime: ProcessInfo.processInfo.systemUptime, foreground: phase == .active)
  }
  private func refreshRelay(_ value: RegionCaptureSnapshot?, armed: RegionCaptureConfig) {
    let now = Date().timeIntervalSince1970
    defer {
      if let owner = captionRenderer.owner {
        captionRenderer.update(owner: owner, relay: relay, sessionID: armed.id,
          generation: translationGeneration, now: Date().timeIntervalSince1970,
          uptime: ProcessInfo.processInfo.systemUptime, foreground: phase == .active,
          authorized: translationEnabled && activeEngineAuthorized && self.armed == armed)
        // Only publish the digest of the actual rendered foreground caption.
        // On write failure hide the caption; do not silently enable PiP coexistence.
        if let text = captionRenderer.text {
          do {
            guard let channel, let digest = RegionFeedbackLease.nativeDigest(sessionID: armed.id, text: text) else {
              throw AppError(message: "字幕防反馈通道不可用")
            }
            try channel.publishFeedback(.init(sessionID: armed.id, rendererID: owner,
              created: ProcessInfo.processInfo.systemUptime, digest: digest), for: armed)
          } catch RegionMailboxLockError.timedOut {
            // No fresh feedback evidence: hide this display, retain the
            // translation owner, and let the next validated poll retry.
            captionRenderer.suppressDisplay(owner: owner)
          } catch {
            cancelTranslation(); self.error = error.localizedDescription
          }
        }
      }
    }
    guard let value, value.current(for: armed, now: now), value.state == .running,
      consumer.matchesCue(value.cueID),
      !RegionOverlayGuard.containsMarker(value.text), !RegionOverlayGuard.containsMarker(consumer.gate.translation), !relay.rejectsFeedback(value.text, uptime: ProcessInfo.processInfo.systemUptime) else { relay.clear(); return }
    relay.update(sessionID: armed.id, generation: translationGeneration, expectedSource: consumer.gate.source,
      currentSource: value.text, translation: consumer.gate.translation, frameTime: value.time,
      now: now, uptime: ProcessInfo.processInfo.systemUptime, foreground: phase == .active && translationEnabled)
  }
  // Do not mistake a locked/invalid Keychain entry for a deliberately empty key.
  private func currentKey(_ provider: Provider) -> String? { KeyStore.availableKey(provider) }
  private var nativeCloudProvider: Provider? {
    RegionEngineLink.dynamicProvider(followsRegion: true, inherited: resolvedEngine,
      independentID: "", providers: store.providers)
  }
  private func makeNativeCloudAuthorization() throws -> RegionDynamicCloudAuthorization {
    guard store.configurationWritable, let provider = nativeCloudProvider, let key = currentKey(provider),
      let pair = RegionDynamicApplePair.resolve(source: sourceID, target: targetID) else {
      throw AppError(message: "在线引擎、密钥或语言不可用")
    }
    return try .init(sessionID: UUID(), sourceID: pair.source.rawValue, targetID: pair.target.rawValue, provider: provider, key: key)
  }
  private var activeEngineAuthorized: Bool {
    guard let selectedEngine, selectedEngine == resolvedEngine,
      armed?.language == sourceID, selectedTargetID == targetID else { return false }
    switch selectedEngine {
    case .apple: return true
    case .cloud(let provider):
      guard store.configurationWritable, let key = currentKey(provider) else { return false }
      return selectedCloud?.matches(provider: provider, key: key) == true
    }
  }
  private func dynamicAuthorizationCurrent(_ config: RegionCaptureConfig, cloud: RegionDynamicCloudAuthorization?) -> Bool {
    guard let pair = dynamicPair, pair == config.appleDynamicPair else { return false }
    if config.isCloudDynamicDiagnostic {
      guard let cloud, let provider = dynamicProvider, store.configurationWritable, let key = currentKey(provider) else { return false }
      return cloud.matches(sessionID: config.id, sourceID: pair.source.rawValue,
        targetID: pair.target.rawValue, provider: provider, key: key)
    }
    return cloud == nil && dynamicAppleAllowed
  }
  private func invalidateDynamicApproval() {
    cancelDynamicPackCheck(); dynamicCloudPending = nil; dynamicCloudConfirmation = false; dynamicPackStatus = ""
  }
  private func invalidateRegionLanguages() {
    invalidateDynamicApproval(); clearReturn()
    if armed != nil { stop(); status = "区域语言已变化；请重新准备广播" }
    if pipSelection != nil { pipSelection = nil }
  }
  private func cancelDynamicPackCheck() {
    guard dynamicPackRequest != nil else { return }
    dynamicPackRequest = nil; dynamicPackStatus = "语言包检查已取消，请重新检查"
  }
  private func checkDynamicPacks(_ ticket: RegionDynamicPackTicket) async {
    guard !Task.isCancelled, dynamicPackRequest == ticket else { return }
    guard ticket.permits(current: dynamicPackRequest, selected: dynamicPair, foregroundReady: canCheckDynamicPacks && dynamicAppleAllowed) else { cancelDynamicPackCheck(); return }
    let pair = ticket.pair
    do {
      try await apple.requireInstalled(from: pair.source.rawValue, to: pair.target.rawValue)
      guard !Task.isCancelled, dynamicPackRequest == ticket else { return }
      guard ticket.permits(current: dynamicPackRequest, selected: dynamicPair, foregroundReady: canCheckDynamicPacks && dynamicAppleAllowed) else { cancelDynamicPackCheck(); return }
      dynamicPackRequest = nil
      dynamicPackStatus = "所选语言包已安装：\(pair.label)"
      prepareProbe(ocr: true, dynamicApple: pair)
    } catch {
      guard !Task.isCancelled, dynamicPackRequest == ticket else { return }
      dynamicPackRequest = nil; dynamicPackStatus = error.localizedDescription
    }
  }
  private func requestDynamicCloud() {
    dynamicCloudPending = nil
    guard canCheckDynamicPacks, dynamicPackRequest == nil, store.configurationWritable else { error = "当前状态不能准备跨应用字幕，请先结束其他任务后重试"; return }
    guard let pair = dynamicPair else {
      error = RegionCrossAppSupportText.unsupported(sourceName: regionLanguageName(sourceID), targetName: regionLanguageName(targetID)); return
    }
    guard let provider = dynamicProvider, let key = currentKey(provider) else { error = "所选翻译引擎或密钥不可用，请重新选择引擎或检查密钥"; return }
    do {
      dynamicCloudPending = try .init(sessionID: UUID(), sourceID: pair.source.rawValue, targetID: pair.target.rawValue, provider: provider, key: key)
      dynamicCloudConfirmation = true
    } catch { self.error = error.localizedDescription }
  }
  private func confirmDynamicCloud(_ ticket: RegionDynamicCloudAuthorization) {
    guard dynamicCloudPending == ticket else { return }
    dynamicCloudPending = nil; dynamicCloudConfirmation = false
    guard canCheckDynamicPacks, dynamicPackRequest == nil, store.configurationWritable,
      let pair = dynamicPair, let provider = dynamicProvider, let key = currentKey(provider),
      ticket.matches(sessionID: ticket.sessionID, sourceID: pair.source.rawValue, targetID: pair.target.rawValue, provider: provider, key: key) else {
      error = "云端授权或语言配置已变化，请重新确认"; return
    }
    prepareProbe(ocr: true, dynamicApple: pair, cloud: ticket)
  }
  private func prepareProbe(ocr: Bool = false, fixture: Bool = false, dynamicApple: RegionDynamicApplePair? = nil, cloud: RegionDynamicCloudAuthorization? = nil) {
    cancelDynamicPackCheck()
    guard foregroundActive, armed == nil, !translationEnabled, translationTask == nil, pipSelection == nil, let channel,
      channel.configurationIsAbsent, RegionSceneCaptureStatus.permitsIndependentCapture else {
      error = "请先结束其他录屏、投屏或区域识别，再开启并行诊断"; return
    }
    do {
      let rect = effectiveCropRect
      let config = RegionCaptureConfig(id: cloud?.sessionID ?? UUID(), armedAt: Date().timeIntervalSince1970,
        x: ocr ? rect.minX : 0, y: ocr ? rect.minY : 0, width: ocr ? rect.width : 1, height: ocr ? rect.height : 1,
        landscape: landscape, language: dynamicApple?.source.rawValue ?? (fixture ? "it" : (ocr ? sourceID : "auto")), diagnosticsOnly: true, ocrDiagnostic: ocr ? true : nil, fixtureDiagnostic: fixture ? true : nil, appleDynamicDiagnostic: dynamicApple != nil ? true : nil, appleDynamicTarget: dynamicApple?.target.rawValue, cloudDynamicDiagnostic: cloud != nil ? true : nil,
        contentDeduplication: dynamicApple != nil && contentDeduplication ? true : nil)
      guard (dynamicApple == nil && cloud == nil) || dynamicAuthorizationCurrent(config, cloud: cloud) else { throw AppError(message: "跨应用字幕授权不匹配") }
      try channel.arm(config, requireAbsent: true); error = ""; crossAppEnded = false; broadcastTracker.reset(); frameQueue.reset(); lastOfferedFrameTime = nil; pipSelection = .probe(config, cloud)
    } catch { self.error = error.localizedDescription }
  }
  private func previewTranslation() {
    guard foregroundActive, translationEnabled, let armed, let channel else { return }
    let now = Date().timeIntervalSince1970
    guard let currentCaption, let latest = channel.latest(for: armed, now: now),
      translationRun?.allows(latest, for: armed, now: now) == true,
      consumer.matchesCue(latest.cueID), currentCaption.source == RegionSubtitleGate.normalized(latest.text),
      !RegionOverlayGuard.containsMarker(latest.text),
      let caption = RegionPiPCaption.make(sessionID: armed.id, expectedSource: currentCaption.source,
        currentSource: latest.text, translation: currentCaption.text,
        frameAge: now - latest.time, uptime: ProcessInfo.processInfo.systemUptime) else {
      error = "没有与当前原文匹配的新鲜译文，请等待下一条字幕"; return
    }
    // Stop first; do not pass captured text to the renderer if cleanup fails.
    stop()
    guard error.isEmpty, channel.configurationIsAbsent else {
      if error.isEmpty { error = "无法确认识别配置已清理" }; return
    }
    pipSelection = .caption(caption)
  }
  private func requestTranslation() {
    guard returnTicket == nil, !cloudConfirmation, !translationEnabled, translationTask == nil else { return }
    // A dismissed dialog cannot strand the UI or authorize a later attempt.
    pendingCloud = nil; pendingCloudEngine = nil; pendingCloudTargetID = nil; pendingCloudRun = nil; pendingCloudTicket = nil
    do {
      let engine = try FeatureTranslationEngine.resolve(engineID, providers: store.providers, current: store.current)
      let now = Date().timeIntervalSince1970
      guard let armed, foregroundActive, !lifecycle.ended, let run = snapshot?.run,
        run.allows(channel?.latest(for: armed, now: now), for: armed, now: now) else {
        error = "广播已中断或缺少连续采集标识，请等待新帧或重新准备广播"; return
      }
      if case .cloud(let provider) = engine {
        guard store.configurationWritable, let key = currentKey(provider) else { throw AppError(message: "翻译配置或密钥暂不可用") }
        pendingCloud = try RegionCloudConfiguration(provider: provider, key: key)
        pendingCloudEngine = engine; pendingCloudTargetID = targetID; pendingCloudRun = run; pendingCloudTicket = UUID(); cloudConfirmation = true
      } else { enableTranslation(approvedEngine: engine, run: run) }
    } catch { self.error = error.localizedDescription }
  }
  private func confirmCloudTranslation(ticket: UUID) {
    guard RegionTranslationAuthorization.ticketMatches(expected: pendingCloudTicket, presented: ticket) else { return }
    defer { pendingCloud = nil; pendingCloudEngine = nil; pendingCloudTargetID = nil; pendingCloudRun = nil; pendingCloudTicket = nil }
    guard let approved = pendingCloudEngine, let armed, let run = pendingCloudRun, armed.id == run.sessionID,
      armed.language == sourceID, pendingCloudTargetID == targetID, foregroundActive,
      let current = try? FeatureTranslationEngine.resolve(engineID, providers: store.providers, current: store.current),
      approved == current else { error = "翻译服务或采集会话已变化，请重新确认"; return }
    enableTranslation(approvedEngine: approved, run: run)
  }
  private func enableTranslation(approvedEngine: FeatureTranslationEngine, run: RegionCaptureRun) {
    guard let armed, foregroundActive, !translationEnabled, translationTask == nil, let channel else { return }
    pollCapture(armed, channel: channel)
    guard self.armed == armed, channel.config() == armed, !lifecycle.ended,
      snapshot?.state == .running, snapshot?.run == run,
      run.allows(channel.latest(for: armed, now: Date().timeIntervalSince1970),
        for: armed, now: Date().timeIntervalSince1970) else {
      error = "采集已失效或暂无新鲜帧，请重新启用翻译"; return
    }
    do {
      guard armed.language == sourceID, sourceID != targetID, targetID != "auto", Language.all.contains(where: { $0.id == targetID }) else { throw AppError(message: "请选择有效且不同的目标语言") }
      let engine = try FeatureTranslationEngine.resolve(engineID, providers: store.providers, current: store.current)
      guard engine == approvedEngine else { throw AppError(message: "翻译服务已变化，请重新确认") }
      if case .cloud = engine {
        guard pendingCloudRun == run, pendingCloudEngine == engine, pendingCloudTargetID == targetID else { throw AppError(message: "云端授权已撤销，请重新确认") }
      }
      let approvedCloud: RegionCloudConfiguration?
      switch engine {
      case .apple:
        guard Language.all.contains(where: { $0.id == sourceID && $0.id != "auto" }) else { throw AppError(message: "Apple 翻译需要指定原文语言") }
        approvedCloud = nil
      case .cloud(let provider):
        guard store.configurationWritable, let key = currentKey(provider), let pendingCloud,
          pendingCloud.matches(provider: provider, key: key) else { throw AppError(message: "云端密钥或翻译偏好已变化，请重新确认") }
        approvedCloud = pendingCloud
      }
      cancelTranslation()
      guard let owner = MediaWorkerGate.shared.acquire() else { throw AppError(message: "其他任务仍在处理或清理，请稍后重试") }
      translationOwner = owner; translationRun = run; selectedCloud = approvedCloud; selectedEngine = engine; selectedTargetID = targetID; translationEnabled = true; error = ""; status = "等待两次不同采集帧的稳定字幕"
      _ = captionRenderer.begin(sessionID: armed.id, generation: translationGeneration,
                                foreground: foregroundActive, authorized: translationEnabled)
    } catch { self.error = error.localizedDescription }
  }
  // A late response is never useful. Retain the approved run only when a
  // fresh, authorized producer cue demonstrably replaced the timed-out cue.
  @discardableResult private func expireTranslationIfNeeded(generation: UUID) -> Bool {
    let tick = ContinuousClock().now
    guard translationEnabled, translationGeneration == generation,
      let deadline = translationDeadline, deadline.expired(generation: generation, now: tick) else { return false }
    var replacement: RegionCaptureSnapshot?
    if !translationRetiring, translationTask != nil, let armed, let engine = selectedEngine,
      foregroundActive, activeEngineAuthorized, channel?.config() == armed, consumer.gate.outstanding != nil,
      RegionTranslationAuthorization.matches(expected: engine,
        current: try? FeatureTranslationEngine.resolve(engineID, providers: store.providers, current: store.current),
        live: true, foreground: foregroundActive) {
      let credentialsCurrent: Bool
      switch engine {
      case .apple: credentialsCurrent = true
      case .cloud(let provider):
        credentialsCurrent = selectedCloud?.matches(provider: provider, key: KeyStore.availableKey(provider)) == true
      }
      let now = Date().timeIntervalSince1970
      if credentialsCurrent, let latest = channel?.latest(for: armed, now: now),
        translationRun?.allows(latest, for: armed, now: now) == true,
        !RegionSubtitleGate.normalized(latest.text).isEmpty,
        !RegionOverlayGuard.containsMarker(latest.text),
        !relay.rejectsFeedback(latest.text, uptime: ProcessInfo.processInfo.systemUptime) {
        replacement = latest
      }
    }
    switch deadline.timeoutAction(generation: generation, now: tick,
      retiring: translationRetiring, validatedLatestCue: replacement?.cueID) {
    case .none: return false
    case .waitForExit: return true
    case .retire:
      if let latest = replacement, let armed {
        consumer.observe(text: latest.text, time: latest.time,
          previousMatchingTime: latest.hasStableEvidence(armedAt: armed.armedAt) ? latest.previousMatchingTime : nil,
          cueID: latest.cueID)
        if consumer.matchesCue(latest.cueID), consumer.needsCancellation {
          translationRetiring = true
          translationTask?.cancel()
          refreshRelay(latest, armed: armed)
          if translationEnabled { status = "旧字幕请求超时，正在清理；已发送请求可能计费" }
          return true
        }
      }
      // A stale or inconsistent mailbox observation cannot authorize recovery.
      fallthrough
    case .stop:
      cancelTranslation()
      error = "实时字幕单次翻译超时；请检查翻译服务后重新启用"
      status = "翻译已停止；不会自动重试或切换服务"
      return true
    }
  }
  private func requestIsCurrent(_ request: RegionSubtitleGate.Request, armed: RegionCaptureConfig, generation: UUID) -> Bool {
    guard translationGeneration == generation, foregroundActive, translationEnabled, activeEngineAuthorized,
      translationDeadline?.permits(generation: generation, now: ContinuousClock().now) == true,
      self.armed == armed, consumer.gate.outstanding == request, let selectedEngine,
      RegionTranslationAuthorization.matches(expected: selectedEngine,
        current: try? FeatureTranslationEngine.resolve(engineID, providers: store.providers, current: store.current),
        live: true, foreground: foregroundActive),
      let latest = channel?.latest(for: armed, now: Date().timeIntervalSince1970),
      translationRun?.allows(latest, for: armed, now: Date().timeIntervalSince1970) == true,
      !RegionOverlayGuard.containsMarker(latest.text), !relay.rejectsFeedback(latest.text, uptime: ProcessInfo.processInfo.systemUptime) else { return false }
    return consumer.permits(request, cueID: latest.cueID) && RegionSubtitleGate.normalized(latest.text) == request.source
  }
  private func consume(_ value: RegionCaptureSnapshot?) {
    guard foregroundActive, translationEnabled, let engine = selectedEngine, let armed else { return }
    let deadlineBlocked = expireTranslationIfNeeded(generation: translationGeneration)
    guard !deadlineBlocked || translationRetiring else { return }
    // Timeout inspection may have observed a newer mailbox than the original
    // poll. During drainage, never refresh presentation from that older value.
    let observed: RegionCaptureSnapshot?
    if deadlineBlocked {
      let now = Date().timeIntervalSince1970
      if let latest = channel?.latest(for: armed, now: now),
        translationRun?.allows(latest, for: armed, now: now) == true { observed = latest }
      else { observed = nil }
    } else { observed = value }
    if let value = observed, value.current(for: armed, now: Date().timeIntervalSince1970), value.state == .running, !relay.rejectsFeedback(value.text, uptime: ProcessInfo.processInfo.systemUptime), !RegionOverlayGuard.containsMarker(value.text) {
      consumer.observe(text: value.text, time: value.time, previousMatchingTime: value.hasStableEvidence(armedAt: armed.armedAt) ? value.previousMatchingTime : nil, cueID: value.cueID)
    } else { consumer.observe(text: nil, time: nil) }
    // Revoke only the superseded request, not the approved run. Keep the
    // outstanding request and child ownership until its worker actually exits.
    if consumer.needsCancellation, let task = translationTask { task.cancel() }
    refreshRelay(observed, armed: armed)
    guard !deadlineBlocked, translationEnabled, translationTask == nil, let request = consumer.nextRequest() else { return }
    guard let owner = translationOwner, let child = MediaWorkerGate.shared.acquireChild(of: owner) else {
      cancelTranslation(); error = "任务所有权失效，请重新启用翻译"; return
    }
    let generation = translationGeneration
    let requestCue = consumer.currentCueID
    let deadline = RegionForegroundRequestDeadline(generation: generation, worker: child, now: ContinuousClock().now, requestCue: requestCue)
    translationDeadline = deadline; translationRetiring = false
    translationTask = Task {
      // No replacement may start before this Swift worker actually exits.
      defer {
        if translationGeneration == generation { consumer.fail(request) }
        if translationDeadline == deadline { translationDeadline = nil; translationRetiring = false }
        translationTask = nil; MediaWorkerGate.shared.release(child)
      }
      do {
        if expireTranslationIfNeeded(generation: generation) { return }
        try Task.checkCancellation()
        guard requestIsCurrent(request, armed: armed, generation: generation) else {
          if translationGeneration == generation { consumer.fail(request) }; return
        }
        let output: String
        switch engine {
        case .apple:
          try await apple.requireInstalled(from: sourceID, to: targetID)
          if expireTranslationIfNeeded(generation: generation) { return }
          try Task.checkCancellation()
          guard requestIsCurrent(request, armed: armed, generation: generation) else {
            if translationGeneration == generation { consumer.fail(request) }; return
          }
          output = try await apple.translate(request.source, from: sourceID, to: targetID)
        case .cloud(let provider):
          guard let selectedCloud, selectedCloud.matches(provider: provider, key: KeyStore.availableKey(provider)) else { throw AppError(message: "云端密钥或翻译偏好已变化，请重新确认") }
          guard let target = Language.all.first(where: { $0.id == targetID }) else { throw AppError(message: "目标语言无效") }
          let source = Language.all.first(where: { $0.id == sourceID && $0.id != "auto" })
          output = try await selectedCloud.translate(request.source, from: source?.english ?? "the automatically detected source language", to: target.english) {
            guard self.translationGeneration == generation, self.foregroundActive,
              self.translationEnabled, self.armed == armed,
              self.consumer.gate.outstanding == request,
              selectedCloud.matches(provider: provider, key: KeyStore.availableKey(provider)),
              let current = try? FeatureTranslationEngine.resolve(self.engineID,
                providers: self.store.providers, current: self.store.current), current == engine else { return false }
            return self.requestIsCurrent(request, armed: armed, generation: generation)
          }
          try Task.checkCancellation()
          guard selectedCloud.matches(provider: provider, key: KeyStore.availableKey(provider)) else { throw AppError(message: "云端密钥或翻译偏好已变化，请重新确认") }
        }
        if expireTranslationIfNeeded(generation: generation) { return }
        try Task.checkCancellation()
        guard translationGeneration == generation, foregroundActive, translationEnabled, self.armed == armed, channel?.config() == armed else { return }
        guard activeEngineAuthorized, RegionTranslationAuthorization.matches(expected: engine,
          current: try? FeatureTranslationEngine.resolve(engineID, providers: store.providers, current: store.current),
          live: true, foreground: foregroundActive) else {
          cancelTranslation(); status = "翻译服务已变化；请重新启用翻译"; return
        }
        guard !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, output.utf8.count <= RegionSubtitleGate.byteLimit else { throw AppError(message: "译文为空或超过限制") }
        // Refresh mailbox before publishing to reject a response for an old frame.
        let latest = channel?.latest(for: armed, now: Date().timeIntervalSince1970)
        guard let latest, let run = translationRun, latest.run == run, latest.state != .paused,
          latest.state != .stopped else {
          cancelTranslation(); status = "广播中断或识别帧失效；请重新启用翻译"; return
        }
        if latest.state == .running, !relay.rejectsFeedback(latest.text, uptime: ProcessInfo.processInfo.systemUptime), !RegionOverlayGuard.containsMarker(latest.text) { consumer.observe(text: latest.text, time: latest.time, previousMatchingTime: latest.hasStableEvidence(armedAt: armed.armedAt) ? latest.previousMatchingTime : nil, cueID: latest.cueID) }
        else { consumer.observe(text: nil, time: nil) }
        if expireTranslationIfNeeded(generation: generation) { return }
        if latest.state == .running, consumer.permits(request, cueID: latest.cueID),
          RegionSubtitleGate.normalized(latest.text) == request.source {
          _ = consumer.finish(request, output: output)
          // Record each distinct region translation once; the continuous
          // caption stream would otherwise flood the ordinary history cap.
          let historyKey = request.source + "\u{1}" + output
          if historyKey != lastRegionHistoryKey {
            lastRegionHistoryKey = historyKey
            store.record(HistoryTools.regionEntry(
              original: request.source, translated: output,
              from: Language.all.first { $0.id == sourceID }?.name ?? sourceID,
              to: Language.all.first { $0.id == targetID }?.name ?? targetID,
              engine: engine.displayName))
          }
        } else { consumer.fail(request) }
        refreshRelay(latest, armed: armed)
        guard translationEnabled, translationGeneration == generation else { return }
        status = "前台翻译进行中；离开前台自动停止翻译"
      } catch {
        if expireTranslationIfNeeded(generation: generation) { return }
        guard translationGeneration == generation, !Task.isCancelled else { return }
        // A response or error can arrive before the next mailbox poll. Do not
        // stop the approved run for a genuinely superseded cue, but never
        // suppress a same-cue error or a change of authorization/credentials.
        let credentialsCurrent: Bool
        switch engine {
        case .apple: credentialsCurrent = true
        case .cloud(let provider):
          credentialsCurrent = selectedCloud?.matches(provider: provider, key: KeyStore.availableKey(provider)) == true
        }
        if credentialsCurrent, activeEngineAuthorized, foregroundActive, translationEnabled, self.armed == armed,
          channel?.config() == armed, consumer.gate.outstanding == request,
          RegionTranslationAuthorization.matches(expected: engine,
            current: try? FeatureTranslationEngine.resolve(engineID, providers: store.providers, current: store.current),
            live: true, foreground: foregroundActive),
          let latest = channel?.latest(for: armed, now: Date().timeIntervalSince1970),
          translationRun?.allows(latest, for: armed, now: Date().timeIntervalSince1970) == true,
          !RegionSubtitleGate.normalized(latest.text).isEmpty,
          !RegionOverlayGuard.containsMarker(latest.text),
          !relay.rejectsFeedback(latest.text, uptime: ProcessInfo.processInfo.systemUptime),
          RegionForegroundPollPolicy.superseded(requestCue: requestCue, latestCue: latest.cueID) {
          consumer.observe(text: latest.text, time: latest.time,
            previousMatchingTime: latest.hasStableEvidence(armedAt: armed.armedAt) ? latest.previousMatchingTime : nil,
            cueID: latest.cueID)
          consumer.fail(request)
          refreshRelay(latest, armed: armed)
          if translationEnabled { status = "字幕已切换，等待新译文；已发送请求可能计费" }
          return
        }
        cancelTranslation(); self.error = error.localizedDescription; status = "翻译停止；不会自动切换服务"
      }
    }
  }
  private func cancelTranslation() {
    livePiPRequested = false
    if let armed, let owner = captionRenderer.owner, let channel {
      do { try channel.revokeFeedback(for: armed, rendererID: owner) }
      catch { self.error = "字幕防反馈清理未确认；旧摘要将自动失效" }
    }
    captionRenderer.invalidate()
    translationRun = nil; translationGeneration = UUID(); translationDeadline = nil; translationRetiring = false; translationTask?.cancel()
    if let owner = translationOwner { translationOwner = nil; MediaWorkerGate.shared.release(owner) }
    pendingCloud = nil; pendingCloudEngine = nil; pendingCloudTargetID = nil; pendingCloudRun = nil; pendingCloudTicket = nil; cloudConfirmation = false
    apple.cancel(); consumer.reset(); relay.reset(); selectedEngine = nil; selectedTargetID = nil; selectedCloud = nil; translationEnabled = false; status = "翻译未启动"
  }
  private func prepare() {
    cancelDynamicPackCheck()
    guard sourceID != "auto", Language.all.contains(where: { $0.id == sourceID }) else {
      error = "跨应用广播识别需要明确的原文语言，请先把原文语言从自动检测改选为具体语言。"; return
    }
    guard foregroundActive, armed == nil, pipSelection == nil, let channel else { error = "请在前台结束现有会话并确认共享容器可用。"; return }
    guard channel.configurationIsAbsent, RegionSceneCaptureStatus.permitsIndependentCapture else { error = "请先停止其他系统广播或投屏并清理配置"; return }
    do {
      let rect = effectiveCropRect
      let config = RegionCaptureConfig(id: UUID(), armedAt: Date().timeIntervalSince1970, x: rect.minX, y: rect.minY,
        width: rect.width, height: rect.height, landscape: landscape, language: sourceID,
        contentDeduplication: contentDeduplication ? true : nil)
      try channel.arm(config, requireAbsent: true); lifecycle = RegionCaptureLifecycle(); _ = lifecycle.observe(expected: config, actual: channel.config(), snapshot: nil, now: config.armedAt, uptime: ProcessInfo.processInfo.systemUptime); armed = config; snapshot = nil; error = ""; seenCapture = false; captureStatus = "等待系统广播启动"; broadcastTracker.reset(); crossAppEnded = false; frameQueue.reset(); lastOfferedFrameTime = nil
    } catch { self.error = error.localizedDescription }
  }
  private func clearOrphanedConfiguration() {
    guard foregroundActive, armed == nil, pipSelection == nil, RegionSceneCaptureStatus.permitsIndependentCapture, let channel else {
      error = "请先在控制中心结束系统广播"; return
    }
    do {
      if let expected = channel.config() { try channel.stop(ifMatching: expected) }
      else { try channel.stopIfUnowned() }
      guard channel.configurationIsAbsent else { throw AppError(message: "清理未确认") }; error = ""; captureStatus = "遗留配置已清理" }
    catch { self.error = error.localizedDescription }
  }
  private func stop() {
    cancelDynamicPackCheck(); dynamicCloudPending = nil; dynamicCloudConfirmation = false
    clearReturn()
    cancelTranslation()
    frameQueue.clear(); lastOfferedFrameTime = nil; broadcastTracker.reset(); crossAppEnded = false; relay.clear()
    do {
      guard let channel else { throw AppError(message: "共享容器不可用，无法确认识别配置已清理") }
      if let armed { try channel.stop(ifMatching: armed) }
      guard channel.configurationIsAbsent else { throw AppError(message: "识别配置清理未确认；不会删除其他会话") }
      error = ""; captureStatus = "识别配置已清理；请在控制中心确认广播已停止"
    } catch { self.error = error.localizedDescription; captureStatus = "清理未确认，请在控制中心停止系统广播" }
    armed = nil; snapshot = nil; seenCapture = false; lifecycle = RegionCaptureLifecycle()
  }
}
