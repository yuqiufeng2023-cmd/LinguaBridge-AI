import Foundation

@main struct HistoryBoundedSmoke {
  static func main() throws {
    var checks = 0
    func check(_ condition: Bool, _ why: String) { precondition(condition, why); checks += 1 }
    func rejects(_ work: () throws -> Void) {
      do { try work(); fatalError("oversized history accepted") }
      catch is HistoryValidationError { checks += 1 }
      catch { fatalError("unexpected \(error)") }
    }
    let encoder = JSONEncoder(), decoder = JSONDecoder()
    let samples = ["", "中文、意大利语", "é e\u{301}", "👩‍👩‍👧‍👦", "\u{0}\u{1}\t\n\r", "https://example.test/\"\\", String(repeating: "a", count: 10000)]
    for (index, text) in samples.enumerated() {
      let a = Entry(date: Date(timeIntervalSinceReferenceDate: Double(index) + 0.125), original: text, translated: text, from: "it", to: "zh", model: "m", starred: index % 2 == 0 ? true : nil)
      for entries in [[Entry](), [a], [a, Entry(original: "b", translated: "c", from: "it", to: "zh", model: "m")]] {
        let expected = try encoder.encode(entries)
        let data = try HistoryTools.encodeBounded(entries, maximumBytes: expected.count)
        let actual = try decoder.decode([Entry].self, from: data)
        check(actual == entries, "semantic equality")
        check(data.count == expected.count, "exact encoded length")
        rejects { _ = try HistoryTools.encodeBounded(entries, maximumBytes: expected.count - 1) }
      }
    }
    let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
    let storage = LocalJSONStorage(directory: dir, defaults: defaults)
    let a = Entry(original: "原始记录", translated: "originale", from: "zh", to: "it", model: "m", starred: true)
    let previous = try HistoryTools.commit([a], previous: [], in: storage)
    let before = try Data(contentsOf: storage.url("history"))
    let large = String(repeating: "x", count: 2 * 1024 * 1024)
    let oversized = (0..<5).map { _ in Entry(original: large, translated: large, from: "it", to: "zh", model: "m") }
    try HistoryTools.validate(oversized) // valid per field, invalid aggregate
    rejects { _ = try HistoryTools.commit(oversized, previous: previous, in: storage) }
    let after = try Data(contentsOf: storage.url("history")); check(after == before, "failed size check leaves disk unchanged")
    let escaped = String(repeating: "\u{1}", count: 2 * 1024 * 1024)
    let escapedRows = [Entry(original: escaped, translated: escaped, from: "it", to: "zh", model: "m")]
    rejects { _ = try HistoryTools.commit(escapedRows, previous: previous, in: storage) }
    let afterEscape = try Data(contentsOf: storage.url("history")); check(afterEscape == before, "escaped oversized data leaves disk unchanged")
    let new = Entry(original: "nuovo", translated: "新", from: "it", to: "zh", model: "m")
    _ = try HistoryTools.commit([new,a], previous: previous, in: storage)
    let loaded = try HistoryTools.load(in: storage); check(loaded == [new,a], "retry valid commit preserves favorite")
    print("PASS Consolidated4: \(checks) exact encoded bounds, Unicode, escaped data, and real-file assertions")
  }
}
