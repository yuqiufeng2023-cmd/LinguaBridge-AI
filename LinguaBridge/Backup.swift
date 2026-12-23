import Foundation
#if canImport(CryptoKit) && canImport(CommonCrypto) && canImport(Security)
import CryptoKit
import CommonCrypto
import Security
#endif

// Main-actor owner uses this value to quarantine a cancelled worker until
// it actually returns. Native KDF / file provider calls may be cooperative
// only at their boundaries; invalidating publication must not free the slot.
struct BackupOperationGate {
  private var activeID: UUID?
  private var invalidated = false
  var busy: Bool { activeID != nil }
  mutating func begin() -> UUID? {
    guard activeID == nil else { return nil }
    let id = UUID()
    activeID = id; invalidated = false
    return id
  }
  mutating func invalidate() {
    if activeID != nil { invalidated = true }
  }
  func accepts(_ id: UUID) -> Bool { activeID == id && !invalidated }
  @discardableResult
  mutating func finish(_ id: UUID) -> Bool {
    guard activeID == id else { return false }
    activeID = nil; invalidated = false
    return true
  }
}

struct BackupPreferences: Codable, Equatable, Sendable {
  var theme: String
  var fontSize: Double
  var speechRate: Double
  var speechPitch: Double
  var autoTextDirection: Bool
  var flipRemote: Bool
  // Optional fields keep version-1 backups readable without changing existing preferences on import.
  var appearance: String?
  var textSource: String?
  var textTarget: String?
  var textStyle: String?
  private enum CodingKeys: String, CodingKey {
    case theme, fontSize, speechRate, speechPitch, autoTextDirection, flipRemote
    case appearance, textSource, textTarget, textStyle
  }
  init(
    theme: String, fontSize: Double, speechRate: Double, speechPitch: Double,
    autoTextDirection: Bool, flipRemote: Bool, appearance: String? = nil,
    textSource: String? = nil, textTarget: String? = nil, textStyle: String? = nil
  ) {
    self.theme = theme
    self.fontSize = fontSize
    self.speechRate = speechRate
    self.speechPitch = speechPitch
    self.autoTextDirection = autoTextDirection
    self.flipRemote = flipRemote
    self.appearance = appearance
    self.textSource = textSource
    self.textTarget = textTarget
    self.textStyle = textStyle
  }
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      theme: try c.decodeIfPresent(String.self, forKey: .theme) ?? "经典蓝",
      fontSize: try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 23,
      speechRate: try c.decodeIfPresent(Double.self, forKey: .speechRate) ?? 0.5,
      speechPitch: try c.decodeIfPresent(Double.self, forKey: .speechPitch) ?? 1,
      autoTextDirection: try c.decodeIfPresent(Bool.self, forKey: .autoTextDirection) ?? true,
      flipRemote: try c.decodeIfPresent(Bool.self, forKey: .flipRemote) ?? true,
      appearance: try c.decodeIfPresent(String.self, forKey: .appearance),
      textSource: try c.decodeIfPresent(String.self, forKey: .textSource),
      textTarget: try c.decodeIfPresent(String.self, forKey: .textTarget),
      textStyle: try c.decodeIfPresent(String.self, forKey: .textStyle))
  }
  var valid: Bool {
    ["经典蓝", "翡翠绿", "暮光紫", "深空灰", "暖阳橙"].contains(theme) && (16...40).contains(fontSize)
      && (0.35...0.65).contains(speechRate) && (0.8...1.2).contains(speechPitch)
      && (appearance.map { ["light", "dark", "system"].contains($0) } ?? true)
      && (textStyle.map { ["natural", "formal", "spoken"].contains($0) } ?? true)
      && (textSource.map { $0.count <= 20 } ?? true)
      && (textTarget.map { $0.count <= 20 } ?? true)
  }
}
// Shared by backup and standalone glossary import/export. Decode one layer
// of valid percent escapes even when another escape is malformed; inspect the
// raw field as well. This is a bounded heuristic, not arbitrary secret discovery.
enum ConfigurationSecretScanner {
  private static func hex(_ byte: UInt8) -> UInt8? {
    switch byte {
    case 48...57: return byte - 48
    case 65...70: return byte - 55
    case 97...102: return byte - 87
    default: return nil
    }
  }

  private static func percentDecoded(_ value: String) -> String? {
    guard value.utf8.contains(37) else { return nil }
    let bytes = Array(value.utf8)
    var decoded: [UInt8] = []
    decoded.reserveCapacity(bytes.count)
    var index = 0
    var changed = false
    while index < bytes.count {
      if bytes[index] == 37, index + 2 < bytes.count,
         let high = hex(bytes[index + 1]), let low = hex(bytes[index + 2]) {
        decoded.append(high * 16 + low)
        index += 3
        changed = true
      } else {
        decoded.append(bytes[index])
        index += 1
      }
    }
    return changed ? String(decoding: decoded, as: UTF8.self) : nil
  }

