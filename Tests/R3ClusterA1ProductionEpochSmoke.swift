import Foundation

// R3-01 (green, R4 P1-A): the production generation fence covers
// View overflow and delayed submission tasks. The harness drives
// the production LivePendingSaveOrchestrator the SwiftUI Store
// delegates to — coordinator-stamped LivePendingSubmission
// tokens, the effective-epoch commit gate inside the production
// serial tail, monotonic mirror write-back, disposal state
// machine, and the bounded LivePendingHistoryQueue — against
// real I/O. The SwiftUI Store shell itself is covered by wiring
// guards (it cannot execute on portable runners).
@main struct R3ClusterA1ProductionEpochSmoke {
  final class Checker {
    var failures: [String] = []
    func check(_ ok: Bool, _ why: String) {
      let line = (ok ? "PASS: " : "FAIL: ") + why + "\n"
      FileHandle.standardError.write(Data(line.utf8))
      if !ok { failures.append(why) }
    }
  }
  final class WatermarkBox: @unchecked Sendable { var value: UInt64 = 0 }
  final class BoolBox: @unchecked Sendable { var value = true }
  // One-shot async gate used to suspend a real submission Task.
  final class AsyncGate: @unchecked Sendable {
    private var continuation: CheckedContinuation<Void, Never>?
    private var opened = false
    func wait() async {
      if opened { return }
      await withCheckedContinuation { continuation = $0 }
    }
    func open() {
      opened = true
      continuation?.resume()
      continuation = nil
    }
  }
  // Thin Store adapter over the production orchestrator: tokens
  // stamped synchronously at finalization, monotonic mirror
  // write-back, watermark noted synchronously on history-off,
  // chunk commits gated inside the production serial tail.
  final class StoreSim: @unchecked Sendable {
    let storage: LocalJSONStorage
    let orchestrator: LivePendingSaveOrchestrator
    let watermark: WatermarkBox
    let saving = BoolBox()
    var coordinator: LivePendingCoordinator { orchestrator.coordinator }
    var mirror: LivePendingMirrorState { orchestrator.mirrorState }
    var keepHistory: Bool { get { saving.value } set { saving.value = newValue } }
    var viewOverflow = LivePendingHistoryQueue<LivePendingSubmission>(
      byteSize: { (try? JSONEncoder().encode($0.entry).count) ?? Int.max })
    init(storage: LocalJSONStorage, watermark: WatermarkBox) {
      self.storage = storage
      self.watermark = watermark
      self.orchestrator = LivePendingSaveOrchestrator(
        coordinator: LivePendingCoordinator(storage: storage),
        watermarkLoad: { watermark.value },
        watermarkSave: { watermark.value = $0 })
    }
    var context: LivePendingCommitContext {
      LivePendingCommitContext(
        savingEnabled: { [saving] in saving.value },
        loadHistory: { [storage] in (try? HistoryTools.load(in: storage)) ?? [] },
        commitHistory: { [storage, saving] next, previous, authorize in
          guard saving.value, authorize() else { return "待写状态已变化，请重试" }
          do {
            _ = try HistoryTools.commit(next, previous: previous, in: storage)
            return nil
          } catch { return error.localizedDescription }
        })
    }
    func formal() -> [Entry] { (try? HistoryTools.load(in: storage)) ?? [] }
    func persistWatermark(_ epoch: UInt64) { orchestrator.persistWatermark(epoch) }
    func bootstrap() async {
      let snap = try! await orchestrator.bootstrap(savingEnabled: keepHistory)
      orchestrator.applySnapshot(snap)
      if keepHistory { await flush() }
      else if snap.pendingCount + snap.quarantine.count > 0 { _ = await disposeForHistoryOff() }
    }
    // Production Store.stampLivePendingSubmission: synchronous.
    func stamp(_ entry: Entry) -> LivePendingSubmission {
      orchestrator.stamp(entry, savingEnabled: keepHistory)
    }
    // Production Store.enqueueLivePending(submission:).
    @discardableResult func submit(_ submission: LivePendingSubmission) async -> LivePendingEnqueueOutcome {
      let outcome = await orchestrator.enqueue(submission, savingEnabled: keepHistory)
      if outcome.rejectedIDs.contains(submission.id), !outcome.staleIDs.contains(submission.id),
        keepHistory {
        viewOverflow.enqueueResult(submission)
      }
      return outcome
    }
    func submitFinalized(_ entry: Entry) async { _ = await submit(stamp(entry)) }
    // View retries carry the original token unchanged.
    func retryViewOverflow() async {
      for submission in viewOverflow.entries {
        let outcome = await orchestrator.enqueue(submission, savingEnabled: keepHistory)
        if !outcome.rejectedIDs.contains(submission.id) || outcome.staleIDs.contains(submission.id) {
          viewOverflow.remove(ids: [submission.id])
        }
      }
      await orchestrator.refreshMirror()
    }
    // Production commit path: the gate is captured against the
    // effective epoch and evaluated inside the production tail.
    func captureGate() async -> LivePendingCommitGate { await orchestrator.captureCommitGate() }
    func runQueuedCommit(gate: LivePendingCommitGate, candidates: [Entry]) async -> LivePendingChunkResult {
      await orchestrator.runCapturedCommit(gate, candidates: candidates, context: context)
    }
    func commitChunk(_ candidates: [Entry]) async -> LivePendingChunkResult {
      await orchestrator.commitChunk(candidates, context: context)
    }
    func flush() async {
      _ = await orchestrator.flush(context: context, force: true, sleeper: { _ in })
      await orchestrator.refreshMirror()
    }
    func clearHistory(scope: HistoryTools.ClearScope) async -> Bool {
      do {
        let snap = try await orchestrator.fence(scope: scope)
        orchestrator.applySnapshot(snap, fenceScope: scope)
        let history = try HistoryTools.load(in: storage)
        _ = try HistoryTools.commit(HistoryTools.cleared(history, scope: scope), previous: history, in: storage)
      } catch { return false }
      await flush()
      return true
    }
    func removeEntries(_ ids: Set<UUID>) async -> Bool {
      do {
        let snap = try await orchestrator.fence(ids: ids)
        orchestrator.applySnapshot(snap)
        let history = try HistoryTools.load(in: storage)
        _ = try HistoryTools.commit(HistoryTools.deleting(history, ids: ids), previous: history, in: storage)
      } catch { return false }
      await flush()
      return true
    }
    func disposeForHistoryOff() async -> Bool {
      let result = await orchestrator.disposeNow()
      if let snap = result.snapshot { orchestrator.applySnapshot(snap) }
      return result.success
    }
    func turnHistoryOff() async {
      keepHistory = false
      orchestrator.noteSavingTurnedOff()
      _ = await disposeForHistoryOff()
      viewOverflow.discardAll()
    }
    func turnHistoryOn() async {
      keepHistory = true
      _ = await orchestrator.ensureDisposalConfirmed()
      await orchestrator.refreshMirror()
      await flush()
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
      .appendingPathComponent("lb-r3a1-\(label)-\(UUID().uuidString)")
    let suite = "lb.r3a1.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    return (LocalJSONStorage(directory: dir, defaults: defaults), dir, defaults, suite)
  }
  static func cleanup(_ dir: URL, _ defaults: UserDefaults, _ suite: String) {
    try? FileManager.default.removeItem(at: dir)
    defaults.removePersistentDomain(forName: suite)
  }
  static func fillToOverflow(_ store: StoreSim, base: Int = 0) async {
    let batch = (0..<2_500).map { store.stamp(entry(base + $0)) }
    _ = await store.coordinator.enqueue(batch)
    store.orchestrator.applySnapshot(await store.coordinator.snapshot())
  }

