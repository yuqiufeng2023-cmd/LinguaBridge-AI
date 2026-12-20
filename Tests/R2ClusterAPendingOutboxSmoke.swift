import Foundation

// R2-01 (green): the durable live-pending outbox closes the loop.
// LivePendingCoordinator is driven against real temporary-directory
// I/O with fault injection (corrupt bytes, a directory squatting on
// the file path, a corrupt formal-history file, commit failures).
// The commit harness mirrors Store.commitLivePendingChunk: fence by
// pending IDs, idempotent confirm of already-present IDs, chunk via
// HistoryTools.pendingChunk (≤50, byte-budgeted), one atomic formal
// commit per batch through HistoryTools.commit.
@main struct R2ClusterAPendingOutboxSmoke {
  final class Checker {
    var failures: [String] = []
    func check(_ ok: Bool, _ why: String) {
      let line = (ok ? "PASS: " : "FAIL: ") + why + "\n"
      FileHandle.standardError.write(Data(line.utf8))
      if !ok { failures.append(why) }
    }
  }
  final class Sleeper: @unchecked Sendable {
    var delays: [UInt64] = []
    func sleep(_ ns: UInt64) async { delays.append(ns) }
  }
  final class FormalHistory: @unchecked Sendable {
    let storage: LocalJSONStorage
    var failNextCommits = 0
    var batchSizes: [Int] = []
    var committedLog: [UUID] = []
    var commitCalls = 0
    var onCommit: (@Sendable (Int) async -> Void)?
    init(storage: LocalJSONStorage) { self.storage = storage }
    func entries() -> [Entry] { (try? HistoryTools.load(in: storage)) ?? [] }
    func commitChunk(_ candidates: [Entry]) async -> LivePendingChunkResult {
      commitCalls += 1
      if failNextCommits > 0 { failNextCommits -= 1; return .failed("注入的提交失败") }
      do {
        let history = try HistoryTools.load(in: storage)
        let historyIDs = Set(history.map(\.id))
        let present = candidates.filter { historyIDs.contains($0.id) }
        let fresh = candidates.filter { !historyIDs.contains($0.id) }
        let (chunk, blocked) = HistoryTools.pendingChunk(candidates: fresh, history: history)
        if chunk.isEmpty {
          if !present.isEmpty { committedLog += present.map(\.id); return .committed(present.map(\.id)) }
          if let blocked { return .blocked(blocked.id) }
          return .committed([])
        }
        batchSizes.append(chunk.count)
        let next = try HistoryTools.mergingNew(chunk, into: history)
        _ = try HistoryTools.commit(next, previous: history, in: storage)
        let ids = present.map(\.id) + chunk.map(\.id)
        committedLog += ids
        if let onCommit { await onCommit(batchSizes.count) }
        return .committed(ids)
      } catch { return .failed(error.localizedDescription) }
    }
  }
  static func entry(_ n: Int, starred: Bool? = nil, text: String? = nil) -> Entry {
    Entry(id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))!,
      date: Date(timeIntervalSince1970: 1_700_000_000 + TimeInterval(n)),
      original: text ?? "原文\(n)", translated: text ?? "testo\(n)",
      from: "zh-CN", to: "it-IT", model: "r2-fixture", starred: starred, kind: .live)
  }
  static func makeStorage(_ label: String) -> (LocalJSONStorage, URL, UserDefaults, String) {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("lb-r2a1-\(label)-\(UUID().uuidString)")
    let suite = "lb.r2a1.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    return (LocalJSONStorage(directory: dir, defaults: defaults), dir, defaults, suite)
  }
  static func cleanup(_ dir: URL, _ defaults: UserDefaults, _ suite: String) {
    try? FileManager.default.removeItem(at: dir)
    defaults.removePersistentDomain(forName: suite)
  }
  static func flush(_ coordinator: LivePendingCoordinator, _ formal: FormalHistory,
    _ sleeper: Sleeper, force: Bool = true) async -> LivePendingFlushOutcome {
    await coordinator.flush(force: force, commitChunk: { await formal.commitChunk($0) },
      sleeper: { await sleeper.sleep($0) })
  }

  static func main() async {
    let checker = Checker()
    func check(_ ok: Bool, _ why: String) { checker.check(ok, why) }

    // SHA-256 known vectors + retry policy parity with LiveProtocol.
    check(SHA256.hexDigest(Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
      "R2-01 SHA256 空串向量")
    check(SHA256.hexDigest(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
      "R2-01 SHA256 abc 向量")
    check((1...6).allSatisfy { LivePendingRetryPolicy.delayNanoseconds(afterFailure: $0) == LiveHistoryRetryPolicy.delayNanoseconds(afterFailure: $0) },
      "R2-01 待写重试策略与 Live 策略一致（1/3/8/20 秒后耗尽）")

    // 1. Persist-first: first commit fails, process "killed" during
    //    backoff (coordinator rebuilt over the same directory), the
    //    entry is recovered and lands exactly once.
    do {
      let (storage, dir, defaults, suite) = makeStorage("kill")
      defer { cleanup(dir, defaults, suite) }
      let formal = FormalHistory(storage: storage)
      let sleeper = Sleeper()
      let first = LivePendingCoordinator(storage: storage)
      _ = try! await first.load(epochWatermark: 0)
      let e = entry(7)
      let outcome = await first.enqueue([e], epoch: 0)
      check(outcome.durableIDs == [e.id], "R2-01 入队先落盘才确认（durable ack）")
      formal.failNextCommits = 99
      let exhausted = await flush(first, formal, sleeper)
      check(exhausted == .exhausted, "R2-01 持续提交失败时重试有界耗尽")
      check(sleeper.delays == [1_000_000_000, 3_000_000_000, 8_000_000_000, 20_000_000_000],
        "R2-01 退避序列 1/3/8/20 秒")
      // Kill during backoff: rebuild = fresh coordinator + load only.
      let rebuilt = LivePendingCoordinator(storage: storage)
      let snap = try! await rebuilt.load(epochWatermark: 0)
      check(snap.durableEntries.map(\.id) == [e.id], "R2-01 退避期间被杀后重建不丢待写条目")
      check(snap.attempts == 5 && snap.nextRetryAt != nil, "R2-01 attempts/nextRetryAt 已持久化")
      formal.failNextCommits = 0
      let drained = await flush(rebuilt, formal, sleeper)
      check(drained == .drained && formal.entries().map(\.id) == [e.id], "R2-01 重建后条目落盘一次")
      let again = await flush(rebuilt, formal, sleeper)
      check(again == .drained && formal.entries().count == 1, "R2-01 重复回放只存一次")
      check((await rebuilt.snapshot()).attempts == 0, "R2-01 成功后重试计数清零")
    }

    // 2. Corrupt pending file: never overwritten; .bak recovery;
    //    both corrupt -> explicit archive recovery.
    do {
      let (storage, dir, defaults, suite) = makeStorage("corrupt")
      defer { cleanup(dir, defaults, suite) }
      let coordinator = LivePendingCoordinator(storage: storage)
      _ = try! await coordinator.load(epochWatermark: 0)
      let e = entry(3)
      _ = await coordinator.enqueue([e], epoch: 0)
      let mainFile = storage.url(HistoryTools.livePendingKey)
      let garbage = Data("{\"broken\":".utf8)
      try! garbage.write(to: mainFile)
      let recovered = LivePendingCoordinator(storage: storage)
      let snap = try! await recovered.load(epochWatermark: 0)
      check(snap.recoveredFromBackup && snap.durableEntries.map(\.id) == [e.id],
        "R2-01 主文件损坏时从 .bak 恢复待写条目")
      // Corrupt both: load must throw and leave bytes untouched.
      try! garbage.write(to: mainFile)
      try! garbage.write(to: storage.url(HistoryTools.livePendingBackupKey))
      let doomed = LivePendingCoordinator(storage: storage)
      var threw = false
      do { _ = try await doomed.load(epochWatermark: 0) } catch { threw = true }
      check(threw, "R2-01 主备均损坏时加载明确失败")
      check(try! Data(contentsOf: mainFile) == garbage, "R2-01 损坏待写文件不得被覆盖")
      let outcome = await doomed.enqueue([entry(4)], epoch: 0)
      check(outcome.volatileIDs.count == 1 && outcome.error != nil, "R2-01 损坏状态下新记录转内存保留并报错")
      check(try! Data(contentsOf: mainFile) == garbage, "R2-01 损坏状态下入队仍不覆盖原文件")
      let fresh = try! await doomed.archiveCorrupt()
      check(fresh.durableEntries.map(\.id) == [entry(4).id], "R2-01 隔离损坏文件后内存待写转入新待写文件")
      let formalAfterArchive = FormalHistory(storage: storage)
      let drainedAfterArchive = await flush(doomed, formalAfterArchive, Sleeper())
      check(drainedAfterArchive == .drained && formalAfterArchive.entries().map(\.id) == [entry(4).id],
        "R2-01 隔离恢复后内存待写落盘")
      let archives = storage.recoveryArchives(key: HistoryTools.livePendingKey)
      check(!archives.isEmpty, "R2-01 损坏原件已隔离归档")
    }

    // 2b. Main file absent but backup corrupt: load must throw
    //     rather than silently starting fresh.
    do {
      let (storage, dir, defaults, suite) = makeStorage("bakcorrupt")
      defer { cleanup(dir, defaults, suite) }
      try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      try! Data("garbage".utf8).write(to: storage.url(HistoryTools.livePendingBackupKey))
      let coordinator = LivePendingCoordinator(storage: storage)
      var threw = false
      do { _ = try await coordinator.load(epochWatermark: 0) } catch { threw = true }
      check(threw, "R2-01 主文件缺失且备份损坏时明确失败不静默清空")
    }

    // 3. Disk refuses writes, then recovers: volatile retention,
    //    then durable persist + landing without loss.
    do {
      let (storage, dir, defaults, suite) = makeStorage("disk")
      defer { cleanup(dir, defaults, suite) }
      let formal = FormalHistory(storage: storage)
      let sleeper = Sleeper()
      let coordinator = LivePendingCoordinator(storage: storage)
      _ = try! await coordinator.load(epochWatermark: 0)
      let file = storage.url(HistoryTools.livePendingKey)
      try! FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
      let e = entry(11)
      let outcome = await coordinator.enqueue([e], epoch: 0)
      check(outcome.volatileIDs == [e.id] && outcome.error != nil, "R2-01 磁盘拒写时条目转内存待写并报错")
      check((await coordinator.snapshot()).volatileEntries.map(\.id) == [e.id],
        "R2-01 内存待写与 durable 状态明确区分")
      try! FileManager.default.removeItem(at: file)
      let drained = await flush(coordinator, formal, sleeper)
      check(drained == .drained && formal.entries().map(\.id) == [e.id], "R2-01 磁盘恢复后内存待写落盘并保存")
      check((await coordinator.snapshot()).pendingCount == 0, "R2-01 恢复后待写清空")
    }

    // 4. 501 fresh ordinary entries, empty formal history: chunked
    //    landing, formal cap stays 500 (rolling), batches ≤50.
    do {
      let (storage, dir, defaults, suite) = makeStorage("501")
      defer { cleanup(dir, defaults, suite) }
      let formal = FormalHistory(storage: storage)
      let sleeper = Sleeper()
      let coordinator = LivePendingCoordinator(storage: storage)
      _ = try! await coordinator.load(epochWatermark: 0)
      let pending = (0..<501).map { entry($0) }
      let outcome = await coordinator.enqueue(pending, epoch: 0)
      check(outcome.durableIDs.count == 501, "R2-01 501 条全部先落盘为待写")
      let drained = await flush(coordinator, formal, sleeper)
      let landed = formal.entries()
      check(drained == .drained && landed.count == 500, "R2-01 501 条分批落盘且正式上限仍 500")
      check(Set(landed.map(\.id)) == Set(pending.dropFirst().map(\.id)), "R2-01 滚动保留最新 500 条")
      check(formal.batchSizes.allSatisfy { $0 <= 50 } && formal.batchSizes.count >= 11, "R2-01 每批 ≤50 条")
      check((await coordinator.snapshot()).pendingCount == 0, "R2-01 501 条待写全部确认")
    }

    // 5. 2001 entries: durable cap 2000 + volatile 1, no silent
    //    drop; after space frees the volatile entry lands too.
    do {
      let (storage, dir, defaults, suite) = makeStorage("2001")
      defer { cleanup(dir, defaults, suite) }
      let formal = FormalHistory(storage: storage)
      let sleeper = Sleeper()
      let coordinator = LivePendingCoordinator(storage: storage)
      _ = try! await coordinator.load(epochWatermark: 0)
      let pending = (0..<2_001).map { entry($0) }
      let outcome = await coordinator.enqueue(pending, epoch: 0)
      check(outcome.durableIDs.count == 2_000 && outcome.volatileIDs.count == 1 && outcome.rejectedIDs.isEmpty,
        "R2-01 2001 条：2000 落盘 + 1 内存保留，零静默丢弃")
      let drained = await flush(coordinator, formal, sleeper)
      check(drained == .drained, "R2-01 2001 条全部完成")
      check(Set(formal.committedLog) == Set(pending.map(\.id)), "R2-01 2001 条每条至少确认落盘一次")
      check(formal.entries().count == 500, "R2-01 2001 条后正式历史仍 500 上限")
    }

    // 6. Byte-budget chunking against a near-full formal history:
    //    fitting entries land, the oversized remainder is
    //    quarantined (not blocking), then lands after cleanup.
    do {
      let (storage, dir, defaults, suite) = makeStorage("bytes")
      defer { cleanup(dir, defaults, suite) }
      let formal = FormalHistory(storage: storage)
      let sleeper = Sleeper()
      let filler = (0..<14).map { entry(10_000 + $0, text: String(repeating: "填", count: 170_000)) }
      _ = try! HistoryTools.commit(filler, previous: [], in: storage)
      let coordinator = LivePendingCoordinator(storage: storage)
      _ = try! await coordinator.load(epochWatermark: 0)
      let big = (0..<3).map { entry(20_000 + $0, text: String(repeating: "大", count: 140_000)) }
      _ = await coordinator.enqueue(big, epoch: 0)
      let drained = await flush(coordinator, formal, sleeper)
      let snap = await coordinator.snapshot()
      check(drained == .drained && snap.pendingCount == 0, "R2-01 字节受限时可落盘部分先行完成")
      check(snap.quarantine.count == 1, "R2-01 超字节条目进隔离而非全阻塞")
      check(formal.entries().count == 16, "R2-01 字节预算内 2 条大记录已落盘")
      // User cleans ordinary history; quarantined entry now lands.
      let history = formal.entries()
      _ = try! HistoryTools.commit(HistoryTools.cleared(history, scope: .ordinaryOnly), previous: history, in: storage)
      _ = try! await coordinator.retryQuarantine()
      let drained2 = await flush(coordinator, formal, sleeper)
      check(drained2 == .drained && formal.entries().map(\.id) == [big[2].id], "R2-01 清理后隔离条目落盘")
    }

    // 7. Enqueue during an in-flight commit: the late entry is not
    //    confirmed by the first batch and lands exactly once.
    do {
      let (storage, dir, defaults, suite) = makeStorage("interleave")
      defer { cleanup(dir, defaults, suite) }
      let formal = FormalHistory(storage: storage)
      let sleeper = Sleeper()
      let coordinator = LivePendingCoordinator(storage: storage)
      _ = try! await coordinator.load(epochWatermark: 0)
      let first = entry(31), late = entry(32)
      _ = await coordinator.enqueue([first], epoch: 0)
      formal.onCommit = { call in
        if call == 1 { _ = await coordinator.enqueue([late], epoch: 0) }
      }
      let drained = await flush(coordinator, formal, sleeper)
      check(drained == .drained && Set(formal.entries().map(\.id)) == [first.id, late.id],
        "R2-01 在飞提交期间入队条目不被误确认且最终落盘")
      check(formal.entries().count == 2, "R2-01 交错入队无重复保存")
    }

    // 8. Confirm write failure is recoverable: the entry stays
    //    pending, replay dedupes by ID, then confirm succeeds.
    do {
      let (storage, dir, defaults, suite) = makeStorage("confirm")
      defer { cleanup(dir, defaults, suite) }
      let formal = FormalHistory(storage: storage)
      let sleeper = Sleeper()
      let coordinator = LivePendingCoordinator(storage: storage)
      _ = try! await coordinator.load(epochWatermark: 0)
      let e = entry(41)
      _ = await coordinator.enqueue([e], epoch: 0)
      let file = storage.url(HistoryTools.livePendingKey)
      formal.onCommit = { call in
        if call == 1 {
          try? FileManager.default.removeItem(at: file)
          try? FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        }
      }
      let exhausted = await flush(coordinator, formal, sleeper)
      check(exhausted == .exhausted, "R2-01 确认写失败明确耗尽而非静默成功")
      check(formal.entries().map(\.id) == [e.id], "R2-01 确认失败前正式提交已生效")
      try! FileManager.default.removeItem(at: file)
      // The squatted path destroyed the pending file; restore it from
      // the .bak mirror by rebuilding the coordinator.
      let rebuilt = LivePendingCoordinator(storage: storage)
      let snap = try! await rebuilt.load(epochWatermark: 0)
      check(snap.durableEntries.map(\.id) == [e.id], "R2-01 确认失败后条目仍在待写（可恢复）")
      let drained = await flush(rebuilt, formal, sleeper)
      check(drained == .drained && formal.entries().count == 1, "R2-01 确认恢复后重放去重只存一次")
      check((await rebuilt.snapshot()).pendingCount == 0, "R2-01 确认恢复后待写清空")
    }

    // 9. Poison entry (501st starred) quarantines; later ordinary
    //    entries still land; after un-starring it lands too.
    do {
      let (storage, dir, defaults, suite) = makeStorage("poison")
      defer { cleanup(dir, defaults, suite) }
      let formal = FormalHistory(storage: storage)
      let sleeper = Sleeper()
      let stars = (0..<500).map { entry(30_000 + $0, starred: true) }
      _ = try! HistoryTools.commit(stars, previous: [], in: storage)
      let coordinator = LivePendingCoordinator(storage: storage)
      _ = try! await coordinator.load(epochWatermark: 0)
      let poison = entry(40_000, starred: true)
      let ordinary = [entry(40_001), entry(40_002)]
      _ = await coordinator.enqueue([poison] + ordinary, epoch: 0)
      let drained = await flush(coordinator, formal, sleeper)
      let snap = await coordinator.snapshot()
      check(drained == .drained && snap.quarantine.map(\.id) == [poison.id], "R2-01 毒条目进隔离")
      check(Set(formal.entries().map(\.id)).isSuperset(of: Set(ordinary.map(\.id))), "R2-01 毒条目不阻塞后续普通条目")
      var history = formal.entries()
      let starIndex = history.firstIndex { $0.starred == true }!
      history[starIndex].starred = false
      _ = try! HistoryTools.commit(history, previous: formal.entries(), in: storage)
      _ = try! await coordinator.retryQuarantine()
      let drained2 = await flush(coordinator, formal, sleeper)
      check(drained2 == .drained && formal.entries().contains { $0.id == poison.id }, "R2-01 释放收藏名额后隔离条目落盘")
    }

    // 10. Legacy bare-array pending file migrates to the envelope.
    do {
      let (storage, dir, defaults, suite) = makeStorage("legacy")
      defer { cleanup(dir, defaults, suite) }
      try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let legacy = [entry(51), entry(52)]
      try! JSONEncoder().encode(legacy).write(to: storage.url(HistoryTools.livePendingKey))
      let coordinator = LivePendingCoordinator(storage: storage)
      let snap = try! await coordinator.load(epochWatermark: 0)
      check(snap.durableEntries.map(\.id) == legacy.map(\.id), "R2-01 旧版待写数组文件迁移读取")
      _ = await coordinator.enqueue([entry(53)], epoch: 0)
      let envelope = try! storage.existing(LivePendingEnvelope.self, key: HistoryTools.livePendingKey, maximumBytes: HistoryTools.maximumBytes)
      check(envelope?.schemaVersion == 2 && envelope?.entries.count == 3, "R2-01 迁移后写入 v2 信封")
    }

    // 11. Production wiring: persist-first through the store owner,
    //     no ignored persist result, chunked fenced commits.
    do {
      let app = try! String(contentsOfFile: "LinguaBridge/LinguaBridgeApp.swift", encoding: .utf8)
      let live = try! String(contentsOfFile: "LinguaBridge/Live.swift", encoding: .utf8)
      check(app.contains("livePendingOrchestrator.enqueue"), "R2-01 Store 经协调器先落盘入队")
      check(!app.contains("_ = await HistoryIO.shared.persistLivePending"), "R2-01 不再忽略 persist 结果")
      let tools = try! String(contentsOfFile: "LinguaBridge/HistoryTools.swift", encoding: .utf8)
      check(tools.contains("HistoryTools.pendingChunk"), "R2-01 Store 分批提交待写")
      check(live.contains("store.enqueueLivePending(entry)"), "R2-01 Live 定稿段经 Store 入队")
      check(!live.contains("recordBatch"), "R2-01 Live 不再绕过待写直接提交")
    }

    if checker.failures.isEmpty {
      FileHandle.standardError.write(Data("PASS: R2-01 pending outbox closed loop\n".utf8))
    } else {
      FileHandle.standardError.write(Data("RED: R2-01 \(checker.failures.count) check(s) failing\n".utf8))
      precondition(false, "R2-01 failures")
    }
  }
}