  static func containsSecret(in fields: [String], knownKeys: [String]) throws -> Bool {
    let pattern = #"(?:sk-[A-Za-z0-9_-]{16,}|AIza[A-Za-z0-9_-]{30,}|gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,}|xox[baprs]-[A-Za-z0-9-]{15,}|AKIA[A-Z0-9]{16}|-----BEGIN (?:[A-Z]+ )*PRIVATE KEY-----)"#
    let regex = try NSRegularExpression(pattern: pattern)
    let keys = Array(Set(knownKeys.filter { !$0.isEmpty }))
    func matches(_ text: String) -> Bool {
      regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil ||
        keys.contains(where: { text.contains($0) })
    }
    for value in fields {
      if matches(value) { return true }
      if let decoded = percentDecoded(value), matches(decoded) { return true }
    }
    return false
  }

  static func checkGlossary(_ validated: String, knownKeys: [String]) throws -> String {
    guard try containsSecret(in: [validated], knownKeys: knownKeys) == false else {
      throw AppError(message: "术语文件可能包含当前、残留或可识别的 API 密钥，已拒绝操作")
    }
    return validated
  }
}

// Backup-local mirror of Entry/HistoryCue with identical JSON keys. Backup.swift
// is compiled without HistoryTools.swift in the smoke-test subsets, so the
// payload cannot reference Entry directly; BackupView converts field-by-field
// and HistoryTools owns merge/restore semantics on [Entry].
struct BackupHistoryCue: Codable, Equatable, Sendable {
  var startMS: Int
  var endMS: Int
  var original: String
  var translated: String
}
struct BackupHistoryEntry: Codable, Equatable, Sendable {
  var id: UUID
  var date: Date
  var original: String
  var translated: String
  var from: String
  var to: String
  var model: String
  var starred: Bool?
  var kind: String?
  var cues: [BackupHistoryCue]?
}

