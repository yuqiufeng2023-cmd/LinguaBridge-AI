import Foundation

@main @MainActor struct Build110Stage16I4Fix3Smoke {
  enum Failure: Error { case expected }
  static var checks = 0
  static func check(_ value: Bool, _ label: String) { precondition(value, label); checks += 1 }
  static func reject(_ label: String, _ action: () throws -> Void) {
    do { try action(); fatalError("unexpected success: \(label)") } catch { checks += 1 }
  }
  static func main() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "LinguaBridge.fix3." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let store = LocalJSONStorage(directory: root, defaults: defaults)
    let journal = ConfigurationCredentialIntent.storageKey
    let old = ConfigurationSnapshot.starter
    var next = old; next.providers[0].name += " revised"
    let provider = next.providers[0]
    let edit = ConfigurationCredentialEdit(provider: provider, value: "test-key-fix3-12345")
    let clear = ConfigurationCredentialEdit(provider: provider, value: "")
    var marker: UUID? = nil
    var present = true
    var inaccessible = false
    var changes = 0
    let applied: (ConfigurationCredentialIntent) throws -> Bool = { intent in
      if inaccessible { throw Failure.expected }
      return intent.clears ? !present : present && marker == intent.id
    }
    let mutate: (ConfigurationCredentialEdit, UUID) throws -> Void = { edit, id in
      changes += 1
      let bytes = try Data(contentsOf: store.url(journal))
      check(!String(decoding: bytes, as: UTF8.self).contains("test-key-fix3-12345"), "no key in journal")
      check(try store.filePresent(key: journal), "intent precedes key")
      marker = id; present = !edit.value.isEmpty
    }
    func reset() throws {
      try store.removeFile(key: journal); _ = try old.persisted(in: store)
      marker = nil; present = true; inaccessible = false; changes = 0
    }
    func intent(_ clears: Bool = false, previous: ConfigurationSnapshot? = nil, target: ConfigurationSnapshot? = nil) throws -> ConfigurationCredentialIntent {
      let i = ConfigurationCredentialIntent(id: UUID(), providerID: provider.id, clears: clears, previous: previous ?? old, next: target ?? next)
      try store.save(i, key: journal, maximumBytes: ConfigurationCredentialIntent.maximumBytes); return i
    }
    func current() throws -> ConfigurationSnapshot { try ConfigurationSnapshot.load(from: store) }
    check(try !store.filePresent(key: journal), "absent directory")
    try reset()
    check(try ConfigurationCredentialTransaction.commit(previous: old, next: next, edit: edit, in: store, mutate: mutate, applied: applied), "commit")
    check(try current() == next, "committed config"); check(changes == 1, "single key update"); check(try !store.filePresent(key: journal), "removed")
    try reset()
    check(try !ConfigurationCredentialTransaction.commit(previous: old, next: next, edit: edit, in: store, mutate: { _, _ in throw Failure.expected }, applied: applied), "failed key")
    check(try current() == old, "old unchanged"); check(try !store.filePresent(key: journal), "failed intent removed")
    try reset(); _ = try intent()
    check(try ConfigurationCredentialTransaction.recover(in: store, applied: applied) == old, "crash before key")
    check(try !store.filePresent(key: journal), "cleanup before key")
    try reset(); let afterKey = try intent(); marker = afterKey.id
    check(try ConfigurationCredentialTransaction.recover(in: store, applied: applied) == next, "crash after key")
    check(try current() == next, "roll forward"); check(try !store.filePresent(key: journal), "cleanup after key")
    try reset(); let afterFile = try intent(); marker = afterFile.id; _ = try next.persisted(in: store)
    check(try ConfigurationCredentialTransaction.recover(in: store, applied: applied) == next, "crash after file")
    check(try !store.filePresent(key: journal), "idempotent cleanup")
    try reset(); let locked = try intent(); marker = locked.id; inaccessible = true
    reject("locked") { _ = try ConfigurationCredentialTransaction.recover(in: store, applied: applied) }
    check(try current() == old, "locked keeps old"); check(try store.filePresent(key: journal), "locked keeps journal")
    reject("second edit") { _ = try ConfigurationCredentialTransaction.commit(previous: old, next: next, edit: edit, in: store, mutate: mutate, applied: applied) }
    check(changes == 0, "no second mutation"); inaccessible = false
    check(try ConfigurationCredentialTransaction.recover(in: store, applied: applied) == next, "unlock recovers")
    try reset(); let mismatch = try intent(); marker = mismatch.id
    var unrelated = old; unrelated.providers[1].name += " unrelated"; _ = try unrelated.persisted(in: store)
    reject("divergence") { _ = try ConfigurationCredentialTransaction.recover(in: store, applied: applied) }
    check(try current() == unrelated, "unrelated preserved"); check(try store.filePresent(key: journal), "divergence retained")
    try reset(); _ = try intent(); _ = try next.persisted(in: store)
    reject("new without marker") { _ = try ConfigurationCredentialTransaction.recover(in: store, applied: applied) }
    check(try current() == next, "no guessed rollback")
    try reset(); _ = try intent(true); present = false
    check(try ConfigurationCredentialTransaction.recover(in: store, applied: applied) == next, "clear completed")
    try reset(); _ = try intent(true)
    check(try ConfigurationCredentialTransaction.recover(in: store, applied: applied) == old, "clear not started")
    try reset(); check(try ConfigurationCredentialTransaction.commit(previous: old, next: next, edit: clear, in: store, mutate: mutate, applied: applied), "clear committed")
    check(!present, "clear absent"); check(try current() == next, "clear config")
    try reset(); var invalid = next; invalid.providers[0].name = ""
    reject("invalid snapshot") { _ = try ConfigurationCredentialTransaction.commit(previous: old, next: invalid, edit: edit, in: store, mutate: mutate, applied: applied) }
    check(changes == 0, "invalid no mutate"); check(try !store.filePresent(key: journal), "invalid no intent")
    try reset(); let corrupt = Data("not JSON".utf8); try corrupt.write(to: store.url(journal))
    reject("corrupt journal") { _ = try ConfigurationCredentialTransaction.recover(in: store, applied: applied) }
    check(try Data(contentsOf: store.url(journal)) == corrupt, "corrupt preserved"); check(try current() == old, "old preserved")
    try reset(); let same = ConfigurationCredentialEdit(provider: old.providers[0], value: edit.value)
    check(try ConfigurationCredentialTransaction.commit(previous: old, next: old, edit: same, in: store, mutate: mutate, applied: applied), "key only edit")
    check(try current() == old, "same snapshot")
    try reset(); check(try ConfigurationCredentialTransaction.commit(previous: old, next: next, edit: edit, in: store, mutate: { e, id in try mutate(e, id); throw Failure.expected }, applied: applied), "reported failure after actual key update")
    check(try current() == next, "confirmed by marker not error")
    let historyKey = "history"
    reject("missing history") { _ = try HistoryTools.archiveInvalidCanonical(in: store) }
    let entry = Entry(original: "hello", translated: "ciao", from: "en", to: "it", model: "m")
    let good = try JSONEncoder().encode([entry])
    try good.write(to: store.url(historyKey))
    reject("valid history must not reset") { _ = try HistoryTools.archiveInvalidCanonical(in: store) }
    check(try Data(contentsOf: store.url(historyKey)) == good, "valid exact bytes")
    check(store.recoveryArchives(key: historyKey).isEmpty, "no archive for valid input")
    defaults.set(good, forKey: historyKey)
    try corrupt.write(to: store.url(historyKey))
    let archive = try HistoryTools.archiveInvalidCanonical(in: store)
    check(try Data(contentsOf: archive) == corrupt, "exact corrupt archive")
    check(try store.existing([Entry].self, key: historyKey, maximumBytes: HistoryTools.maximumBytes)?.isEmpty == true, "new empty history")
    check(defaults.data(forKey: historyKey) == good, "legacy retained")
    check(store.recoveryArchives(key: historyKey) == [archive], "archive discoverable")
    try store.save([entry], key: historyKey, maximumBytes: HistoryTools.maximumBytes)
    check(try store.existing([Entry].self, key: historyKey)?.first?.id == entry.id, "new history usable")
    let duplicate = try JSONEncoder().encode([entry, entry]); try duplicate.write(to: store.url(historyKey))
    let semanticArchive = try HistoryTools.archiveInvalidCanonical(in: store)
    check(try Data(contentsOf: semanticArchive) == duplicate, "semantic corruption archived")
    check(Set(store.recoveryArchives(key: historyKey)) == Set([archive, semanticArchive]), "multiple archives retained")
    try Data(repeating: 1, count: HistoryTools.maximumBytes + 1).write(to: store.url(historyKey))
    reject("oversized history") { _ = try HistoryTools.archiveInvalidCanonical(in: store) }
    check(try Data(contentsOf: store.url(historyKey)).count == HistoryTools.maximumBytes + 1, "oversize preserved")
    try store.removeFile(key: historyKey)
    try fm.createSymbolicLink(at: store.url(historyKey), withDestinationURL: archive)
    reject("symlink history") { _ = try HistoryTools.archiveInvalidCanonical(in: store) }
    check(try Data(contentsOf: archive) == corrupt, "symlink target preserved")
    try store.removeFile(key: historyKey)
    try good.write(to: store.url(historyKey))
    try store.deleteRecoveryArchives(key: historyKey)
    check(store.recoveryArchives(key: historyKey).isEmpty, "explicit archive deletion")
    check(try Data(contentsOf: store.url(historyKey)) == good, "archive deletion preserves active history")
    try reset()
    let pendingWrite = try intent(); marker = pendingWrite.id
    try store.removeFile(key: ConfigurationSnapshot.key)
    try fm.createDirectory(at: store.url(ConfigurationSnapshot.key), withIntermediateDirectories: false)
    reject("unreadable canonical after key") { _ = try ConfigurationCredentialTransaction.recover(in: store, applied: applied) }
    check(try store.filePresent(key: journal), "pending preserved after canonical I/O failure")
    try fm.removeItem(at: store.url(ConfigurationSnapshot.key)); _ = try old.persisted(in: store)
    check(try ConfigurationCredentialTransaction.recover(in: store, applied: applied) == next, "recover when storage usable again")
    print("Stage16I4Fix3: \(checks) assertions passed (real filesystem, simulated Keychain and interruption boundaries)")
  }
}
