import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

private struct GlossaryDocument: FileDocument {
  static var readableContentTypes: [UTType] { [.plainText] }
  let text: String
  init(text: String) { self.text = text }
  init(configuration: ReadConfiguration) throws {
    guard let data = configuration.file.regularFileContents else { throw AppError(message: "无效术语文件") }
    text = try TranslationPreferences.importedGlossary(data)
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: Data(text.utf8))
  }
}

// Normalize on read as well as write, so corrupted persisted settings cannot
// reach SwiftUI sliders before an onAppear/onChange callback runs.
@MainActor extension Binding where Value == Double {
  func boundedPreference(in range: ClosedRange<Double>, fallback: Double) -> Binding<Double> {
    Binding(get: { SafeNumericPreference.bounded(wrappedValue, in: range, fallback: fallback) },
            set: { wrappedValue = SafeNumericPreference.bounded($0, in: range, fallback: fallback) })
  }
}

// Use the installed app metadata as the only source of the displayed version.
private func appVersionLabel(bundle: Bundle = .main) -> String {
  let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知"
  let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "未知"
  return "LinguaBridge AI · \(version) Build \(build)"
}

@MainActor struct SettingsView: View {
  @AppStorage("voiceProcessing") private var voiceProcessing = false
  @AppStorage("onDeviceSpeech") private var onDeviceSpeech = false
  @AppStorage("autoSpeechTextDirection") private var autoSpeechTextDirection = false
  @AppStorage("autoTextDirection") private var autoTextDirection = true
  @AppStorage("translationPrompt") private var translationPrompt = ""
  @AppStorage("streamTranslationV103") private var streamTranslation = false
  @AppStorage(TranslationPreferences.sceneKey) private var translationScene = TranslationPreferences.Scene.general.rawValue
  @AppStorage(TranslationPreferences.glossaryKey) private var glossary = ""
  @AppStorage("speechRate") private var speechRate = 0.5
  @AppStorage("speechPitch") private var speechPitch = 1.0
  @AppStorage("appearanceV092") private var appearance = "system"
  @AppStorage("autoSegment") private var autoSegment = false
  @AppStorage("segmentSilence") private var segmentSilence = 1.5
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) var dismiss
  @Binding var fontSize: Double
  // 苹果翻译 (Apple offline) selection, shared with the text page: the
  // language-pack download lives inside 翻译引擎 under this choice.
  @AppStorage("textAppleOfflineV110") private var appleOffline = false
  // Safari plugin language choice, shared with the extension popup through
  // the App Group defaults (same safari* keys the native handler reads).
  @AppStorage("safariSourceID", store: UserDefaults(suiteName: "group.com.linguabridge.ai.interpreter"))
  private var safariSourceID = "auto"
  @AppStorage("safariTargetID", store: UserDefaults(suiteName: "group.com.linguabridge.ai.interpreter"))
  private var safariTargetID = "zh-CN"
  @AppStorage("safariProviderID", store: UserDefaults(suiteName: "group.com.linguabridge.ai.interpreter"))
  private var safariProviderID = ""
  @AppStorage("safariAutoTranslate", store: UserDefaults(suiteName: "group.com.linguabridge.ai.interpreter"))
  private var safariAutoTranslate = false
  @AppStorage("safariEngineStatus", store: UserDefaults(suiteName: "group.com.linguabridge.ai.interpreter"))
  private var safariEngineStatus = ""
  @AppStorage("safariEngineName", store: UserDefaults(suiteName: "group.com.linguabridge.ai.interpreter"))
  private var safariEngineName = ""
  @AppStorage("textPageEngineV1") private var textPageEngineID = ""
  var embedded = false
  init(fontSize: Binding<Double>, embedded: Bool = false) {
    _fontSize = fontSize
    self.embedded = embedded
  }
  private struct ProviderDraft: Identifiable {
    let provider: Provider
    let original: Provider?
    var id: UUID { provider.id }
  }
  @State private var draft: ProviderDraft?
  @State private var showHistory = false
  @State private var showOfflinePacks = false
  @StateObject private var speech = SpeechController()
  @State private var voiceRefresh = UUID()
  @State private var confirm = false
  @State private var confirmHistoryRecovery = false
  @State private var confirmDeleteHistoryArchives = false
  @State private var historyNotice = ""
  @State private var confirmConfigurationRecovery = false
  @State private var recoveryCandidate: ConfigurationSnapshot?
  @State private var configurationNotice = ""
  @State private var confirmCredentialReset = false
  @State private var credentialResetCandidate: ConfigurationSnapshot?
  @State private var orphanCandidates = Set<UUID>()
  @State private var confirmOrphans = false
  @State private var glossaryImporting = false
  @State private var glossaryExporting = false
  @State private var glossaryDocument: GlossaryDocument?
  @State private var glossaryPending: String?
  @State private var glossaryBeforeImport = ""
  @State private var confirmGlossaryImport = false
  @State private var glossaryNotice = ""
  @State private var glossaryReadID = UUID()
  @State private var glossaryReadTask: Task<String, Error>?
  private func cancelGlossaryRead() {
    // Keep the worker slot until it exits; cancellation is cooperative and a
    // file provider may still be returning from a blocking operation.
    glossaryReadTask?.cancel()
  }
  private func readGlossary(_ url: URL) {
    guard glossaryReadTask == nil else { return }
    let id = UUID()
    let previous = glossary
    let providers = store.providers
    let revision = store.credentialRevision
    glossaryReadID = id
    glossaryPending = nil
    glossaryNotice = "正在读取术语文件…"
    // The security-scoped URL stays open for the entire worker read.
    // Preliminary key inventory and scan run off the main actor.
    // Confirmation still checks the current inventory again.
    let worker = Task.detached(priority: .utility) {
      let access = url.startAccessingSecurityScopedResource()
      defer { if access { url.stopAccessingSecurityScopedResource() } }
      let data = try OCRPhotoImport.read(url, limit: 64 * 1024, check: { try Task.checkCancellation() })
      try Task.checkCancellation()
      let validated = try TranslationPreferences.importedGlossary(data)
      let keys = try KeyStore.backupCheckKeys(providers)
      try Task.checkCancellation()
      return try ConfigurationSecretScanner.checkGlossary(validated, knownKeys: keys)
    }
    glossaryReadTask = worker
    Task { @MainActor in
      defer { if glossaryReadID == id { glossaryReadTask = nil } }
      do {
        let imported = try await worker.value
        guard glossaryReadID == id, !worker.isCancelled else { return }
        guard glossary == previous else { glossaryNotice = "原术语已变化，请重新导入"; return }
        guard store.providers == providers, store.credentialRevision == revision else {
          glossaryNotice = "服务商或凭据已变化，请重新导入"; return
        }
        glossaryPending = imported
        glossaryBeforeImport = previous
        glossaryNotice = ""
        confirmGlossaryImport = true
      } catch {
        guard glossaryReadID == id, !worker.isCancelled else { return }
        glossaryPending = nil
        glossaryNotice = (error as? AppError)?.message ?? "无法读取有效术语文件"
      }
    }
  }
  private func checkedGlossary(_ text: String) throws -> String {
    let validated = try TranslationPreferences.importedGlossary(Data(text.utf8))
    let keys = try KeyStore.backupCheckKeys(store.providers)
    return try ConfigurationSecretScanner.checkGlossary(validated, knownKeys: keys)
  }
  var body: some View {
    NavigationStack { settingsCleanup }
  }
  // Card-layered settings home: large icon + large type rows, no big
  // title, everything else lives on subpages. The engine row shows only
  // the current engine; tapping it manages keys/accounts.
  private func settingsRow(icon: String, color: Color, title: String, subtitle: String = "") -> some View {
    HStack(spacing: 12) {
      Image(systemName: icon).font(.body).foregroundStyle(.white)
        .frame(width: 34, height: 34)
        .background(color, in: RoundedRectangle(cornerRadius: 9))
      VStack(alignment: .leading, spacing: 1) {
        Text(title).font(.body).fontWeight(.semibold).foregroundStyle(.primary)
        if !subtitle.isEmpty {
          Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
      }
      Spacer()
    }.padding(.vertical, 2)
  }
  private var appearanceLabel: String {
    appearance == "dark" ? "黑暗" : (appearance == "system" ? "跟随系统" : "白天")
  }
  private var settingsForm: some View {
    List {
      Section {
        NavigationLink { engineManagePage } label: {
          settingsRow(icon: "cpu", color: .indigo, title: "翻译引擎",
                      subtitle: appleOffline ? "苹果翻译（离线语言包）"
                        : "\(store.current.name) · \(store.current.model.isEmpty ? "未设置模型" : store.current.model)")
        }
        Button { showHistory = true } label: {
          settingsRow(icon: "clock.arrow.circlepath", color: .orange, title: "历史记录")
        }
      }
      Section {
        NavigationLink { soundPage } label: {
          settingsRow(icon: "speaker.wave.2.fill", color: .pink, title: "声音", subtitle: "中文 / 意大利语 · 男声 / 女声")
        }
        NavigationLink { appearancePage } label: {
          settingsRow(icon: "circle.lefthalf.filled", color: .gray, title: "外观", subtitle: appearanceLabel)
        }
        NavigationLink { browserPluginPage } label: {
          settingsRow(icon: "safari.fill", color: .blue, title: "浏览器插件", subtitle: "网页双语 · 有字幕视频双语字幕")
        }
      }
      Section {
        NavigationLink { Form { preferenceSection; streamSection }.navigationTitle("翻译偏好").navigationBarTitleDisplayMode(.inline) } label: {
          settingsRow(icon: "text.bubble.fill", color: .teal, title: "翻译偏好")
        }
        NavigationLink { Form { glossarySection }.navigationTitle("场景与术语").navigationBarTitleDisplayMode(.inline) } label: {
          settingsRow(icon: "character.book.closed.fill", color: .purple, title: "场景与术语")
        }
        NavigationLink { Form { recognitionSection; segmentSection }.navigationTitle("语音识别").navigationBarTitleDisplayMode(.inline) } label: {
          settingsRow(icon: "mic.fill", color: .red, title: "语音识别与连续听译")
        }
        NavigationLink { Form { privacySection }.navigationTitle("隐私").navigationBarTitleDisplayMode(.inline) } label: {
          settingsRow(icon: "lock.fill", color: .brown, title: "隐私与历史保存")
        }
        NavigationLink { Form { toolsSection }.navigationTitle("工具与备份").navigationBarTitleDisplayMode(.inline) } label: {
          settingsRow(icon: "wrench.and.screwdriver.fill", color: .gray, title: "工具与备份")
        }
      }
      versionSection
    }
    .navigationTitle("")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { settingsToolbar }
    .sheet(isPresented: $showHistory) { HistoryView().environmentObject(store) }
    .sheet(isPresented: $showOfflinePacks) {
      OfflineTranslationView(initial: "", fromID: "it-IT", toID: "zh-CN").environmentObject(store)
    }
    .onDisappear { speech.stopPlayback() }
  }
  @ToolbarContentBuilder private var settingsToolbar: some ToolbarContent {
    ToolbarItem(placement: .confirmationAction) { if !embedded { Button("完成") { dismiss() } } }
  }
  private var engineManagePage: some View {
    Form {
      providerSection
    }.navigationTitle("翻译引擎").navigationBarTitleDisplayMode(.inline)
  }
  private func appearanceOption(value: String, title: String, icon: String) -> some View {
    Button { appearance = value } label: {
      HStack(spacing: 12) {
        Image(systemName: icon).font(.body).frame(width: 28)
        Text(title).font(.body).foregroundStyle(.primary)
        Spacer()
        if appearance == value { Image(systemName: "checkmark").font(.body).foregroundStyle(.blue) }
      }.padding(.vertical, 2)
    }
  }
  private var appearancePage: some View {
    Form {
      Section("外观") {
        appearanceOption(value: "light", title: "白天", icon: "sun.max.fill")
        appearanceOption(value: "dark", title: "黑暗", icon: "moon.fill")
        appearanceOption(value: "system", title: "跟随系统", icon: "circle.lefthalf.filled")
      }
      Section("同传字号") {
        Text("同传 / 连续听译原文与译文字号：\(Int(SafeNumericPreference.font(fontSize)))").font(.body)
        Slider(value: $fontSize.boundedPreference(in: 16...40, fallback: 23), in: 16...40, step: 1)
        Text("只影响同传与连续听译页面的原文、译文字号，不改变其他页面文字。")
          .font(.footnote).foregroundStyle(.secondary)
      }
    }.navigationTitle("外观").navigationBarTitleDisplayMode(.inline)
  }
  private var browserPluginPage: some View {
    Form {
      Section("插件语言（与网页里共用同一份）") {
        Picker("原文", selection: $safariSourceID) {
          Text("自动识别").tag("auto")
          Text("中文").tag("zh-CN")
          Text("意大利语").tag("it-IT")
          Text("英语").tag("en-US")
        }
        Picker("译文", selection: $safariTargetID) {
          Text("中文").tag("zh-CN")
          Text("意大利语").tag("it-IT")
          Text("英语").tag("en-US")
        }
      }
      Section("插件翻译引擎（可单独选）") {
        Picker("引擎", selection: $safariProviderID) {
          Text("跟随主引擎（\(store.current.name)）").tag("")
          ForEach(store.providers) { provider in
            Text("\(provider.name) · \(provider.model.isEmpty ? "未设置模型" : provider.model)")
              .tag(provider.id.uuidString)
          }
        }.onChange(of: safariProviderID) { _, _ in store.syncKeyboardSharedConfig() }
        Text("引擎与 API Key 在「翻译引擎」里管理，这里只选插件用哪一个，无需重复填写；Key 只留在 App 里，不进网页。网页悬浮按钮长按、或 Safari 插件弹窗里也能换引擎，三处共用同一份。")
          .font(.caption).foregroundStyle(.secondary)
        Text(safariStatusText).font(.caption).foregroundStyle(.secondary)
      }
      Section("网页自动翻译") {
        Toggle("打开网页自动双语翻译", isOn: $safariAutoTranslate)
        Text("也可以只对某个网站开启：网页悬浮按钮长按打开面板，打开「本站自动翻译」，之后这个网站每次打开自动翻译。")
          .font(.caption).foregroundStyle(.secondary)
      }
      Section("怎么启用") {
        Text("装好新版后，到 iOS 设置 → Safari 浏览器 → 扩展，打开 LinguaBridge 并允许访问网站；再在 Safari 里点插件按钮翻译网页，或给有字幕的视频开双语字幕。")
          .font(.subheadline).foregroundStyle(.secondary)
        Text("无字幕、只有声音的视频插件拿不到音频，不走插件；下载后放进 App 的音视频翻译里边播边译。")
          .font(.subheadline).foregroundStyle(.secondary)
      }
    }.navigationTitle("浏览器插件").navigationBarTitleDisplayMode(.inline)
    .onAppear { store.syncKeyboardSharedConfig() }
  }
  private var safariStatusText: String {
    switch safariEngineStatus {
    case "ready": return "插件引擎已同步：\(safariEngineName.isEmpty ? "已就绪" : safariEngineName)，Safari 里可直接翻译。"
    case "missingKey": return "插件引擎还没同步成功：所选引擎可能没填 API Key，或重签后共享钥匙串不可用。请在「翻译引擎」确认 Key 后回到本页。"
    case "appleOffline": return "主引擎当前是 Apple 离线，插件不能用离线引擎；请在上方给插件单独选一个云端引擎。"
    default: return "打开本页会自动把引擎同步给插件；同步后 Safari 弹窗会显示引擎名。"
    }
  }
  // Chinese / Italian male & female system voices, stored through the same
  // per-language voice keys the speech controller already reads.
  private func voicePicker(locale: String, title: String, sample: String) -> some View {
    let voices = SpeechVoices.available(locale: locale)
    let male = voices.first { $0.gender == .male }
    let female = voices.first { $0.gender == .female }
    let selected = UserDefaults.standard.string(forKey: SpeechVoices.key(locale)) ?? ""
    let choice = selected == male?.identifier ? "male" : (selected == female?.identifier ? "female" : "default")
    return VStack(alignment: .leading, spacing: 8) {
      Picker(title, selection: Binding(get: { choice }, set: { value in
        let identifier = value == "male" ? (male?.identifier ?? "") : (value == "female" ? (female?.identifier ?? "") : "")
        UserDefaults.standard.set(identifier, forKey: SpeechVoices.key(locale))
        voiceRefresh = UUID()
      })) {
        Text("系统默认").tag("default")
        Text(male.map { "男声 · \($0.name)" } ?? "男声（未安装）").tag("male")
        Text(female.map { "女声 · \($0.name)" } ?? "女声（未安装）").tag("female")
      }.id(voiceRefresh)
      if male == nil || female == nil {
        Text("未安装的声音可在 iOS 设置 → 辅助功能 → 朗读内容 → 声音 中下载。")
          .font(.caption).foregroundStyle(.secondary)
      }
      Button { speech.speak(sample, locale: locale) } label: {
        Label("试听\(title)", systemImage: "speaker.wave.2")
      }
    }
  }
  private var soundPage: some View {
    Form {
      Section("朗读声音") {
        voicePicker(locale: "zh-CN", title: "中文", sample: "你好，很高兴认识你。")
        voicePicker(locale: "it-IT", title: "意大利语", sample: "Buongiorno, come posso aiutarla?")
        Button("停止试听") { speech.stopPlayback() }
        NavigationLink("其他语言声音") { VoicePickerView() }
        Text("仅使用已安装的系统语音，不影响云端实时语音。").font(.caption).foregroundColor(.secondary)
      }
      Section("朗读") {
        Toggle("自动朗读译文", isOn: $store.autoSpeak)
        VStack(alignment: .leading) {
          Text("朗读速度：\(SafeNumericPreference.bounded(speechRate, in: 0.35...0.65, fallback: 0.5),specifier:"%.2f")")
          Slider(value: $speechRate.boundedPreference(in: 0.35...0.65, fallback: 0.5), in: 0.35...0.65, step: 0.05)
        }
        VStack(alignment: .leading) {
          Text("音调：\(SafeNumericPreference.bounded(speechPitch, in: 0.8...1.2, fallback: 1.0),specifier:"%.1f")")
          Slider(value: $speechPitch.boundedPreference(in: 0.8...1.2, fallback: 1.0), in: 0.8...1.2, step: 0.1)
        }
        Text("仅适用于系统朗读，不改变实时 AI 语音。").font(.caption).foregroundColor(.secondary)
      }
    }.navigationTitle("声音").navigationBarTitleDisplayMode(.inline)
      .onDisappear { speech.stopPlayback() }
  }
  private var providerSection: some View {
    Section("当前引擎与账号") {
      Text("点选引擎设为当前；点右侧按钮管理该引擎的 API Key、账号与接口。").font(.caption).foregroundStyle(.secondary)
      ForEach(store.modelMigrationNotices, id: \.self) { notice in
        Text(notice).font(.caption).foregroundStyle(.orange)
      }
      if store.providers.contains(where: { $0.isOfficialDeepSeekChat }) {
        Text("官方 DeepSeek 的旧模型别名会迁移为 deepseek-flash。Pro 等未退役的模型保持原样；请核对模型与费用。").font(.caption).foregroundStyle(.secondary)
      }
      // 苹果翻译: selecting it is the only route to the language-pack
      // download (no standalone 离线语言包 entry on the settings home).
      HStack {
        Button {
          textPageEngineID = "apple"; appleOffline = true
        } label: {
          HStack {
            Image(systemName: appleOffline ? "checkmark.circle.fill" : "circle")
              .foregroundColor(.blue)
            VStack(alignment: .leading) {
              Text("苹果翻译").foregroundColor(.primary)
              Text("离线语言包 · 无需 API Key").font(.caption).foregroundColor(.secondary)
            }
          }
        }.buttonStyle(.borderless)
        Spacer()
        if appleOffline {
          Button { showOfflinePacks = true } label: {
            Label("下载语言包", systemImage: "arrow.down.circle.fill")
          }.buttonStyle(.borderless)
        }
      }
      ForEach(store.providers) { p in
        HStack {
          Button {
            store.active = p.id
            textPageEngineID = p.id.uuidString; appleOffline = false
          } label: {
            HStack {
              Image(systemName: !appleOffline && store.current.id == p.id ? "checkmark.circle.fill" : "circle")
                .foregroundColor(.blue)
              VStack(alignment: .leading) {
                Text(p.name).foregroundColor(.primary)
                Text(p.model.isEmpty ? "未设置模型" : p.model).font(.caption).foregroundColor(
                  .secondary)
              }
            }
          }.buttonStyle(.borderless)
          Spacer()
          Button {
            draft = ProviderDraft(provider: p, original: p)
          } label: {
            Image(systemName: "slider.horizontal.3")
          }.buttonStyle(.borderless).accessibilityLabel("编辑\(p.name)")
        }
      }
      // Free on-device engine; the preset has a frozen id, so never offer
      // a second copy once any Apple Foundation Models provider exists.
      if !store.providers.contains(where: { $0.isAppleFoundationModels || $0.id == Provider.appleFoundationModelsID }) {
        Button { draft = ProviderDraft(provider: Provider.appleFoundationModelsPreset, original: nil) } label: {
          Label("添加苹果AI（免费·端侧）", systemImage: "apple.logo")
        }
      }
      Text(AppleFoundationModelsEngine.availability.message)
        .font(.caption)
        .foregroundStyle(AppleFoundationModelsEngine.availability.isAvailable ? .green : .orange)
      if !store.providers.contains(where: { $0.mode == .googleTranslate }) {
        Button { draft = ProviderDraft(provider: Provider.googleTranslatePreset, original: nil) } label: {
          Label("添加 Google 官方翻译", systemImage: "plus.circle")
        }
      }
      if !store.providers.contains(where: { $0.mode == .claude }) {
        Button {
          draft = ProviderDraft(provider: Provider.claudePreset, original: nil)
        } label: {
          Label("添加 Claude 原生服务商", systemImage: "plus.circle")
        }
      }
      Button {
        draft = ProviderDraft(provider: Provider.ollamaPreset, original: nil)
      } label: {
        Label("添加 Ollama（本地）", systemImage: "desktopcomputer")
      }
      Button {
        draft = ProviderDraft(provider: Provider.lmStudioPreset, original: nil)
      } label: {
        Label("添加 LM Studio（本地）", systemImage: "desktopcomputer")
      }
      Button {
        draft = ProviderDraft(provider: Provider(name: "自定义", base: "https://", model: "", mode: .chat), original: nil)
      } label: {
        Label("添加自定义服务商", systemImage: "plus.circle")
      }
    }
  }
  private var preferenceSection: some View {
    Section("翻译偏好") {
      Toggle("自动判断文字翻译方向", isOn: $autoTextDirection)
      Text("只用于文字和 OCR；语音识别仍使用所选麦克风语言。").font(.caption).foregroundColor(.secondary)
      TextEditor(text: $translationPrompt).frame(minHeight: 90)
        .onChange(of: translationPrompt, initial: true) { _, value in
          if value.count > 2000 { translationPrompt = String(value.prefix(2000)) }
        }
      Text("\(translationPrompt.count)/2000 字符").font(.caption).foregroundStyle(.secondary)
      Text("提示词发送上限 2000 字符。示例：使用自然口语，保留数字和名称。适用于普通翻译、多模型对比及 Gemini Live；OpenAI 专用实时翻译不支持此提示词。 ").font(.caption)
        .foregroundColor(.secondary)
      Button("恢复默认提示词") { translationPrompt = "" }
    }
  }
  private var streamSection: some View {
    Section("流式翻译（实验）") {
      Toggle("逐步显示译文", isOn: $streamTranslation)
      Text("支持 SSE 的云端接口及兼容本地 Chat。普通文字、同传使用该选项；失败不自动重试，临时译文不会保存或朗读。") .font(.caption).foregroundStyle(.secondary)
    }
  }
  private var glossarySection: some View {
    Section("场景与术语表") {
      Picker("翻译场景", selection: $translationScene) {
        ForEach(TranslationPreferences.Scene.allCases) { Text($0.label).tag($0.rawValue) }
      }
      TextEditor(text: $glossary).frame(minHeight: 110)
        .onChange(of: glossary, initial: true) { _, value in
          if value.count > TranslationPreferences.maxGlossaryCharacters { glossary = String(value.prefix(TranslationPreferences.maxGlossaryCharacters)) }
        }
      Text("选择非通用场景后，中意云端模型可使用少量内置术语参考。自定义术语优先。指定语种同传开始后锁定场景和术语表，下次会话才应用修改。每行一对术语，例如：居留证 => permesso di soggiorno。最多40组；普通云端翻译、指定语种同传的文字翻译与 OCR 按原文匹配后使用，系统语音识别也可使用术语提示。语言模型不能保证严格遵守。术语可能发送至所选服务商或 Apple 语音识别服务，不要填密钥或敏感信息。离线 Apple 翻译及旧实时音频翻译不使用这些术语。")
        .font(.caption).foregroundStyle(.secondary)
      Text("有效术语：\(TranslationPreferences.pairs(glossary).count)/40").font(.caption)
      let review = TranslationPreferences.reviewGlossary(glossary)
      if review.ignoredCount > 0 { Text("有 \(review.ignoredCount) 行格式无效或超出40组限制。").font(.caption).foregroundStyle(.orange) }
      if !review.conflicts.isEmpty {
        Text("检测到 \(review.conflicts.count) 个方向或词义冲突，请检查重复定义。中意双向冲突术语不用于对应方向的提示。").font(.caption).foregroundStyle(.orange)
        ForEach(review.conflicts, id: \.self) { Text($0).font(.caption).textSelection(.enabled) }
      }
      let builtIn = TranslationPreferences.builtInGlossary(.init(rawValue: translationScene) ?? .general)
      if !builtIn.isEmpty {
        DisclosureGroup("当前场景内置参考（只读）") {
          ForEach(builtIn, id: \.source) { pair in Text("\(pair.source) → \(pair.target)").font(.caption) }
        }
      }
      Button("导入 UTF-8 术语文件") { glossaryImporting = true }.disabled(glossaryReadTask != nil)
      if glossaryReadTask != nil {
        Button("取消读取术语", role: .cancel) {
          cancelGlossaryRead()
          glossaryNotice = "已请求取消读取术语"
        }
      }
      Button("导出 UTF-8 术语文件") {
        do { glossaryDocument = .init(text: try checkedGlossary(glossary)); glossaryExporting = true }
        catch { glossaryNotice = (error as? AppError)?.message ?? "无法导出术语" }
      }.disabled(glossary.isEmpty || glossaryReadTask != nil)
      Text("术语文件为未加密文本。只导出自定义术语，不包含内置参考；请勿填写私人信息或密钥。").font(.caption).foregroundStyle(.secondary)
      if !glossaryNotice.isEmpty { Text(glossaryNotice).font(.caption) }
      Button("清空术语表", role: .destructive) { glossary = "" }
    }
  }
  private var recognitionSection: some View {
    Section("语音识别增强") {
      Toggle("系统语音处理（实验）", isOn: $voiceProcessing)
      Toggle("仅在本机识别语音", isOn: $onDeviceSpeech)
      Toggle("按识别文字纠正翻译方向（实验）", isOn: $autoSpeechTextDirection)
      Text(
        "仍需选择说话者语言；只根据识别后的文字判断方向，不是真正的双语音频自动识别。本机识别不支持时会提示，不自动发送到云端。语音处理效果取决于设备和耳机。仅适用于普通及分段口译。"
      ).font(.caption).foregroundColor(.secondary)
    }
  }
  private var segmentSection: some View {
    Section("连续听译") {
      Toggle("默认启用连续分段模式", isOn: $autoSegment)
      VStack(alignment: .leading) {
        Text("分段停顿：\(SafeNumericPreference.bounded(segmentSilence, in: 1...3, fallback: 1.5),specifier:"%.1f") 秒")
        Slider(value: $segmentSilence.boundedPreference(in: 1...3, fallback: 1.5), in: 1...3, step: 0.5)
      }
      Text("按一侧麦克风开始，识别文字停止变化后自动分段。换段保留麦克风并缓存交接音频；系统服务自行结束、设备切换或缓冲溢出仍可能漏音，需真机核对。连续模式暂停自动朗读以避免回声。").font(
        .caption
      ).foregroundColor(.secondary)
    }
  }
  private var privacySection: some View {
    Section("隐私") {
      Toggle("在此设备保存翻译历史", isOn: $store.keepHistory)
      Text("关闭只停止新增历史，不会删除已有记录。收藏最多500条；旧收藏不会自动删除。系统设备备份可能包含本机历史、短语、配置及偏好；配置备份可选择加密；未加密 JSON 请妥善保管。").font(.caption).foregroundStyle(.secondary)
      if !historyNotice.isEmpty { Text(historyNotice).font(.caption) }
      if !store.storageError.isEmpty { Text(store.storageError).font(.caption).foregroundStyle(.orange) }
      Button("清除当前翻译历史", role: .destructive) { confirm = true }
      Text(
        "API Key 保存在此设备钥匙串。翻译时文字会发送至你选择的服务商；语音识别由 iOS 提供，可能使用 Apple 服务。OCR 在设备上处理。云端请使用可信 HTTPS 接口；本地 Chat 为明文，仅在可信网络使用。没有应用内订阅，API 服务商可能收费。"
      ).font(.footnote).foregroundColor(.secondary)
    }
  }
  private var toolsSection: some View {
    Section("工具") {
      if !store.configurationWritable {
        Text(store.configurationError).font(.caption).foregroundStyle(.orange)
        Button("重新读取原有配置") { store.retryUnreadableConfiguration() }
        Button("检查无法恢复的密钥事务") {
          credentialResetCandidate = store.credentialResetCandidate()
          if credentialResetCandidate != nil { confirmCredentialReset = true }
          else { configurationNotice = "未确认事务不可恢复，或正式配置不可读。请先解锁并重新读取配置。" }
        }
        Button("检查本地配置恢复副本") {
          recoveryCandidate = store.configurationRecoveryCandidate()
          if recoveryCandidate != nil { confirmConfigurationRecovery = true }
          else { configurationNotice = "没有可验证的恢复副本，或密钥事务尚未解决。若有导出的备份，可在配置备份与恢复中检查。请勿卸载 App。" }
        }
      } else if !store.configurationCheckpointWarning.isEmpty {
        Text(store.configurationCheckpointWarning).font(.caption).foregroundStyle(.orange)
        Button("重试更新本地恢复副本") { store.refreshConfigurationCheckpoint() }
      }
      Button("检查残留 API 密钥") {
        do {
          orphanCandidates = try store.orphanCredentialIDs()
          if orphanCandidates.isEmpty { configurationNotice = "未发现可清理的残留密钥" }
          else { confirmOrphans = true }
        } catch { configurationNotice = error.localizedDescription }
      }.disabled(!store.configurationWritable)
      Text("本地恢复副本保留最后一次成功更新的服务商、模型收藏及短语，不包含钥匙串项目。副本可能较旧。") .font(.caption).foregroundStyle(.secondary)
      if !configurationNotice.isEmpty { Text(configurationNotice).font(.caption) }
      ForEach(store.configurationRecoveryArchives, id: \.self) { archive in
        ShareLink(item: archive) { Label("导出隔离配置原始文件", systemImage: "square.and.arrow.up") }
      }
      if !store.configurationRecoveryArchives.isEmpty {
        Text("隔离配置可能包含私人短语及自定义地址，未加密导出，请妥善保管。") .font(.caption).foregroundStyle(.secondary)
      }
      ForEach(store.credentialRecoveryArchives, id: \.self) { archive in
        ShareLink(item: archive) { Label("导出隔离密钥事务原始文件", systemImage: "square.and.arrow.up") }
      }
      if !store.credentialRecoveryArchives.isEmpty {
        Text("事务原始文件可能包含私人配置及地址。未加密导出，请妥善保管；旧密钥仍在本机钥匙串，不会自动关联新身份。") .font(.caption).foregroundStyle(.secondary)
      }
      if store.needsHistoryRecovery {
        Button("重新读取原有历史") { store.retryUnreadableHistory() }
        Button("隔离损坏历史并重新开始", role: .destructive) { confirmHistoryRecovery = true }
      }
      ForEach(store.historyRecoveryArchives, id: \.self) { archive in
        ShareLink(item: archive) { Label("导出隔离历史原始文件", systemImage: "square.and.arrow.up") }
      }
      if !store.historyRecoveryArchives.isEmpty {
        Text("隔离文件包含原始私人历史，未修复其内容。导出后请妥善保管；清除当前历史不会删除隔离文件。") .font(.caption).foregroundStyle(.secondary)
        Button("删除全部隔离历史文件", role: .destructive) { confirmDeleteHistoryArchives = true }
      }
      NavigationLink("配置备份与恢复") { BackupView() }
      NavigationLink("API 用量与费用估算") { UsageView() }
      NavigationLink("截图翻译快捷指令") { ShortcutGuideView() }
    }
  }
  private var versionSection: some View {
    Section("版本") {
      Text(appVersionLabel())
      NavigationLink("第三方开源许可证") {
        thirdPartyNoticesView
      }
      Text("主界面支持连续分段听译；实时同传入口使用云端音频接口（实验功能）。").font(.footnote).foregroundColor(.secondary)
    }
  }
  private var thirdPartyNoticesText: String {
    guard let url = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt"),
          let contents = try? String(contentsOf: url, encoding: .utf8) else {
      return "许可文件不可用"
    }
    return contents
  }
  private var thirdPartyNoticesView: some View {
    let contents: String = thirdPartyNoticesText
    return ScrollView {
      Text(verbatim: contents)
        .font(Font.caption.monospaced())
        .textSelection(.enabled)
        .padding()
    }
    .navigationTitle("开源许可证")
  }
  private var settingsFiles: some View {
    settingsForm
.sheet(item: $draft) { d in ProviderEditor(provider: d.provider, original: d.original).environmentObject(store) }
        .fileExporter(isPresented: $glossaryExporting, document: glossaryDocument, contentType: .plainText, defaultFilename: "LinguaBridge-glossary") { result in
          glossaryDocument = nil
          switch result { case .success: glossaryNotice = "术语文件已保存"; case .failure: glossaryNotice = "术语导出失败" }
        }
        .fileImporter(isPresented: $glossaryImporting, allowedContentTypes: [.plainText]) { result in
          guard glossaryReadTask == nil else { return }
          do { readGlossary(try result.get()) }
          catch { glossaryPending = nil; glossaryNotice = (error as? AppError)?.message ?? "无法读取有效术语文件" }
        }
  }
  private var settingsGlossaryAndHistory: some View {
    settingsFiles
        .confirmationDialog("替换自定义术语表？", isPresented: $confirmGlossaryImport, titleVisibility: .visible) {
          Button("确认替换", role: .destructive) {
            defer { glossaryPending = nil }
            guard glossary == glossaryBeforeImport, let pending = glossaryPending else { glossaryNotice = "原术语已变化，请重新导入"; return }
            do { glossary = try checkedGlossary(pending); glossaryNotice = "术语已导入" }
            catch { glossaryNotice = (error as? AppError)?.message ?? "导入失败，原术语未改变" }
          }
          Button("取消", role: .cancel) { glossaryPending = nil }
        } message: {
          let review = TranslationPreferences.reviewGlossary(glossaryPending ?? "")
          Text("将替换当前自定义术语；导入 \(review.validCount) 组，冲突 \(review.conflicts.count) 项。")
        }
        .confirmationDialog("删除当前翻译历史和收藏？隔离文件另行管理。", isPresented: $confirm) {
          Button("确认删除", role: .destructive) { Task { historyNotice = await store.clearHistory() ? "已清除当前历史记录" : "清除失败，原有记录未删除" } }
        }.confirmationDialog("隔离损坏历史并创建空历史？", isPresented: $confirmHistoryRecovery, titleVisibility: .visible) {
          Button("保留原始文件并重新开始", role: .destructive) {
            historyNotice = store.archiveDamagedHistory() ? "原文件已隔离，可在工具中导出；新历史可正常保存" : store.storageError
          }
          Button("取消", role: .cancel) {}
        } message: { Text("仅在确认当前历史文件格式或内容损坏时执行。原始文件将保留，不会自动尝试解析或删除其中的记录。") }
  }
  private var settingsConfigurationRecovery: some View {
    settingsGlossaryAndHistory
        .confirmationDialog("恢复本地配置副本？", isPresented: $confirmConfigurationRecovery, titleVisibility: .visible) {
          Button("保留损坏原文件并恢复", role: .destructive) {
            if let candidate = recoveryCandidate {
              configurationNotice = store.restoreConfigurationCheckpoint(candidate) ? "配置已恢复，请核对服务商、模型及密钥状态" : store.configurationError
            }
            recoveryCandidate = nil
          }
          Button("取消", role: .cancel) { recoveryCandidate = nil }
        } message: {
          if let candidate = recoveryCandidate {
            Text("副本含 \(candidate.providers.count) 个服务商、\(candidate.favorites.values.reduce(0) { $0 + $1.count }) 个模型收藏、\(candidate.phrases.count) 条短语。副本可能较旧；不修改钥匙串或界面偏好。仅在正式文件缺失或确实损坏时恢复。")
          }
        }
        .confirmationDialog("隔离损坏密钥事务并重新绑定服务商？", isPresented: $confirmCredentialReset, titleVisibility: .visible) {
          Button("保留原始文件并重建密钥身份", role: .destructive) {
            if let candidate = credentialResetCandidate {
              configurationNotice = store.resetDamagedCredentialIdentity(candidate) ? "配置已恢复；请为各服务商重新填写 API Key。原密钥没有被删除。" : store.configurationError
            }
            credentialResetCandidate = nil
          }
          Button("取消", role: .cancel) { credentialResetCandidate = nil }
        } message: {
          if let candidate = credentialResetCandidate {
            Text("已确认无可验证的事务副本。保留现有 \(candidate.providers.count) 个服务商、模型收藏及短语，但全部服务商使用新的身份，必须重新填写 API Key。旧密钥与原始文件不会删除，也不会自动关联新身份。")
          }
        }
  }
  private var settingsCleanup: some View {
    settingsConfigurationRecovery
        .onDisappear {
          if glossaryReadTask != nil {
            cancelGlossaryRead()
            glossaryNotice = "已请求取消读取术语"
          }
        }
        .confirmationDialog("清理 \(orphanCandidates.count) 个残留密钥？", isPresented: $confirmOrphans, titleVisibility: .visible) {
          Button("永久清理残留密钥", role: .destructive) {
            do { let count = try store.deleteOrphanCredentials(orphanCandidates); configurationNotice = "已清理 \(count) 个残留密钥" }
            catch { configurationNotice = error.localizedDescription }
            orphanCandidates = []
          }
          Button("取消", role: .cancel) { orphanCandidates = [] }
        } message: { Text("只删除当前配置和有效恢复副本均不再引用的密钥；旧隔离文件保留，但以后可能需要重新输入密钥。不会删除其他 App 的钥匙串项目。") }
        .confirmationDialog("永久删除全部隔离历史原始文件？", isPresented: $confirmDeleteHistoryArchives, titleVisibility: .visible) {
          Button("永久删除", role: .destructive) {
            historyNotice = store.deleteHistoryRecoveryArchives() ? "隔离历史文件已删除" : "未能删除全部隔离历史文件，请解锁后重试"
          }
          Button("取消", role: .cancel) {}
        }
  }
}
@MainActor struct ProviderEditor: View {
  @EnvironmentObject var store: Store
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.dismiss) var dismiss
  @State var provider: Provider
  @State private var key = ""
  @State private var models: [String] = []
  @State private var modelSearch = ""
  @State private var busy = false
  @State private var status = ""
  @State private var error = ""
  @State private var confirmDelete = false
  @State private var confirmMigration = false
  private let initialProvider: Provider?
  @State private var editorLoaded = false
  @State private var initialScope: String?
  @State private var lastScope: String?
  @State private var clearRequested = false
  @State private var networkTask: Task<Void, Never>?
  @State private var networkID = UUID()
  init(provider: Provider, original: Provider?) {
    _provider = State(initialValue: provider)
    initialProvider = original
  }
  var scope: String? { TranslationAPI.credentialScope(provider) }
  var exists: Bool { store.providers.contains { $0.id == provider.id } }
  // On-device engine: no endpoint, no API key; save must not demand either.
  var isApple: Bool { provider.isAppleFoundationModels }
  var body: some View {
    NavigationStack {
      Form {
        Section("服务商") {
          TextField("名称", text: $provider.name)
          Picker("API 类型", selection: $provider.mode) {
            ForEach(Provider.Mode.allCases, id: \.self) { Text($0.displayName).tag($0) }
          }
          TextField("API Base URL", text: $provider.base).textInputAutocapitalization(.never)
            .autocorrectionDisabled().keyboardType(.URL).disabled(isApple)
          SecureField("API Key", text: $key).textInputAutocapitalization(.never)
            .autocorrectionDisabled().disabled(scope == nil || isApple)
          if isApple {
            Text("苹果AI在设备端运行，免费且无需接口地址和 API Key，文字不离开设备。")
              .font(.caption).foregroundColor(.secondary)
            Text(AppleFoundationModelsEngine.availability.message)
              .font(.caption)
              .foregroundStyle(AppleFoundationModelsEngine.availability.isAvailable ? .green : .orange)
          }
          if let warning = TranslationAPI.shortCredentialWarning(provider, key: key.trimmingCharacters(in: .whitespacesAndNewlines)) {
            Text(warning).font(.caption).foregroundStyle(.orange)
          }
          if !isApple {
            Text("请先填写接口地址和 API 类型，再填写该接口的密钥；变更地址会清除未保存的密钥，防止发往错误服务器。").font(.caption)
          }
          if exists && scope == initialScope && !isApple {
            Toggle("明确删除已保存密钥", isOn: $clearRequested)
            Text("输入框留空保留已保存密钥；如需删除请开启此项并保存。").font(.caption)
          }
          if !isApple {
            Text(
              provider.mode == .localChat
                ? "请将示例 IP 改为电脑私有 IPv4/IPv6、回环或 .local 地址，手机与电脑连接同一可信网络。HTTP 明文传输，仅允许无密钥请求；不要传输隐私内容。HTTPS 可选填密钥；如需认证，请使用至少 8 字符的随机长密钥。"
                : "密钥与接口地址绑定，仅保存到本机钥匙串。旧版本升级后需重新填写一次密钥。云端必须使用 HTTPS，修改地址后请确认服务商。"
            ).font(.caption).foregroundColor(.secondary)
          }
        }
        Section("普通翻译模型") {
          TextField("手动输入任意 Model ID", text: $provider.model).textInputAutocapitalization(.never)
            .autocorrectionDisabled().disabled(provider.mode == .googleTranslate || isApple)
          if isApple {
            Text("苹果AI模型固定为 \(AppleFoundationModelsEngine.modelID)，由系统提供，无需选择或下载模型列表。") .font(.caption).foregroundStyle(.secondary)
          }
          if provider.mode == .googleTranslate {
            Text("Google Cloud Translation Basic v2：NMT，按字符计费，不支持 AI 提示词、Token 参数或流式输出；需独立 API Key。使用前请开通 Cloud Translation API。") .font(.caption).foregroundStyle(.secondary)
          }
          if let notice = provider.modelMigrationNotice { Text(notice).font(.caption).foregroundStyle(.orange) }
          if let issue = provider.textModelIssue { Text(issue).font(.caption).foregroundStyle(.orange) }
          Button {
            store.toggleFavorite(provider.model, provider: provider.id)
          } label: {
            Label(
              (store.favorites[provider.id.uuidString] ?? []).contains(provider.model)
                ? "取消收藏当前模型" : "收藏当前模型",
              systemImage: (store.favorites[provider.id.uuidString] ?? []).contains(provider.model)
                ? "star.fill" : "star")
          }.disabled(
            provider.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !exists || isApple)
          ForEach((store.favorites[provider.id.uuidString] ?? []).filter { provider.mode != .gemini || Provider.geminiTextModelIssue($0) == nil }, id: \.self) { m in
            Button {
              provider.model = m
            } label: {
              Label(m, systemImage: "star.fill")
            }
          }
          Button {
            startNetwork(testing: false)
          } label: {
            Label(provider.mode == .googleTranslate ? "查看支持的 NMT 模型" : "从服务商获取最新模型", systemImage: "arrow.clockwise")
          }.disabled(busy || isApple)
          if !models.isEmpty {
            TextField("搜索模型", text: $modelSearch).textInputAutocapitalization(.never)
              .autocorrectionDisabled()
            ForEach(
              models.filter {
                (provider.mode != .gemini || Provider.geminiTextModelIssue($0) == nil) && (modelSearch.isEmpty || $0.localizedCaseInsensitiveContains(modelSearch))
              }, id: \.self
            ) { m in
              Button {
                provider.model = m
              } label: {
                HStack {
                  Text(m).font(.subheadline)
                  Spacer()
                  if provider.model == m { Image(systemName: "checkmark") }
                }
              }
            }
          }
          Text("列表筛除已知 Gemini 专用转写、Live、TTS 等模型；未知的新 Model ID 仍可手动填写。实时模型在同传内独立设置。").font(.caption).foregroundColor(.secondary)
        }
        Section("高级模型参数") {
          Toggle(
            "自定义温度",
            isOn: Binding(
              get: { provider.temperature != nil && provider.allowsCustomTemperature }, set: { provider.temperature = $0 ? 0.2 : nil }))
            .disabled(!provider.allowsCustomTemperature)
          if !provider.allowsCustomTemperature {
            Text("此模型不支持自定义采样参数或能力未知，使用服务端默认设置。").font(.caption).foregroundStyle(.secondary)
          }
          if provider.openAISamplingPolicy == .requiresNoReasoning && provider.temperature != nil {
            Text("此模型的自定义温度仅在关闭推理时生效。已指定推理档位的请求保留原档位。").font(.caption).foregroundStyle(.secondary)
          }
          if provider.mode == .gemini && provider.model.lowercased().contains("gemini-4-") {
            Text("Gemini 4 文字模型使用低思考档，温度可能被忽略。").font(.caption).foregroundStyle(.secondary)
          }
          if let temperature = provider.temperature, provider.allowsCustomTemperature {
            Slider(
              value: Binding(
                get: { provider.temperature ?? 0.2 }, set: { provider.temperature = $0 }),
              in: 0...1, step: 0.1)
            Text("温度：\(temperature,specifier:"%.1f")")
          }
          Toggle(
            "限制输出 Token",
            isOn: Binding(
              get: { provider.maxOutputTokens != nil },
              set: { provider.maxOutputTokens = $0 ? 2048 : nil }))
          if let n = provider.maxOutputTokens {
            Stepper(
              "上限：\(n)",
              value: Binding(
                get: { provider.maxOutputTokens ?? 2048 }, set: { provider.maxOutputTokens = $0 }),
              in: 16...32768, step: 16)
          }
          Text("默认不传入可选参数；某些推理模型不支持温度或输出参数，遇到错误可关闭。适用于普通文字接口，不影响实时接口。").font(.caption)
            .foregroundColor(.secondary)
        }
        Section("连接测试") {
          Button {
            startNetwork(testing: true)
          } label: {
            Label(isApple ? "测试苹果AI端侧翻译（意大利语 → 中文）" : "测试意大利语 → 中文", systemImage: "checkmark.shield")
          }.disabled(busy)
          if busy { ProgressView() }
          if !status.isEmpty { Text(status).font(.footnote).textSelection(.enabled) }
        }
        if exists && store.providers.count > 1 {
          Section { Button("删除此服务商", role: .destructive) { confirmDelete = true }.disabled(busy) }
        }
      }.disabled(busy).navigationTitle(provider.name).navigationBarTitleDisplayMode(.inline).toolbar
      {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") {
            cancelNetwork()
            dismiss()
          }
        }
        ToolbarItem(placement: .confirmationAction) { Button("保存") { save() }.disabled(busy) }
      }.onDisappear { cancelNetwork() }
        .onChange(of: scenePhase) { _, phase in
          if phase == .background { cancelNetwork() }
        }.onAppear {
          if !editorLoaded {
            editorLoaded = true
            initialScope = scope
            lastScope = scope
            do {
              try ProviderListTools.validateEditor(initialProvider, current: store.providers, id: provider.id)
              key = ""
              status = isApple ? AppleFoundationModelsEngine.availability.message : KeyStore.editorStatus(provider)
            } catch { self.error = error.localizedDescription }
          }
        }.onChange(of: provider.mode) { _, mode in
          if mode == .googleTranslate {
            let preset = Provider.googleTranslatePreset
            provider.base = preset.base; provider.model = preset.model
            provider.temperature = nil; provider.maxOutputTokens = nil
          } else if mode == .appleFoundationModels {
            // No endpoint or key on device; drop any entered secret so it
            // can never be saved against this engine.
            provider.base = ""; provider.model = AppleFoundationModelsEngine.modelID
            provider.maxOutputTokens = nil
            key = ""; clearRequested = false; models = []
          }
        }.onChange(of: scope) { _, newScope in
          if newScope != lastScope {
            clearRequested = false
            models = []
            if isApple {
              key = ""
              status = AppleFoundationModelsEngine.availability.message
            } else if newScope != nil && newScope == initialScope {
              key = ""
              status = KeyStore.editorStatus(provider)
            } else {
              key = ""
              status = "接口或认证类型已变更，请重新输入对应 API Key"
            }
            lastScope = newScope
          }
        }.alert("提示", isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } }))
      {
        Button("确定", role: .cancel) { error = "" }
      } message: {
        Text(error)
      }.confirmationDialog("确认迁移旧模型？", isPresented: $confirmMigration) {
        Button("迁移并保存") { save(confirmingMigration: true) }
        Button("取消", role: .cancel) {}
      } message: { Text(provider.modelMigrationNotice ?? "请核对模型与费用。") }
      .confirmationDialog("删除服务商和本机密钥？", isPresented: $confirmDelete) {
        Button("删除", role: .destructive) {
          do {
            guard store.configurationWritable else {
              throw AppError(message: store.configurationError)
            }
            try ProviderListTools.validateEditor(initialProvider, current: store.providers, id: provider.id)
            let (remaining, next) = try ProviderListTools.removing(provider.id, from: store.providers, active: store.active)
            var favorites = store.favorites
            favorites.removeValue(forKey: provider.id.uuidString)
            guard store.applyConfiguration(providers: remaining, favorites: favorites, phrases: store.phrases,
                credentialEdit: .init(provider: provider, value: "")) else {
              throw AppError(message: store.configurationError)
            }
            store.active = next
            dismiss()
          } catch { self.error = error.localizedDescription }
        }
      }
    }
  }
  func save(confirmingMigration: Bool = false) {
    if !confirmingMigration, provider.modelMigrationNotice != nil { confirmMigration = true; return }
    guard store.configurationWritable else {
      error = store.configurationError
      return
    }
    guard scope == lastScope else {
      key = ""
      lastScope = scope
      error = isApple ? "引擎类型已更改，请确认后再次保存" : "接口已更改，请重新输入密钥"
      return
    }
    let name = provider.name.trimmingCharacters(in: .whitespacesAndNewlines)
    let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
    let wasExisting = exists
    if isApple {
      // On-device engine: no endpoint and no key are required, and a key
      // must never be stored for it. Normalize to the frozen preset
      // identity and refuse a second copy.
      guard secret.isEmpty else {
        error = "苹果AI无需 API Key，请清空密钥后再保存"
        return
      }
      guard !store.providers.contains(where: {
        $0.id != provider.id && ($0.isAppleFoundationModels || $0.id == Provider.appleFoundationModelsID)
      }) else {
        error = "已添加苹果AI（免费），请勿重复添加"
        return
      }
      provider.base = ""
      provider.model = AppleFoundationModelsEngine.modelID
      if !wasExisting { provider.id = Provider.appleFoundationModelsID }
    } else {
      guard let endpoint = TranslationAPI.endpoint(provider), scope != nil else {
        error = "云端需要 HTTPS，本地 Chat 需要私有 IPv4/IPv6、回环或 .local 地址"
        return
      }
      if provider.mode == .googleTranslate && !provider.supportsGoogleNMT { error = "Google 翻译请使用 NMT 模型"; return }
      if endpoint.scheme == "http" && !secret.isEmpty {
        error = "本地 HTTP 不允许 API Key"
        return
      }
      if provider.mode == .localChat, let issue = TranslationAPI.localKeyIssue(secret), !(clearRequested && scope == initialScope) {
        error = issue
        return
      }
      if wasExisting && scope != initialScope && secret.isEmpty && provider.mode != .localChat {
        error = "更换接口后请重新填写密钥，再保存"
        return
      }
    }
    guard !name.isEmpty, name.count <= 100, provider.base.count <= 500, provider.model.count <= 250
    else {
      error = "名称不能为空，名称/地址/模型长度上限为100/500/250字符"
      return
    }
    guard wasExisting || store.providers.count < 50 else {
      error = "服务商最多50个，请先清理"
      return
    }
    do {
      try ProviderListTools.validateEditor(initialProvider, current: store.providers, id: provider.id)
      guard !(clearRequested && !secret.isEmpty) else { throw AppError(message: "删除密钥与输入新密钥不能同时进行，请选择其中一项。") }
      provider.name = name
      let change: ConfigurationCredentialEdit?
      if clearRequested && scope == initialScope { change = .init(provider: provider, value: "") }
      // Switching an existing cloud provider to Apple AI clears its old
      // key (empty value); a fresh preset needs no credential edit at all.
      else if !secret.isEmpty || (wasExisting && scope != initialScope) { change = .init(provider: provider, value: secret) }
      else { change = nil }
      guard store.update(provider, credentialEdit: change) else { throw AppError(message: store.configurationError) }
      dismiss()
    } catch { self.error = error.localizedDescription }
  }
  // Own the request for the lifetime of this editor. A late callback must never
  // mutate a newer operation or a dismissed editor.
  func cancelNetwork() {
    networkID = UUID()
    networkTask?.cancel()
    networkTask = nil
    busy = false
  }
  func startNetwork(testing: Bool) {
    guard !busy, networkTask == nil else { return }
    do { try ProviderListTools.validateEditor(initialProvider, current: store.providers, id: provider.id) } catch { self.error = error.localizedDescription; return }
    guard scope == lastScope else {
      key = ""
      lastScope = scope
      error = "接口已更改，请重新输入密钥"
      return
    }
    let entered = key.trimmingCharacters(in: .whitespacesAndNewlines)
    // Apple AI never carries a key, even if one is somehow still stored.
    guard let effective = isApple ? Optional("") : (entered.isEmpty && !clearRequested && exists && scope == initialScope
      ? KeyStore.availableKey(provider) : Optional(entered)) else {
      error = "无法安全读取已保存的密钥，请解锁设备并检查配置恢复状态后重试。"; return
    }
    let id = UUID()
    networkID = id
    busy = true
    status = ""
    let api = TranslationAPI(provider: provider, key: effective)
    networkTask = Task {
      defer {
        if networkID == id {
          networkTask = nil
          busy = false
        }
      }
      do {
        try Task.checkCancellation()
        if testing {
          let t = try await api.translate(
            "Buongiorno, quanto costa?", from: "Italian", to: "Simplified Chinese")
          guard networkID == id, !Task.isCancelled else { return }
          status = "测试成功：\(t)"
        } else {
          let list = try await api.models()
          guard networkID == id, !Task.isCancelled else { return }
          models = list
          status = api.provider.mode == .googleTranslate ? "内置 NMT 模型；请点击测试翻译验证密钥" : (list.isEmpty ? "没有返回模型，请手动输入 Model ID" : "获取了 \(list.count) 个模型")
        }
      } catch {
        guard networkID == id, !Task.isCancelled else { return }
        // Explicit local diagnostic only; never export server payloads or credentials.
        if let appError = error as? AppError { self.error = "\(appError.message) [\(appError.diagnosticCode)]" }
        else { self.error = "请求失败，请检查连接或配置 [LB-unspecified]" }
      }
    }
  }
}
