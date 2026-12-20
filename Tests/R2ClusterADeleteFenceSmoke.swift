import Foundation

// R2-02 (green): deletion semantics cover the durable pending
// outbox. The harness mirrors the Store sequences against real I/O:
// clearHistory/removeEntries fence the pending state first (epoch+1,
// tombstones, in-scope entries dropped in one durable write), the
// formal commit runs only after the fence lands, turning history
// off disposes unsaved pending under a persisted epoch watermark,
// and stale pre-delete snapshots are rejected by epoch/mirror.
@main struct R2ClusterADeleteFenceSmoke {
  final class Checker {
    var failures: [String] = []
    func check(_ ok: Bool, _ why: String) {
      let line = (ok ? "PASS: " : "FAIL: ") + why + "\n"
      FileHandle.standardError.write(Data(line.utf8))
      if !ok { failures.append(why) }
    }
  }
  final class WatermarkBox: @unchecked Sendable { var value: UInt64 = 0 }
  final class StoreSim: @unchecked Sendable {
    let storage: LocalJSONStorage
    let coordinator: LivePendingCoordinator
    let watermark: WatermarkBox
    var mirrorIDs: Set<UUID> = []
    var epoch: UInt64 = 0
    var lastError = ""
    var disposalNotice = false
    var onCommitHook: (@Sendable () async -> Void)?
    init(storage: LocalJSONStorage, watermark: WatermarkBox) {
      self.storage = storage
      self.coordinator = LivePendingCoordinator(storage: storage)
      self.watermark = watermark
    }
    func formal() -> [Entry] { (try? HistoryTools.load(in: storage)) ?? [] }
    private func apply(_ snap: LivePendingSnapshot) {
      mirrorIDs = Set(snap.durableEntries.map(\.id))
      epoch = snap.epoch
    }
    func bootstrap(keepHistory: Bool) async {
      let snap = try! await coordinator.load(epochWatermark: watermark.value)
      apply(snap)
      if keepHistory { await flush() }
      else if snap.pendingCount + snap.quarantine.count > 0 { _ = await disposeForHistoryOff() }
    }
    func enqueue(_ entry: Entry) async {
      _ = await coordinator.enqueue([entry], epoch: epoch)
      apply(await coordinator.snapshot())
    }
    func commitChunk(_ candidates: [Entry]) async -> LivePendingChunkResult {
      do {
        let allowed = candidates.filter { mirrorIDs.contains($0.id) }
        guard !allowed.isEmpty else { return .failed("待写状态已变化") }
        let history = try HistoryTools.load(in: storage)
        let historyIDs = Set(history.map(\.id))
        let present = allowed.filter { historyIDs.contains($0.id) }
        let fresh = allowed.filter { !historyIDs.contains($0.id) }
        let (chunk, blocked) = HistoryTools.pendingChunk(candidates: fresh, history: history)
        if chunk.isEmpty {
          if !present.isEmpty { return .committed(present.map(\.id)) }
          if let blocked { return .blocked(blocked.id) }
          return .committed([])
        }
        let next = try HistoryTools.mergingNew(chunk, into: history)
        _ = try HistoryTools.commit(next, previous: history, in: storage)
        if let onCommitHook { await onCommitHook() }
        return .committed(present.map(\.id) + chunk.map(\.id))
      } catch { return .failed(error.localizedDescription) }
    }
    func flush() async {
      _ = await coordinator.flush(force: true, commitChunk: { await self.commitChunk($0) },
        sleeper: { _ in })
      apply(await coordinator.snapshot())
    }
    private func fenceFirst(_ fence: () async throws -> LivePendingSnapshot) async -> Bool {
      do {
        let snap = try await fence()
        watermark.value = snap.epoch
        apply(snap)
        return true
      } catch {
        lastError = "删除未完成：待写记录未能同步处理，原有记录未删除。请检查储存空间后重试。"
        return false
      }
    }
    func clearHistory(scope: HistoryTools.ClearScope) async -> Bool {
      guard await fenceFirst({ try await self.coordinator.fence(scope: scope) }) else { return false }
      do {
        let history = try HistoryTools.load(in: storage)
        _ = try HistoryTools.commit(HistoryTools.cleared(history, scope: scope), previous: history, in: storage)
      } catch { lastError = error.localizedDescription; return false }
      await flush()
      return true
    }
    func removeEntries(_ ids: Set<UUID>) async -> Bool {
      guard await fenceFirst({ try await self.coordinator.fence(ids: ids) }) else { return false }
      do {
        let history = try HistoryTools.load(in: storage)
        _ = try HistoryTools.commit(HistoryTools.deleting(history, ids: ids), previous: history, in: storage)
      } catch { lastError = error.localizedDescription; return false }
      await flush()
      return true
    }
    func disposeForHistoryOff() async -> Bool {
      let before = await coordinator.snapshot()
      do {
        let snap = try await coordinator.dispose()
        watermark.value = snap.epoch
        apply(snap)
        if before.pendingCount + before.quarantine.count > 0 { disposalNotice = true }
        return true
      } catch { lastError = error.localizedDescription; return false }
    }
    func turnHistoryOff() async {
      watermark.value = epoch + 1
      _ = await disposeForHistoryOff()
    }
    func turnHistoryOn() async {
      let snap = await coordinator.snapshot()
      if snap.epoch < watermark.value { _ = await disposeForHistoryOff() }
      await flush()
    }
  }
  static func entry(_ n: Int, starred: Bool? = nil) -> Entry {
    Entry(id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))!,
      date: Date(timeIntervalSince1970: 1_700_000_000 + TimeInterval(n)),
      original: "原文\(n)", translated: "testo\(n)",
      from: "zh-CN", to: "it-IT", model: "r2-fixture", starred: starred, kind: .live)
  }
  static func makeStorage(_ label: String) -> (LocalJSONStorage, URL, UserDefaults, String) {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("lb-r2a2-\(label)-\(UUID().uuidString)")
    let suite = "lb.r2a2.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    return (LocalJSONStorage(directory: dir, defaults: defaults), dir, defaults, suite)
  }
  static func cleanup(_ dir: URL, _ defaults: UserDefaults, _ suite: String) {
    try? FileManager.default.removeItem(at: dir)
    defaults.removePersistentDomain(forName: suite)
  }

  static func main() async {
    let checker = Checker()
    func check(_ ok: Bool, _ why: String) { checker.check(ok, why) }

    // 1. Pending entry -> delete all -> background retry -> relaunch:
    //    must not resurrect.
    do {
      let (storage, dir, defaults, suite) = makeStorage("all")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = StoreSim(storage: storage, watermark: watermark)
      await store.bootstrap(keepHistory: true)
      await store.enqueue(entry(1))
      check(await store.clearHistory(scope: .all), "R2-02 全删返回成功")
      await store.flush()
      check(store.formal().isEmpty, "R2-02 全删后后台重试不复活待写")
      check((await store.coordinator.snapshot()).pendingCount == 0, "R2-02 全删后待写清空")
      let relaunched = StoreSim(storage: storage, watermark: watermark)
      await relaunched.bootstrap(keepHistory: true)
      check(relaunched.formal().isEmpty, "R2-02 全删后重建 Store 不复活待写")
    }

    // 2. Ordinary-only delete: formal starred retained, ordinary
    //    pending gone, starred pending retained and lands.
    do {
      let (storage, dir, defaults, suite) = makeStorage("ordinary")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let formalStar = entry(10, starred: true)
      _ = try! HistoryTools.commit([formalStar], previous: [], in: storage)
      let store = StoreSim(storage: storage, watermark: watermark)
      await store.bootstrap(keepHistory: true)
      let ordinaryPending = entry(11)
      let starredPending = entry(12, starred: true)
      await store.enqueue(ordinaryPending)
      await store.enqueue(starredPending)
      check(await store.clearHistory(scope: .ordinaryOnly), "R2-02 仅普通删除返回成功")
      check(Set(store.formal().map(\.id)) == [formalStar.id, starredPending.id],
        "R2-02 仅普通删除保留收藏与收藏待写、清除普通待写")
      let relaunched = StoreSim(storage: storage, watermark: watermark)
      await relaunched.bootstrap(keepHistory: true)
      check(Set(relaunched.formal().map(\.id)) == [formalStar.id, starredPending.id],
        "R2-02 仅普通删除后重建不复活普通待写")
    }

    // 3. Stale pre-delete snapshot cannot reinsert (commit fence +
    //    epoch rejection); post-delete new entry lands.
    do {
      let (storage, dir, defaults, suite) = makeStorage("stale")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = StoreSim(storage: storage, watermark: watermark)
      await store.bootstrap(keepHistory: true)
      let old = entry(21)
      await store.enqueue(old)
      let staleCandidates = (await store.coordinator.snapshot()).durableEntries
      let staleEpoch = store.epoch
      _ = await store.clearHistory(scope: .all)
      let staleResult = await store.commitChunk(staleCandidates)
      var staleCommitted = false
      if case .committed(let ids) = staleResult { staleCommitted = !ids.isEmpty }
      check(!staleCommitted && store.formal().isEmpty, "R2-02 旧快照提交被围栏拒绝")
      let staleEnqueue = await store.coordinator.enqueue([old], epoch: staleEpoch)
      check(staleEnqueue.rejectedIDs == [old.id], "R2-02 旧 epoch 快照入队被拒绝")
      let fresh = entry(22)
      await store.enqueue(fresh)
      await store.flush()
      check(store.formal().map(\.id) == [fresh.id], "R2-02 删除后新入队条目正常落盘")
    }

    // 4. Single delete of an entry still present in pending
    //    (confirm-failed state) must not resurrect on replay.
    do {
      let (storage, dir, defaults, suite) = makeStorage("single")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = StoreSim(storage: storage, watermark: watermark)
      await store.bootstrap(keepHistory: true)
      let e = entry(31)
      await store.enqueue(e)
      _ = try! HistoryTools.commit([e], previous: [], in: storage)
      check(await store.removeEntries([e.id]), "R2-02 单删返回成功")
      check(store.formal().isEmpty, "R2-02 单删后待写副本不复活")
      let relaunched = StoreSim(storage: storage, watermark: watermark)
      await relaunched.bootstrap(keepHistory: true)
      check(relaunched.formal().isEmpty, "R2-02 单删后重建不复活")
    }

    // 5. Fence write failure: delete fails visibly, formal history
    //    untouched; after the disk recovers the retry succeeds.
    do {
      let (storage, dir, defaults, suite) = makeStorage("fail")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = StoreSim(storage: storage, watermark: watermark)
      await store.bootstrap(keepHistory: true)
      let formalEntry = entry(41)
      _ = try! HistoryTools.commit([formalEntry], previous: [], in: storage)
      await store.enqueue(entry(42))
      let file = storage.url(HistoryTools.livePendingKey)
      try! FileManager.default.removeItem(at: file)
      try! FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
      let cleared = await store.clearHistory(scope: .all)
      check(!cleared && !store.lastError.isEmpty, "R2-02 待写围栏写失败时删除明确失败并报错")
      check(store.formal().map(\.id) == [formalEntry.id], "R2-02 删除失败时正式历史未被清空")
      try! FileManager.default.removeItem(at: file)
      check(await store.clearHistory(scope: .all), "R2-02 磁盘恢复后重试删除成功")
      check(store.formal().isEmpty, "R2-02 重试删除后正式历史清空")
      let relaunched = StoreSim(storage: storage, watermark: watermark)
      await relaunched.bootstrap(keepHistory: true)
      check(relaunched.formal().isEmpty, "R2-02 重试删除后重建不复活")
    }

    // 6. Turning history off disposes unsaved pending with notice;
    //    formal history retained; reopening/relaunch never
    //    resurrects disposed entries.
    do {
      let (storage, dir, defaults, suite) = makeStorage("off")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = StoreSim(storage: storage, watermark: watermark)
      await store.bootstrap(keepHistory: true)
      let saved = entry(51)
      await store.enqueue(saved)
      await store.flush()
      check(store.formal().map(\.id) == [saved.id], "R2-02 关闭前已保存条目在正式历史")
      await store.enqueue(entry(52))
      await store.turnHistoryOff()
      check(store.disposalNotice, "R2-02 关闭历史时明确提示未保存记录已丢弃")
      check(store.formal().map(\.id) == [saved.id], "R2-02 关闭历史不删除已有正式记录")
      await store.turnHistoryOn()
      check(store.formal().map(\.id) == [saved.id], "R2-02 重新开启不复活关闭时处置的待写")
      let relaunched = StoreSim(storage: storage, watermark: watermark)
      await relaunched.bootstrap(keepHistory: true)
      check(relaunched.formal().map(\.id) == [saved.id], "R2-02 关闭处置后重建不复活待写")
      let fresh = entry(53)
      await relaunched.enqueue(fresh)
      await relaunched.flush()
      check(Set(relaunched.formal().map(\.id)) == [saved.id, fresh.id], "R2-02 重新开启后新记录正常保存")
    }

    // 7. Delete during an in-flight flush: the fence supersedes the
    //    loop and the landed batch is wiped by the formal clear.
    do {
      let (storage, dir, defaults, suite) = makeStorage("inflight")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = StoreSim(storage: storage, watermark: watermark)
      await store.bootstrap(keepHistory: true)
      await store.enqueue(entry(61))
      await store.enqueue(entry(62))
      store.onCommitHook = { _ = await store.clearHistory(scope: .all) }
      await store.flush()
      store.onCommitHook = nil
      check(store.formal().isEmpty, "R2-02 在飞提交期间删除后不复活")
      check((await store.coordinator.snapshot()).pendingCount == 0, "R2-02 在飞删除后待写清空")
      let relaunched = StoreSim(storage: storage, watermark: watermark)
      await relaunched.bootstrap(keepHistory: true)
      check(relaunched.formal().isEmpty, "R2-02 在飞删除后重建不复活")
    }

    // 8. Production wiring: fence-first deletes, disposal on
    //    history-off, watermark persistence, Live notice.
    do {
      let app = try! String(contentsOfFile: "LinguaBridge/LinguaBridgeApp.swift", encoding: .utf8)
      let live = try! String(contentsOfFile: "LinguaBridge/Live.swift", encoding: .utf8)
      check(app.contains("livePendingOrchestrator.fence(scope:"), "R2-02 clearHistory 先围栏待写")
      check(app.contains("livePendingOrchestrator.fence(ids:"), "R2-02 removeEntries 先围栏待写")
      check(app.contains("disposeLivePendingForHistoryOff"), "R2-02 关闭历史处置待写")
      check(app.contains("persistLivePendingEpochWatermark"), "R2-02 epoch 水位持久化")
      check(app.contains("删除未完成：待写记录未能同步处理"), "R2-02 删除失败可见报错文案")
      check(live.contains("历史保存已关闭，未保存的同传记录已丢弃"), "R2-02 Live 关闭处置提示")
    }

    if checker.failures.isEmpty {
      FileHandle.standardError.write(Data("PASS: R2-02 delete fence closed loop\n".utf8))
    } else {
      FileHandle.standardError.write(Data("RED: R2-02 \(checker.failures.count) check(s) failing\n".utf8))
      precondition(false, "R2-02 failures")
    }
  }
}
