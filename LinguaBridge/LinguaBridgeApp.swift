import AVFoundation
import Combine
import PhotosUI
import NaturalLanguage
import SwiftUI
import UIKit

struct Language: Identifiable, Hashable {
  let id: String
  let name: String
  let english: String
  static let all: [Language] = [
    .init(id: "zh-CN", name: "简体中文", english: "Simplified Chinese"),
    .init(id: "it-IT", name: "意大利语", english: "Italian"),
    .init(id: "en-US", name: "英语", english: "English"),
    .init(id: "zh-TW", name: "繁體中文", english: "Traditional Chinese"),
    .init(id: "fr-FR", name: "法语", english: "French"),
    .init(id: "de-DE", name: "德语", english: "German"),
    .init(id: "es-ES", name: "西班牙语", english: "Spanish"),
    .init(id: "pt-PT", name: "葡萄牙语", english: "Portuguese"),
    .init(id: "ja-JP", name: "日语", english: "Japanese"),
    .init(id: "ko-KR", name: "韩语", english: "Korean"),
    .init(id: "ar-SA", name: "阿拉伯语", english: "Arabic"),
    .init(id: "ur-PK", name: "乌尔都语", english: "Urdu"),
    .init(id: "ru-RU", name: "俄语", english: "Russian"),
  ]
}
// Heuristic only: proper names, mixed-language text and localized numeric forms can differ.
enum TranslationReview {
  static func warning(source: String, translation: String, target: Language) -> String {
    var notices: [String] = []
    if translation.count >= 20 {
      let recognizer = NLLanguageRecognizer()
      recognizer.processString(String(translation.prefix(500)))
      if let found = recognizer.dominantLanguage,
        recognizer.languageHypotheses(withMaximum: 1)[found, default: 0] >= 0.9 {
        let expected = target.id.split(separator: "-").first
        let actual = found.rawValue.split(separator: "-").first
        if let expected, let actual, expected != actual { notices.append("译文语言可能不符") }
      }
    }
    // Compare complete numeric runs without reformatting or changing the output.
    func digitRuns(_ text: String) -> [String] {
      text.split(whereSeparator: { character in
        guard let value = character.asciiValue else { return true }
        return !(48...57).contains(value)
      }).map(String.init).sorted()
    }
    let originalNumbers = digitRuns(source)
    let translatedNumbers = digitRuns(translation)
    if !originalNumbers.isEmpty && originalNumbers != translatedNumbers {
      notices.append("数字或数字格式可能变化")
    }
    return notices.isEmpty ? "" : notices.joined(separator: "；") + "，请核对（仅提示，不代表一定有误）。"
  }
}
// WS-B pure logic begin
// Appearance defaults to light; an explicitly stored choice is never overwritten.
enum AppearanceDefaultPolicy {
  static let key = "appearanceV092"
  static func migratedValue(existing: String?) -> String {
    guard let existing, ["light", "dark", "system"].contains(existing) else { return "light" }
    return existing
  }
  static func schemeKind(_ appearance: String) -> String {
    appearance == "dark" ? "dark" : (appearance == "system" ? "system" : "light")
  }
  static func migrate(defaults: UserDefaults = .standard) {
    let migrated = migratedValue(existing: defaults.string(forKey: key))
    if defaults.string(forKey: key) != migrated { defaults.set(migrated, forKey: key) }
  }
}
// Pinyin/IME composition must never trigger automatic submission.
enum TextComposingGuard {
  static func permitsAutomatic(composing: Bool) -> Bool { !composing }
}
// One finalized exchange in the main interpreter. `up` means the original was
// spoken/typed on the local (bottom) side; each panel renders its own side.
struct InterpreterCaption: Identifiable, Equatable {
  let id: UUID
  let original: String
  let translated: String
  let up: Bool
  func sideText(localSide: Bool) -> String { localSide == up ? original : translated }
  func flipped() -> InterpreterCaption { .init(id: id, original: original, translated: translated, up: !up) }
  func replacingTranslation(_ value: String) -> InterpreterCaption {
    .init(id: id, original: original, translated: value, up: up)
  }
}
// The single in-flight utterance shown after the finalized captions.
struct InterpreterProvisionalCaption: Equatable {
  let id: UUID
  var original: String
  var translated: String
  let up: Bool
  var requestID: UUID?
  func sideText(localSide: Bool) -> String { localSide == up ? original : translated }
}
// Accumulated interpreter captions. Older entries beyond the visible cap stay
// in translation history; only the on-screen list is trimmed.
struct InterpreterCaptionBuffer: Equatable {
  static let maxVisibleCaptions = 60
  private(set) var captions: [InterpreterCaption] = []
  private(set) var provisional: InterpreterProvisionalCaption?
  var hasVisibleContent: Bool { !captions.isEmpty || provisional != nil }
  mutating func beginProvisional(original: String, up: Bool, requestID: UUID?) {
    guard !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { provisional = nil; return }
    if let current = provisional, current.up == up {
      provisional = .init(id: current.id, original: original, translated: "", up: up, requestID: requestID)
    } else {
      provisional = .init(id: UUID(), original: original, translated: "", up: up, requestID: requestID)
    }
  }
  mutating func setProvisionalTranslated(_ value: String, requestID: UUID?) {
    guard var current = provisional, current.requestID == requestID else { return }
    current.translated = value
    provisional = current
  }
  mutating func clearProvisional() { provisional = nil }
  mutating func appendFinal(original: String, translated: String, up: Bool) {
    captions.append(.init(id: UUID(), original: original, translated: translated, up: up))
    if captions.count > Self.maxVisibleCaptions {
      captions.removeFirst(captions.count - Self.maxVisibleCaptions)
    }
    provisional = nil
  }
  mutating func adoptTranslation(original: String, translated: String, up: Bool) {
    if let last = captions.last, last.up == up, last.original == original {
      captions[captions.count - 1] = last.replacingTranslation(translated)
      provisional = nil
    } else {
      appendFinal(original: original, translated: translated, up: up)
    }
  }
  mutating func clear() { captions = []; provisional = nil }
  mutating func flipDirections() {
    captions = captions.map { $0.flipped() }
    if let current = provisional {
      provisional = .init(id: current.id, original: current.original, translated: current.translated, up: !current.up, requestID: current.requestID)
    }
  }
  func sideText(localSide: Bool) -> String {
    var parts = captions.map { $0.sideText(localSide: localSide) }
    if let provisional {
      let tail = provisional.sideText(localSide: localSide)
      if !tail.isEmpty { parts.append(tail) }
    }
    return parts.filter { !$0.isEmpty }.joined(separator: "\n")
  }
  func latestSideText(localSide: Bool) -> String {
    if let provisional {
      let tail = provisional.sideText(localSide: localSide)
      if !tail.isEmpty { return tail }
    }
    return captions.last?.sideText(localSide: localSide) ?? ""
  }
}
// WS-B pure logic end
// R3D6A-POLICY-BEGIN
// Keyboard revocation barrier policy (R3 §6): revocation counts as
// complete only when at least one persistent refusal barrier verifiably
// landed — the manifest file (write + readback), the shared-defaults
// refusal marker (provider JSON removed, marker at the revocation
// generation), or mirror tombstones for every cleanup target. A failed
// manifest write is recorded persistently even when another barrier
// saves the revocation; with no barrier landed the revocation stays
// incomplete, surfaces a visible error and is retried. Cleanup targets
// the union of current, old-manifest, ever-mirrored and pending
// provider IDs so a config-corruption startup (presets only) still
// cleans historical mirrors.
enum KeyboardRevocationBarrierPolicy {
  struct Barriers: Equatable, Sendable {
    var manifestVerified: Bool
    var sharedDefaultsRefusalVerified: Bool
    var mirrorTombstoneVerified: Bool
    init(
      manifestVerified: Bool = false,
      sharedDefaultsRefusalVerified: Bool = false,
      mirrorTombstoneVerified: Bool = false
    ) {
      self.manifestVerified = manifestVerified
      self.sharedDefaultsRefusalVerified = sharedDefaultsRefusalVerified
      self.mirrorTombstoneVerified = mirrorTombstoneVerified
    }
  }
  static func revocationComplete(_ barriers: Barriers) -> Bool {
    barriers.manifestVerified || barriers.sharedDefaultsRefusalVerified
      || barriers.mirrorTombstoneVerified
  }
  static func requiresVisibleErrorAndRetry(_ barriers: Barriers) -> Bool {
    !revocationComplete(barriers)
  }
  static func shouldPersistManifestFailure(_ barriers: Barriers) -> Bool {
    !barriers.manifestVerified
  }
  static func manifestBarrierVerified(
    written: Bool, readbackState: String?, readbackGeneration: Int?,
    readbackRevokedThrough: Int?, requiredGeneration: Int, requiredRevokedThrough: Int
  ) -> Bool {
    guard written, readbackState == "revoked",
      let generation = readbackGeneration, let revokedThrough = readbackRevokedThrough
    else { return false }
    return generation >= requiredGeneration && revokedThrough >= requiredRevokedThrough
  }
  static func sharedDefaultsBarrierVerified(
    providerJSONPresent: Bool, refusalMarkerGeneration: Int?, requiredGeneration: Int
  ) -> Bool {
    !providerJSONPresent && (refusalMarkerGeneration ?? -1) >= requiredGeneration
  }
  static func mirrorBarrierVerified(targetIDs: [UUID], failedIDs: Set<UUID>) -> Bool {
    !targetIDs.isEmpty && failedIDs.isEmpty
  }
  static func cleanupTargets(
    currentProviderIDs: [UUID], oldManifestProviderIDs: [UUID],
    everMirroredProviderIDs: [UUID], pendingProviderIDs: [UUID]
  ) -> [UUID] {
    var seen = Set<UUID>()
    var targets: [UUID] = []
    for id in currentProviderIDs + oldManifestProviderIDs
      + everMirroredProviderIDs + pendingProviderIDs
    where seen.insert(id).inserted { targets.append(id) }
    return targets
  }
  // Pending bookkeeping never drops an ID it cannot resolve: only IDs
  // proven succeeded leave the list.
  static func remainingPendingIDs(pending: [String], succeededIDs: Set<UUID>) -> [String] {
    let succeeded = Set(succeededIDs.map(\.uuidString))
    return pending.filter { !succeeded.contains($0) }
  }
}
// R3D6A-POLICY-END
@MainActor final class Store: ObservableObject {
  // Transient only: drafts survive tab reconstruction but are not written to disk or backups.
  var interpreterDrafts: [String: String] = [:]
  @Published private var configuration: ConfigurationSnapshot
  @Published private(set) var credentialRevision = UUID()
  var phrases: [SavedPhrase] {
    get { configuration.phrases }
    set { _ = applyConfiguration(providers: providers, favorites: favorites, phrases: newValue) }
  }
  func savePhrase(_ draft: SavedPhrase, expected: SavedPhrase?) -> Result<Void, PhraseBookMutation.Failure> {
    PhraseBookMutation.save(draft, expected: expected, current: phrases) {
      applyConfiguration(providers: providers, favorites: favorites, phrases: $0)
    }
  }
  func deletePhrase(_ expected: SavedPhrase) -> Result<Void, PhraseBookMutation.Failure> {
    PhraseBookMutation.delete(expected, current: phrases) {
      applyConfiguration(providers: providers, favorites: favorites, phrases: $0)
    }
  }
  var favorites: [String: [String]] {
    get { configuration.favorites }
    set { _ = applyConfiguration(providers: providers, favorites: newValue, phrases: phrases) }
  }
  @Published private(set) var configurationError = ""
  @Published private(set) var configurationCheckpointWarning = ""
  @Published private(set) var modelMigrationNotices: [String] = []
  private var unreadableKeys = Set<String>()
  var configurationWritable: Bool { unreadableKeys.isEmpty }
  func toggleFavorite(_ model: String, provider: UUID) {
    guard configurationWritable else { return }
    let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !m.isEmpty, m.count <= 250 else { return }
    let k = provider.uuidString
    var list = favorites[k] ?? []
    if list.contains(m) { list.removeAll { $0 == m } } else if list.count < 200 { list.append(m) }
    favorites[k] = list
  }
  var providers: [Provider] {
    get { configuration.providers }
    set { _ = applyConfiguration(providers: newValue, favorites: favorites, phrases: phrases) }
  }
  @Published var active: UUID {
    didSet { if configurationWritable { UserDefaults.standard.set(active.uuidString, forKey: "active"); syncKeyboardSharedConfig() } }
  }
  @Published var storageError = ""
  // Fail closed until the initial load succeeds; never overwrite unreadable history.
  private var historyReadable = false
  @Published private(set) var history: [Entry]
  @Published private(set) var historyFailureID = UUID()
  @Published private(set) var historyFailureMessage = ""
  private func historyFailure(_ message: String) {
    storageError = message
    historyFailureMessage = message
    historyFailureID = UUID()
  }
  @Published private(set) var pendingHistoryWrites = 0
  // R2-01/R4 P1-A: the store is the single owner of the
  // live-pending outbox through LivePendingSaveOrchestrator,
  // which owns the coordinator, the monotonic mirror, the epoch
  // watermark, the disposal state machine, and the serial history
  // tail shared by every formal-history mutation and pending
  // commit. Published mirrors drive the UI.
  private let livePendingOrchestrator = LivePendingSaveOrchestrator(
    storage: .shared, watermarkKey: "livePendingEpochWatermark")
  @Published private(set) var livePendingCount = 0
  @Published private(set) var livePendingVolatileCount = 0
  @Published private(set) var livePendingQuarantineCount = 0
  @Published private(set) var livePendingQuarantineEntries: [Entry] = []
  @Published private(set) var livePendingError = ""
  @Published private(set) var livePendingCorrupt = false
  private var livePendingFlushTask: Task<Void, Never>?
  private var livePendingFlushForcePending = false
  private var livePendingFlushKickPending = false
  private var livePendingBootstrapped = false
  // Queue mutations, not stale snapshots. Each transformation sees the last
  // confirmed committed state; a failed write cannot publish speculative data.
  private func enqueueHistoryWork<T: Sendable>(_ work: @escaping @MainActor () async -> T) -> Task<T, Never> {
    livePendingOrchestrator.tail.enqueue { await work() }
  }
  @discardableResult private func enqueueHistory(_ change: @escaping @MainActor ([Entry]) throws -> [Entry], restored: Bool = false) -> Task<Bool, Never> {
    guard pendingHistoryWrites < 32 else {
      historyFailure("历史保存队列已满，本次未保存。请等待现有写入完成后重试或手动导出。")
      return Task { false }
    }
    return enqueueHistoryWork {
      do { return await self.commitHistory(try change(self.history), restored: restored) }
      catch {
        self.historyFailure("历史未保存，原有记录已保留。\(error.localizedDescription)")
        return false
      }
    }
  }
  // Publish only after the atomic disk write succeeds. Never erase unreadable data.
  @discardableResult private func commitHistory(_ next: [Entry], restored: Bool = false) async -> Bool {
    guard historyReadable else {
      historyFailure("历史文件不可读，本次操作未保存，旧数据未删除；请解锁后重启再试。")
      return false
    }
    do {
      // Restored history (from a backup) may legitimately hold more starred
      // entries than this device's growth caps; commitRestored keeps the CAS
      // and 16 MiB bounds but skips the incremental growth limits.
      history = restored
        ? try await HistoryIO.shared.commitRestored(next, previous: history)
        : try await HistoryIO.shared.commit(next, previous: history)
      storageError = ""
      return true
    } catch is HistoryConflictError {
      historyReadable = false
      historyFailure("历史文件已变化或无法读取，本次操作未保存；请在设置中重新读取历史。")
      return false
    } catch {
      historyFailure("历史未保存，原有记录已保留。\((error is AppError || error is HistoryValidationError) ? error.localizedDescription : "请检查储存空间或解锁后重试。")")
      return false
    }
  }
  @Published var autoSpeak: Bool {
    didSet { UserDefaults.standard.set(autoSpeak, forKey: "autoSpeak") }
  }
  @Published var keepHistory: Bool {
    didSet {
      UserDefaults.standard.set(keepHistory, forKey: "keepHistory")
      // R2-02/R4 P1-A: turning saving off advances the persisted
      // watermark and fences the mirror synchronously (even a
      // kill before the envelope write lands can never resurrect
      // unsaved entries), then drives disposal to completion;
      // turning it back on completes any outstanding disposal
      // before new saves flush, and a failed disposal blocks the
      // flush with a visible, retryable error.
      if !keepHistory {
        livePendingOrchestrator.noteSavingTurnedOff()
        Task { @MainActor [weak self] in
          guard let self else { return }
          _ = await self.disposeLivePendingForHistoryOff()
        }
      } else {
        Task { @MainActor [weak self] in
          guard let self else { return }
          if await self.disposeLivePendingForHistoryOff() {
            self.kickLivePendingFlush(force: false)
          }
        }
      }
    }
  }
  // Complete any outstanding disposal and surface its outcome:
  // success after pending entries existed reports the discard;
  // failure keeps the orchestrator's visible error and leaves
  // every flush/commit gate fail-closed until a retry succeeds.
  private func disposeLivePendingForHistoryOff() async -> Bool {
    let hadPending = livePendingCount + livePendingQuarantineCount > 0
    let confirmed = await livePendingOrchestrator.ensureDisposalConfirmed()
    await refreshLivePendingMirror()
    if confirmed {
      if hadPending {
        livePendingError = "历史保存已关闭，未保存的同传记录已丢弃。"
        storageError = livePendingError
      }
      return true
    }
    livePendingError = livePendingOrchestrator.lastDisposalError
      ?? "历史保存已关闭，但未保存记录未能同步丢弃；重新开启保存前会再次处理，请检查储存空间。"
    storageError = livePendingError
    return false
  }
  init() {
    let loadedConfiguration = Result { try Self.loadConfiguration() }
    let original = (try? loadedConfiguration.get()) ?? .starter
    let p = original.providers
    let initial = (p.isEmpty ? Provider.presets : p).map { $0.migratingRetiredModel() }
    configuration = original
    let savedID = UUID(uuidString: UserDefaults.standard.string(forKey: "active") ?? "")
    active = initial.first(where: { $0.id == savedID })?.id ?? initial[0].id
    let loaded = Result {
      try HistoryTools.load(in: .shared)
    }
    history = (try? loaded.get()) ?? []
    autoSpeak = UserDefaults.standard.object(forKey: "autoSpeak") as? Bool ?? true
    keepHistory = UserDefaults.standard.object(forKey: "keepHistory") as? Bool ?? true
    modelMigrationNotices = Array(Set(p.compactMap { $0.modelMigrationNotice })).sorted()
    if case .failure = loaded {
      historyReadable = false
      historyFailure("历史文件读取或迁移失败，旧数据未删除；本次不会覆盖历史文件。")
    } else {
      historyReadable = true
    }
    if case .failure = loadedConfiguration {
      unreadableKeys.insert(ConfigurationSnapshot.key)
      configurationError = "配置无法读取或迁移，原始数据已保留。本次配置修改不会保存，请检查储存空间或解锁后重新启动。"
    } else {
      var migrated = original.favorites
      for p in initial {
        if let ids = migrated[p.id.uuidString] { migrated[p.id.uuidString] = p.migratedFavorites(ids) }
      }
      _ = applyConfiguration(providers: initial, favorites: migrated, phrases: original.phrases)
      UserDefaults.standard.set(active.uuidString, forKey: "active")
    }
    livePendingOrchestrator.tail.onPendingCountChange = { [weak self] count in
      Task { @MainActor in self?.pendingHistoryWrites = count }
    }
    syncKeyboardSharedConfig()
    Task { @MainActor [weak self] in await self?.bootstrapLivePending() }
  }
  private static func loadConfiguration() throws -> ConfigurationSnapshot {
    try ConfigurationCredentialTransaction.recover(in: .shared, applied: { intent in
      try KeyStore.transactionApplied(providerID: intent.providerID, transactionID: intent.id, clears: intent.clears)
    }) ?? ConfigurationSnapshot.load(from: .shared)
  }
  func refreshConfigurationCheckpoint() {
    guard configurationWritable else { return }
    do { try ConfigurationRecovery.checkpoint(configuration, in: .shared); configurationCheckpointWarning = "" }
    catch { configurationCheckpointWarning = "本地配置恢复副本未更新，当前正式配置未因此回滚；请检查储存空间后重试更新副本。" }
  }
  func configurationRecoveryCandidate() -> ConfigurationSnapshot? {
    guard !configurationWritable else { return nil }
    return try? ConfigurationRecovery.candidate(in: .shared)
  }
  var configurationRecoveryArchives: [URL] {
    LocalJSONStorage.shared.recoveryArchives(key: ConfigurationSnapshot.key) +
      LocalJSONStorage.shared.recoveryArchives(key: ConfigurationSnapshot.recoveryKey)
  }
  var credentialRecoveryArchives: [URL] {
    LocalJSONStorage.shared.recoveryArchives(key: ConfigurationCredentialIntent.storageKey) +
      LocalJSONStorage.shared.recoveryArchives(key: ConfigurationCredentialIntent.mirrorKey)
  }
  func credentialResetCandidate() -> ConfigurationSnapshot? {
    guard !configurationWritable else { return nil }
    return try? ConfigurationCredentialTransaction.unrecoverableCandidate(in: .shared)
  }
  @discardableResult func resetDamagedCredentialIdentity(_ expected: ConfigurationSnapshot) -> Bool {
    guard !configurationWritable else { return false }
    do {
      _ = try ConfigurationCredentialTransaction.resetUnrecoverable(expected, in: .shared)
      retryUnreadableConfiguration()
      return configurationWritable
    } catch { configurationError = "密钥身份恢复未完成：请核对设备解锁及储存空间；原始文件已尽可能保留，请勿卸载 App。"; return false }
  }
  @discardableResult func restoreConfigurationCheckpoint(_ expected: ConfigurationSnapshot) -> Bool {
    guard !configurationWritable else { return false }
    do {
      _ = try ConfigurationRecovery.restore(expected, in: .shared)
      retryUnreadableConfiguration()
      return configurationWritable
    } catch { configurationError = "恢复未完成：请确认副本有效、正式文件确实损坏且不存在密钥事务。原始文件未被直接删除。"; return false }
  }
  @discardableResult func restoreConfigurationExport(_ backup: ConfigurationBackup) -> Bool {
    guard !configurationWritable else { return false }
    do {
      _ = try ConfigurationRecovery.restoreFromExport(backup, in: .shared)
      retryUnreadableConfiguration()
      return configurationWritable
    } catch { configurationError = "备份恢复未完成：请核对文件、设备解锁及密钥事务状态，原始数据未被直接删除。"; return false }
  }
  var needsHistoryRecovery: Bool { !historyReadable }
  var historyRecoveryArchives: [URL] { LocalJSONStorage.shared.recoveryArchives(key: "history") }
  func deleteHistoryRecoveryArchives() -> Bool {
    do { try LocalJSONStorage.shared.deleteRecoveryArchives(key: "history"); return true }
    catch { return false }
  }
  @discardableResult func archiveDamagedHistory() -> Bool {
    guard pendingHistoryWrites == 0, !historyReadable else { return false }
    do {
      _ = try HistoryTools.archiveInvalidCanonical(in: .shared)
      historyReadable = true; history = []; storageError = ""
      kickLivePendingFlush(force: false)
      return true
    } catch {
      historyFailure("未能确认并隔离损坏历史，原始数据未覆盖。请解锁设备、检查储存空间或先重新读取。")
      return false
    }
  }

