import Foundation

@main struct Build110Stage16C2Smoke {
  enum Failure: Error { case expected }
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
    let old = ConfigurationSnapshot.starter
    var next = old; next.providers[0].name += " updated"
    _ = try old.persisted(in: storage)
    var calls: [String] = []
    let write: (ConfigurationSnapshot) throws -> Void = { value in calls.append(value == old ? "old" : "new"); _ = try value.persisted(in: storage) }
    let read = { try ConfigurationSnapshot.load(from: storage) }
    check(ConfigurationSnapshot.commit(previous: old, next: next, write: { _ in calls.append("write failed"); throw Failure.expected }, credentialChange: { calls.append("key") }) == .writeFailed)
    check(calls == ["write failed"]); check(try read() == old)
    calls = []
    check(ConfigurationSnapshot.commit(previous: old, next: next, write: write, credentialChange: { calls.append("key failed"); throw Failure.expected }) == .credentialFailed)
    check(calls == ["new", "key failed", "old"]); check(try read() == old)
    calls = []
    check(ConfigurationSnapshot.commit(previous: old, next: next, write: { value in if value == old { calls.append("rollback failed"); throw Failure.expected }; try write(value) }, credentialChange: { calls.append("key failed"); throw Failure.expected }) == .rollbackFailed)
    check(calls == ["new", "key failed", "rollback failed"]); check(try read() == next)
    _ = try old.persisted(in: storage); calls = []
    check(ConfigurationSnapshot.commit(previous: old, next: next, write: write, credentialChange: { calls.append("key") }) == .committed)
    check(calls == ["new", "key"]); check(try read() == next)
    calls = []
    check(ConfigurationSnapshot.commit(previous: next, next: next, write: write, credentialChange: { calls.append("key") }) == .committed)
    check(calls == ["key"])
    calls = []
    check(ConfigurationSnapshot.commit(previous: next, next: next, write: write, credentialChange: { calls.append("key failed"); throw Failure.expected }) == .credentialFailed)
    check(calls == ["key failed"]); check(try read() == next)
    let make = { Entry(original: "原文", translated: "译文", from: "it", to: "zh", model: "m", starred: true) }
    let stars = (0..<500).map { _ in make() }
    try HistoryTools.validateChange(stars, previous: []); checks += 1
    let over = stars + [make()]
    rejected { try HistoryTools.validateChange(over, previous: stars) }
    try HistoryTools.validateChange(over, previous: over); checks += 1
    try HistoryTools.validateChange(stars, previous: over); checks += 1
    rejected { try HistoryTools.validateChange(over + [make()], previous: over) }
    rejected { try HistoryTools.validate([stars[0], stars[0]]) }
    rejected { try HistoryTools.validate([Entry(original: "a", translated: "b", from: String(repeating: "x", count: 4097), to: "zh", model: "m")]) }
    rejected { try HistoryTools.validate([Entry(original: String(repeating: "a", count: 2 * 1024 * 1024 + 1), translated: "b", from: "it", to: "zh", model: "m")]) }
    rejected { try HistoryTools.validate((0...5000).map { _ in make() }) }
    let load = { try HistoryTools.load(existing: { try storage.existing([Entry].self, key: "history", maximumBytes: HistoryTools.maximumBytes) }, legacy: { defaults.data(forKey: "history") }, save: { try storage.save($0, key: "history", maximumBytes: HistoryTools.maximumBytes) }) }
    check(try load().isEmpty)
    let duplicate = try JSONEncoder().encode([stars[0], stars[0]])
    defaults.set(duplicate, forKey: "history")
    rejected { _ = try load() }; check(defaults.data(forKey: "history") == duplicate); check(!fm.fileExists(atPath: storage.url("history").path))
    defaults.set(try JSONEncoder().encode(over), forKey: "history")
    check(try load().count == 501); check(defaults.data(forKey: "history") == nil)
    let corrupt = Data("invalid".utf8); try corrupt.write(to: storage.url("history"), options: .atomic)
    rejected { _ = try load() }; check(try Data(contentsOf: storage.url("history")) == corrupt)
    let large = Data(repeating: 32, count: HistoryTools.maximumBytes + 1); try large.write(to: storage.url("history"), options: .atomic)
    rejected { _ = try load() }; check(try Data(contentsOf: storage.url("history")).count == large.count)
    print("Stage16C2: \(checks) assertions passed (real file I/O, simulated Keychain outcomes, history capacity and invalid migration)")
  }
}