struct ConfigurationBackup: Codable, Sendable {
  var version = 1
  var providers: [Provider]
  var favorites: [String: [String]]
  var phrases: [SavedPhrase]
  var preferences: BackupPreferences
  // Optional additive v1 field: absent means leave the existing glossary
  // unchanged. Empty is an explicit empty table, never an omitted value.
  var glossary: String? = nil
  // Optional additive v1 field: absent (older backups) leaves history
  // unchanged on import. Present history includes starred flags and cues.
  var history: [BackupHistoryEntry]? = nil
  // 20 MiB plaintext cap: history alone may encode to the 16 MiB history bound
  // (pretty-printed JSON adds per-entry overhead); configuration stays small.
  static let maximumBytes = 20 * 1024 * 1024
  func validated() throws -> Self {
    guard version == 1 else { throw AppError(message: "不支持此备份版本，请使用兼容版本导出") }
    guard preferences.valid else { throw AppError(message: "备份偏好设置无效") }
    if let glossary { try Self.validateGlossary(glossary) }
    if let history { try Self.validateHistory(history) }
    try ConfigurationSnapshot(providers: providers, favorites: favorites, phrases: phrases).validateFields()
    return self
  }
  // Mirrors HistoryTools limits so a restored set can always be committed.
  private static func validateHistory(_ history: [BackupHistoryEntry]) throws {
    let error = AppError(message: "备份历史记录无效或超过大小限制，未导入任何数据")
    guard history.count <= 5000, Set(history.map(\.id)).count == history.count else { throw error }
    var totalTextBytes = 0
    for entry in history {
      guard entry.date.timeIntervalSinceReferenceDate.isFinite,
        entry.original.utf8.count <= 2 * 1024 * 1024, entry.translated.utf8.count <= 2 * 1024 * 1024,
        [entry.from, entry.to, entry.model].allSatisfy({ $0.utf8.count <= 4096 }),
        entry.kind.map({ $0.utf8.count <= 32 }) ?? true
      else { throw error }
      totalTextBytes += entry.original.utf8.count + entry.translated.utf8.count
      if let cues = entry.cues {
        guard cues.count <= 4000 else { throw error }
        var cueBytes = 0
        for cue in cues {
          guard cue.startMS >= 0, cue.endMS > cue.startMS, cue.endMS <= 604_800_000 else { throw error }
          cueBytes += cue.original.utf8.count + cue.translated.utf8.count
          guard cueBytes <= 2_000_000 else { throw error }
        }
        totalTextBytes += cueBytes
      }
      guard totalTextBytes <= 16 * 1024 * 1024 else { throw error }
    }
  }
  // Check decoded fields rather than encoded JSON: escaping must not hide a secret.
  // Heuristic patterns are deliberately narrow; arbitrary unknown tokens cannot be guaranteed detectable.
  func checkExportSecrets(knownKeys: [String] = []) throws {
    var fields = providers.flatMap { [$0.name, $0.base, $0.model] }
    fields += [preferences.theme] + [preferences.appearance, preferences.textSource, preferences.textTarget, preferences.textStyle].compactMap { $0 }
    if let glossary { fields.append(glossary) }
    fields += favorites.values.flatMap { $0 }
    fields += phrases.flatMap { [$0.title, $0.original, $0.translated, $0.from, $0.to] }
    // History text passes the same scanner; the error never echoes matched content.
    for entry in history ?? [] {
      fields += [entry.original, entry.translated, entry.from, entry.to, entry.model]
      for cue in entry.cues ?? [] { fields += [cue.original, cue.translated] }
    }
    if try ConfigurationSecretScanner.containsSecret(in: fields, knownKeys: knownKeys) {
      throw AppError(message: "备份字段可能包含密钥。请检查服务商名称、地址、模型、收藏、短语、术语及历史记录；未导出或导入任何数据。")
    }
  }
  private static func validateGlossary(_ glossary: String) throws {
    guard !glossary.isEmpty else { return }
    guard glossary.utf8.count <= 64 * 1024 else { throw AppError(message: "备份术语超过大小限制") }
    _ = try TranslationPreferences.importedGlossary(Data(glossary.utf8))
  }
  func glossaryForRestore(selected: Bool, expected: String, current: String) throws -> String? {
    guard selected, let glossary else { return nil }
    guard expected == current else { throw AppError(message: "当前术语已变化，请重新检查备份；未合并配置") }
    try Self.validateGlossary(glossary)
    return glossary
  }
  static func decode(_ data: Data, knownKeys: [String] = []) throws -> Self {
    guard data.count <= maximumBytes else { throw AppError(message: "备份文件超过 20 MB") }
    let value = try JSONDecoder().decode(Self.self, from: data).validated()
    try value.checkExportSecrets(knownKeys: knownKeys)
    return value
  }
  func encoded(knownKeys: [String] = []) throws -> Data {
    _ = try validated()
    try checkExportSecrets(knownKeys: knownKeys)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(self)
    guard data.count <= Self.maximumBytes else { throw AppError(message: "备份文件超过 20 MB") }
    return data
  }
  // Imported endpoints never inherit an existing Keychain account, even if an ID matches.
  func mergedProviders(existing: [Provider], existingFavorites: [String: [String]]) throws -> (
    [Provider], [String: [String]]
  ) {
    _ = try validated()
    var result = existing
    var stars = existingFavorites
    for raw in providers {
      let original = raw.migratingRetiredModel()
      if let match = result.first(where: {
        $0.name == original.name
          && TranslationAPI.credentialScope($0) == TranslationAPI.credentialScope(original)
          && $0.model == original.model && $0.temperature == original.temperature
          && $0.maxOutputTokens == original.maxOutputTokens
      }) {
        // Leave existing configurations and their credentials untouched; only merge favorite model IDs.
        let k = match.id.uuidString
        let old = original.migratedFavorites(stars[k] ?? [])
        let extra = original.migratedFavorites(favorites[original.id.uuidString] ?? [])
        let combined = old + extra.filter { !old.contains($0) }
        guard combined.count <= 200 else { throw AppError(message: "合并后某服务商收藏超过 200 个，请先清理；本次未合并") }
        stars[k] = combined
        continue
      }
      guard result.count < 50 else { throw AppError(message: "合并后服务商超过 50 个，请先清理") }
      var p = original
      p.id = UUID()
      result.append(p)
      stars[p.id.uuidString] = original.migratedFavorites(favorites[original.id.uuidString] ?? [])
    }
    return (result, stars)
  }
  func mergedPhrases(existing: [SavedPhrase]) -> [SavedPhrase] {
    mergePhraseDetails(existing: existing).phrases
  }
  func mergePhraseDetails(existing: [SavedPhrase]) -> (phrases: [SavedPhrase], added: Int, duplicates: Int, omitted: Int) {
    var result = existing
    var added = 0, duplicates = 0, omitted = 0
    for original in phrases {
      if result.contains(where: {
        $0.title == original.title && $0.original == original.original
          && $0.translated == original.translated && $0.from == original.from
          && $0.to == original.to
      }) {
        duplicates += 1
        continue
      }
      guard result.count < 300 else { omitted += 1; continue }
      var p = original
      p.id = UUID()
      result.append(p); added += 1
    }
    return (result, added, duplicates, omitted)
  }
}

