import Foundation

@main struct UsageSmoke {
  static func main() async {
    let p = Provider(name: "Mock", base: "https://example.org/v1", model: "m", mode: .chat)
    let a = UsageReceipt.parse(
      provider: p, json: ["usage": ["input_tokens": 1000, "output_tokens": 500]])
    precondition(a.input == 1000 && a.output == 500 && a.model == "m")
    precondition(abs((a.estimate(inputRate: 2, outputRate: 10) ?? -1) - 0.007) < 0.0000001)
    let b = UsageReceipt.parse(
      provider: p, json: ["usage": ["prompt_tokens": 21, "completion_tokens": 9]])
    precondition(b.input == 21 && b.output == 9)
    let c = UsageReceipt.parse(
      provider: p,
      json: [
        "usageMetadata": [
          "promptTokenCount": 40, "candidatesTokenCount": 15, "thoughtsTokenCount": 5,
        ]
      ])
    precondition(c.input == 40 && c.output == 20)
    let d = UsageReceipt.parse(provider: p, json: [:])
    precondition(
      d.input == nil && d.output == nil && d.estimate(inputRate: 2, outputRate: 10) == nil)
    let e = UsageReceipt.parse(
      provider: p, json: ["usage": ["input_tokens": -1, "output_tokens": Int.max]])
    precondition(e.input == nil && e.output == nil)
    precondition(
      a.estimate(inputRate: -1, outputRate: 1) == nil
        && a.estimate(inputRate: .infinity, outputRate: 1) == nil)
    let f = try! JSONDecoder().decode(UsageReceipt.self, from: JSONEncoder().encode(a))
    precondition(f.input == a.input && f.providerID == a.providerID)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "LinguaBridge.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer {
      try? FileManager.default.removeItem(at: directory)
      defaults.removePersistentDomain(forName: suite)
    }
    let disk = LocalJSONStorage(directory: directory, defaults: defaults)
    defaults.set(try! JSONEncoder().encode(["legacy"]), forKey: "history")
    let migrated = try! disk.load([String].self, key: "history", empty: [])
    precondition(migrated == ["legacy"] && defaults.data(forKey: "history") == nil)
    try! disk.save(["new"], key: "history")
    let updated = try! disk.load([String].self, key: "history", empty: [])
    precondition(updated == ["new"])
    try! Data("broken".utf8).write(to: disk.url("history"))
    precondition((try? disk.load([String].self, key: "history", empty: [])) == nil)
    // The failed load must not rewrite the original damaged bytes or fall back to legacy data.
    defaults.set(try! JSONEncoder().encode(["legacy backup"]), forKey: "history")
    precondition((try? disk.load([String].self, key: "history", empty: [])) == nil)
    precondition((try? Data(contentsOf: disk.url("history"))) == Data("broken".utf8))
    precondition(defaults.data(forKey: "history") != nil)
    defaults.set(try! JSONEncoder().encode(["keep"]), forKey: "old")
    let blocked = LocalJSONStorage(directory: disk.url("history"), defaults: defaults)
    precondition(
      (try? blocked.load([String].self, key: "old", empty: [])) == nil
        && defaults.data(forKey: "old") != nil)
    let ledger = UsageLedger(storage: disk)
    await withTaskGroup(of: Void.self) { group in
      for _ in 0..<32 { group.addTask { await ledger.record(UsageReceipt.parse(provider: p, json: ["usage": ["input_tokens": 1]])) } }
    }
    let saved = await ledger.snapshot()
    precondition(saved.items.count == 32 && !saved.hasError && Set(saved.items.map(\.id)).count == 32)
    let diskReceipts = try! disk.load([UsageReceipt].self, key: "translationUsageV04", empty: [])
    precondition(diskReceipts.map(\.id) == saved.items.map(\.id))
    // Simulate a disk write failure with a valid in-memory snapshot; retain it.
    let ledgerURL = disk.url("translationUsageV04")
    let moved = directory.appendingPathComponent("saved-ledger.json")
    try! FileManager.default.moveItem(at: ledgerURL, to: moved)
    try! FileManager.default.createDirectory(at: ledgerURL, withIntermediateDirectories: false)
    await ledger.record(a)
    let failed = await ledger.snapshot()
    precondition(failed.hasError && failed.items.map(\.id) == saved.items.map(\.id))
    try! FileManager.default.removeItem(at: ledgerURL)
    try! FileManager.default.moveItem(at: moved, to: ledgerURL)
    await ledger.record(b)
    let recovered = await ledger.snapshot()
    precondition(recovered.items.count == 33 && recovered.hasError)
    let cleared = await ledger.clear(); precondition(cleared)
    let empty = await ledger.snapshot(); precondition(empty.items.isEmpty && !empty.hasError)
    try! Data("broken usage".utf8).write(to: ledgerURL)
    let corrupt = UsageLedger(storage: disk)
    await corrupt.record(a)
    let broken = await corrupt.snapshot()
    precondition(broken.hasError && broken.items.isEmpty && (try! Data(contentsOf: ledgerURL)) == Data("broken usage".utf8))
    let seed = (0..<2000).map { _ in UsageReceipt.parse(provider: p, json: [:]) }
    try! disk.save(seed, key: "translationUsageV04")
    let cap = UsageLedger(storage: disk); await cap.record(a)
    let bounded = await cap.snapshot()
    precondition(bounded.items.count == 2000 && bounded.items.first?.id == a.id && bounded.items.last?.id == seed[1998].id)
    print("PASS: asynchronous ledger concurrent writes, persisted order, failed-write rollback, sticky failure, explicit clear, corrupt-file protection and retention cap")
    print(
      "PASS: file migration, atomic replacement, corruption rejection, failed migration retains defaults"
    )
    print("PASS: 8 usage metadata, estimation, invalid values and serialization cases.")
  }
}