  // Retry only unreadable stores. Never reset, overwrite or silently use stale data.
  func retryUnreadableConfiguration() {
    guard !configurationWritable else { return }
    do {
      let original = try Self.loadConfiguration()
      let migrated = original.providers.map { $0.migratingRetiredModel() }
      var favorites = original.favorites
      for p in migrated {
        if let models = favorites[p.id.uuidString] { favorites[p.id.uuidString] = p.migratedFavorites(models) }
      }
      let next = ConfigurationSnapshot(providers: migrated, favorites: favorites, phrases: original.phrases)
      if next != original { _ = try next.persisted(in: .shared) }
      let previous = UUID(uuidString: UserDefaults.standard.string(forKey: "active") ?? "")
      unreadableKeys.remove(ConfigurationSnapshot.key)
      configuration = next
      credentialRevision = UUID()
      if let first = migrated.first { active = migrated.first(where: { $0.id == previous })?.id ?? first.id }
      modelMigrationNotices = Array(Set(original.providers.compactMap { $0.modelMigrationNotice })).sorted()
      configurationError = ""
      refreshConfigurationCheckpoint()
      // Recovery succeeded: republish a usable keyboard authorization
      // under a fresh generation.
      syncKeyboardSharedConfig()
    } catch { configurationError = "配置仍无法读取，原始数据未覆盖。请检查设备解锁及储存空间；不要卸载 App。" }
  }
  func retryUnreadableHistory() {
    guard pendingHistoryWrites == 0, !historyReadable else { return }
    do {
      let recovered = try HistoryTools.load(in: .shared)
      historyReadable = true; history = recovered; storageError = ""
      kickLivePendingFlush(force: false)
    } catch { historyFailure("历史仍无法读取，原始记录未覆盖。请检查设备解锁及储存空间；不要卸载 App。") }
  }
  var current: Provider { providers.first { $0.id == active } ?? providers.first ?? Provider.presets[0] }
  // Publish the active provider and language pair to the App Group so the
  // keyboard extension can translate without the host app, and re-mirror
  // keys into the shared keychain group (re-signing changes the team
  // prefix, so opening the app once must restore keyboard access).
  // Best-effort: failures only degrade the keyboard, never the host app.
  // MARK: - Keyboard authorization manifest
  //
  // The manifest (credential-auth.json in the App Group container) is
  // the security boundary for keyboard sending. The main app is its
  // single writer and replaces it atomically. authGeneration only
  // ever increases (a private counter takes max+1 so it can never
  // reset), and every generation at or below
  // revokedThroughGeneration is revoked. Revocation order: write the
  // manifest first, post the Darwin notification second, delete
  // mirrors last — deletion is hygiene, the manifest decides.
  private struct KeyboardAuthorizationManifest: Codable {
    var authGeneration: Int
    var revokedThroughGeneration: Int
    var credentialState: String
    var credentialFingerprint: String
    var configDigest: String
    var issuedAt: String
    var revokedAt: String? = nil
    var revocationReason: String? = nil
    // Provider IDs known when this manifest was written, so a later
    // revocation can clean mirrors for IDs no longer in the current
    // provider list (e.g. a config-corruption startup with presets
    // only). Optional for compatibility with older manifests; the
    // keyboard ignores unknown fields.
    var providerIDs: [String]? = nil
    // Safari plugin authorization, bound the same way as the keyboard
    // fields above but for the separately selectable plugin engine.
    // Optional: older manifests and the keyboard ignore them.
    var safariConfigDigest: String? = nil
    var safariCredentialFingerprint: String? = nil
    var safariCatalogDigest: String? = nil
  }
  private static let keyboardAppGroup = "group.com.linguabridge.ai.interpreter"
  private static let keyboardManifestFileName = "credential-auth.json"
  private static let keyboardGenerationCounterKey = "keyboardAuthGenerationCounter"
  private static let keyboardPendingMirrorRevocationsKey = "keyboardPendingMirrorRevocations"
  private static let keyboardEverMirroredProviderIDsKey = "keyboardEverMirroredProviderIDs"
  private static let keyboardRevocationFailureKey = "keyboardRevocationFailure"
  private static let keyboardPendingRevocationKey = "keyboardPendingRevocation"
  private static let keyboardAuthorizationRevokedGenerationKey = "keyboardAuthorizationRevokedGeneration"

  private static func everMirroredProviderIDs() -> [UUID] {
    (UserDefaults.standard.stringArray(forKey: keyboardEverMirroredProviderIDsKey) ?? [])
      .compactMap { UUID(uuidString: $0) }
  }
  private static func recordEverMirroredProviderIDs(_ ids: [UUID]) {
    var merged = everMirroredProviderIDs()
    for id in ids where !merged.contains(id) { merged.append(id) }
    UserDefaults.standard.set(
      merged.map(\.uuidString).sorted(), forKey: keyboardEverMirroredProviderIDsKey)
  }
  // Persistent record of a manifest write that did not verify, kept
  // until a later manifest write succeeds (R3 §6).
  private static func persistKeyboardRevocationFailure(
    generation: Int, reason: String,
    barriers: KeyboardRevocationBarrierPolicy.Barriers, recordedAt: String
  ) {
    UserDefaults.standard.set(
      [
        "generation": generation, "reason": reason, "recordedAt": recordedAt,
        "manifestVerified": barriers.manifestVerified,
        "sharedDefaultsRefusalVerified": barriers.sharedDefaultsRefusalVerified,
        "mirrorTombstoneVerified": barriers.mirrorTombstoneVerified,
      ] as [String: Any], forKey: keyboardRevocationFailureKey)
  }
  private static func persistPendingKeyboardRevocation(
    generation: Int, reason: String, targets: [UUID], recordedAt: String
  ) {
    UserDefaults.standard.set(
      [
        "generation": generation, "reason": reason, "recordedAt": recordedAt,
        "providerIDs": targets.map(\.uuidString),
      ] as [String: Any], forKey: keyboardPendingRevocationKey)
  }
  // Retries a persisted revocation whose manifest barrier has not yet
  // verified; publishing afterwards still requires a verified manifest
  // write, so a still-broken manifest keeps the keyboard refused.
  private func retryPendingKeyboardRevocation(shared: UserDefaults) {
    guard let pending = UserDefaults.standard.dictionary(
      forKey: Self.keyboardPendingRevocationKey)
    else { return }
    revokeKeyboardSharedAuthorization(
      shared: shared, reason: pending["reason"] as? String ?? "pendingRevocationRetry")
  }