// Encrypted export is an opt-in envelope around the existing validated v1 JSON.
// A fixed version/KDF prevents untrusted files from selecting an expensive or
// weak algorithm. AES-GCM authenticates both the payload and envelope context.
enum BackupEncryption {
  // Base64 envelope of a 20 MiB payload needs ~26.7 MiB; 28 MiB leaves headroom.
  static let maximumFileBytes = 28 * 1024 * 1024
  static let format = "LinguaBridge.EncryptedBackup.v1"
  static let rounds: UInt32 = 600_000
  struct Envelope: Codable {
    let format: String
    let salt: Data
    let sealed: Data
    func validate() throws {
      guard format == BackupEncryption.format, salt.count == 16,
        (28...ConfigurationBackup.maximumBytes + 28).contains(sealed.count) else {
        throw AppError(message: "加密备份格式或大小无效")
      }
    }
  }
  static var available: Bool {
    #if canImport(CryptoKit) && canImport(CommonCrypto) && canImport(Security)
    return true
    #else
    return false
    #endif
  }
  static func validPassword(_ value: String) -> Bool {
    value.count >= 12 && value.utf8.count <= 1024 && !value.allSatisfy(\.isWhitespace)
  }
  // An envelope marker is never silently treated as a legacy plaintext backup.
  static func isEncrypted(_ data: Data) throws -> Bool {
    guard data.count <= maximumFileBytes, let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw AppError(message: "备份格式或大小无效")
    }
    guard object["format"] != nil || object["sealed"] != nil || object["salt"] != nil else { return false }
    let envelope = try JSONDecoder().decode(Envelope.self, from: data); try envelope.validate(); return true
  }
  #if canImport(CryptoKit) && canImport(CommonCrypto) && canImport(Security)
  private static func derive(_ password: String, salt: Data) throws -> SymmetricKey {
    guard validPassword(password), salt.count == 16 else { throw AppError(message: "备份密码或盐值无效") }
    let bytes = Array(password.utf8)
    var result = Data(count: 32)
    let status = result.withUnsafeMutableBytes { output in
      bytes.withUnsafeBytes { input in
        salt.withUnsafeBytes { saltBuffer in
          CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), input.baseAddress?.assumingMemoryBound(to: Int8.self), bytes.count,
            saltBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds,
            output.baseAddress?.assumingMemoryBound(to: UInt8.self), 32)
        }
      }
    }
    guard status == kCCSuccess else { throw AppError(message: "无法安全派生备份密钥") }
    return SymmetricKey(data: result)
  }
  #endif
  static func seal(_ data: Data, password: String) throws -> Data {
    #if canImport(CryptoKit) && canImport(CommonCrypto) && canImport(Security)
    guard data.count <= ConfigurationBackup.maximumBytes, validPassword(password) else { throw AppError(message: "密码至少12字符，或备份过大") }
    var salt = Data(count: 16)
    let status = salt.withUnsafeMutableBytes { buffer -> Int32 in
      guard let base = buffer.baseAddress else { return errSecParam }; return SecRandomCopyBytes(kSecRandomDefault, 16, base) }
    guard status == errSecSuccess else { throw AppError(message: "无法生成安全随机数") }
    let key = try derive(password, salt: salt)
    let sealed = try AES.GCM.seal(data, using: key, authenticating: Data(format.utf8) + salt)
    guard let combined = sealed.combined else { throw AppError(message: "无法生成加密备份") }
    let envelope = Envelope(format: format, salt: salt, sealed: combined)
    try envelope.validate()
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let result = try encoder.encode(envelope)
    guard result.count <= maximumFileBytes else { throw AppError(message: "加密备份超过大小限制") }
    return result
    #else
    throw AppError(message: "当前环境不支持原生备份加密")
    #endif
  }
  static func open(_ data: Data, password: String) throws -> Data {
    #if canImport(CryptoKit) && canImport(CommonCrypto) && canImport(Security)
    guard data.count <= maximumFileBytes else { throw AppError(message: "加密备份过大") }
    let envelope = try JSONDecoder().decode(Envelope.self, from: data); try envelope.validate()
    let key = try derive(password, salt: envelope.salt)
    do {
      let result = try AES.GCM.open(AES.GCM.SealedBox(combined: envelope.sealed), using: key,
        authenticating: Data(format.utf8) + envelope.salt)
      guard result.count <= ConfigurationBackup.maximumBytes else { throw AppError(message: "解密备份过大") }
      return result
    } catch { throw AppError(message: "密码错误或加密备份已损坏，未导入任何数据") }
    #else
    throw AppError(message: "当前环境不支持原生备份解密")
    #endif
  }
}

// One canonical file for related configuration. Legacy files are retained for recovery.
// A corrupt canonical file must not silently roll back to stale legacy data.
struct ConfigurationSnapshot: Codable, Equatable {
  static let key = "configurationSnapshotV1"
  static let recoveryKey = "configurationLastGoodV1"
  static let maximumBytes = 16 * 1024 * 1024
  var providers: [Provider]
  var favorites: [String: [String]]
  var phrases: [SavedPhrase]

  func validateFields() throws {
    guard (1...50).contains(providers.count),
      Set(providers.map(\.id)).count == providers.count,
      phrases.count <= 300, Set(phrases.map(\.id)).count == phrases.count,
      phrases.allSatisfy(\.valid), favorites.count <= 50
    else { throw AppError(message: "备份版本或内容无效") }
    for p in providers {
      guard p.isAppleFoundationModels || TranslationAPI.endpoint(p) != nil,
        !p.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        p.name.count <= 100, p.base.count <= 500, p.model.count <= 250,
        p.temperature.map({ (0...1).contains($0) }) ?? true,
        p.maxOutputTokens.map({ (16...32768).contains($0) }) ?? true
      else { throw AppError(message: "备份内含无效服务商") }
    }
    let ids = Set(providers.map { $0.id.uuidString })
    guard
      favorites.allSatisfy({
        ids.contains($0.key) && $0.value.count <= 200 && Set($0.value).count == $0.value.count
          && $0.value.allSatisfy { !$0.isEmpty && $0.count <= 250 }
      })
    else { throw AppError(message: "备份模型收藏无效") }
  }

