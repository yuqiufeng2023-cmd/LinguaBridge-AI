import Foundation

@main struct Build110Stage16C1Smoke {
  static func main() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let suite = "LinguaBridge.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let storage = LocalJSONStorage(directory: root, defaults: defaults)
    let p = Provider(name: "Test", base: "https://example.com/v1", model: "model", mode: .chat)
    let legacy = ConfigurationSnapshot(providers: [p], favorites: [p.id.uuidString: ["model"]], phrases: SavedPhrase.starter)
    try storage.save(legacy.providers, key: "providers")
    try storage.save(legacy.favorites, key: "favoriteModelsV04")
    defaults.set(try JSONEncoder().encode(legacy.phrases), forKey: "savedPhrasesV07")
    let migrated = try ConfigurationSnapshot.load(from: storage)
    precondition(migrated == legacy)
    precondition(fm.fileExists(atPath: storage.url("providers").path))
    precondition(!fm.fileExists(atPath: storage.url("savedPhrasesV07").path))
    precondition(defaults.data(forKey: "savedPhrasesV07") != nil)
    var next = legacy
    next.providers[0].name = "Updated"
    next.favorites[p.id.uuidString] = ["new-model"]
    next.phrases = []
    let saved = try next.persisted(in: storage)
    precondition(saved == next)
    let restarted = try ConfigurationSnapshot.load(from: storage)
    precondition(restarted == next)
    let oldProviders = try storage.load([Provider].self, key: "providers", empty: [])
    precondition(oldProviders == legacy.providers)
    let committedBytes = try Data(contentsOf: storage.url(ConfigurationSnapshot.key))
    var invalid = next
    invalid.providers[0].temperature = .nan
    precondition((try? invalid.persisted(in: storage)) == nil)
    let afterEncodeFailure = try Data(contentsOf: storage.url(ConfigurationSnapshot.key))
    precondition(afterEncodeFailure == committedBytes)
    let blocked = root.appendingPathComponent("blocked")
    try Data([1]).write(to: blocked)
    let unwritable = LocalJSONStorage(directory: blocked, defaults: defaults)
    precondition((try? next.persisted(in: unwritable)) == nil)
    let afterWriteFailure = try ConfigurationSnapshot.load(from: storage)
    precondition(afterWriteFailure == next)
    let corrupt = Data("not JSON".utf8)
    try corrupt.write(to: storage.url(ConfigurationSnapshot.key), options: .atomic)
    precondition((try? ConfigurationSnapshot.load(from: storage)) == nil)
    let afterCorruption = try Data(contentsOf: storage.url(ConfigurationSnapshot.key))
    precondition(afterCorruption == corrupt)
    let oversized = Data(repeating: 32, count: ConfigurationSnapshot.maximumBytes + 1)
    try oversized.write(to: storage.url(ConfigurationSnapshot.key), options: .atomic)
    precondition((try? ConfigurationSnapshot.load(from: storage)) == nil)
    let oversizedLength = try storage.url(ConfigurationSnapshot.key).resourceValues(forKeys: [.fileSizeKey]).fileSize
    precondition(oversizedLength == oversized.count)
    try fm.removeItem(at: storage.url(ConfigurationSnapshot.key))
    let migratedAgain = try ConfigurationSnapshot.load(from: storage)
    precondition(migratedAgain == legacy)
    print("Stage16C1: 16 assertions passed (real Foundation file I/O, migration, failed encoding/write, corruption, byte cap)")
  }
}
