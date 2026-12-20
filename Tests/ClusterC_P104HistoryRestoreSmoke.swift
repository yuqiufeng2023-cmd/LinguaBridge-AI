import Foundation

// Cluster C P1-04: backup history restore re-merges inside the history
// queue. Simulates Store's serial queue at the logic layer: transforms are
// applied in enqueue order against the last committed state, exactly as
// Store.enqueueHistory does, using the production restore transform.
@main struct ClusterC_P104HistoryRestoreSmoke {
  static func entry(_ text: String, date: TimeInterval, starred: Bool? = nil, id: UUID = UUID()) -> Entry {
    Entry(id: id, date: Date(timeIntervalSinceReferenceDate: date), original: text, translated: "译 \(text)",
          from: "意大利语", to: "中文", model: "Model", starred: starred)
  }
  // Serial queue model: each transform sees the last committed state; a
  // throwing transform commits nothing (Store.enqueueHistory semantics).
  struct Queue {
    var current: [Entry]
    mutating func enqueue(_ transform: ([Entry]) throws -> [Entry]) -> Bool {
      do { current = try transform(current); return true } catch { return false }
    }
  }
  static func main() throws {
    let existing = entry("existing", date: 100)
    let backupEntry = entry("backup", date: 200, starred: true)
    let queuedNew = entry("queued-new", date: 300)

    // A: a record queued before the restore survives the merge.
    do {
      var queue = Queue(current: [existing])
      precondition(queue.enqueue { try HistoryTools.mergingNew([queuedNew], into: $0) })
      precondition(queue.enqueue(HistoryTools.restoreTransform(backup: [backupEntry], recovering: false)))
      precondition(Set(queue.current.map(\.id)) == Set([existing.id, backupEntry.id, queuedNew.id]),
                   "queued record must survive restore")
      print("PASS P1-04 A: queued record survives queue-time merge")
    }

    // B: a star toggle queued before the restore stays sticky, including
    // on a same-id entry whose backup copy is unstarred and older.
    do {
      let sharedID = UUID()
      let local = entry("shared", date: 150, id: sharedID)
      let backupCopy = entry("shared-backup", date: 120, id: sharedID)
      var queue = Queue(current: [local, existing])
      precondition(queue.enqueue { current in
        var updated = current
        updated[0].starred = true
        return HistoryTools.retaining(updated)
      })
      precondition(queue.enqueue(HistoryTools.restoreTransform(backup: [backupCopy, backupEntry], recovering: false)))
      let shared = queue.current.first { $0.id == sharedID }
      precondition(shared?.starred == true && shared?.original == "shared",
                   "queued star toggle and newer local copy must win")
      print("PASS P1-04 B: queued star toggle survives restore")
    }

    // C: clear(all) queued before the restore runs first; the restore then
    // merges into the cleared state (non-backup entries stay cleared).
    do {
      var queue = Queue(current: [existing])
      precondition(queue.enqueue { HistoryTools.cleared($0, scope: .all) })
      precondition(queue.enqueue(HistoryTools.restoreTransform(backup: [backupEntry], recovering: false)))
      precondition(queue.current.map(\.id) == [backupEntry.id])
      print("PASS P1-04 C: clear-then-restore keeps queue order")
    }

    // D: clear(ordinaryOnly) before restore keeps starred records; a record
    // queued after the restore merges into the restored set.
    do {
      let starredExisting = entry("starred-existing", date: 90, starred: true)
      var queue = Queue(current: [existing, starredExisting])
      precondition(queue.enqueue { HistoryTools.cleared($0, scope: .ordinaryOnly) })
      precondition(queue.enqueue(HistoryTools.restoreTransform(backup: [backupEntry], recovering: false)))
      precondition(Set(queue.current.map(\.id)) == Set([starredExisting.id, backupEntry.id]))
      precondition(queue.enqueue { try HistoryTools.mergingNew([queuedNew], into: $0) })
      precondition(Set(queue.current.map(\.id)) == Set([starredExisting.id, backupEntry.id, queuedNew.id]))
      print("PASS P1-04 D: ordinary clear and post-restore record keep queue order")
    }

    // E: rebuild mode replaces wholesale by design (the UI requires a
    // second confirmation for this; see source guards in the run script).
    do {
      var queue = Queue(current: [existing])
      precondition(queue.enqueue { try HistoryTools.mergingNew([queuedNew], into: $0) })
      precondition(queue.enqueue(HistoryTools.restoreTransform(backup: [backupEntry], recovering: true)))
      precondition(queue.current.map(\.id) == [backupEntry.id],
                   "rebuild replaces history wholesale")
      print("PASS P1-04 E: rebuild restore replaces wholesale (explicit mode)")
    }

    // F: a merge that would exceed the encoded bound fails without
    // committing anything; the queue state is unchanged.
    do {
      let big = String(repeating: "a", count: 1_900_000)
      let crowded = (0..<9).map { entry(big + "\($0)", date: TimeInterval(100 + $0)) }
      var queue = Queue(current: crowded)
      let before = queue.current
      let ok = queue.enqueue(HistoryTools.restoreTransform(backup: [entry(big + "x", date: 500)], recovering: false))
      precondition(!ok && queue.current == before, "oversized merge must fail closed")
      print("PASS P1-04 F: oversized merge fails without committing")
    }

    // G: same-id merge keeps the later date; a date tie keeps the backup
    // copy; starred is sticky from either side.
    do {
      let id = UUID()
      let older = entry("older", date: 100, starred: true, id: id)
      let newer = entry("newer", date: 200, id: id)
      let merged = try HistoryTools.mergedHistory(backup: [newer], into: [older])
      precondition(merged.first?.original == "newer" && merged.first?.starred == true)
      print("PASS P1-04 G: merge winner and sticky star rules hold")
    }
  }
}
