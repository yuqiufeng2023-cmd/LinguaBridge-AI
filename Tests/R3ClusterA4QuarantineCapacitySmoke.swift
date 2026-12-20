import Foundation

// R3-04 (green): quarantine recovery capacity accounting is
// exact — a move between quarantine and entries is gated on
// counts only and verified by the whole-document encoding —
// entries/quarantine share one cap vocabulary at startup and
// runtime, quarantine moves are durable-confirmed before they
// are visible, quarantine is exportable, and a downgrade backup
// fenced by the epoch watermark reports its loss explicitly.
// Asserted against the real coordinator and production storage.
@main struct R3ClusterA4QuarantineCapacitySmoke {
  final class Checker {
    var failures: [String] = []
    func check(_ ok: Bool, _ why: String) {
      let line = (ok ? "PASS: " : "FAIL: ") + why + "\n"
      FileHandle.standardError.write(Data(line.utf8))
      if !ok { failures.append(why) }
    }
  }
  static func entry(_ n: Int, starred: Bool? = nil, text: String? = nil) -> Entry {
    Entry(id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))!,
      date: Date(timeIntervalSince1970: 1_700_000_000 + TimeInterval(n)),
      original: text ?? "原文\(n)", translated: text ?? "testo\(n)",
      from: "zh-CN", to: "it-IT", model: "r3-fixture", starred: starred, kind: .live)
  }
  static func makeStorage(_ label: String) -> (LocalJSONStorage, URL, UserDefaults, String) {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("lb-r3a4-\(label)-\(UUID().uuidString)")
    let suite = "lb.r3a4.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    return (LocalJSONStorage(directory: dir, defaults: defaults), dir, defaults, suite)
  }
  static func cleanup(_ dir: URL, _ defaults: UserDefaults, _ suite: String) {
    try? FileManager.default.removeItem(at: dir)
    defaults.removePersistentDomain(forName: suite)
  }
  static func encodedBytes(_ entry: Entry) -> Int {
    (try? JSONEncoder().encode(entry).count) ?? 0
  }
  // Commits candidates through the production chunk/merge/commit
  // path (mirrors Store.commitLivePendingChunk's data steps).
  static func commitChunk(storage: LocalJSONStorage) -> @Sendable ([Entry]) async -> LivePendingChunkResult {
    { candidates in
      do {
        let history = try HistoryTools.load(in: storage)
        let historyIDs = Set(history.map(\.id))
        let present = candidates.filter { historyIDs.contains($0.id) }
        let fresh = candidates.filter { !historyIDs.contains($0.id) }
        let (chunk, blocked) = HistoryTools.pendingChunk(candidates: fresh, history: history)
        if chunk.isEmpty {
          if !present.isEmpty { return .committed(present.map(\.id)) }
          if let blocked { return .blocked(blocked.id) }
          return .committed([])
        }
        let next = try HistoryTools.mergingNew(chunk, into: history)
        _ = try HistoryTools.commit(next, previous: history, in: storage)
        return .committed(present.map(\.id) + chunk.map(\.id))
      } catch { return .failed(error.localizedDescription) }
    }
  }

  static func main() async {
    let checker = Checker()
    func check(_ ok: Bool, _ why: String) { checker.check(ok, why) }
    let byteBudget = HistoryTools.maximumBytes - 512 * 1024

    // 1. Near-16MiB move must not be falsely rejected: total
    //    pending+quarantine is ~15MiB, the quarantined entry is
    //    ~1MiB; moving it changes no total bytes.
    do {
      let (storage, dir, defaults, suite) = makeStorage("move")
      defer { cleanup(dir, defaults, suite) }
      let bigText = String(repeating: "大", count: 170_000) // ~510KiB UTF-8 per field
      let pending = (0..<14).map { entry(1_000 + $0, text: bigText) }
      let quarantined = entry(2_000, text: bigText)
      let totalBytes = (pending + [quarantined]).reduce(0) { $0 + encodedBytes($1) + 1 }
      check(totalBytes <= byteBudget && totalBytes + encodedBytes(quarantined) > byteBudget,
        "R3-04 前置：总量在预算内但总量+移动条目超预算（双重计费触发条件）")
      var envelope = LivePendingEnvelope()
      envelope.entries = pending
      envelope.quarantine = [quarantined]
      HistoryTools.assignMissingSequences(&envelope)
      try! HistoryTools.saveLivePendingEnvelope(envelope, in: storage)
      let coordinator = LivePendingCoordinator(storage: storage)
      _ = try! await coordinator.load(epochWatermark: 0)
      var moved = false
      do {
        let snap = try await coordinator.retryQuarantine()
        moved = snap.quarantine.isEmpty && snap.durableEntries.contains { $0.id == quarantined.id }
      } catch { moved = false }
      check(moved, "R3-04 接近16MiB时隔离移动不重复计费（成功恢复）")
      let rebuilt = LivePendingCoordinator(storage: storage)
      let snap = try! await rebuilt.load(epochWatermark: 0)
      check(snap.durableEntries.count == 15 && snap.quarantine.isEmpty, "R3-04 移动结果已持久化（重建一致）")
    }

    // 2. Unified totals: a runtime quarantine move must never push
    //    quarantine past the startup cap (which would drop an
    //    entry on the next launch). At the cap the blocked entry
    //    stays pending and visible; nothing is lost on rebuild.
    do {
      let (storage, dir, defaults, suite) = makeStorage("cap")
      defer { cleanup(dir, defaults, suite) }
      // Formal history full of stars: one more starred entry blocks.
      let stars = (0..<500).map { entry(30_000 + $0, starred: true) }
      _ = try! HistoryTools.commit(stars, previous: [], in: storage)
      var envelope = LivePendingEnvelope()
      envelope.quarantine = (0..<2_000).map { entry(40_000 + $0) }
      HistoryTools.assignMissingSequences(&envelope)
      try! HistoryTools.saveLivePendingEnvelope(envelope, in: storage)
      let coordinator = LivePendingCoordinator(storage: storage)
      _ = try! await coordinator.load(epochWatermark: 0)
      let poison = entry(50_000, starred: true)
      _ = await coordinator.enqueue([poison], epoch: 0)
      _ = await coordinator.flush(force: true, commitChunk: commitChunk(storage: storage), sleeper: { _ in })
      let snap = await coordinator.snapshot()
      check(snap.quarantine.count <= 2_000, "R3-04 运行时隔离移动不突破统一上限")
      check(snap.pendingCount + snap.quarantine.count == 2_001, "R3-04 隔离已满时毒条目仍保留（待写或隔离）不丢失")
      let rebuilt = LivePendingCoordinator(storage: storage)
      let snap2 = try! await rebuilt.load(epochWatermark: 0)
      check(snap2.pendingCount + snap2.quarantine.count == 2_001, "R3-04 重复启动不丢（启动口径与运行时一致）")
    }

    // 3. Quarantine move is durable-confirmed: when the disk
    //    refuses the move write, the snapshot must not claim the
    //    entry is quarantined; after recovery it persists.
    do {
      let (storage, dir, defaults, suite) = makeStorage("confirm")
      defer { cleanup(dir, defaults, suite) }
      let stars = (0..<500).map { entry(60_000 + $0, starred: true) }
      _ = try! HistoryTools.commit(stars, previous: [], in: storage)
      let coordinator = LivePendingCoordinator(storage: storage)
      _ = try! await coordinator.load(epochWatermark: 0)
      let poison = entry(70_000, starred: true)
      _ = await coordinator.enqueue([poison], epoch: 0)
      // Disk refuses pending writes from now on.
      let file = storage.url(HistoryTools.livePendingKey)
      try! FileManager.default.removeItem(at: file)
      try! FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
      _ = await coordinator.flush(force: true, commitChunk: commitChunk(storage: storage), sleeper: { _ in })
      let snap = await coordinator.snapshot()
      check(snap.quarantine.isEmpty, "R3-04 隔离写失败时快照不谎报已隔离")
      check(snap.durableEntries.contains { $0.id == poison.id }, "R3-04 隔离写失败时条目仍在待写集合")
      try! FileManager.default.removeItem(at: file)
      let rebuilt = LivePendingCoordinator(storage: storage)
      let snap2 = try! await rebuilt.load(epochWatermark: 0)
      check(snap2.durableEntries.contains { $0.id == poison.id }, "R3-04 磁盘恢复后重建仍保留条目")
      _ = await rebuilt.flush(force: true, commitChunk: commitChunk(storage: storage), sleeper: { _ in })
      let snap3 = await rebuilt.snapshot()
      check(snap3.quarantine.map(\.id) == [poison.id], "R3-04 磁盘恢复后隔离移动落盘确认")
      let rebuilt2 = LivePendingCoordinator(storage: storage)
      let snap4 = try! await rebuilt2.load(epochWatermark: 0)
      check(snap4.quarantine.map(\.id) == [poison.id], "R3-04 隔离状态跨重启持久")
    }

    // 4. Multi-round quarantine accumulation + repeated launches:
    //    two poison entries quarantined in separate rounds both
    //    survive rebuilds, then land after room frees.
    do {
      let (storage, dir, defaults, suite) = makeStorage("rounds")
      defer { cleanup(dir, defaults, suite) }
      let stars = (0..<500).map { entry(80_000 + $0, starred: true) }
      _ = try! HistoryTools.commit(stars, previous: [], in: storage)
      let coordinator = LivePendingCoordinator(storage: storage)
      _ = try! await coordinator.load(epochWatermark: 0)
      let p1 = entry(90_000, starred: true), p2 = entry(90_001, starred: true)
      _ = await coordinator.enqueue([p1], epoch: 0)
      _ = await coordinator.flush(force: true, commitChunk: commitChunk(storage: storage), sleeper: { _ in })
      _ = await coordinator.enqueue([p2], epoch: 0)
      _ = await coordinator.flush(force: true, commitChunk: commitChunk(storage: storage), sleeper: { _ in })
      check(Set((await coordinator.snapshot()).quarantine.map(\.id)) == [p1.id, p2.id],
        "R3-04 多轮隔离累计两条")
      for _ in 0..<2 {
        let rebuilt = LivePendingCoordinator(storage: storage)
        let snap = try! await rebuilt.load(epochWatermark: 0)
        check(Set(snap.quarantine.map(\.id)) == [p1.id, p2.id], "R3-04 重复启动隔离不丢")
      }
      // Free two star slots; both quarantined entries land.
      var history = try! HistoryTools.load(in: storage)
      var freed = 0
      for i in history.indices where history[i].starred == true && freed < 2 {
        history[i].starred = false; freed += 1
      }
      _ = try! HistoryTools.commit(history, previous: try! HistoryTools.load(in: storage), in: storage)
      _ = try! await coordinator.retryQuarantine()
      _ = await coordinator.flush(force: true, commitChunk: commitChunk(storage: storage), sleeper: { _ in })
      let formal = try! HistoryTools.load(in: storage)
      check(Set(formal.map(\.id)).isSuperset(of: [p1.id, p2.id]), "R3-04 释放名额后两条隔离记录落盘")
    }

    // 5. Downgrade backup fenced by the epoch watermark: pending
    //    entries are cleared fail-closed AND the loss is explicit
    //    (state field + user-visible wording), never silent.
    do {
      let (storage, dir, defaults, suite) = makeStorage("downgrade")
      defer { cleanup(dir, defaults, suite) }
      var envelope = LivePendingEnvelope()
      envelope.entries = [entry(95_000), entry(95_001)]
      envelope.quarantine = [entry(95_002)]
      HistoryTools.assignMissingSequences(&envelope)
      try! HistoryTools.saveLivePendingEnvelope(envelope, in: storage)
      let result = try! HistoryTools.loadLivePendingEnvelope(in: storage, epochWatermark: 1)
      check(result.envelope.entries.isEmpty && result.envelope.quarantine.isEmpty,
        "R3-04 旧代际备份待写 fail-closed 清空（不复活）")
      check(result.watermarkFencedCount == 3, "R3-04 降级备份清待写损失计数准确（2 待写 + 1 隔离）")
      let coordinator = LivePendingCoordinator(storage: storage)
      let snap = try! await coordinator.load(epochWatermark: 1)
      check(snap.watermarkFencedCount == 3, "R3-04 快照暴露降级损失计数供 Store 提示")
      let tools = try! String(contentsOfFile: "LinguaBridge/HistoryTools.swift", encoding: .utf8)
      let app = try! String(contentsOfFile: "LinguaBridge/LinguaBridgeApp.swift", encoding: .utf8)
      check(tools.contains("watermarkFencedCount"), "R3-04 降级备份清待写有明确损失计数字段")
      check(app.contains("notices.watermarkFenced"), "R3-04 Store 接线降级损失提示")
      check(app.contains("未恢复"), "R3-04 降级损失有用户可见文案（不宣称无损）")
    }

    // 6. Startup truncation overflow is counted separately from
    //    invalid entries, under the same caps the runtime uses.
    do {
      let (storage, dir, defaults, suite) = makeStorage("truncate")
      defer { cleanup(dir, defaults, suite) }
      var envelope = LivePendingEnvelope()
      envelope.quarantine = (0..<2_001).map { entry(96_000 + $0) }
      HistoryTools.assignMissingSequences(&envelope)
      try! HistoryTools.saveLivePendingEnvelope(envelope, in: storage)
      let result = try! HistoryTools.loadLivePendingEnvelope(in: storage, epochWatermark: 0)
      check(result.envelope.quarantine.count == HistoryTools.livePendingMaximumQuarantineEntries,
        "R3-04 启动截断使用统一隔离上限")
      check(result.droppedOverflowCount == 1 && result.droppedInvalidCount == 0,
        "R3-04 启动截断溢出独立计数（不混入无效条目）")
    }

    // 7. Quarantine is visible and exportable: the production
    //    export encoding round-trips the quarantined entries,
    //    and the Store exposes count + export + UI wiring.
    do {
      let (storage, dir, defaults, suite) = makeStorage("export")
      defer { cleanup(dir, defaults, suite) }
      var envelope = LivePendingEnvelope()
      envelope.quarantine = [entry(97_000), entry(97_001, starred: true)]
      HistoryTools.assignMissingSequences(&envelope)
      try! HistoryTools.saveLivePendingEnvelope(envelope, in: storage)
      let coordinator = LivePendingCoordinator(storage: storage)
      let snap = try! await coordinator.load(epochWatermark: 0)
      check(snap.quarantine.count == 2, "R3-04 隔离条目在快照中可见")
      let exported = try! HistoryTools.encodeBounded(snap.quarantine)
      let roundTripped = try! JSONDecoder().decode([Entry].self, from: exported)
      check(roundTripped.map(\.id) == snap.quarantine.map(\.id), "R3-04 隔离导出编码可完整往返")
      let app = try! String(contentsOfFile: "LinguaBridge/LinguaBridgeApp.swift", encoding: .utf8)
      check(app.contains("livePendingQuarantineCount"), "R3-04 Store 暴露隔离计数")
      check(app.contains("func exportLivePendingQuarantine"), "R3-04 Store 提供隔离导出接口")
      check(app.contains("导出隔离记录"), "R3-04 历史页有隔离导出入口")
      let tools = try! String(contentsOfFile: "LinguaBridge/HistoryTools.swift", encoding: .utf8)
      check(tools.contains("livePendingMaximumQuarantineEntries"), "R3-04 隔离上限为统一命名口径")
      check(tools.contains("droppedOverflowCount"), "R3-04 启动截断溢出有独立计数（不混入无效条目）")
    }

    if checker.failures.isEmpty {
      FileHandle.standardError.write(Data("PASS: R3-04 quarantine capacity closed loop\n".utf8))
    } else {
      FileHandle.standardError.write(Data("RED: R3-04 \(checker.failures.count) check(s) failing\n".utf8))
      precondition(false, "R3-04 failures")
    }
  }
}
