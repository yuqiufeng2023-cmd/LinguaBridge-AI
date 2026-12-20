import SwiftUI
import UniformTypeIdentifiers

struct BackupDocument: FileDocument {
  static var readableContentTypes: [UTType] { [.json] }
  var data: Data
  init(data: Data) { self.data = data }
  init(configuration: ReadConfiguration) throws {
    guard let d = configuration.file.regularFileContents,
      d.count <= BackupEncryption.maximumFileBytes
    else { throw AppError(message: "无效备份文件") }
    data = d
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}
@MainActor struct BackupView: View {
  @EnvironmentObject var store: Store
  @AppStorage("theme") private var theme = "经典蓝"
  @AppStorage("appearanceV092") private var appearance = "system"
  @AppStorage("textSourceV092") private var textSource = "auto"
  @AppStorage("textTargetV092") private var textTarget = "zh-CN"
  @AppStorage("textStyleV092") private var textStyle = "natural"
  @AppStorage("fontSize") private var fontSize = 23.0
  @AppStorage("speechRate") private var rate = 0.5
  @AppStorage("speechPitch") private var pitch = 1.0
  @AppStorage("autoTextDirection") private var direction = true
  @AppStorage("flipRemote") private var flip = true
  @State private var document: BackupDocument?
  @State private var exporting = false
  @State private var importing = false
  @AppStorage(TranslationPreferences.glossaryKey) private var glossary = ""
  @State private var includePhrases = false
  @State private var includeGlossary = false
  @State private var includeHistory = true
  @State private var restoreHistory = true
  @State private var restoreGlossary = false
  @State private var glossaryBeforeRestore = ""
  @State private var restorePreferences = false
  @State private var pending: ConfigurationBackup?
  @State private var status = ""
  @State private var encrypt = true
  @State private var password = ""
  @State private var passwordAgain = ""
  @State private var importPassword = ""
  @State private var encryptedInput: Data?
  @State private var operation = BackupOperationGate()
  @State private var workerTask: Task<WorkerResult, Error>?
  @State private var confirmRebuild = false
  // Retained after a history-restore failure so history alone can be
  // retried without re-merging configuration.
  private struct HistoryRetry { let backup: [Entry]; let recovering: Bool }
  @State private var historyRetry: HistoryRetry?
  private var processing: Bool { operation.busy }
  private enum WorkerResult: Sendable {
    case encrypted(Data)
    case decoded(ConfigurationBackup)
    case sealed(Data)
  }
  private func invalidateWorker() {
    operation.invalidate()
    workerTask?.cancel()
  }
  private func startWorker(reading: Bool = false, work: @escaping @Sendable () throws -> WorkerResult) {
    guard let id = operation.begin() else { return }
    let worker = Task.detached(priority: .utility) {
      try Task.checkCancellation()
      let result = try work()
      try Task.checkCancellation()
      return result
    }
    workerTask = worker
    Task { @MainActor in
      defer { if operation.finish(id) { workerTask = nil } }
      do {
        let result = try await worker.value
        guard operation.accepts(id), !worker.isCancelled else { return }
        switch result {
        case .encrypted(let data):
          encryptedInput = data; status = "请输入密码以解密并检查备份"
        case .decoded(let backup):
          glossaryBeforeRestore = glossary; restoreGlossary = false; restorePreferences = false; restoreHistory = true
          pending = backup; encryptedInput = nil
          status = "请检查导入内容，再确认合并"
        case .sealed(let data):
          document = BackupDocument(data: data); exporting = true
        }
      } catch {
        guard operation.accepts(id), !worker.isCancelled else { return }
        status = reading ? "无法读取有效备份：\((error as? AppError)?.message ?? "格式错误")" : error.localizedDescription
      }
    }
  }
  nonisolated private static func readImport(_ url: URL) throws -> WorkerResult {
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    // Keep permission alive throughout the bounded read, including the
    // regular-file / symlink / changed-size validation in the shared reader.
    let data: Data
    do {
      data = try OCRPhotoImport.read(url, limit: BackupEncryption.maximumFileBytes, check: { try Task.checkCancellation() })
    } catch is CancellationError {
      throw CancellationError()
    } catch OCRPhotoImport.Failure.oversized {
      throw AppError(message: "备份文件超过大小限制")
    } catch OCRPhotoImport.Failure.changed {
      throw AppError(message: "备份文件在读取期间发生变化，请重新选择")
    } catch {
      throw AppError(message: "无法读取有效的普通备份文件")
    }
    try Task.checkCancellation()
    if try BackupEncryption.isEncrypted(data) {
      guard BackupEncryption.available else { throw AppError(message: "当前环境无法解密此备份") }
      return .encrypted(data)
    }
    try Task.checkCancellation()
    return .decoded(try ConfigurationBackup.decode(data, knownKeys: KeyStore.backupCheckKeys([])))
  }
  var body: some View {
    Form {
      exportSection
      importSection
      if !status.isEmpty {
        Section("结果") {
          Text(status).textSelection(.enabled)
          if historyRetry != nil {
            Button("重试恢复历史") { retryHistoryRestore() }.disabled(processing || importing || exporting)
          }
        }
      }
    }.navigationTitle("配置备份与恢复")
      .onDisappear {
        password = ""; passwordAgain = ""; importPassword = ""
        if processing {
          invalidateWorker()
          status = "已请求取消；请等待当前操作退出后重试"
        }
      }
      .fileExporter(
        isPresented: $exporting, document: document, contentType: .json,
        defaultFilename: "LinguaBridge-settings"
      ) { result in
        document = nil
        switch result {
        case .success: status = "备份已保存"
        case .failure: status = "导出失败"
        }
      }
      .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
        guard !processing, !exporting else { return }
        pending = nil; encryptedInput = nil; importPassword = ""
        restoreGlossary = false; restorePreferences = false; restoreHistory = true
        do {
          let url = try result.get()
          status = "正在读取并检查备份…"
          startWorker(reading: true) { try Self.readImport(url) }
        } catch { status = "无法读取有效备份：\((error as? AppError)?.message ?? "格式错误")" }
      }
  }
  // Keep the Form and each section in separate type-checking expressions.
  private var exportSection: some View {
    Section("导出配置") {
      Toggle("包含常用短语（可能含私人信息）", isOn: $includePhrases)
      Toggle("包含自定义术语（可能含私人信息）", isOn: $includeGlossary)
      Toggle("包含翻译历史（含收藏与字幕时间轴，可能含私人信息）", isOn: $includeHistory)
      if BackupEncryption.available {
        Toggle("使用密码加密备份", isOn: $encrypt)
        if encrypt {
          SecureField("备份密码（至少12字符）", text: $password)
          SecureField("再次输入密码", text: $passwordAgain)
          Text("密码不会保存；忘记密码无法恢复。建议使用长随机密码。旧版 App 只能读取未加密备份。").font(.caption)
        }
      }
      Button(encrypt && BackupEncryption.available ? "导出加密备份" : "导出未加密 JSON 备份") { export() }
        .disabled(processing || importing || exporting || (encrypt && BackupEncryption.available && (!BackupEncryption.validPassword(password) || !password.utf8.elementsEqual(passwordAgain.utf8))))
      Text("包含服务商地址、模型、收藏及部分界面偏好；按上方开关还可包含短语、术语与翻译历史（含收藏与字幕时间轴）。不会导出钥匙串中的 API 密钥或语音。导出前会检查已保存密钥和常见密钥格式（历史文本同样检查），但无法识别所有秘密。未加密 JSON 请妥善保管；加密也不代表可以导出密钥。").font(
        .footnote)
    }
  }
  private var importSection: some View {
    Section("导入配置") {
      Button("选择备份文件") { importing = true }.disabled(processing || importing || exporting)
      if encryptedInput != nil {
        SecureField("输入备份密码", text: $importPassword)
        Button("解密并检查") { decryptImport() }.disabled(processing || importing || exporting || !BackupEncryption.validPassword(importPassword))
        Button("取消解密", role: .cancel) { encryptedInput = nil; importPassword = "" }.disabled(processing)
      }
      if processing {
        ProgressView("正在处理备份…")
        Button("取消当前处理", role: .cancel) {
          invalidateWorker()
          status = "已请求取消；请等待当前操作退出后重试"
        }
      }
      if let p = pending { backupPreview(p) }
      Text("导入前请确认每个服务商地址。正常合并保留现有配置和密钥，不自动切换服务商；损坏配置重建需要重新选择服务商。新服务商使用全新 ID，需要重新输入密钥。短语最多 300 条。").font(.footnote)
    }
  }
  @ViewBuilder private func backupPreview(_ p: ConfigurationBackup) -> some View {
    Text("服务商 \(p.providers.count) 个 · 短语 \(p.phrases.count) 条" + (p.history.map { " · 历史 \($0.count) 条（收藏 \($0.filter { $0.starred == true }.count) 条）" } ?? " · 无历史记录"))
    ForEach(p.providers) { provider in
      VStack(alignment: .leading) {
        Text(provider.name)
        Text(provider.base).font(.caption).textSelection(.enabled)
        Text(provider.model).font(.caption)
        if let notice = provider.modelMigrationNotice { Text(notice).font(.caption).foregroundStyle(.orange) }
      }
    }
    Toggle("同时恢复界面和朗读偏好", isOn: $restorePreferences)
    if p.history != nil {
      Toggle("同时恢复翻译历史", isOn: $restoreHistory)
      Text(store.configurationWritable ? "历史按记录合并：同一条记录保留较新版本，收藏不会丢失。" : "重建模式下历史将整体替换为备份中的记录。")
        .font(.caption).foregroundStyle(.secondary)
    }
    if let terms = p.glossary {
      Toggle("同时替换自定义术语", isOn: $restoreGlossary)
      Text(terms.isEmpty ? "此备份术语表为空；选中后将清空当前术语。" : "备份含 \(TranslationPreferences.reviewGlossary(terms).validCount) 组术语；选中后将替换当前术语，而非合并。")
        .font(.caption).foregroundStyle(.secondary)
      if !terms.isEmpty {
        DisclosureGroup("查看备份术语") { Text(terms).textSelection(.enabled).font(.caption) }
      }
    }
    if store.configurationWritable {
      Button("确认合并备份") { restore(p) }.disabled(processing || importing || exporting)
    } else {
      Button("确认从备份重建损坏配置", role: .destructive) { confirmRebuild = true }.disabled(processing || importing || exporting)
      Text("仅在正式文件缺失或确认损坏且无未完成密钥事务时执行。保留损坏原文件；所有服务商分配新 ID，需重新填写 API Key。原钥匙串不会被删除。") .font(.caption).foregroundStyle(.orange)
      .confirmationDialog("重建将整体替换历史记录，确定继续？", isPresented: $confirmRebuild, titleVisibility: .visible) {
        Button("确认重建并整体替换历史", role: .destructive) { restore(p) }
        Button("取消", role: .cancel) {}
      } message: {
        Text("重建模式下，翻译历史将整体替换为备份中的记录，当前历史（包括尚未保存的修改）不会保留。所有服务商将分配新 ID，需重新填写 API Key。")
      }
    }
    Button("取消导入", role: .cancel) { pending = nil; restoreGlossary = false; restorePreferences = false; restoreHistory = true }.disabled(processing)
  }
  func export() {
    guard !processing, !importing, !exporting else { return }
    guard store.configurationWritable else { status = store.configurationError; return }
    guard !includeHistory || !store.needsHistoryRecovery else {
      status = "历史文件当前不可读，无法导出含历史的备份；请先在设置中恢复历史，或关闭“包含翻译历史”。"; return
    }
    do {
      let preferences = BackupPreferences(
        theme: theme, fontSize: fontSize, speechRate: rate, speechPitch: pitch,
        autoTextDirection: direction, flipRemote: flip, appearance: appearance,
        textSource: textSource, textTarget: textTarget, textStyle: textStyle)
      let b = ConfigurationBackup(
        providers: store.providers,
        favorites: store.favorites.filter { item in
          store.providers.contains { $0.id.uuidString == item.key }
        }, phrases: includePhrases ? store.phrases : [], preferences: preferences,
        glossary: includeGlossary ? glossary : nil,
        history: includeHistory ? store.history.map(Self.backupEntry) : nil)
      let data = try b.encoded(knownKeys: KeyStore.backupCheckKeys(store.providers))
      if encrypt && BackupEncryption.available {
        guard password.utf8.elementsEqual(passwordAgain.utf8), BackupEncryption.validPassword(password) else { throw AppError(message: "请核对备份密码") }
        let captured = password; password = ""; passwordAgain = ""
        status = "正在加密备份…"
        startWorker { .sealed(try BackupEncryption.seal(data, password: captured)) }
      } else {
        document = BackupDocument(data: data); exporting = true
      }
    } catch { status = error.localizedDescription }
  }
  private func decryptImport() {
    guard let data = encryptedInput, !processing, !importing, !exporting else { return }
    let captured = importPassword; importPassword = ""
    pending = nil; restoreGlossary = false; restorePreferences = false; restoreHistory = true
    status = "正在解密并检查备份…"
    startWorker {
      let clear = try BackupEncryption.open(data, password: captured)
      try Task.checkCancellation()
      return .decoded(try ConfigurationBackup.decode(clear, knownKeys: KeyStore.backupCheckKeys([])))
    }
  }
  func restore(_ backup: ConfigurationBackup) {
    guard !processing, !importing, !exporting else { return }
    let recovering = !store.configurationWritable
    do {
      try backup.checkExportSecrets(knownKeys: KeyStore.backupCheckKeys([]))
      let restoredGlossary = try backup.glossaryForRestore(selected: restoreGlossary, expected: glossaryBeforeRestore, current: glossary)
      // Validate the history before any commit so an invalid or oversized
      // history aborts the whole restore with nothing applied. This merge
      // against the current snapshot is validation only: the committed set
      // is re-merged inside the history queue against the state at
      // execution, so mutations queued meanwhile are never overwritten.
      var historyBackup: [Entry]?
      if restoreHistory, let backupHistory = backup.history {
        let converted = backupHistory.map(Self.historyEntry)
        _ = recovering
          ? try HistoryTools.restoredHistory(backup: converted)
          : try HistoryTools.mergedHistory(backup: converted, into: store.history)
        historyBackup = converted
      }
      var addedPhrases = backup.phrases.count
      var duplicatePhrases = 0
      if recovering {
        guard store.restoreConfigurationExport(backup) else { status = store.configurationError; return }
      } else {
        let (providers, favorites) = try backup.mergedProviders(
          existing: store.providers, existingFavorites: store.favorites)
        let phraseMerge = backup.mergePhraseDetails(existing: store.phrases)
        guard phraseMerge.omitted == 0 else {
          status = "有 \(phraseMerge.omitted) 条短语超过容量，未合并任何配置。请清理后重试。"; return
        }
        guard store.applyConfiguration(providers: providers, favorites: favorites,
          phrases: phraseMerge.phrases) else {
          status = store.configurationError
          return
        }
        addedPhrases = phraseMerge.added; duplicatePhrases = phraseMerge.duplicates
      }
      if restorePreferences {
        let p = backup.preferences
        theme = p.theme
        fontSize = p.fontSize
        rate = p.speechRate
        pitch = p.speechPitch
        direction = p.autoTextDirection
        flip = p.flipRemote
        if let value = p.appearance { appearance = value }
        if let value = p.textStyle { textStyle = value }
        if let value = p.textTarget, Language.all.contains(where: { $0.id == value }) { textTarget = value }
        if let value = p.textSource, value == "auto" || Language.all.contains(where: { $0.id == value }) { textSource = value }
        if textSource == textTarget { textSource = "auto" }
      }
      // Preferences use UserDefaults; do not write before configuration commit.
      if let restoredGlossary { glossary = restoredGlossary }
      pending = nil; restoreGlossary = false; restorePreferences = false; restoreHistory = true
      historyRetry = nil
      let notices = Array(Set(backup.providers.compactMap { $0.modelMigrationNotice })).sorted()
      let result = recovering ? "已从备份重建配置，保留原始损坏文件（如存在）。请重新填写 API Key。" : "合并完成。短语新增 \(addedPhrases) 条，重复跳过 \(duplicatePhrases) 条。新服务商请重新填写 API Key。"
      let baseStatus = ([result] + (restoredGlossary == nil ? [] : ["已应用所选术语设置。"]) + notices).joined(separator: "\n")
      if let historyBackup {
        // Completion is only reported once the history queue confirms it;
        // a failure keeps a history-only retry instead of showing success.
        status = "配置已合并，正在恢复历史…"
        Task { @MainActor in
          let restored = await store.restoreHistory(backup: historyBackup, recovering: recovering)
          if restored {
            status = baseStatus + "\n历史已恢复，共 \(store.history.count) 条。"
          } else {
            historyRetry = HistoryRetry(backup: historyBackup, recovering: recovering)
            status = "配置已合并，但历史恢复失败，未完成；原有历史未被覆盖。可在下方重试恢复历史。"
              + (notices.isEmpty ? "" : "\n" + notices.joined(separator: "\n"))
          }
        }
      } else {
        status = baseStatus
      }
    } catch { status = error.localizedDescription }
  }
  private func retryHistoryRestore() {
    guard let retry = historyRetry, !processing, !importing, !exporting else { return }
    status = "正在恢复历史…"
    Task { @MainActor in
      let restored = await store.restoreHistory(backup: retry.backup, recovering: retry.recovering)
      if restored {
        historyRetry = nil
        status = "历史已恢复，共 \(store.history.count) 条。"
      } else {
        status = "历史恢复仍失败，未完成；原有历史未被覆盖。可再次重试。"
      }
    }
  }
  // Field-by-field conversion between the backup mirror type and Entry.
  // An unknown kind raw value degrades to model inference, matching Entry decode.
  private static func backupEntry(_ entry: Entry) -> BackupHistoryEntry {
    BackupHistoryEntry(
      id: entry.id, date: entry.date, original: entry.original, translated: entry.translated,
      from: entry.from, to: entry.to, model: entry.model, starred: entry.starred,
      kind: entry.kind.rawValue,
      cues: entry.cues?.map { BackupHistoryCue(startMS: $0.startMS, endMS: $0.endMS, original: $0.original, translated: $0.translated) })
  }
  private static func historyEntry(_ entry: BackupHistoryEntry) -> Entry {
    Entry(
      id: entry.id, date: entry.date, original: entry.original, translated: entry.translated,
      from: entry.from, to: entry.to, model: entry.model, starred: entry.starred,
      kind: entry.kind.flatMap { HistoryKind(rawValue: $0) },
      cues: entry.cues?.map { HistoryCue(startMS: $0.startMS, endMS: $0.endMS, original: $0.original, translated: $0.translated) })
  }
}
