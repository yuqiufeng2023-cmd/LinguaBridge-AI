import Foundation

@main struct Fix12GSmoke {
  static func main() async throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "LinguaBridge.Fix12G.\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
    let storage = LocalJSONStorage(directory: dir, defaults: defaults)
    var count = 0
    func check(_ condition: Bool, _ message: String) {
      precondition(condition, message); count += 1
    }
    let a = Entry(original: "ciao", translated: "你好", from: "it", to: "zh", model: "a")
    let b = Entry(original: "grazie", translated: "谢谢", from: "it", to: "zh", model: "b")
    defaults.set("not data", forKey: "history")
    do { _ = try HistoryTools.load(in: storage); fatalError("bad legacy accepted") } catch { count += 1 }
    check(defaults.string(forKey: "history") == "not data", "legacy preserved")
    check(!fm.fileExists(atPath: storage.url("history").path), "no file created")
    do { _ = try HistoryTools.commit([a], previous: [], in: storage); fatalError("bad legacy overwritten") } catch is HistoryConflictError { count += 1 }
    defaults.removeObject(forKey: "history")
    let empty = try HistoryTools.load(in: storage); check(empty.isEmpty, "fresh store")
    defaults.set(try JSONEncoder().encode([a]), forKey: "history")
    let migrated = try HistoryTools.load(in: storage)
    check(migrated == [a], "legacy migrates exactly")
    check(defaults.object(forKey: "history") == nil, "legacy removed only after save")
    var starred = a; starred.starred = true
    let changed = try HistoryTools.commit([starred], previous: migrated, in: storage)
    check(changed == [starred], "new favorite saved")
    let bytes = try Data(contentsOf: storage.url("history"))
    do { _ = try HistoryTools.commit([b, a], previous: migrated, in: storage); fatalError("stale update accepted") } catch is HistoryConflictError { count += 1 }
    let afterConflict = try Data(contentsOf: storage.url("history")); check(afterConflict == bytes, "stale write preserves favorite bytes")
    let latest = try HistoryTools.load(in: storage); check(latest == [starred], "reload updated favorite")
    let merged = try HistoryTools.mergingNew([a,b,b], into: latest)
    check(merged == [b,starred], "stable ID retry preserves favorite")
    let saved = try HistoryTools.commit(merged, previous: latest, in: storage)
    check(saved == merged, "normal commit")
    let invalid = Data("not JSON".utf8); try invalid.write(to: storage.url("history"))
    do { _ = try HistoryTools.commit([], previous: saved, in: storage); fatalError("corrupt disk overwritten") } catch is HistoryConflictError { count += 1 }
    let stillInvalid = try Data(contentsOf: storage.url("history")); check(stillInvalid == invalid, "corrupt bytes preserved")
    try storage.save(saved, key: "history", maximumBytes: HistoryTools.maximumBytes)
    try storage.removeFile(key: "history")
    do { _ = try HistoryTools.commit([a], previous: saved, in: storage); fatalError("deleted history resurrected") } catch is HistoryConflictError { count += 1 }
    let clean = try HistoryTools.load(in: storage); check(clean.isEmpty, "deleted history remains absent")
    let first = try HistoryTools.commit([a], previous: [], in: storage); check(first == [a], "new history works")
    do { _ = try HistoryTools.commit([a,a], previous: first, in: storage); fatalError("duplicate accepted") } catch is HistoryValidationError { count += 1 }
    let unchanged = try HistoryTools.load(in: storage); check(unchanged == first, "validation failure preserves valid file")
    // Race two writers through the actual shared transaction lock: exactly one may commit.
    let successes = await withTaskGroup(of: Bool.self, returning: Int.self) { group in
      for next in [[b,a], [starred]] {
        group.addTask { (try? HistoryTools.commit(next, previous: first, in: storage)) != nil }
      }
      var n = 0; for await ok in group { if ok { n += 1 } }; return n
    }
    check(successes == 1, "compare-and-commit allows only one writer")
    let winner = try HistoryTools.load(in: storage); check(winner == [b,a] || winner == [starred], "winner persisted")
    print("PASS Fix12G: \(count) history assertions using real files and shared transaction lock")
  }
}
