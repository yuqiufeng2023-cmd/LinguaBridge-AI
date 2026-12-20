import Foundation
@main struct LegacyUsageMigrationProbe {
  static func main() async throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "LinguaBridge.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
    let storage = LocalJSONStorage(directory: dir, defaults: defaults)
    let key = "translationUsageV04"
    let bad = UsageReceipt(providerID: UUID(), provider: "example", model: "model", input: -1, output: 1)
    let bytes = try JSONEncoder().encode([bad])
    defaults.set(bytes, forKey: key)
    precondition(!fm.fileExists(atPath: storage.url(key).path))
    let snapshot = await UsageLedger(storage: storage).snapshot()
    let oldRemoved = defaults.data(forKey: key) == nil
    let newExists = fm.fileExists(atPath: storage.url(key).path)
    let migrated = try JSONDecoder().decode([UsageReceipt].self, from: Data(contentsOf: storage.url(key)))
    let badRetained = migrated.count == 1 && !migrated[0].hasValidCounts
    print("error=\(snapshot.hasError), empty=\(snapshot.items.isEmpty), legacyRemoved=\(oldRemoved), invalidFileCreated=\(newExists && badRetained)")
    precondition(snapshot.hasError && snapshot.items.isEmpty && oldRemoved && newExists && badRetained)
    print("CONFIRMED: invalid legacy data is migrated before semantic validation; no receipt is displayed.")
  }
}