  static var starter: Self { .init(providers: Provider.presets, favorites: [:], phrases: SavedPhrase.starter) }
  static func load(from storage: LocalJSONStorage) throws -> Self {
    try storage.withTransaction {
      if let current = try storage.existing(Self.self, key: key, maximumBytes: maximumBytes) {
        try current.validateFields(); return current
      }
      // A missing canonical file with an existing checkpoint is not a fresh install.
      guard !(try storage.filePresent(key: recoveryKey)) else { throw AppError(message: "正式配置缺失，请确认恢复本地副本") }
      let legacy = Self(
        providers: try storage.readWithoutMigration([Provider].self, key: "providers", empty: Provider.presets, maximumBytes: maximumBytes),
        favorites: try storage.readWithoutMigration([String: [String]].self, key: "favoriteModelsV04", empty: [:], maximumBytes: maximumBytes),
        phrases: try storage.readWithoutMigration([SavedPhrase].self, key: "savedPhrasesV07", empty: SavedPhrase.starter, maximumBytes: maximumBytes))
      // Validate the combined snapshot before the only write. Keep legacy
      // defaults and any intermediate files as recovery sources, unchanged.
      return try legacy.persisted(in: storage)
    }
  }
  func persisted(in storage: LocalJSONStorage) throws -> Self {
    try validateFields()
    try storage.save(self, key: Self.key, maximumBytes: Self.maximumBytes)
    return self
  }
}

// A single protected last-good checkpoint. It contains configuration only, not
// Keychain items or unrelated preferences. Refresh only after a confirmed commit.
// A failed refresh never changes the outcome of an already committed edit.
enum ConfigurationRecovery {
  private static func regularFile(_ key: String, in storage: LocalJSONStorage) throws -> Bool {
    let attrs = try FileManager.default.attributesOfItem(atPath: storage.url(key).path)
    return attrs[.type] as? FileAttributeType == .typeRegular
  }
  static func checkpoint(_ snapshot: ConfigurationSnapshot, in storage: LocalJSONStorage) throws {
    try storage.withTransaction {
      try snapshot.validateFields()
      guard !(try storage.hasPendingCredentialIntent()),
        try regularFile(ConfigurationSnapshot.key, in: storage),
        try storage.existing(ConfigurationSnapshot.self, key: ConfigurationSnapshot.key,
          maximumBytes: ConfigurationSnapshot.maximumBytes) == snapshot
      else { throw AppError(message: "正式配置或密钥事务尚未确认") }
      if try storage.filePresent(key: ConfigurationSnapshot.recoveryKey) {
        guard try regularFile(ConfigurationSnapshot.recoveryKey, in: storage) else {
          throw AppError(message: "恢复副本不是普通文件")
        }
        if (try? storage.existing(ConfigurationSnapshot.self, key: ConfigurationSnapshot.recoveryKey,
          maximumBytes: ConfigurationSnapshot.maximumBytes)) == snapshot { return }
      }
      try storage.save(snapshot, key: ConfigurationSnapshot.recoveryKey, maximumBytes: ConfigurationSnapshot.maximumBytes)
    }
  }
  static func candidate(in storage: LocalJSONStorage) throws -> ConfigurationSnapshot {
    try storage.withTransaction {
      guard !(try storage.hasPendingCredentialIntent()),
        try storage.filePresent(key: ConfigurationSnapshot.recoveryKey),
        try regularFile(ConfigurationSnapshot.recoveryKey, in: storage),
        let copy = try storage.existing(ConfigurationSnapshot.self, key: ConfigurationSnapshot.recoveryKey,
          maximumBytes: ConfigurationSnapshot.maximumBytes)
      else { throw AppError(message: "没有可用副本或存在未完成密钥事务") }
      try copy.validateFields()
      return copy
    }
  }
  // Recheck the preview under the same lock. Never silently replace a healthy
  // canonical file or a file that cannot be read. No Keychain operation occurs here.
  static func restore(_ expected: ConfigurationSnapshot, in storage: LocalJSONStorage) throws -> ConfigurationSnapshot {
    try storage.withTransaction {
      let copy = try candidate(in: storage)
      guard copy == expected else { throw AppError(message: "恢复副本已变化，请重新确认") }
      return try replaceInvalidCanonical(with: copy, in: storage)
    }
  }
  // External backups are not trusted as credential identities. Allocate fresh
  // provider IDs and remap favorites, even when an imported ID matches a vault item.
  static func restoreFromExport(_ backup: ConfigurationBackup, in storage: LocalJSONStorage) throws -> ConfigurationSnapshot {
    try storage.withTransaction {
      _ = try backup.validated()
      try backup.checkExportSecrets()
      var favorites: [String: [String]] = [:]
      let providers = backup.providers.map { original in
        var provider = original.migratingRetiredModel()
        provider.id = UUID()
        if let models = backup.favorites[original.id.uuidString] {
          favorites[provider.id.uuidString] = provider.migratedFavorites(models)
        }
        return provider
      }
      let copy = ConfigurationSnapshot(providers: providers, favorites: favorites, phrases: backup.phrases)
      return try replaceInvalidCanonical(with: copy, in: storage)
    }
  }
  private static func replaceInvalidCanonical(with copy: ConfigurationSnapshot, in storage: LocalJSONStorage) throws -> ConfigurationSnapshot {
    try copy.validateFields()
    guard !(try storage.hasPendingCredentialIntent()) else {
      throw AppError(message: "存在未完成密钥事务，请先恢复")
    }
    if try storage.filePresent(key: ConfigurationSnapshot.key) {
      _ = try storage.archiveAndReplaceInvalid(copy, key: ConfigurationSnapshot.key,
        maximumBytes: ConfigurationSnapshot.maximumBytes) { bytes in
        do { try JSONDecoder().decode(ConfigurationSnapshot.self, from: bytes).validateFields(); return false }
        catch { return error is DecodingError || error is AppError }
      }
    } else {
      try storage.save(copy, key: ConfigurationSnapshot.key, maximumBytes: ConfigurationSnapshot.maximumBytes, removeLegacy: false)
    }
    return copy
  }
}