  private static func keyboardManifestURL() -> URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: keyboardAppGroup)?
      .appendingPathComponent(keyboardManifestFileName)
  }
  private static func readKeyboardManifest() -> KeyboardAuthorizationManifest? {
    guard let url = keyboardManifestURL(),
      let data = try? Data(contentsOf: url)
    else { return nil }
    return try? JSONDecoder().decode(KeyboardAuthorizationManifest.self, from: data)
  }
  private static func nextKeyboardGeneration() -> Int {
    let counter = UserDefaults.standard.integer(forKey: keyboardGenerationCounterKey)
    let manifestGeneration = readKeyboardManifest()?.authGeneration ?? 0
    let next = max(counter, manifestGeneration) + 1
    UserDefaults.standard.set(next, forKey: keyboardGenerationCounterKey)
    return next
  }
  private static func writeKeyboardManifest(_ manifest: KeyboardAuthorizationManifest) -> Bool {
    guard let url = keyboardManifestURL(),
      let data = try? JSONEncoder().encode(manifest)
    else { return false }
    do {
      try data.write(to: url, options: .atomic)
      return true
    } catch { return false }
  }
  private static func postKeyboardAuthorizationChanged() {
    CFNotificationCenterPostNotification(
      CFNotificationCenterGetDarwinNotifyCenter(),
      CFNotificationName("com.linguabridge.ai.credentialAuthChanged" as CFString),
      nil, nil, true)
  }
  // Retries mirror deletions that previously failed (locked device,
  // keychain error) and records any new failures for the next sync.
  // Targets come from the pending IDs themselves, never filtered by
  // the current provider list: an ID whose provider vanished (config
  // corruption, provider deleted) still gets its mirror tombstoned,
  // and IDs that cannot be resolved stay pending instead of being
  // silently dropped (R3 §6).
  private func retryPendingMirrorRevocations() {
    let pending = UserDefaults.standard.stringArray(
      forKey: Self.keyboardPendingMirrorRevocationsKey) ?? []
    guard !pending.isEmpty else { return }
    let ids = pending.compactMap { UUID(uuidString: $0) }
    let targets = ids.map { id in
      providers.first { $0.id == id }
        ?? Provider(id: id, name: "", base: "", model: "", mode: .responses)
    }
    let failures = KeyStore.revokeAllMirrors(providers: targets)
    let succeeded = Set(ids).subtracting(Set(failures.keys))
    UserDefaults.standard.set(
      KeyboardRevocationBarrierPolicy.remainingPendingIDs(
        pending: pending, succeededIDs: succeeded),
      forKey: Self.keyboardPendingMirrorRevocationsKey)
  }
  // Revokes the shared keyboard authorization. Called whenever the
  // main app enters an untrusted configuration state, before any
  // republish attempt.
  func revokeKeyboardSharedAuthorization(
    shared: UserDefaults, reason: String = "configurationUntrusted"
  ) {
    let previous = Self.readKeyboardManifest()
    let generation = Self.nextKeyboardGeneration()
    let now = ISO8601DateFormatter().string(from: Date())
    // Cleanup covers every ID that may ever have been mirrored: the
    // current providers, the old manifest's IDs, the persisted
    // ever-mirrored set and pending failures — a config-corruption
    // startup whose providers are presets only still cleans the old
    // user providers' mirrors (R3 §6).
    let pendingStrings = UserDefaults.standard.stringArray(
      forKey: Self.keyboardPendingMirrorRevocationsKey) ?? []
    let targets = KeyboardRevocationBarrierPolicy.cleanupTargets(
      currentProviderIDs: providers.map(\.id),
      oldManifestProviderIDs: (previous?.providerIDs ?? [])
        .compactMap { UUID(uuidString: $0) },
      everMirroredProviderIDs: Self.everMirroredProviderIDs(),
      pendingProviderIDs: pendingStrings.compactMap { UUID(uuidString: $0) })
    Self.recordEverMirroredProviderIDs(targets)
    let requiredRevokedThrough = max(
      previous?.revokedThroughGeneration ?? 0, previous?.authGeneration ?? 0)
    let manifest = KeyboardAuthorizationManifest(
      authGeneration: generation,
      revokedThroughGeneration: requiredRevokedThrough,
      credentialState: "revoked",
      credentialFingerprint: previous?.credentialFingerprint ?? "",
      configDigest: previous?.configDigest ?? "",
      issuedAt: now, revokedAt: now, revocationReason: reason,
      providerIDs: targets.map(\.uuidString))
    // 1) Manifest first: from this write on, the keyboard refuses
    //    every previously published generation. The write result is
    //    verified by readback, never discarded (R3 §6).
    let manifestWritten = Self.writeKeyboardManifest(manifest)
    let readback = Self.readKeyboardManifest()
    let manifestVerified = KeyboardRevocationBarrierPolicy.manifestBarrierVerified(
      written: manifestWritten, readbackState: readback?.credentialState,
      readbackGeneration: readback?.authGeneration,
      readbackRevokedThrough: readback?.revokedThroughGeneration,
      requiredGeneration: generation, requiredRevokedThrough: requiredRevokedThrough)
    // Shared-defaults refusal barrier: provider JSON removed and the
    // refusal marker set at this generation, verified by readback.
    shared.removeObject(forKey: "keyboardProviderJSON")
    shared.removeObject(forKey: "safariProviderJSON")
    shared.removeObject(forKey: "safariProviderCatalogJSON")
    shared.removeObject(forKey: "safariProviderOptionsJSON")
    shared.set("untrusted", forKey: "safariEngineStatus")
    shared.set(current.name, forKey: "safariEngineName")
    shared.set(current.model, forKey: "safariEngineModel")
    shared.set(generation, forKey: Self.keyboardAuthorizationRevokedGenerationKey)
    let defaultsVerified = KeyboardRevocationBarrierPolicy.sharedDefaultsBarrierVerified(
      providerJSONPresent: shared.string(forKey: "keyboardProviderJSON") != nil,
      refusalMarkerGeneration: shared.object(
        forKey: Self.keyboardAuthorizationRevokedGenerationKey) as? Int,
      requiredGeneration: generation)
    // 2) Notify the keyboard so it re-reads immediately.
    Self.postKeyboardAuthorizationChanged()
    // 3) Mirror deletion last (hygiene) for every cleanup target;
    //    failures are recorded and retried on the next sync.
    let targetProviders = targets.map { id in
      providers.first { $0.id == id }
        ?? Provider(id: id, name: "", base: "", model: "", mode: .responses)
    }
    let failures = KeyStore.revokeAllMirrors(providers: targetProviders)
    let mirrorVerified = KeyboardRevocationBarrierPolicy.mirrorBarrierVerified(
      targetIDs: targets, failedIDs: Set(failures.keys))
    let barriers = KeyboardRevocationBarrierPolicy.Barriers(
      manifestVerified: manifestVerified,
      sharedDefaultsRefusalVerified: defaultsVerified,
      mirrorTombstoneVerified: mirrorVerified)
    // Revocation is complete only when at least one persistent
    // refusal barrier verifiably landed (R3 §6).
    let revocationComplete = KeyboardRevocationBarrierPolicy.revocationComplete(barriers)
    let succeeded = Set(targets).subtracting(Set(failures.keys))
    var pending = failures.keys.map(\.uuidString)
    pending += KeyboardRevocationBarrierPolicy.remainingPendingIDs(
      pending: pendingStrings, succeededIDs: succeeded
    ).filter { UUID(uuidString: $0) == nil }
    UserDefaults.standard.set(
      pending, forKey: Self.keyboardPendingMirrorRevocationsKey)
    if KeyboardRevocationBarrierPolicy.shouldPersistManifestFailure(barriers) {
      Self.persistKeyboardRevocationFailure(
        generation: generation, reason: reason, barriers: barriers, recordedAt: now)
      Self.persistPendingKeyboardRevocation(
        generation: generation, reason: reason, targets: targets, recordedAt: now)
    } else {
      UserDefaults.standard.removeObject(forKey: Self.keyboardRevocationFailureKey)
      UserDefaults.standard.removeObject(forKey: Self.keyboardPendingRevocationKey)
    }
    if KeyboardRevocationBarrierPolicy.requiresVisibleErrorAndRetry(barriers) {
      configurationError =
        "键盘授权撤销未能确认落盘：授权清单、共享拒绝标记与镜像墓碑均未生效，键盘可能仍持有旧授权。请解锁设备、检查储存空间后重新打开 App 重试。"
    } else if revocationComplete {
      // A landed barrier completes the revocation; the persisted
      // manifest failure (if any) still retries on the next sync.
    }
  }
  // Re-publish on foreground when a previous publish is missing (e.g.
  // first open after install/re-sign, or the app was already running in
  // the background when the plugin was enabled). Avoids generation churn
  // on every foreground when a publish already exists.
  func publishSharedConfigIfNeeded() {
    guard let shared = UserDefaults(suiteName: Self.keyboardAppGroup) else { return }
    if shared.string(forKey: "safariProviderJSON") == nil
      || shared.string(forKey: "keyboardProviderJSON") == nil {
      syncKeyboardSharedConfig()
    }
  }
  func syncKeyboardSharedConfig() {
    guard let shared = UserDefaults(suiteName: Self.keyboardAppGroup) else { return }
    retryPendingMirrorRevocations()
    retryPendingKeyboardRevocation(shared: shared)
    // An untrusted configuration state must actively revoke the shared
    // authorization, never silently leave a previously published one
    // in place for the keyboard to keep using.
    guard configurationWritable else { revokeKeyboardSharedAuthorization(shared: shared); return }
    // Allocate the generation first so mirrors are created for exactly
    // the generation that will be published. Mirror first, publish
    // second: a configuration is published only with a verified mirror
    // version, so it can never pair a stale mirror with a new endpoint.
    let generation = Self.nextKeyboardGeneration()
    let versions = KeyStore.remirrorAllKeys(providers: providers, generation: generation)
    Self.recordEverMirroredProviderIDs(providers.map(\.id))
    let provider = current
    let appleOffline = UserDefaults.standard.bool(forKey: "textAppleOfflineV110")
    // Safari plugin engine: separately selectable in plugin settings
    // (safariProviderID in shared defaults); empty/unknown follows the
    // main engine. It is published independently of the keyboard engine:
    // previously a main engine without a usable key (or a failed mirror)
    // revoked everything, so the plugin reported "no engine" even when
    // its own selected engine was fully configured. The key itself never
    // enters the extension JS; only name/model/status are shared.
    let safariID = shared.string(forKey: "safariProviderID") ?? ""
    let safari = providers.first(where: { $0.id.uuidString == safariID }) ?? provider
    let safariFollowsMain = safari.id == provider.id
    shared.set(safari.name, forKey: "safariEngineName")
    shared.set(safari.model, forKey: "safariEngineModel")
    func payload(_ p: Provider, version: String, offline: Bool) -> [String: Any] {
      ["name": p.name, "base": p.base, "model": p.model,
       "mode": p.mode.rawValue, "providerID": p.id.uuidString,
       "credentialVersion": version, "authGeneration": generation,
       "appleOffline": offline]
    }
    func digest(_ p: Provider, offline: Bool) -> String {
      KeyStore.authorizationDigest([
        p.name, p.base, p.model, p.mode.rawValue,
        p.id.uuidString, offline ? "1" : "0",
      ].joined(separator: "|"))
    }
    func json(_ object: [String: Any]) -> String? {
      (try? JSONSerialization.data(withJSONObject: object))
        .flatMap { String(data: $0, encoding: .utf8) }
    }
    let keyboardVersion = versions[provider.id]
    let keyboardScope = TranslationAPI.credentialScope(provider)
    let safariBlockedOffline = safariFollowsMain && appleOffline
    let safariVersion = safariBlockedOffline ? nil : versions[safari.id]
    let safariScope = TranslationAPI.credentialScope(safari)
    let keyboardJSON = keyboardVersion.flatMap {
      json(payload(provider, version: $0, offline: appleOffline))
    }
    let safariJSON = safariVersion.flatMap {
      json(payload(safari, version: $0, offline: false))
    }
    // Engine catalog for in-plugin switching: every provider with a
    // verified mirror, as a publishable config (no key material). The
    // manifest binds its digest; the plugin may select any entry and
    // the native client re-verifies membership before sending.
    let catalog: [[String: Any]] = providers.compactMap { candidate in
      guard let version = versions[candidate.id],
        TranslationAPI.credentialScope(candidate) != nil
      else { return nil }
      return payload(candidate, version: version, offline: false)
    }
    let catalogDigest = KeyStore.authorizationDigest(
      catalog.compactMap { entry -> String? in
        guard let id = entry["providerID"] as? String,
          let candidate = providers.first(where: { $0.id.uuidString == id }),
          let version = versions[candidate.id],
          let scope = TranslationAPI.credentialScope(candidate)
        else { return nil }
        return "\(id)|\(digest(candidate, offline: false))|\(KeyStore.credentialFingerprint(scope: scope, version: version))"
      }
      .sorted()
      .joined(separator: ";"))
    // Options for popup/panel engine picker (id/name/model only).
    let options: [[String: Any]] = providers.map { candidate in
      ["id": candidate.id.uuidString, "name": candidate.name,
       "model": candidate.model,
       "ready": versions[candidate.id] != nil]
    }
    if let data = try? JSONSerialization.data(withJSONObject: options),
      let text = String(data: data, encoding: .utf8) {
      shared.set(text, forKey: "safariProviderOptionsJSON")
    }
    if let data = try? JSONSerialization.data(withJSONObject: catalog),
      let text = String(data: data, encoding: .utf8) {
      shared.set(text, forKey: "safariProviderCatalogJSON")
    } else {
      shared.removeObject(forKey: "safariProviderCatalogJSON")
    }
    if keyboardJSON == nil && safariJSON == nil && catalog.isEmpty {
      shared.set(safariBlockedOffline ? "appleOffline" : "missingKey",
                 forKey: "safariEngineStatus")
      revokeKeyboardSharedAuthorization(shared: shared, reason: "mirrorUnverified")
      // Revoke overwrote the status; restore the specific reason.
      shared.set(safariBlockedOffline ? "appleOffline" : "missingKey",
                 forKey: "safariEngineStatus")
      shared.set(safari.name, forKey: "safariEngineName")
      shared.set(safari.model, forKey: "safariEngineModel")
    } else {
      let manifest = KeyboardAuthorizationManifest(
        authGeneration: generation,
        revokedThroughGeneration: Self.readKeyboardManifest()?.revokedThroughGeneration ?? 0,
        credentialState: "active",
        credentialFingerprint: keyboardVersion.flatMap { v in
          keyboardScope.map { KeyStore.credentialFingerprint(scope: $0, version: v) }
        } ?? "",
        configDigest: keyboardJSON == nil ? "" : digest(provider, offline: appleOffline),
        issuedAt: ISO8601DateFormatter().string(from: Date()),
        providerIDs: Self.everMirroredProviderIDs().map(\.uuidString),
        safariConfigDigest: safariJSON == nil ? nil : digest(safari, offline: false),
        safariCredentialFingerprint: safariVersion.flatMap { v in
          safariScope.map { KeyStore.credentialFingerprint(scope: $0, version: v) }
        },
        safariCatalogDigest: catalog.isEmpty ? nil : catalogDigest)
      if Self.writeKeyboardManifest(manifest) {
        if let keyboardJSON { shared.set(keyboardJSON, forKey: "keyboardProviderJSON") }
        else { shared.removeObject(forKey: "keyboardProviderJSON") }
        if let safariJSON {
          shared.set(safariJSON, forKey: "safariProviderJSON")
          shared.set("ready", forKey: "safariEngineStatus")
        } else {
          shared.removeObject(forKey: "safariProviderJSON")
          shared.set(safariBlockedOffline ? "appleOffline" : "missingKey",
                     forKey: "safariEngineStatus")
        }
        shared.removeObject(forKey: Self.keyboardAuthorizationRevokedGenerationKey)
        Self.postKeyboardAuthorizationChanged()
        let published = Self.readKeyboardManifest()
        if published?.authGeneration == generation, published?.credentialState == "active" {
          UserDefaults.standard.removeObject(forKey: Self.keyboardRevocationFailureKey)
          UserDefaults.standard.removeObject(forKey: Self.keyboardPendingRevocationKey)
        } else {
          revokeKeyboardSharedAuthorization(shared: shared, reason: "publishUnverified")
        }
      } else {
        revokeKeyboardSharedAuthorization(shared: shared, reason: "publishFailed")
      }
    }
    shared.set(UserDefaults.standard.string(forKey: "remoteLanguage") ?? "it-IT", forKey: "keyboardSourceID")
    shared.set(UserDefaults.standard.string(forKey: "localLanguage") ?? "zh-CN", forKey: "keyboardTargetID")
  }
  // Publish one snapshot only after its atomic write succeeds. No partial UI changes.
  @discardableResult func applyConfiguration(providers: [Provider], favorites: [String: [String]], phrases: [SavedPhrase], credentialEdit: ConfigurationCredentialEdit? = nil) -> Bool {
    guard configurationWritable else { return false }
    let next = ConfigurationSnapshot(providers: providers, favorites: favorites, phrases: phrases)
    if let edit = credentialEdit {
      // A failed attempt can also leave the vault uncertain; invalidate old requests.
      defer { credentialRevision = UUID() }
      var vaultMutationAttempted = false
      do {
        let committed = try ConfigurationCredentialTransaction.commit(previous: configuration, next: next, edit: edit, in: .shared,
          mutate: { edit, id in
            vaultMutationAttempted = true
            try KeyStore.set(edit.value, edit.provider, transactionID: id)
          },
          applied: { intent in try KeyStore.transactionApplied(providerID: intent.providerID, transactionID: intent.id, clears: intent.clears) })
        if committed { configuration = next; configurationError = ""; refreshConfigurationCheckpoint(); syncKeyboardSharedConfig(); return true }
        // The vault write was not confirmed applied: re-mirror from the
        // authoritative vault and republish a verified authorization
        // (or revoke if the mirror cannot be verified), so the keyboard
        // never pairs a possibly updated mirror with the old publish.
        syncKeyboardSharedConfig()
        configurationError = "钥匙串操作未完成，旧配置已保留。请解锁设备后重试。"
      } catch {
        // Do not publish a guessed result or permit another edit to overtake it.
        if ConfigurationCredentialTransaction.canRetryWithoutRecovery(previous: configuration,
          in: .shared, vaultMutationAttempted: vaultMutationAttempted) {
          configurationError = "密钥或配置未能保存，原配置未变更。请检查输入、设备解锁及储存空间后重试。"
        } else {
          unreadableKeys.insert(ConfigurationSnapshot.key)
          // Entering the untrusted state revokes the shared keyboard
          // authorization immediately.
          syncKeyboardSharedConfig()
          configurationError = "密钥事务或正式配置无法确认，已暂停配置修改及密钥使用。请解锁设备后在设置中重新读取配置。"
        }
      }
      return false
    }
    do {
      configuration = try LocalJSONStorage.shared.withTransaction {
        // A thrown read error must also enter the recovery state, not just a mismatch.
        do {
          guard !(try LocalJSONStorage.shared.hasPendingCredentialIntent()),
            try LocalJSONStorage.shared.existing(ConfigurationSnapshot.self, key: ConfigurationSnapshot.key,
              maximumBytes: ConfigurationSnapshot.maximumBytes) == configuration
          else { throw AppError(message: "配置已变化，请重新读取") }
        } catch {
          unreadableKeys.insert(ConfigurationSnapshot.key)
          throw error
        }
        return try next.persisted(in: .shared)
      }
      configurationError = ""; refreshConfigurationCheckpoint(); syncKeyboardSharedConfig(); return true
    } catch {
      // A thrown read error above may have entered the untrusted
      // state; make sure the shared keyboard authorization is revoked.
      if !configurationWritable { syncKeyboardSharedConfig() }
      configurationError = configurationWritable ? "配置保存失败，原有配置及密钥未变更；请检查储存空间或解锁后重试。" : "配置已变化，请在设置中重新读取配置。"
      return false
    }
  }
  @discardableResult func update(_ raw: Provider, activate: Bool = false, credentialEdit: ConfigurationCredentialEdit? = nil) -> Bool {
    guard configurationWritable else { return false }
    let p = raw.migratingRetiredModel()
    var nextFavorites = favorites
    if let ids = nextFavorites[p.id.uuidString] { nextFavorites[p.id.uuidString] = p.migratedFavorites(ids) }
    var nextProviders = providers
    if let i = nextProviders.firstIndex(where: { $0.id == p.id }) { nextProviders[i] = p }
    else { nextProviders.append(p) }
    guard applyConfiguration(providers: nextProviders, favorites: nextFavorites, phrases: phrases, credentialEdit: credentialEdit) else { return false }
    if let notice = raw.modelMigrationNotice, !modelMigrationNotices.contains(notice) {
      modelMigrationNotices.append(notice)
      modelMigrationNotices = Array(modelMigrationNotices.suffix(50))
    }
    if activate { active = p.id }
    return true
  }
  func record(_ e: Entry) {
    if keepHistory { _ = enqueueHistory { try HistoryTools.mergingNew([e], into: $0) } }
  }
  // Persist the whole live history batch atomically; failed saves leave the pending entries available.
  func recordBatch(_ entries: [Entry]) async -> Bool {
    guard keepHistory else { return false }
    return await enqueueHistory { try HistoryTools.mergingNew(entries, into: $0) }.value
  }
  // R2-01 pending outbox: finalized live entries are persisted by
  // the coordinator before any commit attempt (enqueue is
  // acknowledged only after the atomic write), replay commits
  // bounded same-epoch batches and confirms only committed IDs, and
  // every persist/confirm failure surfaces in livePendingError and
  // storageError instead of being ignored.
  func persistLivePendingEpochWatermark(_ epoch: UInt64) {
    // R3-01/R4 P1-A: the orchestrator advances the watermark
    // monotonically, fences the mirror synchronously, and
    // notifies the coordinator so stamped tokens go stale before
    // the async dispose write lands.
    livePendingOrchestrator.persistWatermark(epoch)
  }
  private func applyLivePendingSnapshot(
    _ snapshot: LivePendingSnapshot, fenceScope: HistoryTools.ClearScope? = nil
  ) {
    guard livePendingOrchestrator.applySnapshot(snapshot, fenceScope: fenceScope) else { return }
    livePendingCount = snapshot.pendingCount
    livePendingVolatileCount = snapshot.volatileEntries.count
    livePendingQuarantineCount = snapshot.quarantine.count
    livePendingQuarantineEntries = snapshot.quarantine
    let notices = livePendingOrchestrator.consumeNotices()
    if notices.invalid > 0 {
      livePendingError = "有 \(snapshot.droppedInvalidCount) 条待写记录不符合历史安全限制，已隔离且未保存。"
    }
    if notices.overflow > 0 {
      livePendingError = "待写历史超过容量上限，有 \(notices.overflow) 条未保存记录未能保留；请先导出或清理历史。"
      storageError = livePendingError
    }
    if notices.watermarkFenced > 0 {
      // R3-04: a downgrade backup predating a delete/off fence
      // cannot distinguish retained from deleted pending
      // entries; the loss is explicit, never presented as lossless.
      livePendingError = "检测到旧代际待写备份：有 \(notices.watermarkFenced) 条未保存同传记录已按此前的删除或关闭操作丢弃，未恢复；正式历史未受影响。"
      storageError = livePendingError
    }
  }
  private func refreshLivePendingMirror() async {
    applyLivePendingSnapshot(await livePendingOrchestrator.snapshot())
  }
  func bootstrapLivePending() async {
    guard !livePendingBootstrapped else { return }
    livePendingBootstrapped = true
    do {
      // The orchestrator loads under the persisted watermark and
      // advances it to the durable epoch (a fence write may have
      // landed just before a kill, ahead of its watermark
      // persist); monotonic, so this never rewinds.
      let snapshot = try await livePendingOrchestrator.bootstrap(savingEnabled: keepHistory)
      livePendingCorrupt = false
      applyLivePendingSnapshot(snapshot)
      if snapshot.recoveredFromBackup {
        livePendingError = "待写历史文件已损坏，已从备份恢复未保存记录；请检查储存空间。"
        storageError = livePendingError
      }
    } catch {
      livePendingCorrupt = true
      livePendingError = "待写历史文件无法读取，原文件未覆盖；新的同传记录暂不能落盘，请在历史页隔离损坏文件后重试。"
      storageError = livePendingError
      return
    }
    if keepHistory, historyReadable {
      kickLivePendingFlush(force: false)
    } else if !keepHistory {
      // A previous session may have been killed after turning
      // saving off but before disposal landed; complete it now.
      let snapshot = await livePendingOrchestrator.snapshot()
      if snapshot.pendingCount + snapshot.quarantine.count > 0 {
        _ = await disposeLivePendingForHistoryOff()
      }
    }
  }
  // R3-01: synchronous creation-generation stamp, taken at
  // finalization time before any submission task can suspend.
  // The returned token is the only submission currency: retries
  // carry it unchanged and the coordinator rejects it forever
  // once a fence/dispose bumps the epoch.
  func stampLivePendingSubmission(_ entry: Entry) -> LivePendingSubmission {
    livePendingOrchestrator.stamp(entry, savingEnabled: keepHistory)
  }
  // Persist-first enqueue for one stamped live submission. The
  // outcome tells the caller whether the entry is durable,
  // volatile-only (disk refused or durable budget full; retried
  // automatically), or rejected at the hard bound / stale epoch
  // (explicit stop-save, never silent).
  func enqueueLivePending(_ submission: LivePendingSubmission) async -> LivePendingEnqueueOutcome {
    guard keepHistory else {
      return LivePendingEnqueueOutcome(rejectedIDs: [submission.id], error: "历史保存已关闭，未保存。")
    }
    if !livePendingBootstrapped { await bootstrapLivePending() }
    // R4 P1-A: the orchestrator completes any outstanding
    // disposal before enqueueing; a still-failing disposal
    // rejects retryably so the caller's overflow retains the
    // new-generation token instead of marking it stale.
    let outcome = await livePendingOrchestrator.enqueue(submission, savingEnabled: keepHistory)
    await refreshLivePendingMirror()
    if let error = outcome.error {
      livePendingError = error
      storageError = error
    } else if livePendingError.isEmpty || outcome.durableIDs.contains(submission.id) {
      livePendingError = ""
    }
    kickLivePendingFlush(force: false)
    return outcome
  }
  // R3-04: quarantined pending entries are exportable as JSON
  // (bounded encoding, same limits as the history document).
  func exportLivePendingQuarantine() async -> String {
    let snapshot = await livePendingOrchestrator.snapshot()
    applyLivePendingSnapshot(snapshot)
    guard !snapshot.quarantine.isEmpty else { return "" }
    do {
      let data = try HistoryTools.encodeBounded(snapshot.quarantine)
      return String(decoding: data, as: UTF8.self)
    } catch {
      livePendingError = "隔离记录导出失败：\(error.localizedDescription)"
      storageError = livePendingError
      return ""
    }
  }
  func kickLivePendingFlush(force: Bool) {
    guard keepHistory, historyReadable, !livePendingCorrupt else { return }
    // R4 P1-A: an unconfirmed disposal blocks every flush. The
    // kick first drives disposal to completion; only a confirmed
    // disposal re-kicks the flush, a failure stays visible.
    guard livePendingOrchestrator.isDisposalConfirmed else {
      Task { @MainActor [weak self] in
        guard let self else { return }
        if await self.disposeLivePendingForHistoryOff() {
          self.kickLivePendingFlush(force: force)
        }
      }
      return
    }
    if livePendingFlushTask != nil {
      livePendingFlushKickPending = true
      if force { livePendingFlushForcePending = true }
      return
    }
    livePendingFlushTask = Task { @MainActor [weak self] in
      guard let self else { return }
      var forceNext = force
      while true {
        let outcome = await self.livePendingOrchestrator.flush(
          context: self.livePendingCommitContext(), force: forceNext,
          sleeper: { nanoseconds in try? await Task.sleep(nanoseconds: nanoseconds) })
        await self.refreshLivePendingMirror()
        switch outcome {
        case .drained:
          if self.livePendingQuarantineCount > 0 {
            self.livePendingError = "有 \(self.livePendingQuarantineCount) 条待写记录暂时无法保存，已隔离；清理历史后可重试。"
            self.storageError = self.livePendingError
          } else if self.livePendingCount == 0 {
            self.livePendingError = ""
          }
        case .exhausted:
          self.livePendingError = self.storageError.isEmpty
            ? "历史保存失败，未保存内容已保留，请重试。" : self.storageError
        case .blocked:
          self.livePendingError = "历史容量不足，待写记录未能保存，请先导出或清理历史后重试。"
          self.storageError = self.livePendingError
        case .superseded:
          break
        }
        if self.livePendingFlushKickPending {
          self.livePendingFlushKickPending = false
          forceNext = self.livePendingFlushForcePending
          self.livePendingFlushForcePending = false
          continue
        }
        break
      }
      self.livePendingFlushTask = nil
    }
  }
  // Manual save: quarantined entries rejoin the pending set, then a
  // forced flush runs with a fresh retry budget.
  func retryLivePending() async {
    guard keepHistory else { return }
    if !livePendingBootstrapped { await bootstrapLivePending() }
    // R4 P1-A: manual retry is also the visible disposal retry
    // path; flushing stays blocked until disposal confirms.
    guard await disposeLivePendingForHistoryOff() else { return }
    do {
      applyLivePendingSnapshot(try await livePendingOrchestrator.retryQuarantine())
      livePendingError = ""
    } catch {
      livePendingError = error.localizedDescription
      storageError = livePendingError
    }
    kickLivePendingFlush(force: true)
  }
  // Explicit recovery when both the pending file and its backup are
  // unreadable: original bytes are archived before a fresh start.
  func archiveDamagedLivePending() async -> Bool {
    do {
      applyLivePendingSnapshot(try await livePendingOrchestrator.archiveCorrupt())
      livePendingCorrupt = false
      livePendingError = ""
      storageError = ""
      kickLivePendingFlush(force: false)
      return true
    } catch {
      livePendingError = "未能隔离损坏的待写文件，原始数据未覆盖。请解锁设备、检查储存空间后重试。"
      storageError = livePendingError
      return false
    }
  }
  // One fenced batch commit inside the serialized history chain:
  // the orchestrator's production gate rechecks keepHistory, the
  // effective epoch (max of mirror epoch and persisted
  // watermark), mirror catch-up, disposal confirmation, and the
  // mirror IDs at the moment the queued commit would start
  // (R3-01/R4 P1-A). A commit that passes the gate and begins
  // its disk write is started and irreversible — a deletion
  // queued behind it in the tail still wipes it; a commit that
  // has not started when saving is turned off, disposal is
  // unconfirmed, or a fence lands is rejected and writes
  // nothing. Already-present IDs confirm idempotently, and the
  // fresh prefix is chunked by count/byte budget (≤50 per batch).
  private func commitLivePendingChunk(_ candidates: [Entry]) async -> LivePendingChunkResult {
    guard pendingHistoryWrites < 32 else { return .failed("历史保存队列已满") }
    return await livePendingOrchestrator.commitChunk(candidates, context: livePendingCommitContext())
  }
  private func livePendingCommitContext() -> LivePendingCommitContext {
    LivePendingCommitContext(
      savingEnabled: { [weak self] in await self?.savingEnabledNow() ?? false },
      loadHistory: { [weak self] in await self?.historyNow() ?? [] },
      commitHistory: { [weak self] next, _, authorize in
        guard let self else { return "应用正在退出" }
        return await self.commitHistoryFromPending(next, authorize: authorize)
      })
  }
  private func savingEnabledNow() -> Bool { keepHistory }
  private func historyNow() -> [Entry] { history }
  private func commitHistoryFromPending(_ next: [Entry], authorize: @Sendable () -> Bool) async -> String? {
    // MainActor: check the switch and epoch before handing off the atomic write.
    // No suspension between authorization and invoking commitHistory.
    guard keepHistory, authorize() else { return "待写状态已变化，请重试" }
    return await commitHistory(next) ? nil : storageError
  }
  func recordMediaEntry(_ entry: Entry) async -> Bool {
    await recordMediaEntries([entry])
  }
  // Long media jobs save every cue across several entries; the whole set
  // commits as one queue transform so a capacity failure saves nothing.
  func recordMediaEntries(_ entries: [Entry]) async -> Bool {
    guard keepHistory, !entries.isEmpty else { return false }
    return await enqueueHistory { try HistoryTools.replacingOrMergingMediaEntries(entries, into: $0) }.value
  }
  func toggleEntry(_ id: UUID) {
    _ = enqueueHistory { current in
      guard let i = current.firstIndex(where: { $0.id == id }) else { return current }
      var updated = current
      updated[i].starred = updated[i].starred != true
      return HistoryTools.retaining(updated)
    }
  }
  // R2-02: every deletion fences the pending outbox first (one
  // durable write: epoch+1, tombstones, in-scope entries dropped),
  // so no pre-delete snapshot, in-flight commit or launch replay
  // can reinsert deleted entries. If the fence write is refused,
  // the deletion aborts visibly and the formal history is left
  // untouched; the formal commit only runs after the fence lands.
  private func fenceLivePendingForDeletion(
    _ fence: @MainActor () async throws -> LivePendingSnapshot,
    scope: HistoryTools.ClearScope? = nil
  ) async -> Bool {
    if !livePendingBootstrapped { await bootstrapLivePending() }
    do {
      let snapshot = try await fence()
      applyLivePendingSnapshot(snapshot, fenceScope: scope)
      return true
    } catch {
      historyFailure("删除未完成：待写记录未能同步处理，原有记录未删除。请检查储存空间后重试。")
      return false
    }
  }
  @discardableResult func removeEntries(_ ids: Set<UUID>) async -> Bool {
    guard !ids.isEmpty else { return true }
    guard await fenceLivePendingForDeletion({ try await self.livePendingOrchestrator.fence(ids: ids) }) else { return false }
    let removed = await enqueueHistory { HistoryTools.deleting($0, ids: ids) }.value
    if removed { kickLivePendingFlush(force: false) }
    return removed
  }
  @discardableResult func clearHistory() async -> Bool { await clearHistory(scope: .all) }
  @discardableResult func clearHistory(scope: HistoryTools.ClearScope) async -> Bool {
    guard await fenceLivePendingForDeletion({ try await self.livePendingOrchestrator.fence(scope: scope) }, scope: scope) else { return false }
    let cleared = await enqueueHistory { HistoryTools.cleared($0, scope: scope) }.value
    if cleared { kickLivePendingFlush(force: false) }
    return cleared
  }
  // Backup restore path: the merge itself is enqueued, so it runs against
  // the history state at execution. Mutations queued ahead of the restore
  // (new records, star toggles, clears) are merged with the backup rather
  // than overwritten by a call-time snapshot. Commit through the restored
  // channel so backup favorites above this device's incremental caps are
  // kept.
  @discardableResult func restoreHistory(backup: [Entry], recovering: Bool) async -> Bool {
    await enqueueHistory({ current in
      try HistoryTools.restoreTransform(backup: backup, recovering: recovering)(current)
    }, restored: true).value
  }
  private func protectedCredentialIDs() throws -> Set<UUID> {
    let storage = LocalJSONStorage.shared
    guard configurationWritable, !(try storage.hasPendingCredentialIntent()),
      let current = try storage.existing(ConfigurationSnapshot.self, key: ConfigurationSnapshot.key,
        maximumBytes: ConfigurationSnapshot.maximumBytes), current == configuration else {
      throw AppError(message: "正式配置尚未确认，请先恢复配置")
    }
    try current.validateFields()
    var ids = Set(current.providers.map(\.id))
    if try storage.filePresent(key: ConfigurationSnapshot.recoveryKey) {
      let checkpoint = try ConfigurationRecovery.candidate(in: storage)
      ids.formUnion(checkpoint.providers.map(\.id))
    }
    return ids
  }
  func orphanCredentialIDs() throws -> Set<UUID> {
    try LocalJSONStorage.shared.withTransaction { try KeyStore.orphanIDs(protecting: protectedCredentialIDs()) }
  }
  func deleteOrphanCredentials(_ expected: Set<UUID>) throws -> Int {
    try LocalJSONStorage.shared.withTransaction { try KeyStore.deleteOrphans(expected, protecting: protectedCredentialIDs()) }
  }

}
// Info.plist declares portrait + landscape so the video fullscreen page may
// rotate; this delegate is what keeps every other page portrait. Landscape
// is allowed only while a full-screen cover is presented — the video
// fullscreen player is the app's only fullScreenCover, and it already calls
// requestGeometryUpdate(.landscape) on appear / (.portrait) on disappear.
final class AppDelegate: NSObject, UIApplicationDelegate {
  func application(
    _ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?
  ) -> UIInterfaceOrientationMask {
    InterfaceOrientationPolicy.mask(
      allowLandscape: Self.hasFullScreenPresentation(in: window))
  }
  private static func hasFullScreenPresentation(in window: UIWindow?) -> Bool {
    var controller = window?.rootViewController
    while let presented = controller?.presentedViewController {
      if presented.modalPresentationStyle == .fullScreen { return true }
      controller = presented
    }
    return false
  }
}
@main @MainActor struct LinguaBridgeApp: App {
  @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  @StateObject private var store = Store()
  init() { AutoTranslatePreference.migrate(); AppearanceDefaultPolicy.migrate() }
  var body: some Scene { WindowGroup { MainTabs().environmentObject(store) } }
}
extension Store {
  var activeIsAppleFoundationModels: Bool {
    providers.first { $0.id == active }?.isAppleFoundationModels == true
  }
  // Select the free on-device Apple AI engine from a page engine menu.
  // Reuses the stored copy when one exists (never adds a duplicate);
  // otherwise adds the frozen preset once and activates it. Returns the
  // provider ID to record as the page engine, or nil when the
  // configuration cannot be written.
  func activateAppleFoundationModels() -> UUID? {
    if let existing = providers.first(where: {
      $0.id == Provider.appleFoundationModelsID || $0.isAppleFoundationModels
    }) {
      active = existing.id
      return existing.id
    }
    let preset = Provider.appleFoundationModelsPreset
    return update(preset, activate: true) ? preset.id : nil
  }
}
// Region-translation tab: ScreenTranslationView's own mode selection
// (region / screen / file) is the tab content. It has no photo mode, so
// the photo entry lives in a bottom bar here and opens ScreenshotView as
// a sheet, where its camera-on-entry and 完成/dismiss logic work as
// designed. `showPhoto` is also the signal the translation home camera
// button uses to land directly in photo mode.
@MainActor struct RegionTranslationTabView: View {
  @EnvironmentObject private var store: Store
  let local: Language
  let remote: Language
  @Binding var showPhoto: Bool
  var body: some View {
    ScreenTranslationView()
  }
}
// Independent tabs share the same provider configuration, history and Keychain.
@MainActor struct MainTabs: View {
  @EnvironmentObject private var store: Store
  @State private var startupError = ""
  @AppStorage("appearanceV092") private var appearance = "light"
  @AppStorage("fontSize") private var fontSize = 23.0
  @AppStorage("localLanguage") private var localID = "zh-CN"
  @AppStorage("remoteLanguage") private var remoteID = "it-IT"
  @Environment(\.scenePhase) private var phase
  @State private var selection = 0
  @State private var showScreenTranslation = false
  // Signal for the region tab's photo mode (home camera button, manual
  // screenshot inbox): selecting the tab plus this flag opens photo mode.
  @State private var showRegionPhoto = false
  private var local: Language { Language.all.first { $0.id == localID } ?? Language.all[0] }
  private var remote: Language { Language.all.first { $0.id == remoteID } ?? Language.all[1] }
  private var scheme: ColorScheme? { appearance == "dark" ? .dark : (appearance == "system" ? nil : .light) }
  var body: some View {
    TabView(selection: $selection) {
      TextTranslationPage(visible: Binding(get: { selection == 0 && !showScreenTranslation }, set: { _ in }), openCamera: { showRegionPhoto = true }).tabItem { Label("翻译", systemImage: "character.bubble") }.tag(0)
      // Region-translation tab: ScreenTranslationView mode selection
      // (region / screen / file) plus the photo entry in its wrapper.
      // History has no tab; each page opens HistoryView from its own
      // menu instead.
      RegionTranslationTabView(local: local, remote: remote, showPhoto: $showRegionPhoto)
        .tabItem { Label("区域翻译", systemImage: "rectangle.dashed") }.tag(1)
      InterpreterView(visible: Binding(get: { selection == 2 && !showScreenTranslation }, set: { _ in })).tabItem { Label("同传", systemImage: "waveform") }.tag(2)
      MediaTranslationView(embedded: true).tabItem { Label("音视频翻译", systemImage: "film") }.tag(3)
      SettingsView(fontSize: $fontSize, embedded: true).tabItem { Label("设置", systemImage: "gearshape.fill") }.tag(4)
    }.tint(.indigo).preferredColorScheme(scheme)
    .fullScreenCover(isPresented: $showRegionPhoto) {
      ScreenshotView(local: local, remote: remote, visible: .constant(true)).environmentObject(store)
    }
      .sheet(isPresented: $showScreenTranslation, onDismiss: {
        if ScreenshotInbox.hasImage { showRegionPhoto = true }
      }) { ScreenTranslationView().environmentObject(store) }
      .onAppear { openScreenshotIfNeeded() }
      .onChange(of: phase) { _, value in if value == .active { store.publishSharedConfigIfNeeded(); openScreenshotIfNeeded() } }
      .onReceive(NotificationCenter.default.publisher(for: ScreenshotInbox.notification).receive(on: DispatchQueue.main)) { _ in openScreenshotIfNeeded() }
      .onOpenURL { url in if url.scheme == "linguabridge", url.host == "screenshot" { showRegionPhoto = true } }
      .onChange(of: store.historyFailureID, initial: true) { _, _ in if !store.historyFailureMessage.isEmpty { startupError = store.historyFailureMessage } }
      .onChange(of: store.configurationError, initial: true) { _, value in if !value.isEmpty { startupError = value } }
      .alert("数据保存提示", isPresented: Binding(get: { !startupError.isEmpty }, set: { if !$0 { startupError = "" } })) {
        Button("好", role: .cancel) { startupError = "" }
      } message: { Text(startupError) }
  }
  private func openScreenshotIfNeeded() {
    if ScreenshotInbox.hasAutomaticImage { showScreenTranslation = true }
    // Manual screenshots are consumed by the photo page, as before.
    else if !showScreenTranslation && ScreenshotInbox.hasImage {
      showRegionPhoto = true
    }
  }
}