  static func main() async {
    let checker = Checker()
    func check(_ ok: Bool, _ why: String) { checker.check(ok, why) }

    // 1. Suspended View submission Task -> clear-all -> resume:
    //    zero write-back. The token was stamped at finalization,
    //    rejected into View overflow, and its retry task is held
    //    on a gate while the fence lands.
    do {
      let (storage, dir, defaults, suite) = makeStorage("overflow-clear")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = StoreSim(storage: storage, watermark: watermark)
      await store.bootstrap()
      await fillToOverflow(store)
      let x = entry(9_001)
      await store.submitFinalized(x)
      check(store.viewOverflow.entries.map(\.id) == [x.id], "R3-01 前置：被拒令牌进入 View 本地 overflow")
      let token = store.viewOverflow.entries[0]
      let gate = AsyncGate()
      let suspended = Task { await gate.wait(); _ = await store.submit(token) }
      check(await store.clearHistory(scope: .all), "R3-01 清空历史返回成功")
      check(store.formal().isEmpty, "R3-01 清空后正式历史为空")
      gate.open()
      _ = await suspended.value
      await store.retryViewOverflow()
      await store.flush()
      check(store.formal().isEmpty, "R3-01 挂起的 View 提交任务恢复后零回写")
      check((await store.coordinator.snapshot()).pendingCount == 0, "R3-01 旧 overflow 令牌被永久拒绝")
      let relaunched = StoreSim(storage: storage, watermark: watermark)
      await relaunched.bootstrap()
      _ = await relaunched.submit(token)
      await relaunched.flush()
      check(relaunched.formal().isEmpty, "R3-01 退出+杀进程重建后旧令牌不复活")
    }

    // 2. History off -> on: a token stamped before the off period
    //    never lands as a new record after re-enable.
    do {
      let (storage, dir, defaults, suite) = makeStorage("off-on")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = StoreSim(storage: storage, watermark: watermark)
      await store.bootstrap()
      await fillToOverflow(store)
      let x = entry(9_002)
      await store.submitFinalized(x)
      check(store.viewOverflow.entries.map(\.id) == [x.id], "R3-01 前置：关闭前 overflow 令牌已暂存")
      let suspended = store.viewOverflow.entries
      await store.turnHistoryOff()
      await store.turnHistoryOn()
      for token in suspended { _ = await store.submit(token) }
      await store.flush()
      check(store.formal().isEmpty, "R3-01 关闭再开启后延迟令牌不得当新记录保存")
      let relaunched = StoreSim(storage: storage, watermark: watermark)
      await relaunched.bootstrap()
      check(relaunched.formal().isEmpty, "R3-01 off/on 后重建不复活延迟条目")
      let fresh = entry(9_010)
      await relaunched.submitFinalized(fresh)
      await relaunched.flush()
      check(relaunched.formal().map(\.id) == [fresh.id], "R3-01 重新开启后新令牌正常保存")
    }

    // 3. Retaining fences re-stamp tokens: ordinary-only clear
    //    keeps a starred overflow token submittable and kills an
    //    ordinary one; single delete keeps unrelated tokens.
    do {
      let (storage, dir, defaults, suite) = makeStorage("retain")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = StoreSim(storage: storage, watermark: watermark)
      await store.bootstrap()
      await fillToOverflow(store)
      let ordinary = entry(9_020)
      let starred = entry(9_021, starred: true)
      await store.submitFinalized(ordinary)
      await store.submitFinalized(starred)
      check(Set(store.viewOverflow.entries.map(\.id)) == [ordinary.id, starred.id],
        "R3-01 前置：普通+收藏令牌均在 overflow")
      check(await store.clearHistory(scope: .ordinaryOnly), "R3-01 仅普通删除返回成功")
      await store.retryViewOverflow()
      await store.flush()
      check(store.formal().map(\.id) == [starred.id], "R3-01 仅普通删除保留收藏 overflow、拒绝普通 overflow")
      // Single delete of an unrelated formal entry: a fresh
      // overflow token stamped before it remains submittable.
      await fillToOverflow(store, base: 3_000)
      let keep = entry(9_022)
      await store.submitFinalized(keep)
      check(store.viewOverflow.entries.map(\.id) == [keep.id], "R3-01 前置：单删前 overflow 令牌已暂存")
      check(await store.removeEntries([starred.id]), "R3-01 单删返回成功")
      await store.retryViewOverflow()
      await store.flush()
      let formalIDs = Set(store.formal().map(\.id))
      check(formalIDs.contains(keep.id) && !formalIDs.contains(starred.id),
        "R3-01 单删不误杀无关 overflow 令牌")
    }

    // 4. Bounded end-to-end: 3100 finalized against a full
    //    coordinator retain 2000 durable + 500 volatile + 500
    //    local; the remaining 100 are explicitly rejected.
    do {
      let (storage, dir, defaults, suite) = makeStorage("bounded")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = StoreSim(storage: storage, watermark: watermark)
      await store.bootstrap()
      await fillToOverflow(store)
      for n in 0..<600 { await store.submitFinalized(entry(10_000 + n)) }
      let snap = await store.coordinator.snapshot()
      check(store.viewOverflow.count == 500, "R3-01 本地 overflow 条数上限 500 生效")
      check(store.viewOverflow.rejectedOverflowCount == 100, "R3-01 超限显式拒绝计数（用户可见状态）")
      check(store.viewOverflow.isFull, "R3-01 本地 overflow 满状态可判定（停止暂存）")
      check(snap.pendingCount + store.viewOverflow.count == 3_000, "R3-01 2501+ 连续定稿端到端有界（3000）")
      check(snap.pendingCount == 2_500, "R3-01 协调器 durable+volatile 保持 2500 上限")
    }

    // 5. Local queue byte bound: ~1MiB entries stop at the byte
    //    budget, not the count bound, with explicit rejection.
    do {
      let (storage, dir, defaults, suite) = makeStorage("bytes")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = StoreSim(storage: storage, watermark: watermark)
      await store.bootstrap()
      var queue = LivePendingHistoryQueue<LivePendingSubmission>(
        byteSize: { (try? JSONEncoder().encode($0.entry).count) ?? Int.max })
      let bigText = String(repeating: "大", count: 170_000)
      var results: [LivePendingHistoryQueue<LivePendingSubmission>.EnqueueResult] = []
      for n in 0..<12 {
        results.append(queue.enqueueResult(store.stamp(entry(20_000 + n, text: bigText))))
      }
      check(queue.totalBytes <= queue.maximumBytes, "R3-01 本地队列字节上限不被突破")
      check(results.contains(.rejectedFull) && queue.count < 500, "R3-01 字节上限先于条数上限显式拒绝")
      check(queue.rejectedOverflowCount == results.filter { $0 == .rejectedFull }.count,
        "R3-01 字节超限拒绝计数准确")
      // Coordinator durable byte budget also rejects explicitly:
      // fill durable bytes, the next token lands in bounded
      // overflow instead of growing the document past 16MiB.
      let bigBatch = (0..<15).map { store.stamp(entry(21_000 + $0, text: bigText)) }
      let outcome = await store.coordinator.enqueue(bigBatch)
      check(outcome.durableIDs.count + outcome.volatileIDs.count + outcome.rejectedIDs.count == 15,
        "R3-01 字节预算下每条定稿都有明确去向")
      let envelopeBytes = (try? Data(contentsOf: storage.url(HistoryTools.livePendingKey)).count) ?? 0
      check(envelopeBytes <= HistoryTools.maximumBytes, "R3-01 待写文档不突破 16MiB")
    }

    // 6. Queued commit gate: not-started commits are rejected
    //    after off/fence; a started commit completes and a
    //    deletion queued behind it still wipes it.
    do {
      let (storage, dir, defaults, suite) = makeStorage("gate")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = StoreSim(storage: storage, watermark: watermark)
      await store.bootstrap()
      let x = entry(9_003)
      await store.submitFinalized(x)
      let queuedCandidates = (await store.coordinator.snapshot()).durableEntries
      let gate = await store.captureGate()
      store.keepHistory = false
      store.persistWatermark(store.mirror.epoch + 1)
      let result = await store.runQueuedCommit(gate: gate, candidates: queuedCandidates)
      var committed = false
      if case .committed(let ids) = result { committed = !ids.isEmpty }
      check(!committed && store.formal().isEmpty, "R3-01 关闭后未开始的排队提交被拒绝（零回写）")
      _ = await store.disposeForHistoryOff()
      await store.turnHistoryOn()
      check(store.formal().isEmpty, "R3-01 排队提交被拒后重新开启不复活")
      // Started-commit semantics: gate passes, commit lands, then
      // the formal clear queued behind it wipes the record.
      let y = entry(9_004)
      await store.submitFinalized(y)
      let startedGate = await store.captureGate()
      let started = await store.runQueuedCommit(gate: startedGate,
        candidates: (await store.coordinator.snapshot()).durableEntries)
      var startedCommitted = false
      if case .committed(let ids) = started { startedCommitted = ids == [y.id] }
      check(startedCommitted && store.formal().map(\.id) == [y.id], "R3-01 已开始提交按不可逆语义完成")
      check(await store.clearHistory(scope: .all), "R3-01 已开始提交后的清空返回成功")
      check(store.formal().isEmpty, "R3-01 排队其后的正式清空仍清除已开始提交")
      // Fence variant: gate captured, fence lands, gate rejects.
      let z = entry(9_005)
      await store.submitFinalized(z)
      let fenceGate = await store.captureGate()
      let zCandidates = (await store.coordinator.snapshot()).durableEntries
      check(await store.clearHistory(scope: .all), "R3-01 fence 清空返回成功")
      let fenced = await store.runQueuedCommit(gate: fenceGate, candidates: zCandidates)
      var fencedCommitted = false
      if case .committed(let ids) = fenced { fencedCommitted = !ids.isEmpty }
      check(!fencedCommitted && store.formal().isEmpty, "R3-01 fence 后未开始的排队提交被拒绝")
    }

    // 7. Monotonic mirror write-back: an older snapshot applied
    //    after a newer one changes nothing; watermark never rewinds.
    do {
      let (storage, dir, defaults, suite) = makeStorage("mirror")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = StoreSim(storage: storage, watermark: watermark)
      await store.bootstrap()
      await store.submitFinalized(entry(9_030))
      let older = await store.coordinator.snapshot()
      check(await store.clearHistory(scope: .all), "R3-01 镜像测试清空成功")
      let epochAfterFence = store.mirror.epoch
      check(!store.orchestrator.applySnapshot(older), "R3-01 旧 snapshot 写回被拒绝")
      check(store.mirror.epoch == epochAfterFence && store.mirror.mirrorIDs.isEmpty,
        "R3-01 旧 snapshot 不覆盖新 epoch/镜像")
      check(LivePendingMirrorState.advancedWatermark(current: 7, proposed: 3) == 7,
        "R3-01 水位单调不回退")
      store.persistWatermark(1)
      check(watermark.value >= epochAfterFence, "R3-01 持久化水位不回退")
    }

    // 8. Production wiring: creation-epoch tokens issued by the
    //    single owner, retries carry the original epoch, the
    //    commit gate rechecks keepHistory + epoch inside the tail.
    do {
      let app = try! String(contentsOfFile: "LinguaBridge/LinguaBridgeApp.swift", encoding: .utf8)
      let live = try! String(contentsOfFile: "LinguaBridge/Live.swift", encoding: .utf8)
      let tools = try! String(contentsOfFile: "LinguaBridge/HistoryTools.swift", encoding: .utf8)
      let protocolSource = try! String(contentsOfFile: "LinguaBridge/LiveProtocol.swift", encoding: .utf8)
      check(tools.contains("struct LivePendingSubmission"), "R3-01 生产代际令牌类型存在（Entry+epoch 唯一 owner）")
      check(tools.contains("func stampSubmission"), "R3-01 协调器同步发放创建代际令牌")
      check(tools.contains("struct LivePendingCommitGate"), "R3-01 生产提交门类型存在")
      check(tools.contains("struct LivePendingMirrorState"), "R3-01 生产单调镜像状态存在")
      check(app.contains("stampLivePendingSubmission"), "R3-01 Store 同步发放定稿代际")
      check(app.contains("enqueueLivePending(_ submission: LivePendingSubmission)"), "R3-01 Store 提交入口只接受代际令牌")
      check(tools.contains("LivePendingCommitGate(capturedEpoch:"), "R3-01 编排层捕获生产门")
      check(app.contains("livePendingOrchestrator.commitChunk"), "R3-01 Store 排队提交经生产门重查")
      check(tools.contains("LivePendingSaveOrchestrator"), "R3-01 Store 经生产编排层单调写回 snapshot/watermark")
      check(app.contains("noteSavingTurnedOff()"), "R3-01 关闭保存同步通知协调器水位")
      check(live.contains("stampLivePendingSubmission"), "R3-01 Live 定稿时同步取得代际令牌")
      check(!live.contains("pendingState.wrappedValue.enqueue(entry)"), "R3-01 Live overflow 不再保存裸 Entry")
      check(live.contains("LivePendingHistoryQueue<LivePendingSubmission>"), "R3-01 Live overflow 保存代际令牌")
      check(live.contains("导出本地待写记录"), "R3-01 本地 overflow 满时有导出入口")
      check(protocolSource.contains("maximumBytes"), "R3-01 本地队列具备字节上限")
      check(protocolSource.contains("rejectedOverflowCount"), "R3-01 本地队列超限显式计数（用户可见状态来源）")
    }

    if checker.failures.isEmpty {
      FileHandle.standardError.write(Data("PASS: R3-01 production epoch fence closed loop\n".utf8))
    } else {
      FileHandle.standardError.write(Data("RED: R3-01 \(checker.failures.count) check(s) failing\n".utf8))
      precondition(false, "R3-01 failures")
    }
  }
}
