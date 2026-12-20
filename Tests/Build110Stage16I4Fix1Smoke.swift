import Foundation

@main struct Build110Stage16I4Fix1Smoke {
  static func main() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "LinguaBridge.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let storage = LocalJSONStorage(directory: root, defaults: defaults)
    let enc = JSONEncoder()
    var count = 0
    func check(_ condition: Bool, _ label: String) { precondition(condition, label); count += 1; print("PASS \(label)") }
    func rejects(_ label: String, _ operation: () throws -> Void) {
      do { try operation(); fatalError("unexpected success: \(label)") }
      catch { check(true, label) }
    }
    let provider = Provider(name: "Example", base: "https://example.com/v1", model: "test", mode: .responses)
    let good = UsageReceipt(providerID: provider.id, provider: provider.name, model: provider.model, input: 5, output: 9)
    let bad = UsageReceipt(providerID: provider.id, provider: provider.name, model: provider.model, input: -1, output: 9)
    let usageKey = "translationUsageV04"
    let invalid = try enc.encode([bad])
    let valid = try enc.encode([good])
    defaults.set(invalid, forKey: usageKey)
    let ledger = UsageLedger(storage: storage)
    let badSnapshot = await ledger.snapshot()
    check(badSnapshot.hasError && badSnapshot.items.isEmpty, "R01 invalid legacy usage rejected")
    check(defaults.data(forKey: usageKey) == invalid && !fm.fileExists(atPath: storage.url(usageKey).path), "R01 rejected migration preserves exact legacy bytes and creates no file")
    await ledger.record(good)
    check(defaults.data(forKey: usageKey) == invalid && !fm.fileExists(atPath: storage.url(usageKey).path), "R01 recording cannot overwrite rejected legacy usage")
    defaults.set("unexpected legacy type", forKey: usageKey)
    let wrong = await UsageLedger(storage: storage).snapshot()
    check(wrong.hasError && defaults.string(forKey: usageKey) == "unexpected legacy type", "wrong legacy defaults type is not treated as absence")
    defaults.set(valid, forKey: usageKey)
    let migrated = await UsageLedger(storage: storage).snapshot()
    check(!migrated.hasError && migrated.items.count == 1 && migrated.items[0].input == 5 && migrated.items[0].output == 9, "R01 valid migration")
    check(defaults.data(forKey: usageKey) == nil && fm.fileExists(atPath: storage.url(usageKey).path), "R01 cleanup only after successful write")
    try invalid.write(to: storage.url(usageKey), options: .atomic)
    defaults.set(valid, forKey: usageKey)
    let existing = await UsageLedger(storage: storage).snapshot()
    check(existing.hasError && existing.items.isEmpty, "R01 invalid canonical rejects fallback")
    check(try Data(contentsOf: storage.url(usageKey)) == invalid && defaults.data(forKey: usageKey) == valid, "R01 invalid canonical and legacy preserved")
    let blocked = root.appendingPathComponent("blocked")
    try Data([1]).write(to: blocked)
    let failed = await UsageLedger(storage: LocalJSONStorage(directory: blocked, defaults: defaults)).snapshot()
    check(failed.hasError && defaults.data(forKey: usageKey) == valid, "R01 failed write retains original defaults")
    let keys = ["providers", "favoriteModelsV04", "savedPhrasesV07"]
    let config = ConfigurationSnapshot(providers: [provider], favorites: [provider.id.uuidString: ["test"]], phrases: SavedPhrase.starter)
    let badValues = [try enc.encode(config.providers), try enc.encode([UUID().uuidString: ["test"]]), try enc.encode(config.phrases)]
    let goodValues = [try enc.encode(config.providers), try enc.encode(config.favorites), try enc.encode(config.phrases)]
    func set(_ values: [Data]) { for (key, value) in zip(keys, values) { defaults.set(value, forKey: key) } }
    func preserved(_ values: [Data]) -> Bool { zip(keys, values).allSatisfy { defaults.data(forKey: $0.0) == $0.1 } }
    func noIntermediate() -> Bool { keys.allSatisfy { !fm.fileExists(atPath: storage.url($0).path) } }
    set(badValues)
    rejects("R02 orphan favorite rejected") { _ = try ConfigurationSnapshot.load(from: storage) }
    check(preserved(badValues) && noIntermediate() && !fm.fileExists(atPath: storage.url(ConfigurationSnapshot.key).path), "R02 all invalid legacy bytes retained, no partial migration")
    defaults.set("unexpected", forKey: keys[1])
    rejects("R02 wrong legacy type rejected") { _ = try ConfigurationSnapshot.load(from: storage) }
    check(defaults.string(forKey: keys[1]) == "unexpected" && noIntermediate(), "R02 wrong legacy type retained")
    set(goodValues)
    rejects("R02 canonical write failure") { _ = try ConfigurationSnapshot.load(from: LocalJSONStorage(directory: blocked, defaults: defaults)) }
    check(preserved(goodValues) && noIntermediate(), "R02 failed canonical write preserves all legacy defaults")
    check(try ConfigurationSnapshot.load(from: storage) == config, "R02 successful canonical migration")
    check(preserved(goodValues) && noIntermediate(), "R02 successful canonical migration retains recovery originals without extra intermediate files")
    set(badValues)
    check(try ConfigurationSnapshot.load(from: storage) == config && preserved(badValues), "R02 canonical always preferred without touching legacy data")
    try fm.removeItem(at: storage.url(ConfigurationSnapshot.key))
    try badValues[1].write(to: storage.url(keys[1]))
    set(goodValues)
    rejects("R02 invalid intermediate refuses fallback to valid old default") { _ = try ConfigurationSnapshot.load(from: storage) }
    check(try Data(contentsOf: storage.url(keys[1])) == badValues[1] && preserved(goodValues), "R02 invalid intermediate and defaults both preserved")
    try goodValues[1].write(to: storage.url(keys[1]), options: .atomic)
    check(try ConfigurationSnapshot.load(from: storage) == config, "R02 mixed intermediate/default migration")
    check(try Data(contentsOf: storage.url(keys[1])) == goodValues[1] && preserved(goodValues), "R02 intermediate recovery file remains unchanged")
    let file = root.appendingPathComponent("file.json")
    let original = Data(repeating: 65, count: 1_500_000)
    let replacement = Data(repeating: 66, count: original.count)
    let limit = ConfigurationBackup.maximumBytes
    try original.write(to: file)
    check(try OCRPhotoImport.read(file, limit: limit) == original, "R03 stable file read")
    func mutation(_ label: String, at call: Int = 3, _ change: () throws -> Void) throws {
      try original.write(to: file, options: .atomic)
      var calls = 0
      do {
        _ = try OCRPhotoImport.read(file, limit: limit) { calls += 1; if calls == call { try change() } }
        fatalError("mutation accepted: \(label)")
      } catch OCRPhotoImport.Failure.changed { check(true, label) }
    }
    func rewrite(_ bytes: Data) throws {
      let writer = try FileHandle(forWritingTo: file)
      defer { try? writer.close() }
      try writer.write(contentsOf: bytes); try writer.synchronize()
    }
    try mutation("R03 same-length in-place mutation rejected") { try rewrite(replacement) }
    try mutation("R03 same-length mutation with restored mtime rejected by ctime") {
      let modified = try fm.attributesOfItem(atPath: file.path)[.modificationDate] as! Date
      try rewrite(replacement)
      try fm.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
    }
    try mutation("R03 final cancellation-check callback mutation rejected", at: 5) { try rewrite(replacement) }
    try mutation("R03 same-length atomic path replacement rejected") { try replacement.write(to: file, options: .atomic) }
    try mutation("R03 truncation rejected") {
      let writer = try FileHandle(forWritingTo: file); defer { try? writer.close() }; try writer.truncate(atOffset: 1_100_000)
    }
    try mutation("R03 growth rejected") {
      let writer = try FileHandle(forWritingTo: file); defer { try? writer.close() }; try writer.seekToEnd(); try writer.write(contentsOf: Data([1]))
    }
    print("PASS \(count) real file/defaults regression cases")
  }
}