// MARK: - Shared translation page components
// Display/interaction only; realtime and continuous keep separate speech
// business logic in LiveView and InterpreterView respectively.
enum InterpretationMode: Equatable { case realtime, continuous }

struct InterpretationModePicker: View {
  @Binding var mode: InterpretationMode
  var disabled = false
  var onSelect: (InterpretationMode) -> Void = { _ in }
  var body: some View {
    HStack(spacing: 8) {
      ForEach([InterpretationMode.realtime, .continuous], id: \.self) { item in
        Button {
          guard mode != item else { return }
          onSelect(item)
        } label: {
          Text(item == .realtime ? "实时同传" : "连续听译")
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(mode == item ? Color.indigo.opacity(0.20) : Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 16))
            .foregroundStyle(mode == item ? Color.indigo : Color.primary)
        }.buttonStyle(.plain).disabled(disabled)
      }
    }.frame(maxWidth: .infinity, alignment: .center)
  }
}

struct TranslationCard<Content: View>: View {
  var height: CGFloat?
  @ViewBuilder var content: Content
  var body: some View {
    content
      .padding(16)
      .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .topLeading)
      .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 18))
  }
}

struct LanguageSelectionBar<Left: View, Right: View>: View {
  var swapDisabled = false
  var swapLabel = "互换语言"
  var onSwap: () -> Void
  @ViewBuilder var left: Left
  @ViewBuilder var right: Right
  var body: some View {
    HStack(spacing: 8) {
      left.frame(maxWidth: .infinity)
      Button(action: onSwap) {
        Image(systemName: "arrow.left.arrow.right")
          .font(.system(size: 18, weight: .semibold))
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
      }.buttonStyle(.plain).foregroundStyle(Color.indigo)
        .disabled(swapDisabled).accessibilityLabel(swapLabel)
      right.frame(maxWidth: .infinity)
    }.padding(.horizontal, 8).padding(.vertical, 4)
      .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 16))
  }
}

struct TranslationActionButton: View {
  let icon: String
  let label: String
  var disabled = false
  var selected = false
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      Image(systemName: icon)
        .font(.system(size: 27, weight: .medium))
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(selected ? Color.indigo.opacity(0.16) : Color(uiColor: .systemBackground),
                    in: RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
    }.buttonStyle(.plain).foregroundStyle(Color.indigo)
      .disabled(disabled).accessibilityLabel(label)
  }
}

struct MicrophoneControlButton: View {
  let icon: String
  let title: String
  let label: String
  var active = false
  var warning = false
  var disabled = false
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      VStack(spacing: 3) {
        Image(systemName: icon).font(.system(size: 26, weight: .semibold))
        Text(title).font(.caption2.weight(.semibold)).lineLimit(1)
      }.foregroundStyle(.white)
        .frame(width: 72, height: 72)
        .background(active ? Color.red : (warning ? Color.orange : Color.indigo), in: Circle())
        .contentShape(Rectangle())
    }.buttonStyle(.plain).disabled(disabled).accessibilityLabel(label)
  }
}

struct TranslationStatusView: View {
  let text: String
  var body: some View {
    Text(text).font(.caption).foregroundStyle(.secondary)
      .lineLimit(2).multilineTextAlignment(.center)
      .frame(maxWidth: .infinity, alignment: .center)
  }
}

