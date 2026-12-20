import Foundation

@main struct Build110Stage16C3Smoke {
  static var checks = 0
  static func check(_ condition: Bool) { precondition(condition); checks += 1 }
  static func rejected(_ action: () throws -> Void) { do { try action(); fatalError("unexpected success") } catch { checks += 1 } }
  static func main() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let suite = "LinguaBridge.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let storage = LocalJSONStorage(directory: root, defaults: defaults)
    let provider = Provider(name: "Example", base: "https://example.com/v1", model: "model", mode: .chat)
    let prefs = BackupPreferences(theme: "经典蓝", fontSize: 23, speechRate: 0.5, speechPitch: 1, autoTextDirection: true, flipRemote: true)
    let b = ConfigurationBackup(providers: [provider], favorites: [provider.id.uuidString: ["model"]], phrases: SavedPhrase.starter, preferences: prefs)
    let data = try b.encoded(knownKeys: ["sentinel-private-token"])
    check(try ConfigurationBackup.decode(data).providers == [provider])
    let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    check(Set(object.keys) == ["version", "providers", "favorites", "phrases", "preferences"])
    let providers = object["providers"] as! [[String: Any]]
    check(Set(providers[0].keys) == ["id", "name", "base", "model", "mode"])
    let secret = "sentinel-private-token"
    var mutated = b; mutated.providers[0].name = secret
    rejected { _ = try mutated.encoded(knownKeys: [secret]) }
    mutated = b; mutated.providers[0].base = "https://example.com/\(secret)/v1"
    rejected { _ = try mutated.encoded(knownKeys: [secret]) }
    mutated.providers[0].base = "https://example.com/sentinel%2Dprivate%2Dtoken/v1"
    rejected { _ = try mutated.encoded(knownKeys: [secret]) }
    mutated = b; mutated.providers[0].model = secret
    rejected { _ = try mutated.encoded(knownKeys: [secret]) }
    mutated = b; mutated.favorites[provider.id.uuidString] = [secret]
    rejected { _ = try mutated.encoded(knownKeys: [secret]) }
    mutated = b; mutated.phrases[0].original = secret
    rejected { _ = try mutated.encoded(knownKeys: [secret]) }
    mutated = b; mutated.phrases[0].translated = "sk-" + String(repeating: "Z", count: 25)
    rejected { _ = try mutated.encoded() }
    rejected { _ = try ConfigurationBackup.decode(JSONEncoder().encode(mutated)) }
    mutated = b; mutated.phrases[0].title = "-----BEGIN PRIVATE KEY-----"
    rejected { _ = try mutated.encoded() }
    mutated = b; mutated.phrases[0].from = String(repeating: "x", count: 21)
    rejected { _ = try mutated.encoded() }
    mutated = b; mutated.preferences.textSource = "private-token"
    rejected { _ = try mutated.encoded(knownKeys: ["private-token"]) }
    mutated = b; mutated.version = 2
    rejected { _ = try mutated.encoded() }
    let full = (0..<300).map { i in SavedPhrase(title: "Phrase \(i)", original: "a", translated: "b", from: "it-IT", to: "zh-CN") }
    let details = b.mergePhraseDetails(existing: full)
    check(details.added == 0 && details.omitted == 5 && details.duplicates == 0 && details.phrases == full)
    let partial = b.mergePhraseDetails(existing: Array(full.prefix(298)))
    check(partial.added == 2 && partial.omitted == 3 && partial.phrases.count == 300)
    let duplicate = b.mergePhraseDetails(existing: SavedPhrase.starter)
    check(duplicate.added == 0 && duplicate.duplicates == 5 && duplicate.omitted == 0)
    let models = (0..<200).map { "m\($0)" }
    rejected { _ = try b.mergedProviders(existing: [provider], existingFavorites: [provider.id.uuidString: models]) }
    let initial = ConfigurationSnapshot(providers: [provider], favorites: [:], phrases: SavedPhrase.starter)
    _ = try initial.persisted(in: storage)
    let initialBytes = try Data(contentsOf: storage.url(ConfigurationSnapshot.key))
    var bad = initial; bad.providers.append(provider)
    rejected { _ = try bad.persisted(in: storage) }
    check(try Data(contentsOf: storage.url(ConfigurationSnapshot.key)) == initialBytes)
    bad = initial; bad.favorites[UUID().uuidString] = ["m"]
    rejected { _ = try bad.persisted(in: storage) }
    bad = initial; bad.providers[0].base = "http://public.example.com"
    rejected { _ = try bad.persisted(in: storage) }
    bad = initial; bad.phrases.append(bad.phrases[0])
    rejected { _ = try bad.persisted(in: storage) }
    let corrupt = try JSONEncoder().encode(bad)
    try corrupt.write(to: storage.url(ConfigurationSnapshot.key), options: .atomic)
    rejected { _ = try ConfigurationSnapshot.load(from: storage) }
    check(try Data(contentsOf: storage.url(ConfigurationSnapshot.key)) == corrupt)
    try initialBytes.write(to: storage.url(ConfigurationSnapshot.key), options: .atomic)
    check(try ConfigurationSnapshot.load(from: storage) == initial)
    check(try ConfigurationSnapshot.starter.persisted(in: storage) == .starter)
    print("Stage16C3: \(checks) assertions passed (production backup validation, secret checks, merge limits, actual filesystem)")
  }
}
