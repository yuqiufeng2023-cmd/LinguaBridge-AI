import Foundation

// P1-06 regression: pending live-history entries must survive save
// failures. The legacy flushPendingHistorySync called void
// store.record per entry and then removeAll() unconditionally, so a
// full store queue or a failed commit silently lost entries (red
// reproduction: 0/5 saved, pending 0). The production queue now
// removes entries only after recordBatch confirms their IDs, retries
// with bounded backoff, and hands snapshots to a store-retained retry
// on exit. This test drives the production queue/policy with a
// simulated writer mirroring LiveView.runHistoryFlush.
@main struct ClusterAP106HistoryFlushSmoke {
  struct FakeEntry: Identifiable { let id = UUID() }

  final class FakeStore {
    var queueFull = false
    var failNextBatches = 0
    var savedIDs: [UUID] = []
    var batchCalls = 0
    func recordBatch(_ entries: [FakeEntry]) -> Bool {
      batchCalls += 1
      if queueFull { return false }
      if failNextBatches > 0 { failNextBatches -= 1; return false }
      for e in entries where !savedIDs.contains(e.id) { savedIDs.append(e.id) }
      return true
    }
  }

  // Mirrors LiveView.runHistoryFlush without sleeping: returns true
  // when the queue drained, false when automatic retries exhausted.
  static func flush(
    _ queue: inout LivePendingHistoryQueue<FakeEntry>, store: FakeStore,
    duringFlight: ((inout LivePendingHistoryQueue<FakeEntry>) -> Void)? = nil
  ) -> Bool {
    var firstBatch = true
    while true {
      let entries = queue.batch
      if entries.isEmpty { return true }
      let savedIDs = Set(entries.map(\.id))
      if store.recordBatch(entries) {
        queue.confirmSaved(ids: savedIDs)
        if firstBatch { duringFlight?(&queue); firstBatch = false }
        continue
      }
      firstBatch = false
      queue.noteFailure()
      if LiveHistoryRetryPolicy.delayNanoseconds(afterFailure: queue.failedAttempts) == nil {
        return false
      }
    }
  }