// A file and Keychain cannot participate in one atomic transaction. Commit the
// configuration first, then the credential; compensate on a reported Keychain failure.
// A process death between stores remains possible; credential scopes prevent misrouting.
enum ConfigurationCommitOutcome: Equatable {
  case committed, writeFailed, credentialFailed, rollbackFailed
}
extension ConfigurationSnapshot {
  static func commit(previous: Self, next: Self, write: (Self) throws -> Void,
                     credentialChange: (() throws -> Void)? = nil) -> ConfigurationCommitOutcome {
    let changed = previous != next
    if changed {
      do { try write(next) } catch { return .writeFailed }
    }
    do { try credentialChange?(); return .committed }
    catch {
      if changed {
        do { try write(previous) } catch { return .rollbackFailed }
      }
      return .credentialFailed
    }
  }
}

// A durable intent contains configuration only, never the entered API key.
// A unique transaction ID stored atomically with the Keychain item distinguishes
// an interrupted credential update from one that reached the vault.
struct ConfigurationCredentialEdit {
  let provider: Provider
  let value: String
}
struct ConfigurationCredentialIntent: Codable, Equatable {
  static let storageKey = LocalJSONStorage.credentialIntentKey
  static let mirrorKey = LocalJSONStorage.credentialIntentMirrorKey
  static let maximumBytes = 2 * ConfigurationSnapshot.maximumBytes + 65536
  let id: UUID
  let providerID: UUID
  let clears: Bool
  let previous: ConfigurationSnapshot
  let next: ConfigurationSnapshot