@MainActor struct TextTranslationPage: View {
  // Read through the parent state even inside an older asynchronous view closure.
  @Binding private var visible: Bool
  let openCamera: () -> Void
  init(visible: Binding<Bool> = .constant(true), openCamera: @escaping () -> Void = {}) { self._visible = visible; self.openCamera = openCamera }
  @EnvironmentObject private var store: Store
  @Environment(\.scenePhase) private var phase
  @StateObject private var speech = SpeechController()
  @StateObject private var appleTranslator = AppleFeatureTranslator()
  @AppStorage("textAppleOfflineV110") private var appleOffline = false
  @State private var resultEngine = ""
  @AppStorage("textSourceV092") private var sourceID = "auto"
  @AppStorage("textTargetV092") private var targetID = "it-IT"
  @AppStorage("textStyleV092") private var style = "natural"
  @AppStorage("translationPrompt") private var globalPrompt = ""
  @AppStorage(TranslationPreferences.sceneKey) private var translationScene = "general"
  @AppStorage(TranslationPreferences.glossaryKey) private var translationGlossary = ""
  @AppStorage(AutoTranslatePreference.text) private var autoTranslate = true
  @State private var autoTask: Task<Void, Never>?
  @State private var autoID = UUID()
  @State private var swapAutoSnapshot: TextTranslationSnapshot?
  // A language swap that also exchanges source/result text: the snapshot
  // change handler must keep the exchanged result instead of clearing it
  // and auto-retranslating a pair that is already translated.
  @State private var swapExchangeSnapshot: TextTranslationSnapshot?
  @State private var editorActivation = 0
  @State private var sourceComposing = false
  @State private var editorActive = false
  @State private var source = ""
  @State private var result = ""
  @State private var error = ""
  @State private var progress = ""
  @AppStorage("streamTranslationV103") private var streamTranslation = false
  @State private var streamPreview = ""
  @State private var qualityWarning = ""
  @State private var sameLanguageConfirmation = false
  @State private var confirmationContext: TextPageRequestContext?
  @State private var operation = UUID()
  @State private var task: Task<Void, Never>?
  private struct ComparisonRequest: Identifiable {
    let id = UUID()
    let input: String
    let sourceID: String
    let from: Language
    let to: Language
  }
  @State private var comparison: ComparisonRequest?
  @State private var showOffline = false
  @State private var showHistory = false
  @State private var flipResult = false
  // This page's own engine choice (provider UUID, or "apple" for offline).
  // The store still owns the single active provider; entering the page
  // restores this page's choice into it, so pages do not drag each other.
  @AppStorage("textPageEngineV1") private var pageEngineID = ""
  private var busy: Bool { task != nil }
  private var from: Language? { Language.all.first { $0.id == sourceID } }
  private var target: Language { Language.all.first { $0.id == targetID } ?? Language.all[0] }
  private var snapshot: TextTranslationSnapshot { .init(input: source, sourceID: sourceID, targetID: targetID) }
  private var cloudSettings: CloudTextSettings? {
    appleOffline ? nil : .init(prompt: globalPrompt, style: style, scene: translationScene,
      glossary: translationGlossary, credentialRevision: store.credentialRevision)
  }
  private var requestContext: TextPageRequestContext {
    .init(snapshot: snapshot, provider: store.current, style: style, streaming: streamTranslation,
      appleOffline: appleOffline, cloudSettings: cloudSettings)
  }
  private var pageAvailable: Bool { visible && !showOffline && !showHistory && comparison == nil }
  private var canSend: Bool { pageAvailable && phase == .active && !busy && TextComposingGuard.permitsAutomatic(composing: sourceComposing) && snapshot.hasText && (appleOffline || store.configurationWritable) }
  private func accepts(_ captured: TextPageRequestContext, id: UUID) -> Bool {
    operation == id && !Task.isCancelled && (captured.appleOffline || store.configurationWritable) && captured.permits(current: requestContext, available: pageAvailable && phase != .background)
  }
  @State private var detected: Language?
  @State private var detectedInput = ""
  private func detect(_ input: String) -> Language? {
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(String(input.prefix(500)))
    guard let lang = recognizer.dominantLanguage else { return nil }
    guard recognizer.languageHypotheses(withMaximum: 1)[lang, default: 0] >= 0.75 else { return nil }
    if lang == .traditionalChinese { return Language.all.first { $0.id == "zh-TW" } }
    if lang == .simplifiedChinese { return Language.all.first { $0.id == "zh-CN" } }
    let code = lang.rawValue.split(separator: "-").first
    return Language.all.first { $0.id.split(separator: "-").first == code }
  }
  private var resolvedSource: Language? { from ?? (detectedInput == source ? detected : nil) }
  // Use the debounced result only for the exact text that was detected.
  // If the user acts before detection completes, resolve once in the action, not in body.
  private func handleSourceChange(_ text: String, composing: Bool) {
    guard text != source || composing != sourceComposing else { return }
    sourceComposing = composing
    source = text
  }
  private func dismissEditor() {
    editorActive = false
    sourceComposing = false
  }
  private func openComparison() {
    guard !busy, !result.isEmpty, !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    let input = source
    guard let lang = resolvedSource ?? detect(input) else {
      error = "无法可靠识别原文语言，请手动选择原文语言后再进行多模型对比。"
      return
    }
    guard lang.id != targetID else { error = "原文和目标语言相同，请选择其他语言后再对比。"; return }
    cancelAutomatic(); dismissEditor(); speech.stopPlayback()
    comparison = ComparisonRequest(input: input, sourceID: sourceID, from: lang, to: target)
  }
  private var favoriteEntry: Entry? {
    guard !result.isEmpty else { return nil }
    return store.history.first { $0.kind == .text && (($0.original == source && $0.translated == result) || ($0.original == result && $0.translated == source)) }
  }
  private var isFavorite: Bool { favoriteEntry?.starred == true }
  private func toggleFavorite() {
    guard !result.isEmpty, !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    if let entry = favoriteEntry { store.toggleEntry(entry.id); return }
    // No history row yet (e.g. history was off when translating): save a
    // starred record so the favorite is real, not just a filled icon.
    store.record(.init(original: source, translated: result,
      from: resolvedSource?.name ?? "自动检测", to: target.name,
      model: resultEngine.isEmpty ? store.current.model : resultEngine, starred: true, kind: .text))
  }
  private func applyPageEngine() {
    guard !busy else { return }
    if pageEngineID == "apple" { if !appleOffline { appleOffline = true }; return }
    guard let id = UUID(uuidString: pageEngineID),
      store.providers.contains(where: { $0.id == id }) else { return }
    if appleOffline { appleOffline = false }
    if store.active != id { store.active = id }
  }
  private func selectPageProvider(_ provider: Provider) {
    pageEngineID = provider.id.uuidString
    store.active = provider.id
    appleOffline = false
  }
  var body: some View {
    GeometryReader { geo in
    ScrollView {
      // Equal-height cards sized from available height (not a fixed device
      // height); the page still scrolls for keyboard/long text.
      let cardHeight = max(190, (geo.size.height - 232) / 2)
      VStack(alignment: .leading, spacing: 10) {
        // Translation on top (no page title); 180° flips this card for the
        // person opposite.
        TranslationCard(height: cardHeight) { VStack(alignment: .leading, spacing: 10) {
          Text(target.name + (resultEngine.isEmpty ? "" : " · " + resultEngine)).font(.caption).foregroundStyle(.secondary)
          if !qualityWarning.isEmpty { Text(qualityWarning).font(.caption).foregroundStyle(.orange) }
          if busy {
            if streamPreview.isEmpty {
              ProgressView(progress.isEmpty ? "正在翻译…" : progress).font(.footnote)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
              Text("正在生成 · 未确认译文").font(.caption).foregroundStyle(.secondary)
              ScrollView { Text(streamPreview).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .topLeading) }
            }
          } else {
            ScrollView { Text(result.isEmpty ? "译文将显示在这里" : result)
              .font(.title3)
              .foregroundStyle(result.isEmpty ? Color.secondary : Color.primary)
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .topLeading) }
          }
          if !busy && !progress.isEmpty { Text(progress).font(.caption).foregroundStyle(.orange) }
          HStack(spacing: 22) {
            Button { speech.error = ""; speech.speak(result, locale: target.id) } label: { Image(systemName: "speaker.wave.2") }
              .accessibilityLabel("朗读译文").disabled(result.isEmpty)
            Button { UIPasteboard.general.string = result } label: { Image(systemName: "doc.on.doc") }
              .accessibilityLabel("复制译文").disabled(result.isEmpty)
            Button { toggleFavorite() } label: {
              Image(systemName: isFavorite ? "star.fill" : "star").foregroundStyle(isFavorite ? Color.orange : Color.indigo)
            }.accessibilityLabel(isFavorite ? "取消收藏" : "收藏").disabled(result.isEmpty || busy)
            Button { cancel(); speech.stopPlayback(); dismissEditor(); source = ""; result = ""; resultEngine = "" } label: { Image(systemName: "trash") }
              .accessibilityLabel("删除").disabled(sourceComposing || (source.isEmpty && result.isEmpty))
            Spacer()
            Button("多模型对比") { openComparison() }.font(.footnote)
              .disabled(busy || result.isEmpty || source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || resolvedSource?.id == targetID)
          }.foregroundStyle(Color.indigo)
        } }.rotationEffect(.degrees(flipResult ? 180 : 0))
        // Middle, row 1: language choice (source may be automatic).
        LanguageSelectionBar(swapDisabled: sourceComposing || resolvedSource == nil || resolvedSource?.id == targetID, onSwap: {
            guard let actual = resolvedSource, actual.id != targetID else { return }
            cancel(); speech.stopPlayback(); dismissEditor()
            if result.isEmpty {
              // No translation yet: keep the original and retranslate it in
              // the reversed direction.
              sourceID = targetID; targetID = actual.id
              swapAutoSnapshot = snapshot
              resultEngine = ""
            } else {
              // Exchange the texts together with the languages: the old
              // translation becomes the original and vice versa, with no
              // retranslation of the already-translated pair.
              let oldSource = source, oldResult = result
              swapExchangeSnapshot = .init(input: oldResult, sourceID: targetID, targetID: actual.id)
              sourceID = targetID; targetID = actual.id
              source = oldResult; result = oldSource; resultEngine = ""
              detected = Language.all.first { $0.id == sourceID }; detectedInput = source
            }
          }, left: {
          Picker("原文语言", selection: $sourceID) {
            Text("自动").tag("auto")
            ForEach(Language.all.filter { $0.id != targetID }) { Text($0.name).tag($0.id) }
          }.labelsHidden()
          }, right: {
          Picker("译文语言", selection: $targetID) {
            ForEach(Language.all.filter { $0.id != sourceID }) { Text($0.name).tag($0.id) }
          }.labelsHidden()
        }).disabled(busy)
        // Middle, row 2: camera / 180° flip / settings menu, small icons.
        HStack(spacing: 8) {
          TranslationActionButton(icon: "camera", label: "拍照翻译", disabled: busy) {
            cancel(); speech.stopPlayback(); dismissEditor(); openCamera()
          }
          TranslationActionButton(icon: "arrow.trianglehead.clockwise.rotate.90", label: "180 度翻转译文", selected: flipResult) {
            flipResult.toggle()
          }
          Menu {
            Button { showHistory = true } label: { Label("历史记录", systemImage: "clock") }
            Menu {
              Button { pageEngineID = "apple"; appleOffline = true } label: {
                Label("Apple 离线翻译", systemImage: appleOffline ? "checkmark.circle.fill" : "iphone")
              }
              Button {
                if let id = store.activateAppleFoundationModels() {
                  pageEngineID = id.uuidString; appleOffline = false
                }
              } label: {
                Label("苹果AI（免费）", systemImage: !appleOffline && store.activeIsAppleFoundationModels ? "checkmark.circle.fill" : "sparkles")
              }
              // The Apple AI provider is represented by the pinned entry
              // above; excluding it here prevents a duplicate menu row.
              ForEach(store.providers.filter { !$0.isAppleFoundationModels }) { provider in
                Section(provider.name) {
                  Button {
                    selectPageProvider(provider)
                  } label: {
                    Label(provider.model.isEmpty ? "未配置模型" : provider.model,
                      systemImage: !appleOffline && store.active == provider.id ? "checkmark.circle.fill" : "circle")
                  }.disabled(provider.model.isEmpty || provider.textModelIssue != nil)
                  ForEach((store.favorites[provider.id.uuidString] ?? []).filter { provider.mode != .gemini || Provider.geminiTextModelIssue($0) == nil }, id: \.self) { model in
                    Button(model) {
                      var p = provider; p.model = model
                      pageEngineID = provider.id.uuidString
                      store.update(p, activate: true); appleOffline = false
                    }
                  }
                }
              }
              Button { showOffline = true } label: { Label("Apple 语言包 / 独立离线翻译", systemImage: "arrow.down.circle") }
            } label: { Label("选择翻译引擎", systemImage: "cpu") }
            Menu {
              Picker("翻译风格", selection: $style) {
                Text("自然").tag("natural"); Text("正式").tag("formal"); Text("口语").tag("spoken")
              }
            } label: { Label("翻译风格", systemImage: "textformat") }.disabled(busy || appleOffline)
            Toggle("输入后自动翻译", isOn: $autoTranslate)
            Toggle("流式文字翻译（实验）", isOn: $streamTranslation).disabled(busy || appleOffline)
          } label: {
            // Filled gear (the outline gear reads as a sun at this size);
            // the menu only holds this page's engine/history/style choices,
            // never the global settings page.
            Image(systemName: "gearshape.fill").font(.system(size: 27, weight: .medium))
              .frame(maxWidth: .infinity, minHeight: 52)
              .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 16))
              .contentShape(Rectangle())
          }.accessibilityLabel("本页设置菜单").disabled(busy)
        }.frame(maxWidth: .infinity, alignment: .center).foregroundStyle(Color.indigo)
        TranslationStatusView(text: (appleOffline ? "Apple 离线翻译（本页引擎）" : "\(store.current.name) · \(store.current.model.isEmpty ? "请在设置中选择模型" : store.current.model)") + (autoTranslate ? " · 自动翻译开" : " · 自动翻译关"))
        if appleOffline {
          Text("使用已安装的 Apple 语言包；不使用云端提示词、流式输出或收费 API。未安装请在设置菜单里打开语言包页面。")
            .font(.caption).foregroundStyle(.secondary)
        }
        if !appleOffline, let issue = store.current.textModelIssue { Text(issue).font(.footnote).foregroundStyle(.orange) }
        if autoTranslate { Text(appleOffline ? "停止输入后自动使用 Apple 离线翻译。关闭后可手动翻译。" : "停止输入后自动提交，可能产生 API 费用。关闭后可手动翻译。")
          .font(.caption2).foregroundStyle(.secondary) }
        if streamTranslation && !appleOffline { Text("部分服务不支持流式接口；失败不自动重试。临时译文不会保存或朗读。").font(.caption2).foregroundStyle(.secondary) }
        // Original below, same base height/radius/margins as above.
        TranslationCard(height: cardHeight) { VStack(alignment: .leading, spacing: 10) {
          Text("原文").font(.caption).foregroundStyle(.secondary)
          ZStack(alignment: .topLeading) {
            if editorActive {
              InterpreterInput(value: source, fontSize: 17, label: "输入要翻译的文字",
                onSubmit: { dismissEditor(); submit() }) { text, composing in
                handleSourceChange(text, composing: composing)
              }.id(editorActivation).frame(maxHeight: .infinity)
              if source.isEmpty { Text("输入或粘贴要翻译的文字").foregroundStyle(.tertiary).padding(.top, 8).padding(.leading, 5).allowsHitTesting(false) }
            } else {
              Button { editorActivation += 1; editorActive = true } label: {
                Text(source.isEmpty ? "输入或粘贴要翻译的文字" : source)
                  .foregroundStyle(source.isEmpty ? Color.secondary : Color.primary)
                  .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                  .padding(.top, 8).padding(.leading, 5)
                  .contentShape(Rectangle())
              }.buttonStyle(.plain).accessibilityLabel("编辑原文")
            }
          }
          // Bottom-left row, same order as the translation box above:
          // speak / copy / favorite / delete, then paste.
          HStack(spacing: 22) {
            Button { speakOriginal() } label: { Image(systemName: "speaker.wave.2") }
              .accessibilityLabel("朗读原文").disabled(sourceComposing || source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button { UIPasteboard.general.string = source } label: { Image(systemName: "doc.on.doc") }
              .accessibilityLabel("复制原文").disabled(sourceComposing || source.isEmpty)
            Button { toggleFavorite() } label: {
              Image(systemName: isFavorite ? "star.fill" : "star").foregroundStyle(isFavorite ? Color.orange : Color.indigo)
            }.accessibilityLabel(isFavorite ? "取消收藏" : "收藏").disabled(result.isEmpty || busy)
            Button { cancel(); speech.stopPlayback(); dismissEditor(); source = ""; result = ""; resultEngine = "" } label: { Image(systemName: "trash") }
              .accessibilityLabel("删除").disabled(sourceComposing || (source.isEmpty && result.isEmpty))
            PasteButton(payloadType: String.self) { values in
              guard let value = values.first, !value.isEmpty else { return }
              if source == value { if autoTranslate && result.isEmpty && !busy { scheduleAutomatic() } }
              else { source = value }
            }.labelStyle(.iconOnly).accessibilityLabel("粘贴").disabled(sourceComposing)
            Spacer()
            if busy { Button("取消") { cancel() }.buttonStyle(.bordered) }
            else { Button("翻译") { dismissEditor(); submit() }.buttonStyle(.borderedProminent).tint(.indigo).disabled(!canSend) }
          }.foregroundStyle(Color.indigo)
        } }
      }.padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: 850).frame(maxWidth: .infinity)
    }
    }.background { AppleFeatureTranslationHost(translator: appleTranslator) }.scrollDismissesKeyboard(.interactively)
      .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
      .onChange(of: snapshot) { old, next in
        if swapExchangeSnapshot == next {
          // Text-exchanging swap: the result already holds the old original.
          swapExchangeSnapshot = nil; swapAutoSnapshot = nil
          cancel(); speech.stopPlayback(); qualityWarning = ""
          return
        }
        swapExchangeSnapshot = nil
        let shouldTranslate = TextComposingGuard.permitsAutomatic(composing: sourceComposing) && TextSnapshotTransition.shouldSchedule(old: old, next: next, confirmedSwap: swapAutoSnapshot)
        swapAutoSnapshot = nil
        cancel(); speech.stopPlayback(); result = ""; resultEngine = ""; qualityWarning = ""
        if old.input != next.input { detected = nil; detectedInput = "" }
        if shouldTranslate { scheduleAutomatic() }
      }
      .onChange(of: autoTranslate) { _, enabled in
        if !enabled { cancelAutomatic() }
        else if !busy && result.isEmpty { scheduleAutomatic() }
      }
      .onChange(of: speech.error) { _, message in if !message.isEmpty { error = message } }
      .onChange(of: result) { _, value in qualityWarning = value.isEmpty ? "" : TranslationReview.warning(source: source, translation: value, target: target) }
      .task(id: source) {
        let input = source
        do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
        if !Task.isCancelled && source == input { detected = detect(input); detectedInput = input }
      }
      .onChange(of: store.current) { _, _ in cancel(); speech.stopPlayback() }
      .onChange(of: store.configurationWritable) { _, available in if !available && !appleOffline { cancel() } }
      .onChange(of: appleOffline) { _, _ in cancel(); speech.stopPlayback(); store.syncKeyboardSharedConfig() }
      .onChange(of: style) { _, _ in cancel(); speech.stopPlayback() }
      .onChange(of: cloudSettings) { _, _ in cancel(); speech.stopPlayback() }
      .onChange(of: streamTranslation) { _, _ in cancel() }
      .onChange(of: pageAvailable) { _, available in
        if !available { dismissEditor(); cancel(); speech.stopPlayback() }
      }
      .onChange(of: phase) { _, value in
        if value == .background { dismissEditor(); cancel(); speech.stopPlayback() }
        else if value != .active { cancelAutomatic(); clearConfirmation() }
      }
      .onDisappear { dismissEditor(); cancel(); speech.stopPlayback() }
      .sheet(isPresented: $showHistory) { HistoryView().environmentObject(store) }
      .onAppear { applyPageEngine() }
      .onChange(of: visible) { _, available in if available { applyPageEngine() } }
      .sheet(isPresented: $showOffline) {
        OfflineTranslationView(initial: source, fromID: resolvedSource?.id ?? sourceID, toID: targetID).environmentObject(store)
      }
      .sheet(item: $comparison) { request in
        CompareView(initial: request.input, from: request.from, to: request.to) { original, translated in
          // Reject stale adoption after a source edit or a language change.
          guard visible, phase == .active, source == request.input, sourceID == request.sourceID, targetID == request.to.id,
            original.trimmingCharacters(in: .whitespacesAndNewlines) == request.input.trimmingCharacters(in: .whitespacesAndNewlines)
          else { return false }
          resultEngine = "对比选用译文"; result = translated
          return true
        }.environmentObject(store)
      }
      .confirmationDialog("检测到原文可能与目标语言相同。", isPresented: $sameLanguageConfirmation, titleVisibility: .visible) {
        Button("仍然翻译") {
          guard let captured = confirmationContext, captured.permits(current: requestContext, available: pageAvailable && phase == .active) else { clearConfirmation(); return }
          clearConfirmation(); submit(allowSameLanguage: true)
        }
        Button("取消并修改语言", role: .cancel) { clearConfirmation() }
      }
      .alert("翻译提示", isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } })) {
        Button("好", role: .cancel) { error = "" }
      } message: { Text(error) }
  }
  private var card: Color { Color(uiColor: .secondarySystemGroupedBackground) }
  private func cancelAutomatic() { autoID = UUID(); autoTask?.cancel(); autoTask = nil }
  private func clearConfirmation() { sameLanguageConfirmation = false; confirmationContext = nil }
  private func cancel() { cancelAutomatic(); clearConfirmation(); operation = UUID(); task?.cancel(); appleTranslator.cancel(); task = nil; progress = ""; streamPreview = "" }
  private func scheduleAutomatic() {
    cancelAutomatic()
    let captured = requestContext, id = UUID()
    guard TextComposingGuard.permitsAutomatic(composing: sourceComposing),
      captured.canAutomaticallySubmit(current: requestContext, available: pageAvailable, active: phase == .active,
      enabled: autoTranslate, busy: busy, blocked: sameLanguageConfirmation || !error.isEmpty) else { return }
    autoID = id
    autoTask = Task { @MainActor in
      defer { if autoID == id { autoTask = nil } }
      do { try await Task.sleep(nanoseconds: 1_200_000_000) } catch { return }
      guard !Task.isCancelled, autoID == id, TextComposingGuard.permitsAutomatic(composing: sourceComposing),
        captured.canAutomaticallySubmit(current: requestContext, available: pageAvailable, active: phase == .active,
          enabled: autoTranslate, busy: busy, blocked: sameLanguageConfirmation || !error.isEmpty)
      else { return }
      submit(automatic: true)
    }
  }
  private func speakOriginal() {
    let input = source.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !input.isEmpty else { return }
    guard let lang = resolvedSource ?? detect(input) else {
      error = "无法可靠识别原文语言，请手动选择原文语言后朗读。"; return
    }
    speech.error = ""
    speech.speak(input, locale: lang.id)
  }
  private func submit(allowSameLanguage: Bool = false, automatic: Bool = false) {
    guard canSend else { return }
    cancelAutomatic()
    speech.stopPlayback(); result = ""
    let input = source, p = store.current, to = target
    let captured = requestContext
    let actual = from ?? detect(input)
    // Apple AI model not ready: automatically downgrade to Apple offline.
    let useOffline = captured.appleOffline || p.appleAIUnavailable
    if useOffline, let issue = AppleTextRoutePolicy.issue(text: input, from: actual?.id, to: to.id) {
      if !automatic { error = issue } else { progress = issue }
      return
    }
    if actual?.id == to.id && !allowSameLanguage {
      if !automatic { confirmationContext = captured; sameLanguageConfirmation = true }
      return
    }
    let src = actual?.english ?? "the automatically detected source language"
    let srcName = actual?.name ?? "自动检测"
    let extra = style == "formal" ? "Use a formal register when faithful to the source." : (style == "spoken" ? "Prefer natural spoken language when faithful to the source." : "")
    let custom = [captured.cloudSettings?.prompt ?? "", extra].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
    let id = UUID(); operation = id
    streamPreview = ""
    let update: (@MainActor @Sendable (String) -> Void)?
    if streamTranslation && !useOffline { update = { @MainActor value in
      if accepts(captured, id: id) && streamPreview != value { streamPreview = value }
    } } else { update = nil }
    task = Task {
      defer { if operation == id { task = nil; progress = ""; streamPreview = "" } }
      guard accepts(captured, id: id), phase == .active else { return }
      do {
        let translated: String
        let model: String
        if useOffline {
          guard let actual else { throw AppError(message: "请手动选择原文语言") }
          translated = try await appleTranslator.translate(input, from: actual.id, to: to.id)
          model = "Apple 离线翻译"
        } else {
          let key = p.isAppleFoundationModels ? "" : try KeyStore.requireAvailableKey(p)
          translated = try await TranslationAPI(provider: p, key: key).translate(input, from: src, to: to.english,
            custom: custom, preferenceSnapshot: captured.cloudSettings?.preferences, authorizePart: {
            accepts(captured, id: id) && (p.isAppleFoundationModels || KeyStore.matches(key, provider: p))
          }, progress: { n, total in
            if accepts(captured, id: id) { progress = "正在翻译第 \(n)/\(total) 段" }
          }, preview: update)
          guard p.isAppleFoundationModels || KeyStore.matches(key, provider: p) else { throw AppError(message: "密钥已变化或无法读取，旧译文未采用。") }
          model = p.model
        }
        guard accepts(captured, id: id) else { return }
        result = translated
        resultEngine = useOffline ? model : "\(p.name) · \(model)"
        store.record(.init(original: input, translated: translated, from: srcName, to: to.name, model: model, kind: .text))
        if store.autoSpeak { speech.speak(translated, locale: to.id) }
      } catch { if accepts(captured, id: id) { self.error = error.localizedDescription } }
    }
  }
}

