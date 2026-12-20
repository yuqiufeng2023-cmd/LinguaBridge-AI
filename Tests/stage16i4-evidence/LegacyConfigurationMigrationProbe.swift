import Foundation
@main struct LegacyConfigurationMigrationProbe {
  static func main() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "LinguaBridge.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
    let storage = LocalJSONStorage(directory: dir, defaults: defaults)
    let p = Provider(name: "Example", base: "https://example.com/v1", model: "test", mode: .responses)
    let orphan = UUID().uuidString
    let keys = ["providers", "favoriteModelsV04", "savedPhrasesV07"]
    let enc = JSONEncoder()
    defaults.set(try enc.encode([p]), forKey: keys[0])
    defaults.set(try enc.encode([orphan: ["test"]]), forKey: keys[1])
    defaults.set(try enc.encode(SavedPhrase.starter), forKey: keys[2])
    var rejected = false
    do { _ = try ConfigurationSnapshot.load(from: storage) } catch { rejected = true; print("rejected: \(error)") }
    let oldRemoved = keys.allSatisfy { defaults.data(forKey: $0) == nil }
    let filesCreated = keys.allSatisfy { fm.fileExists(atPath: storage.url($0).path) }
    let canonicalAbsent = !fm.fileExists(atPath: storage.url(ConfigurationSnapshot.key).path)
    let orphanRetained = try storage.existing([String: [String]].self, key: keys[1]) == [orphan: ["test"]]
    print("rejected=\(rejected), legacyRemoved=\(oldRemoved), intermediateFilesCreated=\(filesCreated), canonicalAbsent=\(canonicalAbsent), orphanRetained=\(orphanRetained)")
    precondition(rejected && oldRemoved && filesCreated && canonicalAbsent && orphanRetained)
    print("CONFIRMED: all legacy defaults are migrated before aggregate semantic validation; original values remain in intermediate JSON files, not a canonical snapshot.")
  }
}
