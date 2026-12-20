import Foundation

// R4 P1-A (R3-01 remainder): the production commit gate treats
// the immediately-effective epoch watermark and any unconfirmed
// disposal as fence inputs. The harness drives the production
// LivePendingSaveOrchestrator the SwiftUI Store delegates to —
// off/on transitions, watermark advance, disposal state machine,
// flush gating, queued commits on the production serial tail —
// against the real coordinator and real file I/O. Storage
// refusal is injected by replacing the storage directory with a
// regular file (atomic writes then fail while the in-memory
// envelope survives), which works even when the test process
// runs as root.
@main struct R4ClusterA1DisposalFenceSmoke {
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
  // Thin Store adapter: every sequence delegates to the production
  // orchestrator exactly as LinguaBridgeApp.Store does; only the
  // formal-history surface (load/commit) is supplied directly.
  final class Harness: @unchecked Sendable {
    let storage: LocalJSONStorage
    let orchestrator: LivePendingSaveOrchestrator
    let saving = BoolBox()
    var keepHistory: Bool { get { saving.value } set { saving.value = newValue } }
    init(storage: LocalJSONStorage, watermark: WatermarkBox) {
      self.storage = storage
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
    func bootstrap() async {
      let snap = try! await orchestrator.bootstrap(savingEnabled: keepHistory)
      orchestrator.applySnapshot(snap)
      if keepHistory { await flushNow() }
    }
    @discardableResult func submit(_ entry: Entry) async -> (LivePendingSubmission, LivePendingEnqueueOutcome) {
      let token = orchestrator.stamp(entry, savingEnabled: keepHistory)
      let outcome = await orchestrator.enqueue(token, savingEnabled: keepHistory)
      return (token, outcome)
    }
    func submitFinalized(_ entry: Entry) async { _ = await submit(entry) }
    func flushNow() async {
      _ = await orchestrator.flush(context: context, force: false, sleeper: { _ in })
      await orchestrator.refreshMirror()
    }
    // Store.kickLivePendingFlush: an unconfirmed disposal blocks
    // the flush and drives disposal instead.
    @discardableResult func kickFlush() async -> Bool {
      guard keepHistory else { return false }
      if !orchestrator.isDisposalConfirmed {
        guard await orchestrator.ensureDisposalConfirmed() else { return false }
      }
      await flushNow()
      return true
    }
    func turnOff() async {
      keepHistory = false
      orchestrator.noteSavingTurnedOff()
      _ = await orchestrator.ensureDisposalConfirmed()
      await orchestrator.refreshMirror()
    }
    @discardableResult func turnOn() async -> Bool {
      keepHistory = true
      guard await orchestrator.ensureDisposalConfirmed() else { return false }
      await orchestrator.refreshMirror()
      await flushNow()
      return true
    }
    func clearHistory(scope: HistoryTools.ClearScope) async -> Bool {
      do {
        let snap = try await orchestrator.fence(scope: scope)
        orchestrator.applySnapshot(snap, fenceScope: scope)
        let history = try HistoryTools.load(in: storage)
        _ = try HistoryTools.commit(HistoryTools.cleared(history, scope: scope), previous: history, in: storage)
      } catch { return false }
      await flushNow()
      return true
    }
  }
  static func entry(_ n: Int, starred: Bool? = nil) -> Entry {
    Entry(id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))!,
      date: Date(timeIntervalSince1970: 1_700_000_000 + TimeInterval(n)),
      original: "原文\(n)", translated: "testo\(n)",
      from: "zh-CN", to: "it-IT", model: "r4-fixture", starred: starred, kind: .live)
  }
  static func makeStorage(_ label: String) -> (LocalJSONStorage, URL, UserDefaults, String) {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("lb-r4a1-\(label)-\(UUID().uuidString)")
    let suite = "lb.r4a1.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    return (LocalJSONStorage(directory: dir, defaults: defaults), dir, defaults, suite)
  }
  static func cleanup(_ dir: URL, _ defaults: UserDefaults, _ suite: String) {
    try? FileManager.default.removeItem(at: dir)
    try? FileManager.default.removeItem(at: dir.appendingPathExtension("aside"))
    defaults.removePersistentDomain(forName: suite)
  }
  static func breakStorage(_ dir: URL) {
    let aside = dir.appendingPathExtension("aside")
    try! FileManager.default.moveItem(at: dir, to: aside)
    _ = FileManager.default.createFile(atPath: dir.path, contents: Data())
  }
  static func healStorage(_ dir: URL) {
    let aside = dir.appendingPathExtension("aside")
    try! FileManager.default.removeItem(at: dir)
    try! FileManager.default.moveItem(at: aside, to: dir)
  }

  static func main() async {
    let checker = Checker()
    func check(_ ok: Bool, _ why: String) { checker.check(ok, why) }

    // A. Queued production commit (captured epoch E, queued in
    //    the tail unstarted) -> off -> on with disposal refused
    //    twice -> tail released: zero write-back. After recovery
    //    disposal lands, the old durable entry still never
    //    writes, and a new-generation entry saves.
    do {
      let (storage, dir, defaults, suite) = makeStorage("queued")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = Harness(storage: storage, watermark: watermark)
      await store.bootstrap()
      let x = entry(1)
      await store.submitFinalized(x)
      check((await store.orchestrator.snapshot()).durableEntries.map(\.id) == [x.id],
        "R4-A 前置：旧条目 X 已 durable 且在镜像中")
      let candidates = (await store.orchestrator.snapshot()).durableEntries
      let gate = await store.orchestrator.captureCommitGate()
      let blocker = AsyncGate()
      _ = store.orchestrator.tail.enqueue { await blocker.wait() }
      let queued = store.orchestrator.enqueueCapturedCommit(gate, candidates: candidates, context: store.context)
      breakStorage(dir)
      await store.turnOff()
      check(!store.orchestrator.isDisposalConfirmed, "R4-A 关闭后 dispose 拒写：处置未确认")
      let turnedOn = await store.turnOn()
      check(!turnedOn && !store.orchestrator.isDisposalConfirmed,
        "R4-A 重新开启时 dispose 再次失败：禁止冲刷")
      check(store.orchestrator.lastDisposalError != nil, "R4-A dispose 失败保留可见错误状态")
      healStorage(dir)
      blocker.open()
      let result = await queued.value
      var committed = false
      if case .committed(let ids) = result { committed = !ids.isEmpty }
      check(!committed, "R4-A 排队提交释放后被生产门拒绝")
      check(store.formal().isEmpty, "R4-A off→on（dispose 两轮失败）后旧条目零回写")
      check(await store.orchestrator.ensureDisposalConfirmed(), "R4-A 存储恢复后 dispose 重试成功")
      await store.flushNow()
      check(store.formal().isEmpty, "R4-A dispose 恢复后旧 durable 仍不回写")
      check((await store.orchestrator.snapshot()).pendingCount == 0, "R4-A 恢复后旧待写已处置清空")
      let y = entry(2)
      await store.submitFinalized(y)
      await store.flushNow()
      check(store.formal().map(\.id) == [y.id], "R4-A 恢复后新世代记录正常保存")
    }

    // B. Flush path: off -> on with disposal refused twice; the
    //    flush entry gate supersedes without writing, and after
    //    recovery the old durable entry is disposed, not saved.
    do {
      let (storage, dir, defaults, suite) = makeStorage("flushpath")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = Harness(storage: storage, watermark: watermark)
      await store.bootstrap()
      let x = entry(3)
      await store.submitFinalized(x)
      breakStorage(dir)
      await store.turnOff()
      let turnedOn = await store.turnOn()
      check(!turnedOn, "R4-A flush 路径：开启时 dispose 失败不得冲刷")
      let outcome = await store.orchestrator.flush(context: store.context, force: false, sleeper: { _ in })
      check(outcome == .superseded, "R4-A 未确认处置下 flush 入口 fail-closed")
      check(!(await store.kickFlush()), "R4-A kick flush 在处置未确认时被阻断")
      healStorage(dir)
      check(await store.kickFlush(), "R4-A 存储恢复后 kick 先完成处置再冲刷")
      check(store.formal().isEmpty, "R4-A flush 路径旧 durable 条目处置后不回写")
      check((await store.orchestrator.snapshot()).pendingCount == 0, "R4-A flush 路径旧待写已清空")
    }

    // C. Two-round disposal failure with new-generation work:
    //    an entry finalized after re-enable is rejected retryably
    //    (not stale) while disposal fails, saves after recovery;
    //    an entry finalized while saving was off is permanently
    //    stale and never saves.
    do {
      let (storage, dir, defaults, suite) = makeStorage("newgen")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = Harness(storage: storage, watermark: watermark)
      await store.bootstrap()
      let x = entry(4)
      await store.submitFinalized(x)
      breakStorage(dir)
      store.keepHistory = false
      store.orchestrator.noteSavingTurnedOff()
      let offToken = store.orchestrator.stamp(entry(5), savingEnabled: false)
      _ = await store.orchestrator.ensureDisposalConfirmed()
      store.keepHistory = true
      let (newToken, blockedOutcome) = await store.submit(entry(6))
      check(blockedOutcome.rejectedIDs.contains(newToken.id) && blockedOutcome.staleIDs.isEmpty,
        "R4-A 处置失败期间新世代令牌可重试拒绝（不标记 stale）")
      check(blockedOutcome.error != nil, "R4-A 处置失败期间入队保留可见错误")
      check(store.formal().isEmpty, "R4-A 处置失败期间零回写")
      healStorage(dir)
      check(await store.orchestrator.ensureDisposalConfirmed(), "R4-A 存储恢复后处置完成")
      let retryOutcome = await store.orchestrator.enqueue(newToken, savingEnabled: true)
      check(retryOutcome.durableIDs.contains(newToken.id), "R4-A 恢复后新世代令牌正常入队")
      await store.flushNow()
      check(store.formal().map(\.id) == [newToken.id], "R4-A 恢复后仅新世代记录保存")
      let offOutcome = await store.orchestrator.enqueue(offToken, savingEnabled: true)
      check(offOutcome.staleIDs.contains(offToken.id), "R4-A 关闭期间定稿令牌永久 stale")
      await store.flushNow()
      check(store.formal().map(\.id) == [newToken.id], "R4-A 关闭期间定稿记录不保存")
    }

    // D. Synchronous fence: the watermark advance invalidates the
    //    mirror immediately, a stale pre-off snapshot cannot
    //    resurrect it, and a gate captured before the off
    //    transition fails closed even with saving back on while
    //    disposal is still unconfirmed.
    do {
      let (storage, dir, defaults, suite) = makeStorage("syncfence")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = Harness(storage: storage, watermark: watermark)
      await store.bootstrap()
      let x = entry(7)
      await store.submitFinalized(x)
      let preOffSnapshot = await store.orchestrator.snapshot()
      let gate = await store.orchestrator.captureCommitGate()
      let candidates = preOffSnapshot.durableEntries
      store.keepHistory = false
      store.orchestrator.noteSavingTurnedOff()
      check(store.orchestrator.effectiveEpoch == watermark.value && watermark.value == preOffSnapshot.epoch + 1,
        "R4-A 关闭时有效世代立即等于推进后水位")
      check(store.orchestrator.mirrorState.mirrorIDs.isEmpty
        && store.orchestrator.mirrorState.epoch == watermark.value,
        "R4-A 水位推进同步失效镜像 ID 集")
      check(!store.orchestrator.applySnapshot(preOffSnapshot), "R4-A 旧 snapshot 写回被拒绝")
      check(store.orchestrator.mirrorState.mirrorIDs.isEmpty, "R4-A 旧 snapshot 不复活镜像 ID")
      store.keepHistory = true
      let result = await store.orchestrator.runCapturedCommit(gate, candidates: candidates, context: store.context)
      var committed = false
      if case .committed(let ids) = result { committed = !ids.isEmpty }
      check(!committed && store.formal().isEmpty, "R4-A 处置未确认时旧 gate fail-closed 零回写")
      check(await store.orchestrator.ensureDisposalConfirmed(), "R4-A 处置重试成功")
      await store.flushNow()
      check(store.formal().isEmpty, "R4-A 处置完成后旧条目仍不回写")
    }

    // E. Control: committed history survives off/on; pending
    //    entries are disposed; new entries save after re-enable.
    do {
      let (storage, dir, defaults, suite) = makeStorage("control")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = Harness(storage: storage, watermark: watermark)
      await store.bootstrap()
      let x = entry(8)
      await store.submitFinalized(x)
      await store.flushNow()
      check(store.formal().map(\.id) == [x.id], "R4-A 对照：关闭前已保存记录入正式历史")
      let y = entry(9)
      await store.submitFinalized(y)
      await store.turnOff()
      check(await store.turnOn(), "R4-A 对照：dispose 成功后开启冲刷")
      check(store.formal().map(\.id) == [x.id], "R4-A 对照：未保存待写被处置、已保存记录保留")
      let z = entry(10)
      await store.submitFinalized(z)
      await store.flushNow()
      check(Set(store.formal().map(\.id)) == [x.id, z.id] && store.formal().count == 2,
        "R4-A 对照：重新开启后新记录正常保存")
    }

    // F. Fence interplay: a queued commit behind a clear-all
    //    fence writes nothing and the fence confirms disposal; a
    //    retaining ordinary-only fence still lets the starred
    //    pending entry commit on the next flush.
    do {
      let (storage, dir, defaults, suite) = makeStorage("fence")
      defer { cleanup(dir, defaults, suite) }
      let watermark = WatermarkBox()
      let store = Harness(storage: storage, watermark: watermark)
      await store.bootstrap()
      let x = entry(11)
      await store.submitFinalized(x)
      let gate = await store.orchestrator.captureCommitGate()
      let candidates = (await store.orchestrator.snapshot()).durableEntries
      let blocker = AsyncGate()
      _ = store.orchestrator.tail.enqueue { await blocker.wait() }
      let queued = store.orchestrator.enqueueCapturedCommit(gate, candidates: candidates, context: store.context)
      check(await store.clearHistory(scope: .all), "R4-A fence 清空返回成功")
      check(store.orchestrator.isDisposalConfirmed, "R4-A 全清 fence 确认处置状态")
      blocker.open()
      let result = await queued.value
      var committed = false
      if case .committed(let ids) = result { committed = !ids.isEmpty }
      check(!committed && store.formal().isEmpty, "R4-A fence 后排队提交零回写")
      let ordinary = entry(12)
      let starred = entry(13, starred: true)
      await store.submitFinalized(ordinary)
      await store.submitFinalized(starred)
      check(await store.clearHistory(scope: .ordinaryOnly), "R4-A 仅普通删除返回成功")
      check(store.formal().map(\.id) == [starred.id], "R4-A 保留型 fence 后收藏待写正常保存")
    }

    // R5: inject revocation in both suspension windows after the first
    // tail gate. No new history write may start after the last fence.
    for atWriteHandoff in [false, true] {
      let (storage, dir, defaults, suite) = makeStorage("last-gate")
      defer { cleanup(dir, defaults, suite) }
      let store = Harness(storage: storage, watermark: WatermarkBox())
      await store.bootstrap()
      let x = entry(atWriteHandoff ? 15 : 14)
      await store.submitFinalized(x)
      let gate = await store.orchestrator.captureCommitGate()
      let candidates = (await store.orchestrator.snapshot()).durableEntries
      let base = store.context
      var context = base
      if atWriteHandoff {
        context.commitHistory = { next, previous, authorize in
          store.keepHistory = false
          store.orchestrator.noteSavingTurnedOff()
          store.keepHistory = true
          return await base.commitHistory(next, previous, authorize)
        }
      } else {
        context.loadHistory = {
          let history = await base.loadHistory()
          store.keepHistory = false
          store.orchestrator.noteSavingTurnedOff()
          store.keepHistory = true
          return history
        }
      }
      let result = await store.orchestrator.runCapturedCommit(gate, candidates: candidates, context: context)
      if case .failed = result {
        check(store.formal().isEmpty, "R5 revoke after initial gate: no formal write")
      } else {
        check(false, "R5 late revoke must fail rather than confirm")
      }
    }

    // G. Production wiring: the Store delegates to the
    //    orchestrator and the old mirror-only gate is gone.
    do {
      let app = try! String(contentsOfFile: "LinguaBridge/LinguaBridgeApp.swift", encoding: .utf8)
      let tools = try! String(contentsOfFile: "LinguaBridge/HistoryTools.swift", encoding: .utf8)
      check(tools.contains("final class LivePendingSaveOrchestrator"), "R4-A 生产编排层类型存在")
      check(tools.contains("effectiveEpoch: UInt64"), "R4-A 提交门比较有效世代")
      check(tools.contains("func fence(toWatermark"), "R4-A 镜像同步围栏存在")
      check(tools.contains("disposalWatermark"), "R4-A dispose 世代水位存在")
      check(tools.contains("func noteSavingTurnedOff"), "R4-A 关闭编排入口存在")
      check(tools.contains("func ensureDisposalConfirmed"), "R4-A 处置确认/重试入口存在")
      check(app.contains("LivePendingSaveOrchestrator"), "R4-A Store 委托生产编排层")
      check(app.contains("guard let self else { return \"应用正在退出\" }")
        && app.contains("return await self.commitHistoryFromPending(next, authorize: authorize)")
        && !app.contains("commitHistoryFromPending(next) ??"),
        "R5 成功 nil 不再被误判为退出")
      check(app.contains("guard keepHistory, authorize() else"), "R5 正式写入交付前检查开关和围栏")
      check(app.contains("noteSavingTurnedOff()"), "R4-A Store 关闭保存经编排层")
      check(app.contains("ensureDisposalConfirmed()"), "R4-A Store 开启/重试先确认处置")
      check(app.contains("livePendingOrchestrator.commitChunk"), "R4-A Store 提交经编排层生产门")
      check(app.contains("isDisposalConfirmed"), "R4-A Store flush 入口查处置确认")
      check(!app.contains("LivePendingCommitGate(capturedEpoch: livePendingMirror.epoch)"),
        "R4-A 旧镜像 epoch 直取 gate 已移除")
      check(!app.contains("allowedCandidates(candidates, keepHistory:"),
        "R4-A 旧三输入 gate 调用已移除")
      check(!app.contains("livePendingCoordinator.dispose()"),
        "R4-A Store 不再直连协调器 dispose")
    }

    if checker.failures.isEmpty {
      FileHandle.standardError.write(Data("PASS: R4 P1-A disposal fence closed loop\n".utf8))
    } else {
      FileHandle.standardError.write(Data("RED: R4 P1-A \(checker.failures.count) check(s) failing\n".utf8))
      precondition(false, "R4 P1-A failures")
    }
  }
}
