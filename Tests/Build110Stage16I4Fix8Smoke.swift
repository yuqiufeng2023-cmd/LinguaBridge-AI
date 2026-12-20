import Foundation

@main @MainActor struct Build110Stage16I4Fix8Smoke {
  static var checks = 0
  static func check(_ result: Bool, _ label: String) { precondition(result, label); checks += 1 }
  static func reject(_ label: String, _ work: () throws -> Void) {
    do { try work(); fatalError("unexpected success: \(label)") } catch { checks += 1 }
  }
  static func main() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "LinguaBridge.fix8." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let store = LocalJSONStorage(directory: root, defaults: defaults)
    let key = ConfigurationSnapshot.key, backup = ConfigurationSnapshot.recoveryKey
    let journal = ConfigurationCredentialIntent.storageKey
    var original = ConfigurationSnapshot.starter
    original.favorites[original.providers[0].id.uuidString] = ["custom-model"]
    original.phrases[0].title = "custom phrase"
    let bad = Data("invalid json".utf8)
    func bytes(_ k: String) throws -> Data { try Data(contentsOf: store.url(k)) }
    func put(_ data: Data, _ k: String) throws { try data.write(to: store.url(k)) }
    func load() throws -> ConfigurationSnapshot { try ConfigurationSnapshot.load(from: store) }
    func restore(_ expected: ConfigurationSnapshot) throws -> ConfigurationSnapshot { try ConfigurationRecovery.restore(expected, in: store) }
    reject("fresh install has no checkpoint") { _ = try ConfigurationRecovery.candidate(in: store) }
    check(try load() == .starter, "fresh migration still works")
    _ = try original.persisted(in: store)
    try ConfigurationRecovery.checkpoint(original, in: store)
    check(try ConfigurationRecovery.candidate(in: store) == original, "checkpoint exact config and IDs")
    let prior = try bytes(backup)
    try ConfigurationRecovery.checkpoint(original, in: store)
    check(try bytes(backup) == prior, "unchanged checkpoint untouched")
    reject("healthy file not overwritten") { _ = try restore(original) }
    check(store.recoveryArchives(key: key).isEmpty, "healthy no archive")
    var next = original; next.providers[0].name = "custom name"
    _ = try next.persisted(in: store)
    reject("stale checkpoint request") { try ConfigurationRecovery.checkpoint(original, in: store) }
    check(try bytes(backup) == prior, "previous checkpoint kept")
    try ConfigurationRecovery.checkpoint(next, in: store)
    check(try ConfigurationRecovery.candidate(in: store) == next, "latest committed checkpoint")
    try put(bad, key)
    reject("corrupt canonical does not silently recover") { _ = try load() }
    reject("stale preview") { _ = try restore(original) }
    check(try bytes(key) == bad, "stale preview preserved original")
    defaults.set("preserve me", forKey: "unrelated-setting")
    defaults.set(Data("old legacy".utf8), forKey: key)
    check(try restore(next) == next, "explicit restore")
    check(try load() == next, "favorites phrases and provider IDs restored")
    let archive = store.recoveryArchives(key: key).first!
    check(try Data(contentsOf: archive) == bad, "exact corrupt archive")
    check(defaults.string(forKey: "unrelated-setting") == "preserve me", "unrelated prefs unchanged")
    check(defaults.data(forKey: key) == Data("old legacy".utf8), "legacy data unchanged by restore")
    var invalid = next; invalid.favorites[UUID().uuidString] = ["orphan"]
    let semantic = try JSONEncoder().encode(invalid)
    try put(semantic, key)
    check(try restore(next) == next, "semantic corruption restored")
    check(try store.recoveryArchives(key: key).contains { try Data(contentsOf: $0) == semantic }, "semantic original retained")
    try store.removeFile(key: key)
    reject("missing canonical is not fresh migration") { _ = try load() }
    check(try !store.filePresent(key: key), "no silent replacement")
    check(try restore(next) == next, "explicit missing canonical restore")
    check(store.recoveryArchives(key: key).count == 2, "no invented missing archive")
    try put(bad, key); try put(bad, journal)
    reject("journal blocks preview") { _ = try ConfigurationRecovery.candidate(in: store) }
    reject("journal blocks restore") { _ = try restore(next) }
    reject("journal blocks checkpoint") { try ConfigurationRecovery.checkpoint(next, in: store) }
    check(try bytes(journal) == bad && bytes(key) == bad, "journal and corrupt file unchanged")
    try store.removeFile(key: journal)
    try put(bad, backup)
    reject("corrupt backup blocked") { _ = try restore(next) }
    check(try bytes(key) == bad, "invalid backup cannot replace original")
    try put(semantic, backup)
    reject("semantically invalid backup blocked") { _ = try restore(next) }
    check(try bytes(key) == bad, "semantic backup cannot replace original")
    _ = try next.persisted(in: store)
    try ConfigurationRecovery.checkpoint(next, in: store)
    check(try ConfigurationRecovery.candidate(in: store) == next, "healthy canonical repairs corrupt backup")
    try put(Data(repeating: 0, count: ConfigurationSnapshot.maximumBytes + 1), key)
    reject("oversized canonical") { _ = try restore(next) }
    check(try bytes(key).count == ConfigurationSnapshot.maximumBytes + 1, "oversized canonical preserved")
    try store.removeFile(key: key); try fm.createDirectory(at: store.url(key), withIntermediateDirectories: false)
    reject("directory is not corrupt JSON") { _ = try restore(next) }
    check(try store.filePresent(key: key), "directory preserved")
    try store.removeFile(key: key); try fm.createSymbolicLink(at: store.url(key), withDestinationURL: archive)
    reject("symlink canonical not restored") { _ = try restore(next) }
    check(try Data(contentsOf: archive) == bad, "symlink target preserved")
    try store.removeFile(key: key); _ = try next.persisted(in: store)
    try store.removeFile(key: backup); try fm.createDirectory(at: store.url(backup), withIntermediateDirectories: false)
    reject("checkpoint write failure") { try ConfigurationRecovery.checkpoint(next, in: store) }
    check(try load() == next, "committed canonical retained on checkpoint failure")
    try store.removeFile(key: backup)
    try put(bad, key)
    reject("no backup, no reset") { _ = try restore(next) }
    check(try bytes(key) == bad, "existing damaged file retained without backup")
    let export = ConfigurationBackup(providers: next.providers, favorites: next.favorites, phrases: next.phrases,
      preferences: .init(theme: "经典蓝", fontSize: 23, speechRate: 0.5, speechPitch: 1, autoTextDirection: true, flipRemote: true))
    try put(bad, journal)
    reject("external restore blocked by journal") { _ = try ConfigurationRecovery.restoreFromExport(export, in: store) }
    check(try bytes(key) == bad && bytes(journal) == bad, "external failure preserves files")
    try store.removeFile(key: journal)
    var invalidExport = export; invalidExport.providers[0].name = ""
    reject("invalid external backup") { _ = try ConfigurationRecovery.restoreFromExport(invalidExport, in: store) }
    var secretExport = export; secretExport.providers[0].name = "sk-1234567890123456789012345"
    reject("suspect secret in external backup") { _ = try ConfigurationRecovery.restoreFromExport(secretExport, in: store) }
    check(try bytes(key) == bad, "bad backup cannot overwrite")
    let rebuilt = try ConfigurationRecovery.restoreFromExport(export, in: store)
    check(Set(rebuilt.providers.map(\.id)).isDisjoint(with: Set(next.providers.map(\.id))), "new provider identities")
    check(rebuilt.favorites[rebuilt.providers[0].id.uuidString] == ["custom-model"], "favorites remapped")
    check(rebuilt.phrases == next.phrases, "phrases retained")
    check(try load() == rebuilt, "external canonical restored")
    check(try store.recoveryArchives(key: key).contains { try Data(contentsOf: $0) == bad }, "external restore archives raw original")
    reject("external backup cannot replace healthy file") { _ = try ConfigurationRecovery.restoreFromExport(export, in: store) }
    check(try load() == rebuilt, "healthy canonical unchanged")
    try store.removeFile(key: key)
    let rebuiltMissing = try ConfigurationRecovery.restoreFromExport(export, in: store)
    check(try load() == rebuiltMissing, "explicit external restore without canonical")
    check(defaults.string(forKey: "unrelated-setting") == "preserve me", "preferences not altered by core")
    try store.removeFile(key: backup)
    try fm.createSymbolicLink(at: store.url(backup), withDestinationURL: store.url(key))
    reject("symlink checkpoint is not a trusted copy") { _ = try ConfigurationRecovery.candidate(in: store) }
    reject("checkpoint refresh refuses symlink") { try ConfigurationRecovery.checkpoint(rebuiltMissing, in: store) }
    check(try load() == rebuiltMissing, "symlink target canonical unchanged")
    print("Stage16I4Fix8: \(checks) assertions passed (real filesystem, no Keychain writes)")
  }
}
