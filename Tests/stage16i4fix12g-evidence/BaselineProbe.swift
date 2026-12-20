import Foundation
@main struct BaselineProbe {
  static func main() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "LinguaBridge.Fix12GBaseline.\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
    let storage = LocalJSONStorage(directory: dir, defaults: defaults)
    defaults.set("not data", forKey: "history")
    let loaded = try HistoryTools.load(existing: { try storage.existing([Entry].self, key: "history", maximumBytes: HistoryTools.maximumBytes) }, legacy: { storage.legacyData(forKey: "history") }, save: { try storage.save($0, key: "history", maximumBytes: HistoryTools.maximumBytes) })
    precondition(loaded.isEmpty)
    let a = Entry(original: "ciao", translated: "你好", from: "it", to: "zh", model: "a")
    try HistoryTools.validateChange([a], previous: loaded)
    _ = try HistoryTools.persisted([a]) { try storage.save($0, key: "history", maximumBytes: HistoryTools.maximumBytes) }
    precondition(defaults.object(forKey: "history") == nil)
    print("REPRODUCED: old production history load/write pattern treated wrong-type legacy as empty and removed it")
    var starred = a; starred.starred = true
    try storage.save([starred], key: "history")
    try HistoryTools.validateChange([a], previous: [a])
    _ = try HistoryTools.persisted([a]) { try storage.save($0, key: "history", maximumBytes: HistoryTools.maximumBytes) }
    let latest = try storage.existing([Entry].self, key: "history")
    precondition(latest?.first?.starred != true)
    print("REPRODUCED: old production commit pattern overwrote a newer favorite")
  }
}