@MainActor struct InterpreterView: View {
  @Binding var visible: Bool
  init(visible: Binding<Bool> = .constant(true)) { self._visible = visible }
  @Environment(\.scenePhase) private var scenePhase
  @AppStorage("autoSegment") private var autoSegment = false
  @AppStorage("textStyleV092") private var interpreterStyle = "natural"
  @AppStorage("translationPrompt") private var interpreterPrompt = ""
  @AppStorage(TranslationPreferences.sceneKey) private var interpreterScene = "general"
  @AppStorage(TranslationPreferences.glossaryKey) private var interpreterGlossary = ""
  @AppStorage("segmentSilence") private var segmentSilence = 1.5
  @AppStorage("autoSpeechTextDirection") private var autoSpeechTextDirection = false
  @AppStorage("autoTextDirection") private var autoTextDirection = true
  @AppStorage(AutoTranslatePreference.interpreter) private var interpreterAutoTranslate = true
  @State private var draftBaseline = ""
  @State private var draftComposing = false
  @State private var draftPreview: TextTranslationSnapshot?
  @State private var draftPreviewRoute: InterpreterRequestRoute?
  @State private var draftPreviewCredential: Data?
  @State private var editingSide: EditSide?
  @State private var draft = ""
  @State private var draftWarning = ""
  private func draftKey(_ side: EditSide) -> String {
    (side == .local ? "local:" + localID : "remote:" + remoteID)
  }
  private enum EditSide: Hashable { case local, remote }
  private var typing: Bool { editingSide != nil }
  @State private var captureRoute: InterpreterRequestRoute?
  private var interpreterRoute: InterpreterRequestRoute {
    .init(provider: store.current, localID: local.id, remoteID: remote.id,
      offline: appleOffline, configurationAvailable: store.configurationWritable,
      cloudSettings: .init(prompt: interpreterPrompt, style: interpreterStyle, scene: interpreterScene,
        glossary: interpreterGlossary, credentialRevision: store.credentialRevision))
  }
  @State private var segmentContext = InterpreterSegmentContext()
  @State private var continuous = false
  @State private var captureClosing = false
  @State private var captureTask: Task<Void, Never>?
  @State private var segments = SegmentQueue()
  @State private var queueWarning = ""
  @State private var recoveryText = ""
  @State private var ocrOriginal = RetainedOCROriginal()
  @State private var refusedSegment: SegmentQueue.Segment?
  @State private var requestID = UUID()
  @State private var translationProgress = ""
  @AppStorage("streamTranslationV103") private var streamTranslation = false
  @State private var streamPreview = ""
  @State private var interpreterQualityWarning = ""
  @State private var loopID = UUID()
  @State private var pending: Task<Void, Never>?
  @State private var originalForCompare = ""
  @State private var compareLanguages: TextTranslationSnapshot?
  @State private var compareUp = true
  private var accent: Color { .indigo }
  var locked: Bool { busy || speech.recording || starting || continuous || pending != nil }
  @EnvironmentObject var store: Store
  @StateObject private var speech = SpeechController()
  @StateObject private var appleTranslator = AppleFeatureTranslator()
  @AppStorage("interpreterAppleOfflineV110") private var appleOffline = false
  @AppStorage("localLanguage") private var localID = "zh-CN"
  @AppStorage("remoteLanguage") private var remoteID = "it-IT"
  @AppStorage("flipRemote") private var flip = true
  @State private var captionBuffer = InterpreterCaptionBuffer()
  @State private var lastCaptionScroll: [Bool: TimeInterval] = [:]
  @State private var pendingCaptionScroll: [Bool: UUID] = [:]
  @AppStorage("speechRecognitionTierV111") private var recognitionTierRaw = SpeechRecognitionTier.balanced.rawValue
  private var recognitionTier: SpeechRecognitionTier { SpeechRecognitionTier.resolved(recognitionTierRaw) }
  // Latest visible text per side, for compare/phrase seeding.
  private var bottom: String { captionBuffer.latestSideText(localSide: true) }
  private var top: String { captionBuffer.latestSideText(localSide: false) }
  @State private var directionUp = true
  @State private var busy = false
  @State private var starting = false
  @State private var error = ""
  @State private var sheet: Sheet?
  // Realtime interpreting switches in place on this page (same page as
  // continuous listening), it no longer presents a separate sheet.
  @State private var mode: InterpretationMode = .continuous
  @State private var photo: PhotosPickerItem?
  @State private var showCamera = false
  @State private var showPhotoPicker = false
  @AppStorage("fontSize") private var fontSize = 23.0
  // This page's own engine choice; restored into the store on entry (see
  // TextTranslationPage.pageEngineID).
  @AppStorage("interpreterPageEngineV1") private var pageEngineID = ""
  enum Sheet: String, Identifiable {
    case settings, compare, live, screenshot, phrases, recovery, ocrRecovery, offline, history
    var id: String { rawValue }
  }
  var local: Language { Language.all.first { $0.id == localID } ?? Language.all[0] }
  var remote: Language { Language.all.first { $0.id == remoteID } ?? Language.all[1] }
  private var favoriteEntry: Entry? {
    guard let last = captionBuffer.captions.last else { return nil }
    return store.history.first { $0.kind == .interpreter && $0.original == last.original && $0.translated == last.translated }
  }
  private var isFavorite: Bool { favoriteEntry?.starred == true }
  private func toggleFavorite() {
    guard let last = captionBuffer.captions.last else { return }
    if let entry = favoriteEntry { store.toggleEntry(entry.id); return }
    store.record(.init(original: last.original, translated: last.translated,
      from: (last.up ? local : remote).name, to: (last.up ? remote : local).name,
      model: appleOffline ? "Apple 离线翻译" : store.current.model, starred: true, kind: .interpreter))
  }
  private func applyPageEngine() {
    guard !locked else { return }
    if pageEngineID == "apple" { if !appleOffline { appleOffline = true }; return }
    guard let id = UUID(uuidString: pageEngineID),
      store.providers.contains(where: { $0.id == id }) else { return }
    if appleOffline { appleOffline = false }
    if store.active != id { store.active = id }
  }
  private func selectMode(_ next: InterpretationMode) {
    guard next != mode else { return }
    // End the current capture before switching so no recording task or
    // paid request survives into the other mode. LiveView stops its own
    // session in onDisappear when leaving realtime.
    if mode == .continuous { stopContinuous(); speech.stopPlayback() }
    if next == .continuous { autoSegment = true; flip = true }
    mode = next
  }
  var body: some View {
    if mode == .realtime {
      LiveView(embedded: true, mode: $mode, onSelectMode: selectMode).environmentObject(store)
    } else {
      continuousBody
    }
  }
  private var continuousBody: some View {
    GeometryReader { geo in
      VStack(spacing: typing ? 5 : 8) {
        // Translation (the other side) on top, original (my side) below.
        // Continuous listening defaults to the 180° face-to-face flip and
        // shows a microphone in each box; realtime shows one microphone,
        // centered in the original box. There is no separate dual-screen
        // mode: the 180° button is that mode.
        ZStack(alignment: .bottom) {
          panel(up: false).rotationEffect(.degrees(flip && editingSide != .remote ? 180 : 0))
          if !typing { mic(up: false, large: false).padding(.bottom, 10) }
        }.frame(maxHeight: editingSide == .local ? 70 : .infinity).layoutPriority(editingSide == .remote ? 1 : 0)
        if !typing {
          // Middle three rows: languages, text-only mode picker, then
          // swap / 180 flip / clear / settings gear.
          LanguageSelectionBar(swapDisabled: locked, swapLabel: "互换双方语言", onSwap: {
              speech.stopPlayback()
              let old = localID
              localID = remoteID
              remoteID = old
              captionBuffer.flipDirections()
            }, left: { languageMenu($localID, excluding: remote.id) },
               right: { languageMenu($remoteID, excluding: local.id) })
          InterpretationModePicker(mode: $mode, onSelect: selectMode)
          HStack(spacing: 8) {
            TranslationActionButton(icon: "arrow.left.arrow.right", label: "互换双方语言", disabled: locked) {
              speech.stopPlayback()
              let old = localID
              localID = remoteID
              remoteID = old
              captionBuffer.flipDirections()
            }
            TranslationActionButton(icon: "arrow.trianglehead.clockwise.rotate.90", label: "180 度翻转对方屏幕") { flip.toggle() }
            TranslationActionButton(icon: "trash", label: "清屏") { clearInterpreterScreen() }
            Menu {
              Button { sheet = .history } label: { Label("历史记录", systemImage: "clock") }
              Button { sheet = .settings } label: { Label("设置", systemImage: "gearshape.fill") }
              Menu {
                Button { pageEngineID = "apple"; appleOffline = true; sheet = .offline } label: {
                  Label("Apple 离线口译", systemImage: appleOffline ? "checkmark.circle.fill" : "iphone")
                }
                Button {
                  if let id = store.activateAppleFoundationModels() {
                    pageEngineID = id.uuidString; appleOffline = false
                  }
                } label: {
                  Label("苹果AI（免费）", systemImage: !appleOffline && store.activeIsAppleFoundationModels ? "checkmark.circle.fill" : "sparkles")
                }
                // Pinned Apple AI entry above replaces its provider row.
                ForEach(store.providers.filter { !$0.isAppleFoundationModels }) { p in
                  Section(p.name) {
                    Button {
                      pageEngineID = p.id.uuidString; store.active = p.id; appleOffline = false
                    } label: {
                      Label(p.model.isEmpty ? "未配置模型" : p.model,
                        systemImage: !appleOffline && store.active == p.id ? "checkmark.circle.fill" : "circle")
                    }.disabled(p.model.isEmpty || p.textModelIssue != nil)
                    ForEach((store.favorites[p.id.uuidString] ?? []).filter { p.mode != .gemini || Provider.geminiTextModelIssue($0) == nil }, id: \.self) { m in
                      Button(m) {
                        var selected = p
                        selected.model = m
                        pageEngineID = p.id.uuidString
                        store.update(selected, activate: true)
                        appleOffline = false
                      }
                    }
                  }
                }
                Button("检查 / 下载 Apple 语言包") { sheet = .offline }
                Button("管理常用模型") { sheet = .settings }
              } label: { Label("选择翻译引擎", systemImage: "cpu") }
              Menu {
                ForEach(SpeechRecognitionTier.allCases) { tier in
                  Button { recognitionTierRaw = tier.rawValue } label: {
                    Label(tier.label, systemImage: recognitionTier == tier ? "checkmark.circle.fill" : "circle")
                  }
                }
                Text(recognitionTier.explanation)
              } label: { Label("识别精度：\(recognitionTier.label)", systemImage: "slider.horizontal.3") }
            } label: {
              Image(systemName: "gearshape.fill").font(.system(size: 27, weight: .medium))
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 16))
                .contentShape(Rectangle())
            }.accessibilityLabel("设置").disabled(locked)
          }.frame(maxWidth: .infinity, alignment: .center).foregroundStyle(Color.indigo)
          if continuous { Text(captureClosing ? "正在完成译文" : "连续听译中 · 待译 \(segments.count) 段").font(.caption2).foregroundStyle(.secondary) }
        }
        ZStack(alignment: .bottom) {
          panel(up: true)
          if !typing { mic(up: true, large: false).padding(.bottom, 10) }
        }.frame(maxHeight: editingSide == .remote ? 70 : .infinity).layoutPriority(editingSide == .local ? 1 : 0)
        if !typing {
          if !interpreterQualityWarning.isEmpty { Text(interpreterQualityWarning).font(.caption2).foregroundStyle(.orange).lineLimit(2) }
          HStack(spacing: 6) {
            Circle().fill(!appleOffline && (store.current.model.isEmpty || store.current.textModelIssue != nil) ? .orange : .green).frame(width: 7, height: 7)
            Text(
              busy
                ? (translationProgress.isEmpty ? "AI 正在翻译…" : translationProgress)
                : (speech.recording
                  ? (continuous ? "正在聆听，停顿后自动分段" : "正在聆听，点击麦克风结束")
                  : (appleOffline ? "Apple 离线口译" : "\(store.current.name) · \(store.current.model.isEmpty ? "请设置模型":store.current.model)"))
            ).lineLimit(1)
            if busy || continuous || pending != nil {
              ProgressView().tint(accent).scaleEffect(0.75)
              Button("取消全部") { cancelFromUser() }.font(.caption.bold())
            }
            Spacer()
          }.font(.caption2).foregroundStyle(Color.secondary)
          if appleOffline { Text("本机语音识别 + Apple 分段离线翻译；请按双方麦克风选定方向，语言包须预先安装。").font(.caption2).foregroundStyle(.secondary) }
          if busy && !streamPreview.isEmpty {
            Text("未确认译文：\(streamPreview)").font(.caption2).foregroundStyle(.secondary).lineLimit(4)
          }
          if !continuous && !recoveryText.isEmpty {
            Button { sheet = .recovery } label: {
              Label("查看未完成的原文", systemImage: "exclamationmark.bubble").font(.caption.bold()).foregroundStyle(Color.primary)
            }.disabled(locked)
          }
          if !continuous && !ocrOriginal.text.isEmpty {
            Button { sheet = .ocrRecovery } label: {
              Label("查看最近截图原文", systemImage: "doc.text.viewfinder").font(.caption)
            }.disabled(locked)
          }
          if !speech.warning.isEmpty && (!continuous || speech.warning != queueWarning) {
            Text(speech.warning).font(.caption2).foregroundStyle(.secondary).lineLimit(3)
          }
          if continuous && !queueWarning.isEmpty {
            Text(queueWarning).font(.caption2).foregroundStyle(Color.primary).lineLimit(3)
          } else if continuous && speech.recording && !speech.text.isEmpty {
            Text("正在识别：\(speech.text)").font(.caption2).foregroundStyle(Color.secondary).lineLimit(1)
          }
        }
      }.padding(.horizontal, geo.size.width > 600 ? 26 : 15).padding(
        .vertical, geo.size.height < 650 ? 2 : 5
      ).frame(maxWidth: 900, maxHeight: .infinity).frame(maxWidth: .infinity, maxHeight: .infinity)
    }.background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
      .background { AppleFeatureTranslationHost(translator: appleTranslator) }
      .onChange(of: interpreterRoute) { _, _ in
        let interrupted = locked
        if !continuous && speech.recording && !speech.text.isEmpty {
          captionBuffer.beginProvisional(original: speech.text, up: directionUp, requestID: nil)
        }
        stopContinuous(); speech.stopPlayback(); draftPreview = nil; draftBaseline = draft
        if interrupted { error = "翻译配置或语言已变化，旧任务已取消；请手动重新提交。" }
      }
      .toolbar(typing ? .hidden : .visible, for: .tabBar)
      .onChange(of: interpreterAutoTranslate) { _, enabled in
        if !enabled && typing && pending != nil { stopContinuous() }
      }
      .onChange(of: visible) { _, available in
        if available { applyPageEngine(); if autoSegment { flip = true } } else { leaveInterpreter() }
      }
      .onDisappear { leaveInterpreter() }
      .sheet(item: $sheet) { s in
        switch s {
        case .phrases:
          PhraseBookView(
            local: local, remote: remote,
            initial: bottom.isEmpty || top.isEmpty
              ? nil
              : SavedPhrase(
                title: "", original: bottom, translated: top, from: local.id, to: remote.id)
          ) { p in
            captionBuffer.appendFinal(original: p.original, translated: p.translated, up: p.from == local.id)
          }.environmentObject(store)
        case .screenshot: ScreenshotView(local: local, remote: remote).environmentObject(store)
        case .live: LiveView().environmentObject(store)
        case .compare:
          CompareView(
            initial: originalForCompare, from: compareUp ? local : remote,
            to: compareUp ? remote : local
          ) { source, result in
            let current = TextTranslationSnapshot(input: compareUp ? bottom : top,
              sourceID: compareUp ? local.id : remote.id, targetID: compareUp ? remote.id : local.id)
            guard visible, scenePhase == .active, !locked, compareLanguages == current else { return false }
            captionBuffer.adoptTranslation(original: source, translated: result, up: compareUp)
            return true
          }.environmentObject(store)
        case .recovery:
          NavigationStack {
            ScrollView { Text(recoveryText).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
              .navigationTitle("未完成原文")
              .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { sheet = nil } }
                ToolbarItemGroup(placement: .primaryAction) {
                  Button("复制") { UIPasteboard.general.string = recoveryText }
                  Button("清除", role: .destructive) { recoveryText = ""; sheet = nil }
                }
              }
          }
        case .ocrRecovery:
          NavigationStack {
            ScrollView { Text(ocrOriginal.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
              .navigationTitle("最近识别原文")
              .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { sheet = nil } }
                ToolbarItemGroup(placement: .primaryAction) {
                  Button("复制") { UIPasteboard.general.string = ocrOriginal.text }
                  Button("清除", role: .destructive) { ocrOriginal.clear(); sheet = nil }
                }
              }
          }
        case .offline: OfflineTranslationView(initial: "", fromID: local.id, toID: remote.id).environmentObject(store)
        case .settings: SettingsView(fontSize: $fontSize).environmentObject(store)
        case .history: HistoryView().environmentObject(store)

        }
      }
      .sheet(isPresented: $showCamera) {
        CameraView { image in
          showCamera = false
          if visible, let image = image { startOCR { image } }
        }
      }
      .photosPicker(isPresented: $showPhotoPicker, selection: $photo, matching: .images)
      .onChange(of: photo) { _, item in
        guard let item = item else { return }
        guard visible else { photo = nil; return }
        startOCR {
          try await ImageOCR.photo(item)
        }
      }
      .onChange(of: sheet) { _, s in if s != nil { speech.stopPlayback() } }
      .onChange(of: speech.text) { _, t in
        if speech.recording && !t.isEmpty && (!continuous || (!busy && pending == nil)) {
          captionBuffer.beginProvisional(original: t, up: directionUp, requestID: nil)
        }
      }
      .onChange(of: speech.error) { _, t in
        if !t.isEmpty {
          if continuous {
            let remaining = continuous ? segments.unfinished.count + (refusedSegment == nil ? 0 : 1) : (busy || pending != nil ? 1 : 0)
            stopContinuous()
            error = t + (remaining > 0 ? "；另有 \(remaining) 段未完成，原文已保留。" : "")
          } else {
            let partial = speech.takeInterruptedText()
            if !partial.isEmpty {
              captionBuffer.beginProvisional(original: partial, up: directionUp, requestID: nil)
            }
            error = t
          }
        }
      }
      .onChange(of: scenePhase) { _, phase in
        if phase == .background {
          preserveDraft()
          let remaining = continuous ? segments.unfinished.count + (refusedSegment == nil ? 0 : 1) : (busy || pending != nil ? 1 : 0)
          stopContinuous()
          if remaining > 0 { error = "切换后台已取消 \(remaining) 段未完成任务，请返回后手动重试。" + (appleOffline ? "" : "服务商可能已计费。") }
          speech.stopPlayback()
          requestID = UUID()
          busy = false
        }
      }
      .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: DispatchQueue.main))
    { note in
      if let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
        AVAudioSession.InterruptionType(rawValue: raw) == .began,
        !speech.recording && (starting || continuous)
      {
        let remaining = continuous ? segments.unfinished.count + (refusedSegment == nil ? 0 : 1) : (busy || pending != nil ? 1 : 0)
        stopContinuous()
        speech.stopPlayback()
        error = "录音被系统或电话中断，请重新点击麦克风" + (remaining > 0 ? "；有 \(remaining) 段翻译未完成。" : "")
      }
    }
      .onAppear {
        applyPageEngine()
        if autoSegment { flip = true }
        if local.id == remote.id {
          remoteID = Language.all.first(where: { $0.id != local.id })?.id ?? "it-IT"
          captionBuffer.clear()
        }
      }
      .alert("提示", isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } })) {
        Button("好", role: .cancel) { error = "" }
      } message: {
        Text(error)
      }
  }
  func circle(_ icon: String, label: String, fallback: String? = nil, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      Image(systemName: UIImage(systemName: icon) != nil ? icon : (fallback ?? icon)).font(.system(size: 23, weight: .medium)).frame(
        width: typing ? 35 : 46, height: typing ? 35 : 46
      ).background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle()).overlay(
        Circle().strokeBorder(Color.secondary.opacity(0.18), lineWidth: 1)
      ).foregroundStyle(Color.primary)
    }.accessibilityLabel(label).disabled(locked || typing)
  }
  func mic(up: Bool, large: Bool) -> some View {
    let active = (speech.recording || continuous) && directionUp == up
    let sends = editingSide == (up ? EditSide.local : EditSide.remote)
    return Button {
      guard visible, scenePhase == .active else { return }
      if sends { sendDraft(up: up); return }
      guard !typing else { return }
      if continuous {
        finishCapture()
        return
      }
      if speech.recording {
        speech.stop()
        return
      }
      guard !locked else { return }
      if !appleOffline, let issue = store.current.textModelIssue { error = issue; return }
      if autoSegment && !recoveryText.isEmpty {
        error = "请先查看并清除上次未完成的原文，再开始新的连续听译。"
        return
      }
      guard interpreterRoute.permits(current: interpreterRoute) else { error = "翻译配置不可用，请检查设置。"; return }
      captureRoute = interpreterRoute
      directionUp = up
      captionBuffer.clearProvisional()
      if autoSegment {
        pending?.cancel()
        pending = nil
        continuous = true
        segmentContext.reset()
        captureClosing = false
        segments.removeAll()
        refusedSegment = nil
        queueWarning = ""
        loopID = UUID()
        let id = loopID
        startContinuous(up: up, id: id)
      } else {
        starting = true
        let id = UUID()
        loopID = id
        let offline = appleOffline || store.current.appleAIUnavailable
        captureTask = Task {
          guard await prepareSpeechRoute(up: up, id: id, offline: offline) else { return }
          await speech.start(locale: (up ? local : remote).id, requireOnDevice: offline, tier: recognitionTier) { text in
            guard loopID == id, (offline == appleOffline || offline), !text.isEmpty else { return }
            starting = false
            captureTask = nil
            guard let route = captureRoute, route.permits(current: interpreterRoute) else {
              captionBuffer.beginProvisional(original: text, up: up, requestID: nil)
              error = "翻译配置已变化，原文已保留，请手动重新提交。"; return
            }
            submitText(text, up: voiceDirection(text, fallback: up), recognizedSpeech: true)
          }
          guard loopID == id, !Task.isCancelled else { return }
          starting = false
          captureTask = nil
        }
      }
    } label: {
      Image(systemName: sends ? "paperplane.fill" : (active ? "stop.fill" : "mic.fill"))
        .font(.system(size: typing ? 23 : 27, weight: .medium))
        .frame(width: typing ? 48 : 62, height: typing ? 48 : 62).foregroundColor(.white)
        .background(active ? Color.red : accent, in: Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.5), lineWidth: 2))
        .rotationEffect(.degrees(!up && flip && !sends ? 180 : 0))
    }.disabled(
      typing ? (!sends || locked || draftComposing || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) :
        (continuous ? (captureClosing || directionUp != up) : (busy || starting || pending != nil || (speech.recording && directionUp != up)))
    )
    .accessibilityLabel(sends ? "发送翻译" : (active ? "结束录音" : "录制\(up ? local.name:remote.name)"))
  }
  func voiceDirection(_ text: String, fallback: Bool) -> Bool {
    InterpreterOfflinePolicy.speechDirection(appleOffline: appleOffline,
      detected: autoSpeechTextDirection ? TextDirection.up(text, local: local, remote: remote, fallback: fallback) : fallback,
      requested: fallback)
  }
  private func prepareSpeechRoute(up: Bool, id: UUID, offline: Bool) async -> Bool {
    do {
      try Task.checkCancellation()
      guard loopID == id, (offline == appleOffline || offline), let route = captureRoute, route.permits(current: interpreterRoute) else { return false }
      if offline { try await appleTranslator.requireInstalled(from: (up ? local : remote).id, to: (up ? remote : local).id) }
      try Task.checkCancellation()
      guard loopID == id, route.permits(current: interpreterRoute) else { return false }
      guard InterpreterOfflinePolicy.permits(capturedOffline: offline, currentOffline: appleOffline || store.current.appleAIUnavailable,
        active: visible && scenePhase == .active) else { stopContinuous(); return false }
      return true
    } catch {
      if loopID == id && !Task.isCancelled { stopContinuous(); self.error = error.localizedDescription }
      return false
    }
  }
  // Capture and translation run in separate tasks. Only one translation request is active at a time.
  func startContinuous(up: Bool, id: UUID) {
    guard continuous, !captureClosing, loopID == id else { return }
    starting = true
    let offline = appleOffline || store.current.appleAIUnavailable
    captureTask = Task {
      guard await prepareSpeechRoute(up: up, id: id, offline: offline) else { return }
      await speech.start(
        locale: (up ? local : remote).id, autoSegment: true, silence: SafeNumericPreference.bounded(segmentSilence, in: 1...3, fallback: 1.5), requireOnDevice: offline, tier: recognitionTier
      ) { text in
        guard continuous, loopID == id, (offline == appleOffline || offline) else { return }
        if !speech.warning.isEmpty { queueWarning = speech.warning }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          if !captureClosing { queueWarning = "暂未识别到新语音，已停止录音。" }
          captureClosing = true
        } else if !segments.enqueue(.init(text: text, up: voiceDirection(text, fallback: up), committedAt: ProcessInfo.processInfo.systemUptime)) {
          // Preserve existing queued speech; explicitly tell the user that the newest segment was refused.
          captureClosing = true
          refusedSegment = .init(text: text, up: voiceDirection(text, fallback: up))
          queueWarning = "待译队列已满，最后一段未提交；原文将在结束后保留供复制。"
        }
        // The controller rotates recognition requests without restarting capture.
        if !speech.recording { captureClosing = true }
        else if captureClosing { speech.stop() }
        drainSegments(id: id)
        finishContinuousIfIdle(id: id)
      }
      guard loopID == id, !Task.isCancelled else { return }
      starting = false
      if !speech.recording && !captureClosing {
        let message = speech.error.isEmpty ? "无法重新启动语音识别" : speech.error
        let remaining = continuous ? segments.unfinished.count + (refusedSegment == nil ? 0 : 1) : (busy || pending != nil ? 1 : 0)
        stopContinuous()
        error = message + (remaining > 0 ? "；另有 \(remaining) 段未完成。" : "")
      }
    }
  }
  func drainSegments(id: UUID) {
    guard continuous, loopID == id, !busy, pending == nil else { return }
    guard let route = captureRoute, route.permits(current: interpreterRoute) else {
      stopContinuous(); error = "翻译配置已变化，未完成原文已保留。"; return
    }
    guard let segment = segments.beginNext() else { return }
    pending = Task {
      let succeeded = await translate(segment.text, up: segment.up, loop: id, expectedRoute: route, committedAt: segment.committedAt)
      guard continuous, loopID == id, !Task.isCancelled else { return }
      pending = nil
      if !succeeded {
        let remaining = segments.count
        let message = error.isEmpty ? "该段翻译未完成" : error
        stopContinuous()
        error = message + (remaining > 0 ? "；另有 \(remaining) 段未提交，原文已保留。" : "")
        return
      }
      segments.completeCurrent()
      drainSegments(id: id)
      finishContinuousIfIdle(id: id)
    }
  }
  // User's stop button ends capture but allows the final segment and queued translations to finish.
  func finishCapture() {
    guard continuous, !captureClosing else { return }
    captureClosing = true
    if speech.recording { speech.stop() }
    else {
      captureTask?.cancel()
      speech.cancel()
      starting = false
    }
    finishContinuousIfIdle(id: loopID)
  }
  func finishContinuousIfIdle(id: UUID) {
    guard continuous, loopID == id, captureClosing, !speech.recording, !starting,
      !busy, pending == nil, segments.isEmpty else { return }
    let warning = queueWarning
    stopContinuous()
    if !warning.isEmpty { error = warning }
  }
  func cancelFromUser() {
    let remaining = continuous ? segments.unfinished.count + (refusedSegment == nil ? 0 : 1) : (busy || pending != nil ? 1 : 0)
    stopContinuous()
    if remaining > 0 { error = "已取消 \(remaining) 段未完成翻译。" + (appleOffline ? "" : "已提交请求可能产生费用。") }
  }
  private func leaveInterpreter() {
    // Preserve the last visible single-utterance draft when navigation interrupts capture.
    if !continuous && speech.recording {
      let partial = speech.text.trimmingCharacters(in: .whitespacesAndNewlines)
      if !partial.isEmpty {
        captionBuffer.beginProvisional(original: partial, up: directionUp, requestID: nil)
      }
    }
    preserveDraft(); stopContinuous(); speech.stopPlayback()
  }
  func stopContinuous() {
    if continuous {
      var unfinished = segments.unfinished
      if let refusedSegment { unfinished.append(refusedSegment) }
      let interrupted = speech.takeInterruptedText()
      let partial = interrupted.isEmpty && speech.recording ? speech.text.trimmingCharacters(in: .whitespacesAndNewlines) : interrupted
      if !partial.isEmpty {
        unfinished.append(.init(text: "[未确认转写，请核对] " + partial, up: directionUp))
      }
      if !unfinished.isEmpty {
        let capturedLocal = Language.all.first { $0.id == captureRoute?.localID } ?? local
        let capturedRemote = Language.all.first { $0.id == captureRoute?.remoteID } ?? remote
        recoveryText = unfinished.map { segment in
          "[\(segment.up ? capturedLocal.name : capturedRemote.name) → \(segment.up ? capturedRemote.name : capturedLocal.name)]\n\(segment.text)"
        }.joined(separator: "\n\n")
      }
    }
    refusedSegment = nil
    segmentContext.reset()
    captureRoute = nil
    requestID = UUID()
    translationProgress = ""; streamPreview = ""
    busy = false
    continuous = false
    captureClosing = false
    loopID = UUID()
    captureTask?.cancel()
    captureTask = nil
    pending?.cancel()
    appleTranslator.cancel()
    pending = nil
    segments.removeAll()
    queueWarning = ""
    photo = nil
    starting = false
    speech.cancel()
  }
  func languageMenu(_ selection: Binding<String>, excluding: String) -> some View {
    Menu {
      ForEach(Language.all.filter { $0.id != excluding }) { lang in
        Button(lang.name) {
          if selection.wrappedValue != lang.id {
            speech.stopPlayback()
            selection.wrappedValue = lang.id
            captionBuffer.clear()
          }
        }
      }
    } label: {
      HStack {
        Spacer(minLength: 0)
        Text(Language.all.first { $0.id == selection.wrappedValue }?.name ?? "语言").font(
          .subheadline.bold()
        ).lineLimit(1)
        Spacer(minLength: 0)
        Image(systemName: "chevron.down").font(.caption.bold())
      }.padding(.horizontal, 12).padding(.vertical, 12).foregroundStyle(Color.primary).background(
        Color(uiColor: .secondarySystemGroupedBackground), in: Capsule()
      )
    }.disabled(locked || typing)
  }
  private func clearInterpreterScreen() {
    speech.clearWarning()
    stopContinuous()
    speech.stopPlayback()
    editingSide = nil; draft = ""; draftBaseline = ""; draftWarning = ""; draftComposing = false; draftPreview = nil
    store.interpreterDrafts.removeValue(forKey: draftKey(.local))
    store.interpreterDrafts.removeValue(forKey: draftKey(.remote))
    captionBuffer.clear(); interpreterQualityWarning = ""
  }
  private func draftSnapshot(up: Bool) -> TextTranslationSnapshot {
    .init(input: draft, sourceID: (up ? local : remote).id, targetID: (up ? remote : local).id)
  }
  func beginEditing(up: Bool) {
    guard visible, scenePhase == .active, !locked, !typing else { return }
    speech.stopPlayback()
    let side: EditSide = up ? .local : .remote
    draft = store.interpreterDrafts[draftKey(side)] ?? (up ? bottom : top)
    draftBaseline = draft
    draftWarning = ""; draftComposing = false; draftPreview = nil
    editingSide = side
  }
  func preserveDraft() {
    if let side = editingSide {
      store.interpreterDrafts[draftKey(side)] = draft
      let up = side == .local
      if draftPreview == draftSnapshot(up: up), captionBuffer.provisional?.original == draft,
        let translated = captionBuffer.provisional?.translated, !translated.isEmpty {
        captionBuffer.appendFinal(original: draft, translated: translated, up: up)
      }
      if pending != nil { stopContinuous() }
    }
    editingSide = nil; draftWarning = ""; draftComposing = false; draftPreview = nil
  }
  private func changeDraft(_ text: String, composing: Bool, up: Bool) {
    guard editingSide == (up ? .local : .remote), text != draft || composing != draftComposing else { return }
    if pending != nil { stopContinuous() }
    if text != draft {
      draftPreview = nil; draftBaseline = ""
      captionBuffer.beginProvisional(original: text, up: up, requestID: nil)
      interpreterQualityWarning = ""
    }
    draft = text; draftComposing = composing
    draftWarning = !composing && TextDirection.likelyMismatch(text, expected: draftSnapshot(up: up).sourceID)
      ? "文字语言可能不符，已暂停自动翻译；可手动发送。" : ""
  }
  private func autoKey(up: Bool) -> DraftAutoKey {
    .init(snapshot: draftSnapshot(up: up), enabled: interpreterAutoTranslate,
      active: visible && scenePhase == .active && sheet == nil && interpreterRoute.configurationAvailable,
      composing: draftComposing, route: interpreterRoute)
  }
  func sendDraft(up: Bool, automatic: Bool = false) {
    guard visible, scenePhase == .active, !locked, !draftComposing, editingSide == (up ? .local : .remote) else { return }
    let captured = draftSnapshot(up: up)
    guard captured.hasText else { return }
    let route = interpreterRoute
    guard route.permits(current: interpreterRoute) else { error = "翻译配置不可用，请检查设置。"; return }
    if automatic {
      guard InterpreterDraftPolicy.shouldSubmit(captured, current: draftSnapshot(up: up), baseline: draftBaseline,
        enabled: interpreterAutoTranslate, active: visible && scenePhase == .active && sheet == nil, busy: locked,
        composing: draftComposing, mismatch: !draftWarning.isEmpty) else { return }
      // Claim the automatic attempt before dispatch, including cancellation/failure.
      // Only a changed draft or an explicit manual send may submit it again.
      draftBaseline = captured.input
      let id = UUID(); requestID = id
      pending = Task { @MainActor in
        defer { if requestID == id { pending = nil } }
        if await translate(captured.input, up: up, operationID: id, editorSnapshot: captured, expectedRoute: route),
          requestID == id, route.permits(current: interpreterRoute), draftSnapshot(up: up) == captured {
          draftPreview = captured; draftPreviewRoute = route; draftBaseline = captured.input
        }
      }
      return
    }
    let alreadyTranslated = draftPreview == captured && draftPreviewRoute == route &&
      (appleOffline || KeyStore.matchesFingerprint(draftPreviewCredential, provider: store.current))
    if let side = editingSide { store.interpreterDrafts.removeValue(forKey: draftKey(side)) }
    editingSide = nil; draft = ""; draftWarning = ""; draftComposing = false; draftPreview = nil
    if !alreadyTranslated {
      // Preserve the submitted original even if the request is cancelled before its task starts.
      captionBuffer.beginProvisional(original: captured.input, up: up, requestID: nil)
      submitText(captured.input, up: up)
    } else if let translated = captionBuffer.provisional?.translated, !translated.isEmpty {
      captionBuffer.appendFinal(original: captured.input, translated: translated, up: up)
      if store.autoSpeak { speech.speak(translated, locale: (up ? remote : local).id) }
    } else {
      captionBuffer.beginProvisional(original: captured.input, up: up, requestID: nil)
      submitText(captured.input, up: up)
    }
  }
  // Throttled auto-scroll, mirroring the live caption panels.
  func scrollCaption(_ proxy: ScrollViewProxy, side: Bool, force: Bool = false) {
    let now = ProcessInfo.processInfo.systemUptime
    if force || now - (lastCaptionScroll[side] ?? -.infinity) >= 0.15 {
      lastCaptionScroll[side] = now
      pendingCaptionScroll.removeValue(forKey: side)
      withAnimation(.easeOut(duration: 0.2)) {
        proxy.scrollTo(side ? "captionEndLocal" : "captionEndRemote", anchor: .bottom)
      }
    } else if pendingCaptionScroll[side] == nil {
      pendingCaptionScroll[side] = UUID()
    }
  }
  @ViewBuilder func provisionalRow(_ provisional: InterpreterProvisionalCaption, up: Bool, font: Font) -> some View {
    let text = provisional.sideText(localSide: up)
    if provisional.up == up {
      if !text.isEmpty {
        VStack(alignment: .leading, spacing: 2) {
          Text(speech.recording ? "正在识别 · 未确认" : (busy ? "正在翻译" : "未确认原文")).font(.caption2).foregroundStyle(.secondary)
          Text(text).font(font).foregroundStyle(Color.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    } else if !text.isEmpty {
      VStack(alignment: .leading, spacing: 2) {
        Text("未确认译文").font(.caption2).foregroundStyle(.secondary)
        Text(text).font(font).foregroundStyle(Color.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    } else if busy {
      Text("正在翻译…").font(.caption2).foregroundStyle(.secondary)
    }
  }
  func panel(up: Bool) -> some View {
    let side: EditSide = up ? .local : .remote
    let editing = editingSide == side
    let latest = captionBuffer.latestSideText(localSide: up)
    let accumulated = captionBuffer.sideText(localSide: up)
    let captionFont = Font.system(size: SafeNumericPreference.font(fontSize), weight: .medium)
    return VStack(spacing: 5) {
      if editing {
        // Swipe down on this header cancels editing (the draft is kept);
        // there is no separate close button.
        VStack(spacing: 4) {
          Capsule().fill(Color.secondary.opacity(0.4)).frame(width: 40, height: 5)
          HStack {
            Text(up ? local.name : remote.name).font(.caption.bold()).foregroundStyle(.secondary)
            Spacer()
            Text("下滑取消").font(.caption2).foregroundStyle(.secondary)
          }
        }.contentShape(Rectangle())
          .gesture(DragGesture(minimumDistance: 20).onEnded { value in
            if value.translation.height > 50,
               abs(value.translation.height) > abs(value.translation.width) {
              preserveDraft()
            }
          })
      } else {
        HStack {
          Text(up ? local.name : remote.name).font(.caption.bold()).foregroundStyle(.secondary)
          Spacer()
        }
      }
      if editing {
        InterpreterInput(value: draft, fontSize: 17, label: "输入\(up ? local.name : remote.name)",
          onSubmit: { sendDraft(up: up) }) { text, composing in
          changeDraft(text, composing: composing, up: up)
        }.frame(maxHeight: .infinity)
          .modifier(InterpreterAutoSubmit(key: autoKey(up: up)) { key in
            guard key == autoKey(up: up) else { return }
            sendDraft(up: up, automatic: true)
          })
        if busy { ProgressView("正在翻译…").font(.caption2) }
        else if draftPreview == draftSnapshot(up: up),
                let translated = captionBuffer.provisional?.translated, !translated.isEmpty {
          Text(translated).font(.subheadline).foregroundStyle(Color.indigo)
            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
        }
        Toggle("同传自动翻译", isOn: $interpreterAutoTranslate).font(.caption2)
        if interpreterAutoTranslate { Text(appleOffline ? "停顿后自动离线翻译。发送可结束输入。" : "停顿后自动翻译，可能产生 API 费用。发送可结束输入。").font(.caption2).foregroundStyle(.secondary) }
        if !draftWarning.isEmpty { Text(draftWarning).font(.caption2).foregroundStyle(.orange) }
        HStack(spacing: 12) {
          Button { preserveDraft() } label: {
            Text("取消").font(.headline)
              .frame(maxWidth: .infinity, minHeight: 52)
              .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 16))
              .contentShape(Rectangle())
          }.buttonStyle(.plain).foregroundStyle(Color.primary).accessibilityLabel("取消输入")
          Button { sendDraft(up: up) } label: {
            Label("发送", systemImage: "paperplane.fill").font(.headline)
              .frame(maxWidth: .infinity, minHeight: 52)
              .background(Color.indigo, in: RoundedRectangle(cornerRadius: 16))
              .contentShape(Rectangle())
          }.buttonStyle(.plain).foregroundStyle(Color.white).accessibilityLabel("发送翻译")
            .disabled(locked || draftComposing || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(locked || draftComposing || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
        }
      } else if captionBuffer.captions.isEmpty && latest.isEmpty && !busy {
        Button { beginEditing(up: up) } label: {
          Text(typing ? "" : "点击输入，或用下方麦克风说话").font(.subheadline)
            .foregroundStyle(Color.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(locked || typing)
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            VStack(alignment: .leading, spacing: 10) {
              ForEach(captionBuffer.captions) { caption in
                Text(caption.sideText(localSide: up)).font(captionFont).foregroundStyle(Color.primary)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .onTapGesture { beginEditing(up: up) }
              }
              if let provisional = captionBuffer.provisional {
                provisionalRow(provisional, up: up, font: captionFont)
              }
              Color.clear.frame(height: 1).id(up ? "captionEndLocal" : "captionEndRemote")
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4).padding(.bottom, 30)
          }
          .onChange(of: captionBuffer.captions.count) { _, _ in scrollCaption(proxy, side: up, force: true) }
          .onChange(of: captionBuffer.provisional?.original) { _, _ in scrollCaption(proxy, side: up) }
          .onChange(of: captionBuffer.provisional?.translated) { _, _ in scrollCaption(proxy, side: up) }
          .task(id: pendingCaptionScroll[up]) {
            guard let token = pendingCaptionScroll[up] else { return }
            do { try await Task.sleep(nanoseconds: 150_000_000) } catch { return }
            guard !Task.isCancelled, pendingCaptionScroll[up] == token else { return }
            scrollCaption(proxy, side: up, force: true)
          }
          .onDisappear {
            pendingCaptionScroll.removeValue(forKey: up)
            lastCaptionScroll.removeValue(forKey: up)
          }
        }.frame(maxHeight: .infinity)
      }
      if !typing {
        HStack(spacing: 2) {
          Button { beginEditing(up: up) } label: {
            Image(systemName: "keyboard").font(.system(size: 15)).frame(width: 28, height: 32).contentShape(Rectangle())
          }.accessibilityLabel("键盘输入").disabled(locked)
          Button { speech.speak(latest, locale: (up ? local : remote).id) } label: {
            Image(systemName: "speaker.wave.2").font(.system(size: 15)).frame(width: 28, height: 32).contentShape(Rectangle())
          }.accessibilityLabel("朗读最新一句").disabled(locked || latest.isEmpty)
          Button { UIPasteboard.general.string = accumulated } label: {
            Image(systemName: "doc.on.doc").font(.system(size: 15)).frame(width: 28, height: 32).contentShape(Rectangle())
          }.accessibilityLabel("复制本侧字幕").disabled(accumulated.isEmpty)
          Button { toggleFavorite() } label: {
            Image(systemName: isFavorite ? "star.fill" : "star")
              .font(.system(size: 15)).frame(width: 28, height: 32).contentShape(Rectangle())
              .foregroundStyle(isFavorite ? Color.orange : accent)
          }.accessibilityLabel(isFavorite ? "取消收藏" : "收藏").disabled(captionBuffer.captions.isEmpty || locked)
          Spacer()
        }.foregroundStyle(accent).buttonStyle(.borderless)
      }
    }.padding(typing ? 8 : 13)
      .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
  }
  func submitText(_ text: String, up: Bool, recognizedSpeech: Bool = false) {
    guard visible, scenePhase != .background, !locked, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    let route = interpreterRoute
    guard route.permits(current: interpreterRoute) else { error = "翻译配置不可用，请检查设置。"; return }
    let id = UUID()
    requestID = id
    pending = Task {
      defer { if requestID == id { pending = nil } }
      _ = await translate(text, up: up, operationID: id, recognizedSpeech: recognizedSpeech, expectedRoute: route)
    }
  }
  @discardableResult
  func translate(_ text: String, up: Bool, loop: UUID? = nil, operationID: UUID? = nil, recognizedSpeech: Bool = false, editorSnapshot: TextTranslationSnapshot? = nil, expectedRoute: InterpreterRequestRoute? = nil, committedAt: TimeInterval? = nil) async -> Bool {
    guard visible, scenePhase != .background, !busy, !Task.isCancelled, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return false }
    let route = expectedRoute ?? interpreterRoute
    guard route.permits(current: interpreterRoute) else { return false }
    let from = up ? local : remote
    let to = up ? remote : local
    let p = store.current
    // Apple AI model not ready: automatically downgrade to Apple offline.
    let offline = appleOffline || p.appleAIUnavailable
    let id = operationID ?? UUID()
    if operationID != nil && requestID != id { return false }
    requestID = id
    busy = true
    translationProgress = ""; streamPreview = ""
    interpreterQualityWarning = ""
    defer {
      if requestID == id {
        busy = false
        translationProgress = ""; streamPreview = ""
      }
    }
    captionBuffer.beginProvisional(original: text, up: up, requestID: id)
    do {
      let speechHint = recognizedSpeech || loop != nil ? "Source may contain speech recognition errors. Preserve uncertain words and never invent missing information." : ""
      let style = route.cloudSettings?.style ?? "natural"
      let register = style == "formal" ? "Use respectful address when faithful (Italian Lei, Chinese 您)." : (style == "spoken" ? "Prefer natural spoken language without changing register or facts." : "Preserve the source register, including formal and informal address.")
      let preferences = [speechHint, register, route.cloudSettings?.prompt ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
      // At most two complete adjacent pairs, scoped to this listening session,
      // route, direction and capture time. Never reuse independently clipped text.
      let context = loop != nil && !offline
        ? segmentContext.begin(route: route, source: text, reverse: !up, committedAt: committedAt) : nil
      let update: (@MainActor @Sendable (String) -> Void)?
      if streamTranslation && !offline { update = { @MainActor value in
        guard visible, scenePhase != .background, requestID == id, (offline == appleOffline || offline), !Task.isCancelled, loop == nil || loop == loopID,
          route.permits(current: interpreterRoute),
          editorSnapshot == nil || (editingSide == (up ? .local : .remote) && !draftComposing && editorSnapshot == draftSnapshot(up: up)) else { return }
        let preview = String(value.suffix(4000))
        if streamPreview != preview { streamPreview = preview }
        captionBuffer.setProvisionalTranslated(preview, requestID: id)
      } } else { update = nil }
      let result: String
      let key = (offline || p.isAppleFoundationModels) ? "" : try KeyStore.requireAvailableKey(p)
      if offline {
        if let issue = AppleTextRoutePolicy.issue(text: text, from: from.id, to: to.id) { throw AppError(message: issue) }
        result = try await appleTranslator.translate(text, from: from.id, to: to.id)
      } else {
        result = try await TranslationAPI(provider: p, key: key).translate(
        text, from: from.english, to: to.english,
        custom: preferences, contextSource: context?.source ?? "", contextTranslation: context?.target ?? "",
        preferenceSnapshot: route.cloudSettings?.preferences,
        earlierContext: context?.earlier, spokenSegment: context != nil, authorizePart: {
          visible && scenePhase != .background && requestID == id && route.permits(current: interpreterRoute) && !Task.isCancelled && (p.isAppleFoundationModels || KeyStore.matches(key, provider: p)) &&
            (loop == nil || loop == loopID) && (editorSnapshot == nil || (editingSide == (up ? .local : .remote) && !draftComposing && editorSnapshot == draftSnapshot(up: up)))
        }, progress: { part, total in
          if visible, scenePhase != .background, requestID == id, (offline == appleOffline || offline), route.permits(current: interpreterRoute), !Task.isCancelled { translationProgress = "正在翻译第 \(part)/\(total) 段" }
        }, preview: update)
      }
      guard InterpreterOfflinePolicy.permits(capturedOffline: offline, currentOffline: appleOffline || store.current.appleAIUnavailable, active: visible && scenePhase != .background), !Task.isCancelled, requestID == id, loop == nil || loop == loopID,
        route.permits(current: interpreterRoute),
        editorSnapshot == nil || (editingSide == (up ? .local : .remote) && !draftComposing && editorSnapshot == draftSnapshot(up: up)) else { return false }
      guard offline || p.isAppleFoundationModels || KeyStore.matches(key, provider: p) else { throw AppError(message: "密钥已变化或无法读取，旧译文未采用。") }
      if editorSnapshot != nil { draftPreviewCredential = offline ? nil : KeyStore.fingerprint(key) }
      if editorSnapshot != nil {
        captionBuffer.setProvisionalTranslated(result, requestID: id)
      } else {
        captionBuffer.appendFinal(original: text, translated: result, up: up)
      }
      interpreterQualityWarning = TranslationReview.warning(source: text, translation: result, target: to)
      if let context {
        segmentContext.record(work: context.work, target: result, warning: interpreterQualityWarning)
      }
      store.record(
        .init(original: text, translated: result, from: from.name, to: to.name, model: offline ? "Apple 离线翻译" : p.model, kind: .interpreter))
      // Avoid feeding synthesized speech back into the microphone between automatic segments.
      if loop == nil && editorSnapshot == nil && store.autoSpeak { speech.speak(result, locale: to.id) }
      return true
    } catch {
      if visible, scenePhase != .background, !Task.isCancelled, requestID == id, loop == nil || loop == loopID, route.permits(current: interpreterRoute) {
        self.error = error.localizedDescription
      }
      return false
    }
  }
  func startOCR(_ load: @escaping @MainActor () async throws -> UIImage) {
    guard visible, scenePhase == .active, !locked else {
      photo = nil
      return
    }
    let route = interpreterRoute
    guard route.permits(current: interpreterRoute) else { photo = nil; error = "翻译配置不可用，请检查设置。"; return }
    pending?.cancel()
    speech.stopPlayback()
    let id = UUID()
    requestID = id
    busy = true
    pending = Task {
      defer {
        if requestID == id {
          busy = false
          photo = nil
          pending = nil
        }
      }
      do {
        let image = try await load()
        try Task.checkCancellation()
        guard requestID == id else { return }
        let text = try await ImageOCR.read(image, languages: [remote.id, local.id])
        try Task.checkCancellation()
        guard requestID == id else { return }
        guard ocrOriginal.record(text) else { throw AppError(message: "没有识别到文字；保留上次原文") }
        photo = nil
        busy = false
        guard route.permits(current: interpreterRoute) else { error = "翻译配置已变化，识别原文已保留。"; return }
        _ = await translate(
          text,
          up: autoTextDirection
            ? TextDirection.up(text, local: local, remote: remote, fallback: false) : false,
          operationID: id, expectedRoute: route)
      } catch { if requestID == id, !Task.isCancelled { self.error = error.localizedDescription } }
    }
  }
}
struct TextInputView: View {
  @Environment(\.dismiss) var dismiss
  @State var text: String
  let title: String
  let done: (String) -> Void
  init(initial: String, title: String, done: @escaping (String) -> Void) {
    _text = State(initialValue: initial)
    self.title = title
    self.done = done
  }
  var body: some View {
    NavigationStack {
      VStack(alignment: .leading) {
        TextEditor(text: $text).padding()
        if text.utf8.count > 4000 {
          Text("长文将分段调用 API，各段可能单独计费；取消或失败不保证退款。").font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal)
        }
      }.navigationTitle(title).navigationBarTitleDisplayMode(
        .inline
      ).toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("翻译") {
            let t = text
            dismiss()
            done(t)
          }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
  }
}
@MainActor struct HistoryView: View {
  var embedded = false
  init(embedded: Bool = false) { self.embedded = embedded }
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) var dismiss
  @State private var confirm = false
  @State private var search = ""
  @State private var onlyStarred = false
  @State private var kindFilter: HistoryKind?
  @AppStorage("historyDedupDisplayV111") private var dedupDisplay = false
  @State private var selecting = false
  @State private var selected = Set<UUID>()
  @State private var pendingDeletion = Set<UUID>()
  @State private var confirmSelected = false
  var visible: [Entry] {
    let filtered = HistoryTools.filtered(store.history, query: search, starred: onlyStarred,
      kinds: kindFilter.map { [$0] } ?? [])
    return dedupDisplay ? HistoryTools.deduplicatedForDisplay(filtered) : filtered
  }
  func exportText(_ entries: [Entry]) -> String {
    entries.map { e in
      var text = "[\(e.date.formatted(date:.abbreviated,time:.shortened))] \(e.kind.label) · \(e.from) → \(e.to) · \(e.model)\n\(e.original)\n\(e.translated)"
      if let cues = e.cues, !cues.isEmpty {
        text += "\n" + cues.map { cue in
          "[\(Self.timestamp(cue.startMS)) --> \(Self.timestamp(cue.endMS))] \(cue.original)\n\(cue.translated)"
        }.joined(separator: "\n")
      }
      return text
    }.joined(separator: "\n\n——\n\n")
  }
  static func timestamp(_ milliseconds: Int) -> String {
    let totalSeconds = milliseconds / 1000
    return String(format: "%02d:%02d:%02d.%03d", totalSeconds / 3600, totalSeconds / 60 % 60, totalSeconds % 60, milliseconds % 1000)
  }
  var body: some View {
    NavigationStack {
      List {
        Section {
          Picker("记录类型", selection: $onlyStarred) {
            Text("全部记录").tag(false)
            Text("我的收藏").tag(true)
          }.pickerStyle(.segmented)
          HStack {
            Menu {
              Button("全部类型") { kindFilter = nil }
              ForEach(HistoryKind.allCases, id: \.self) { kind in
                Button(kind.label) { kindFilter = kind }
              }
            } label: {
              Label("类型：\(kindFilter?.label ?? "全部")", systemImage: "line.3.horizontal.decrease.circle")
            }
            Spacer()
            Toggle("过滤重复记录", isOn: $dedupDisplay).fixedSize()
          }.font(.caption)
          if store.pendingHistoryWrites > 0 { ProgressView("正在保存历史…") }
          if store.livePendingCorrupt {
            Text("待写历史文件损坏，新的同传记录暂不能落盘。原文件未覆盖。").foregroundStyle(.red).font(.caption)
            Button("隔离损坏的待写文件并恢复保存") { Task { _ = await store.archiveDamagedLivePending() } }
              .font(.caption)
          } else if store.livePendingCount > 0 || store.livePendingQuarantineCount > 0 {
            Text("有 \(store.livePendingCount) 条同传记录待保存\(store.livePendingVolatileCount > 0 ? "（其中 \(store.livePendingVolatileCount) 条尚未落盘）" : "")\(store.livePendingQuarantineCount > 0 ? "，\(store.livePendingQuarantineCount) 条已隔离" : "")。")
              .font(.caption).foregroundStyle(.orange)
            Button("重试保存待写记录") { Task { await store.retryLivePending() } }.font(.caption)
            if store.livePendingQuarantineCount > 0 {
              ShareLink(item: exportText(store.livePendingQuarantineEntries)) {
                Label("导出隔离记录", systemImage: "square.and.arrow.up")
              }.font(.caption)
            }
          }
          if !store.storageError.isEmpty {
            Text(store.storageError).foregroundStyle(.red).font(.caption)
          } else if !store.historyFailureMessage.isEmpty {
            Text("本次运行中曾有历史保存失败：" + store.historyFailureMessage).foregroundStyle(.orange).font(.caption)
          }
          if selecting {
            HStack {
              Button("全选当前结果") { selected.formUnion(visible.map(\.id)) }.buttonStyle(.borderless)
              Spacer()
              Button("取消全选") { selected.removeAll() }.buttonStyle(.borderless)
            }
            Text("已选择 \(selected.count) 条（含其他筛选结果）").font(.caption)
            Button("删除所选 \(selected.count) 条", role: .destructive) {
              pendingDeletion = selected.intersection(Set(store.history.map(\.id)))
              confirmSelected = !pendingDeletion.isEmpty
            }.disabled(selected.isEmpty)
          }
          Text("显示 \(visible.count) 条 · 总计 \(store.history.count) 条").font(.caption)
            .foregroundColor(.secondary)
          Text("普通历史最多500条，新增收藏最多500条，文件最多16 MiB；旧收藏不会自动删除。达到容量上限时请先导出或清理。取消收藏后按普通历史上限保留。").font(.caption)
            .foregroundColor(.secondary)
        }
        if visible.isEmpty { Text("没有符合条件的翻译记录").foregroundColor(.secondary) }
        ForEach(visible) { e in
          VStack(alignment: .leading, spacing: 8) {
            HStack {
              if selecting {
                Button {
                  if selected.contains(e.id) { selected.remove(e.id) } else { selected.insert(e.id) }
                } label: { Image(systemName: selected.contains(e.id) ? "checkmark.circle.fill" : "circle").frame(minWidth: 44, minHeight: 44) }
                .buttonStyle(.borderless).accessibilityLabel(selected.contains(e.id) ? "取消选择" : "选择记录")
              }
              Text("\(e.kind.label) · \(e.from) → \(e.to) · \(e.model)").font(.caption).foregroundColor(.secondary)
              Spacer()
              Button {
                store.toggleEntry(e.id)
              } label: {
                Image(systemName: e.starred == true ? "star.fill" : "star").foregroundColor(.orange)
              }.buttonStyle(.borderless).accessibilityLabel(e.starred == true ? "取消收藏" : "收藏")
            }
            Text(e.original).textSelection(.enabled)
            Text(e.translated).foregroundColor(.blue).textSelection(.enabled)
            HStack {
              Text(e.date.formatted(date: .abbreviated, time: .shortened)).font(.caption2)
              Spacer()
              Button("复制译文") { UIPasteboard.general.string = e.translated }.buttonStyle(.borderless)
              ShareLink(item: exportText([e])) { Image(systemName: "square.and.arrow.up") }
                .buttonStyle(.borderless).accessibilityLabel("分享记录")
            }
          }.padding(.vertical, 5).deleteDisabled(selecting)
        }.onDelete { offsets in
          guard !selecting else { return }
          let snapshot = visible
          let ids = Set(offsets.compactMap { snapshot.indices.contains($0) ? snapshot[$0].id : nil })
          Task { _ = await store.removeEntries(ids) }
        }
      }.searchable(text: $search, prompt: "搜索原文、译文、模型或语言")
        .navigationTitle("翻译历史")
        .onChange(of: store.history.map(\.id)) { _, ids in selected.formIntersection(Set(ids)) }
        .toolbar {
          ToolbarItem(placement: .primaryAction) {
            Button(selecting ? "退出选择" : "选择") {
              selecting.toggle(); selected.removeAll()
            }.disabled(store.history.isEmpty && !selecting)
          }
          ToolbarItem(placement: .cancellationAction) { if !embedded { Button("完成") { dismiss() } } }
          ToolbarItem(placement: .primaryAction) {
            Menu {
              ShareLink(item: exportText(visible)) {
                Label("导出当前结果", systemImage: "square.and.arrow.up")
              }.disabled(visible.isEmpty)
              Button("清空当前历史", role: .destructive) { confirm = true }.disabled(store.history.isEmpty || selecting)
            } label: {
              Image(systemName: "ellipsis.circle")
            }
          }
        }.confirmationDialog("清空翻译历史？隔离文件请在设置中另行管理。", isPresented: $confirm) {
          Button("只删除普通记录（保留收藏）", role: .destructive) { Task { _ = await store.clearHistory(scope: .ordinaryOnly) } }
          Button("删除全部（包括收藏）", role: .destructive) { Task { _ = await store.clearHistory(scope: .all) } }
          Button("取消", role: .cancel) {}
        }.confirmationDialog("删除选中的 \(pendingDeletion.count) 条历史（包括选中的收藏）？", isPresented: $confirmSelected, titleVisibility: .visible) {
          Button("删除所选", role: .destructive) {
            let ids = pendingDeletion; pendingDeletion.removeAll()
            Task {
              if await store.removeEntries(ids) { selected.subtract(ids); if selected.isEmpty { selecting = false } }
            }
          }
          Button("取消", role: .cancel) { pendingDeletion.removeAll() }
        }
    }
  }
}
// Permission is checked before constructing a UIKit camera. The fallback uses
// the same bounded PhotosPicker import rather than a full-resolution UIImage.
@MainActor struct CameraView: View {
  @Environment(\.scenePhase) private var phase
  @Environment(\.openURL) private var openURL
  @State private var status: AVAuthorizationStatus = .notDetermined
  @State private var hardware = false
  @State private var appeared = false
  @State private var finished = false
  @State private var photo: PhotosPickerItem?
  @State private var failure = ""
  @State private var pendingImage: UIImage?
  let done: (UIImage?) -> Void
  init(done: @escaping (UIImage?) -> Void) { self.done = done }
  var body: some View {
    Group {
      if hardware && status == .authorized && phase != .background && photo == nil && !finished {
        AuthorizedCameraPicker(done: finish, unavailable: { hardware = false })
      } else {
        VStack(spacing: 18) {
          if photo != nil { ProgressView("正在读取图片…") }
          else {
            Text(!hardware ? "相机不可用" : status == .restricted ? "相机受到系统限制" : status == .denied ? "相机权限未开启" : "正在检查相机权限")
              .font(.headline)
            if status == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
              Button("前往系统设置") { openURL(url) }
            }
            PhotosPicker(selection: $photo, matching: .images) { Label("从相册选择", systemImage: "photo") }
          }
          if !failure.isEmpty { Text(failure).font(.footnote).foregroundStyle(.secondary) }
          Button("取消") { finish(nil) }
        }.padding()
      }
    }
    .onAppear { appeared = true; refresh() }
    .onDisappear { appeared = false; finished = true; pendingImage = nil; photo = nil }
    .onChange(of: phase) { _, value in
      if value == .background { pendingImage = nil; photo = nil }
      if value == .active {
        refresh()
        if let image = pendingImage { pendingImage = nil; finish(image) }
      }
    }
    .task {
      refresh()
      guard hardware, status == .notDetermined else { return }
      _ = await AVCaptureDevice.requestAccess(for: .video)
      guard !Task.isCancelled, appeared, !finished else { return }
      refresh()
    }
    .task(id: photo) {
      guard let item = photo else { return }
      do {
        let image = try await ImageOCR.photo(item)
        guard !Task.isCancelled, appeared, !finished, photo == item, phase != .background else { return }
        if phase == .active { finish(image) } else { pendingImage = image }
      } catch {
        guard !Task.isCancelled, appeared, !finished, photo == item else { return }
        failure = error.localizedDescription; photo = nil
      }
    }
  }
  private func refresh() {
    hardware = UIImagePickerController.isSourceTypeAvailable(.camera)
    status = AVCaptureDevice.authorizationStatus(for: .video)
  }
  private func finish(_ image: UIImage?) {
    guard appeared, !finished else { return }
    if let image, phase != .active {
      if phase != .background { pendingImage = image }
      return
    }
    finished = true; pendingImage = nil; done(image)
  }
}
@MainActor private struct AuthorizedCameraPicker: UIViewControllerRepresentable {
  let done: (UIImage?) -> Void
  let unavailable: () -> Void
  func makeCoordinator() -> Coordinator { Coordinator(done) }
  func makeUIViewController(context: Context) -> UIViewController {
    guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
          UIImagePickerController.isSourceTypeAvailable(.camera) else {
      DispatchQueue.main.async { unavailable() }
      return UIViewController()
    }
    let p = UIImagePickerController()
    p.sourceType = .camera; p.delegate = context.coordinator
    return p
  }
  func updateUIViewController(_ uiViewController: UIViewController, context: Context) { context.coordinator.done = done }
  static func dismantleUIViewController(_ uiViewController: UIViewController, coordinator: Coordinator) {
    coordinator.delivered = true
    (uiViewController as? UIImagePickerController)?.delegate = nil
  }
  @MainActor final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    var done: (UIImage?) -> Void
    var delivered = false
    init(_ d: @escaping (UIImage?) -> Void) { done = d }
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(nil) }
    func imagePickerController(
      _ picker: UIImagePickerController,
      didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) { finish(info[.originalImage] as? UIImage) }
    private func finish(_ image: UIImage?) {
      guard !delivered else { return }; delivered = true; done(image)
    }
  }
}