  func validate() throws {
    try previous.validateFields(); try next.validateFields()
    let old = previous.providers.first { $0.id == providerID }
    let new = next.providers.first { $0.id == providerID }
    guard (clears ? (old != nil || new != nil) : new != nil),
      try JSONEncoder().encode(previous).count <= ConfigurationSnapshot.maximumBytes,
      try JSONEncoder().encode(next).count <= ConfigurationSnapshot.maximumBytes
    else { throw AppError(message: "密钥事务配置无效") }
  }
}
enum ConfigurationCredentialTransaction {
  private enum JournalState {
    case missing, invalid, valid(ConfigurationCredentialIntent)
  }
  // Only definite structural/semantic corruption is recoverable. Permission,
  // size, nonregular file and I/O errors must not masquerade as corruption.
  private static func journal(_ key: String, in storage: LocalJSONStorage) throws -> JournalState {
    guard try storage.filePresent(key: key) else { return .missing }
    let attrs = try FileManager.default.attributesOfItem(atPath: storage.url(key).path)
    guard attrs[.type] as? FileAttributeType == .typeRegular else {
      throw AppError(message: "密钥事务文件不是普通文件")
    }
    let record: ConfigurationCredentialIntent
    do {
      guard let decoded = try storage.existing(ConfigurationCredentialIntent.self, key: key,
        maximumBytes: ConfigurationCredentialIntent.maximumBytes) else {
        throw AppError(message: "密钥事务文件读取期间消失")
      }
      record = decoded
    } catch is DecodingError { return .invalid }
    do { try record.validate() }
    catch is AppError { return .invalid }
    return .valid(record)
  }
  private static func validatedIntent(in storage: LocalJSONStorage) throws -> ConfigurationCredentialIntent? {
    let primary = try journal(ConfigurationCredentialIntent.storageKey, in: storage)
    let mirror = try journal(ConfigurationCredentialIntent.mirrorKey, in: storage)
    switch (primary, mirror) {
    case (.missing, .missing): return nil
    case let (.valid(a), .valid(b)):
      guard a == b else { throw AppError(message: "两份密钥事务记录不一致，已保留原始文件") }
      return a
    case let (.valid(a), .missing), let (.missing, .valid(a)):
      return a // includes legacy single journal and interrupted prepare/cleanup
    case let (.invalid, .valid(a)), let (.valid(a), .invalid):
      return a // archive damaged counterpart only after vault and canonical checks
    default: throw AppError(message: "没有有效密钥事务记录，已保留原始文件")
    }
  }
  private static func preserveInvalidJournal(_ key: String, intent: ConfigurationCredentialIntent,
                                              in storage: LocalJSONStorage) throws {
    switch try journal(key, in: storage) {
    case .missing: return
    case let .valid(record):
      guard record == intent else { throw AppError(message: "密钥事务记录已变化，未恢复") }
    case .invalid:
      _ = try storage.archiveAndReplaceInvalid(intent, key: key,
        maximumBytes: ConfigurationCredentialIntent.maximumBytes) { bytes in
        do { try JSONDecoder().decode(ConfigurationCredentialIntent.self, from: bytes).validate(); return false }
        catch { return error is DecodingError || error is AppError }
      }
    }
  }
  // A legacy or doubly damaged journal has no trustworthy transaction identity.
  // Never infer its outcome or reuse its potentially mismatched credentials.
  // Only an explicit user-confirmed reset may preserve valid configuration
  // with NEW provider identities. Existing Keychain entries are not deleted.
  static func unrecoverableCandidate(in storage: LocalJSONStorage) throws -> ConfigurationSnapshot {
    try storage.withTransaction {
      let a = try journal(ConfigurationCredentialIntent.storageKey, in: storage)
      let b = try journal(ConfigurationCredentialIntent.mirrorKey, in: storage)
      switch (a, b) {
      case (.invalid, .missing), (.missing, .invalid), (.invalid, .invalid): break
      default: throw AppError(message: "密钥事务尚可恢复或没有确认损坏，禁止重置身份")
      }
      let attrs = try FileManager.default.attributesOfItem(atPath: storage.url(ConfigurationSnapshot.key).path)
      guard attrs[.type] as? FileAttributeType == .typeRegular,
        let snapshot = try storage.existing(ConfigurationSnapshot.self, key: ConfigurationSnapshot.key,
          maximumBytes: ConfigurationSnapshot.maximumBytes)
      else { throw AppError(message: "正式配置无法验证，禁止重置密钥身份") }
      try snapshot.validateFields()
      return snapshot
    }
  }
  static func resetUnrecoverable(_ expected: ConfigurationSnapshot, in storage: LocalJSONStorage) throws -> ConfigurationSnapshot {
    try storage.withTransaction {
      let current = try unrecoverableCandidate(in: storage)
      guard current == expected else { throw AppError(message: "正式配置已变化，请重新确认") }
      // Archive damaged journals and the valid old configuration, keeping the
      // originals in place until the replacement and its checkpoint are saved.
      for key in [ConfigurationCredentialIntent.storageKey, ConfigurationCredentialIntent.mirrorKey] {
        if case .invalid = try journal(key, in: storage) {
          _ = try storage.archiveCheckedFile(key: key, maximumBytes: ConfigurationCredentialIntent.maximumBytes) { bytes in
            do { try JSONDecoder().decode(ConfigurationCredentialIntent.self, from: bytes).validate(); return false }
            catch { return error is DecodingError || error is AppError }
          }
        }
      }
      _ = try storage.archiveCheckedFile(key: ConfigurationSnapshot.key, maximumBytes: ConfigurationSnapshot.maximumBytes) { bytes in
        (try? JSONDecoder().decode(ConfigurationSnapshot.self, from: bytes)) == current
      }
      if try storage.filePresent(key: ConfigurationSnapshot.recoveryKey) {
        _ = try storage.archiveCheckedFile(key: ConfigurationSnapshot.recoveryKey, maximumBytes: ConfigurationSnapshot.maximumBytes) { _ in true }
      }
      // Never reuse an old provider ID, even when endpoint/model is unchanged.
      var favorites: [String: [String]] = [:]
      let providers = current.providers.map { original in
        var provider = original; provider.id = UUID()
        if let models = current.favorites[original.id.uuidString] { favorites[provider.id.uuidString] = models }
        return provider
      }
      let replacement = ConfigurationSnapshot(providers: providers, favorites: favorites, phrases: current.phrases)
      try replacement.validateFields()
      try storage.save(replacement, key: ConfigurationSnapshot.key, maximumBytes: ConfigurationSnapshot.maximumBytes, removeLegacy: false)
      // Replace the stale local checkpoint before unblocking credential use.
      // If interrupted, a damaged journal still blocks normal use and this
      // recovery can be confirmed again; no old keys are copied or removed.
      try storage.save(replacement, key: ConfigurationSnapshot.recoveryKey, maximumBytes: ConfigurationSnapshot.maximumBytes, removeLegacy: false)
      try storage.synchronizeFiles([ConfigurationSnapshot.key, ConfigurationSnapshot.recoveryKey])
      try storage.removeFile(key: ConfigurationCredentialIntent.storageKey)
      try storage.synchronizeFiles([])
      try storage.removeFile(key: ConfigurationCredentialIntent.mirrorKey)
      try storage.synchronizeFiles([])
      return replacement
    }
  }
  // If the vault cannot be read, throw without touching the journal or config.
  // If the canonical snapshot diverged, never overwrite unrelated user changes.
  static func recover(in storage: LocalJSONStorage,
                      applied: (ConfigurationCredentialIntent) throws -> Bool) throws -> ConfigurationSnapshot? {
    try storage.withTransaction {
      guard let intent = try validatedIntent(in: storage) else { return nil }
      guard let current = try storage.existing(ConfigurationSnapshot.self, key: ConfigurationSnapshot.key,
        maximumBytes: ConfigurationSnapshot.maximumBytes), current == intent.previous || current == intent.next
      else { throw AppError(message: "密钥事务与当前配置不一致，已保留原始文件") }
      let didApply = try applied(intent)
      // A newer canonical state without matching vault state is not safe to roll back blindly.
      guard didApply || current == intent.previous else { throw AppError(message: "密钥事务状态不一致，需重新核对") }
      let resolved = didApply ? intent.next : intent.previous
      try preserveInvalidJournal(ConfigurationCredentialIntent.storageKey, intent: intent, in: storage)
      try preserveInvalidJournal(ConfigurationCredentialIntent.mirrorKey, intent: intent, in: storage)
      if current != resolved { _ = try resolved.persisted(in: storage) }
      try storage.synchronizeFiles([ConfigurationSnapshot.key])
      try storage.removeFile(key: ConfigurationCredentialIntent.storageKey)
      try storage.synchronizeFiles([])
      try storage.removeFile(key: ConfigurationCredentialIntent.mirrorKey)
      try storage.synchronizeFiles([])
      return resolved
    }
  }
  // Only a definitely unchanged canonical configuration, no journal, and no
  // attempted vault mutation permit retry without entering recovery mode.
  static func canRetryWithoutRecovery(previous: ConfigurationSnapshot, in storage: LocalJSONStorage,
                                      vaultMutationAttempted: Bool) -> Bool {
    guard !vaultMutationAttempted else { return false }
    return storage.withTransaction {
      do {
        guard !(try storage.hasPendingCredentialIntent()),
          let current = try storage.existing(ConfigurationSnapshot.self, key: ConfigurationSnapshot.key,
            maximumBytes: ConfigurationSnapshot.maximumBytes), current == previous else { return false }
        try current.validateFields()
        return true
      } catch { return false }
    }
  }
  static func commit(previous: ConfigurationSnapshot, next: ConfigurationSnapshot,
                     edit: ConfigurationCredentialEdit, in storage: LocalJSONStorage,
                     mutate: (ConfigurationCredentialEdit, UUID) throws -> Void,
                     applied: (ConfigurationCredentialIntent) throws -> Bool) throws -> Bool {
    try storage.withTransaction {
      guard !(try storage.hasPendingCredentialIntent()) else {
        throw AppError(message: "存在未完成的密钥事务，请先恢复")
      }
      guard let current = try storage.existing(ConfigurationSnapshot.self, key: ConfigurationSnapshot.key,
        maximumBytes: ConfigurationSnapshot.maximumBytes), current == previous else {
        throw AppError(message: "当前配置已经变化，请重新读取")
      }
      let intent = ConfigurationCredentialIntent(id: UUID(), providerID: edit.provider.id, clears: edit.value.isEmpty,
        previous: previous, next: next)
      try intent.validate()
      guard edit.value.isEmpty || (next.providers.contains { $0.id == edit.provider.id && TranslationAPI.credentialScope($0) == TranslationAPI.credentialScope(edit.provider) } && TranslationAPI.canAuthenticate(edit.provider, key: edit.value)) else {
        throw AppError(message: "密钥与新配置不匹配")
      }
      // Both copies must be committed before touching the vault. If preparation
      // is interrupted after the mirror write, its intent is still recoverable.
      try storage.save(intent, key: ConfigurationCredentialIntent.mirrorKey, maximumBytes: ConfigurationCredentialIntent.maximumBytes)
      try storage.save(intent, key: ConfigurationCredentialIntent.storageKey, maximumBytes: ConfigurationCredentialIntent.maximumBytes)
      try storage.synchronizeFiles([ConfigurationCredentialIntent.mirrorKey, ConfigurationCredentialIntent.storageKey])
      // Even if mutate reports an error, inspect the durable vault state; never
      // assume the write did not happen. No automatic replay of the secret.
      do { try mutate(edit, intent.id) } catch { }
      var confirmed = false
      guard try recover(in: storage, applied: { record in
        confirmed = try applied(record); return confirmed
      }) != nil else { throw AppError(message: "密钥事务记录意外缺失") }
      return confirmed
    }
  }
}
