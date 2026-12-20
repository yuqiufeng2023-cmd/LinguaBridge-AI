import Foundation
@main struct HistoryMigrationBoundaryProbe {
  static func main() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "LinguaBridge.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
    let storage = LocalJSONStorage(directory: dir, defaults: defaults)
    let key = "history"
    let entry = Entry(original: "Buongiorno", translated: "你好", from: "it", to: "zh", model: "test", starred: true)
    func load() throws -> [Entry] {
      try HistoryTools.load(existing: { try storage.existing([Entry].self, key: key, maximumBytes: HistoryTools.maximumBytes) }, legacy: { storage.legacyData(forKey: key) }, save: { try storage.save($0, key: key, maximumBytes: HistoryTools.maximumBytes) })
    }
    func mustReject(_ operation: () throws -> [Entry]) {
      do { _ = try operation(); fatalError("invalid history accepted") } catch { print("rejected: \(error)") }
    }
    let bad = try JSONEncoder().encode([entry, entry])
    defaults.set(bad, forKey: key)
    mustReject(load)
    precondition(defaults.data(forKey: key) == bad && !fm.fileExists(atPath: storage.url(key).path))
    print("PASS invalid legacy retained, no canonical file created")
    let valid = try JSONEncoder().encode([entry])
    defaults.set(valid, forKey: key)
    let loaded = try load()
    precondition(loaded.map(\.id) == [entry.id] && loaded.first?.starred == true && defaults.data(forKey: key) == nil)
    print("PASS valid migration preserves ID and star; removes legacy after write")
    let corrupt = Data("not JSON".utf8)
    try corrupt.write(to: storage.url(key), options: .atomic)
    defaults.set(valid, forKey: key)
    mustReject(load)
    let actual = try Data(contentsOf: storage.url(key))
    precondition(actual == corrupt && defaults.data(forKey: key) == valid)
    print("PASS corrupt canonical blocks fallback and preserves both copies")
  }
}