  static func main() {
    // Policy shape: bounded backoff, then exhaustion.
    precondition(LiveHistoryRetryPolicy.delayNanoseconds(afterFailure: 1) == 1_000_000_000)
    precondition(LiveHistoryRetryPolicy.delayNanoseconds(afterFailure: 2) == 3_000_000_000)
    precondition(LiveHistoryRetryPolicy.delayNanoseconds(afterFailure: 4) == 20_000_000_000)
    precondition(LiveHistoryRetryPolicy.delayNanoseconds(afterFailure: 5) == nil)
    precondition(LiveHistoryRetryPolicy.delayNanoseconds(afterFailure: 99) == nil)
    print("PASS: P1-06 retry policy is bounded (1s/3s/8s/20s then manual)")

    // Full store queue: entries retained until the queue drains.
    let store1 = FakeStore()
    var q1 = LivePendingHistoryQueue<FakeEntry>()
    let e1 = (0..<5).map { _ in FakeEntry() }
    e1.forEach { q1.enqueue($0) }
    store1.queueFull = true
    precondition(!flush(&q1, store: store1), "full queue: flush should exhaust retries")
    precondition(q1.count == 5 && store1.savedIDs.isEmpty, "full queue: entries lost on failure")
    store1.queueFull = false
    q1.resetRetry()
    precondition(flush(&q1, store: store1), "full queue: retry after drain failed")
    precondition(q1.isEmpty && Set(store1.savedIDs) == Set(e1.map(\.id)), "full queue: not all saved")
    precondition(store1.savedIDs.count == 5, "full queue: duplicate saves")
    print("PASS: P1-06 full store queue retains entries, retry saves all exactly once")

    // Single failure injection, then success within automatic retries.
    let store2 = FakeStore()
    var q2 = LivePendingHistoryQueue<FakeEntry>()
    let e2 = (0..<3).map { _ in FakeEntry() }
    e2.forEach { q2.enqueue($0) }
    store2.failNextBatches = 2
    precondition(flush(&q2, store: store2), "single failure: automatic retry failed")
    precondition(q2.isEmpty && Set(store2.savedIDs) == Set(e2.map(\.id)), "single failure: entries lost")
    precondition(q2.failedAttempts == 0, "single failure: attempts not reset after confirm")
    print("PASS: P1-06 transient failures recover within automatic retries")

    // Entries enqueued during an in-flight batch are preserved and
    // saved by the next batch, never removed by the first confirm.
    let store3 = FakeStore()
    var q3 = LivePendingHistoryQueue<FakeEntry>()
    let first = (0..<2).map { _ in FakeEntry() }
    let late = FakeEntry()
    first.forEach { q3.enqueue($0) }
    precondition(flush(&q3, store: store3, duringFlight: { $0.enqueue(late) }), "in-flight: flush failed")
    precondition(q3.isEmpty && Set(store3.savedIDs) == Set(first.map(\.id) + [late.id]),
      "in-flight: late entry lost or duplicated")
    print("PASS: P1-06 entries enqueued during flight survive batch confirmation")

    // Exit recovery: a snapshot handed to a detached retry saves even
    // after the view queue is gone; re-saving is idempotent.
    let store4 = FakeStore()
    var q4 = LivePendingHistoryQueue<FakeEntry>()
    let e4 = (0..<4).map { _ in FakeEntry() }
    e4.forEach { q4.enqueue($0) }
    store4.failNextBatches = 99
    precondition(!flush(&q4, store: store4), "exit: flush should exhaust")
    let snapshot = q4.entries
    q4.discardAll()
    store4.failNextBatches = 0
    var detached = LivePendingHistoryQueue<FakeEntry>()
    snapshot.forEach { detached.enqueue($0) }
    precondition(flush(&detached, store: store4), "exit: detached retry failed")
    precondition(Set(store4.savedIDs) == Set(e4.map(\.id)) && store4.savedIDs.count == 4,
      "exit: snapshot not saved exactly once")
    print("PASS: P1-06 exit snapshot recovers after view queue is gone")

    // Duplicate enqueue of the same ID is a no-op.
    var q5 = LivePendingHistoryQueue<FakeEntry>()
    let dup = FakeEntry()
    q5.enqueue(dup); q5.enqueue(dup)
    precondition(q5.count == 1, "dedup: duplicate ID enqueued twice")
    print("PASS: P1-06 queue deduplicates by entry ID")

    // Durable pending file logic (HistoryTools): merging dedupes by ID
    // with the newer copy winning, replay removes only confirmed IDs,
    // and the file round-trips through LocalJSONStorage.
    func entry(_ text: String, at offset: TimeInterval) -> Entry {
      var e = Entry(original: text, translated: text, from: "zh-CN", to: "it-IT", model: "test")
      e.date = Date(timeIntervalSince1970: 1_700_000_000 + offset)
      return e
    }
    let p1 = entry("一", at: 1), p2 = entry("二", at: 2)
    let p2Updated = Entry(id: p2.id, date: p2.date, original: "二", translated: "due", from: "zh-CN", to: "it-IT", model: "test")
    let merged = HistoryTools.mergingLivePending(existing: [p1, p2], new: [p2Updated, entry("三", at: 3)])
    precondition(merged.count == 3 && merged[1].translated == "due", "pending merge: newer copy must win by ID")
    let remaining = HistoryTools.removingLivePending(merged, confirmedIDs: [p1.id, merged[2].id])
    precondition(remaining.map(\.id) == [p2.id], "pending clear: only confirmed IDs removed")
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lb-pending-\(UUID().uuidString)")
    let storage = LocalJSONStorage(directory: dir, defaults: .standard)
    try! HistoryTools.saveLivePending(merged, in: storage)
    let reloaded = try! HistoryTools.loadLivePending(in: storage)
    precondition(reloaded == merged, "pending file: round-trip mismatch")
    try! HistoryTools.saveLivePending(remaining, in: storage)
    precondition(try! HistoryTools.loadLivePending(in: storage) == remaining, "pending file: confirmed removal not persisted")
    try? FileManager.default.removeItem(at: dir)
    print("PASS: P1-06 durable pending queue merges, round-trips and clears confirmed IDs only")
    print("PASS: P1-06 pending history survives full queue, failures, in-flight enqueue and exit")
  }
}
