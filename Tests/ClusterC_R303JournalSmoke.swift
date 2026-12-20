import Foundation

// Cluster C R3-03: media multi-segment write-ahead journal runtime faults.
// Once a valid journal lands, the store is recovery-required: no export,
// playback read, history read or further edit may expose a half-committed
// timeline, and the journal/temps are retained until every file is
// recovered and counts are recomputed. An existing but unreadable journal
// fails closed (never try?-deleted); staged temps are verified against
// their transaction (token, checksum, cue count) before any rename.
// Faults are injected through real file I/O on the production
// MediaCueStore: a non-empty directory pre-placed at the second rename's
// target path makes that rename fail after the first one succeeded.
@main struct ClusterC_R303JournalSmoke {
  static func check(_ ok: Bool, _ label: String = "") { precondition(ok, label) }
  static func cue(_ start: Int, _ end: Int, _ text: String) -> MediaSubtitleCue {
    MediaSubtitleCue(startMS: start, endMS: end, original: text, translated: "译\(text)")
  }
  static func expectThrows(_ label: String, _ body: () throws -> Void) {
    do { try body() } catch { return }
    fatalError("\(label): expected throw")
  }
  static func main() throws {
    let fm = FileManager.default
    let segments = MediaSubtitle.segmentRanges(durationMS: 3000, segmentMS: 1000)
    func makeStore() throws -> (MediaCueStore, URL) {
      let dir = fm.temporaryDirectory
        .appendingPathComponent("clusterc-r303-" + UUID().uuidString, isDirectory: true)
      return (try MediaCueStore(directory: dir, segmentRanges: segments), dir)
    }
    func segmentURL(_ dir: URL, _ index: Int) -> URL {
      dir.appendingPathComponent(String(format: "segment-%05d.json", index), isDirectory: false)
    }
    func tempNames(_ dir: URL) throws -> [String] {
      try fm.contentsOfDirectory(atPath: dir.path).filter { $0.contains(".json.tmp-") }.sorted()
    }
    // Replace a segment final with a non-empty directory: POSIX rename of
    // a staged temp over it fails, deterministically, on the second rename.
    func sabotageFinal(_ dir: URL, _ index: Int) throws {
      let target = segmentURL(dir, index)
      try fm.removeItem(at: target)
      try fm.createDirectory(at: target, withIntermediateDirectories: true)
      try Data("blocker".utf8).write(to: target.appendingPathComponent("blocker", isDirectory: false))
    }
    func unsabotageFinal(_ dir: URL, _ index: Int) throws {
      try fm.removeItem(at: segmentURL(dir, index))
    }
    func seededStore() throws -> (store: MediaCueStore, dir: URL, c0: MediaSubtitleCue, c1: MediaSubtitleCue, moved: MediaSubtitleCue) {
      let (store, dir) = try makeStore()
      let c0 = cue(100, 300, "C0"), c1 = cue(1100, 1300, "C1")
      try store.append(cues: [c0]); try store.append(cues: [c1]); try store.append(cues: [])
      var moved = c1; moved.startMS = 500; moved.endMS = 700
      return (store, dir, c0, c1, moved)
    }
    // Drive a real cross-segment commit whose second rename fails: plan
    // first (reads succeed), sabotage the target final, then commit.
    func failedCommit() throws -> (store: MediaCueStore, dir: URL, c0: MediaSubtitleCue, c1: MediaSubtitleCue, moved: MediaSubtitleCue) {
      let seed = try seededStore()
      let plan = try seed.store.planReassignment(seed.moved, segments: segments)
      check(plan != nil && plan?.sourceIndex == 1 && plan?.targetIndex == 0, "plan shape")
      try sabotageFinal(seed.dir, 0)
      expectThrows("second rename must throw") { try seed.store.commitReassignment(plan!) }
      return seed
    }
    func assertLockedAndUnexposed(_ store: MediaCueStore, _ dir: URL, _ moved: MediaSubtitleCue, _ label: String) throws {
      check(store.isRecoveryRequired, "\(label): store must be recovery-required")
      check(!store.recoveryFailureDescription.isEmpty, "\(label): recovery failure must be described")
      let journal = MediaCueStore.journalURL(directory: dir)
      check(fm.fileExists(atPath: journal.path), "\(label): journal retained")
      check(try !tempNames(dir).isEmpty, "\(label): staged temp retained")
      let journalBytes = try Data(contentsOf: journal)
      // No read path may expose the half-committed timeline.
      expectThrows("\(label) loadSegment") { _ = try store.loadSegment(1) }
      expectThrows("\(label) loadAll") { _ = try store.loadAll() }
      expectThrows("\(label) forEachSegment") { try store.forEachSegment { _ in } }
      var exported: [String] = []
      expectThrows("\(label) exportStreaming") {
        try store.exportStreaming(format: .srt, language: .translation, durationMS: 3000) { exported.append($0) }
      }
      // Streamed export through the production View-layer helper (the
      // export/playback/history read path) must fail before writing.
      var streamed: [String] = []
      expectThrows("\(label) MediaCueStreaming.export") {
        try MediaCueStreaming.export(segmentCount: store.segmentCount,
                                     loadSegment: { try store.loadSegment($0) },
                                     durationMS: 3000, format: .srt, language: .translation) { streamed.append($0) }
      }
      check(streamed.isEmpty, "\(label): failed export wrote bytes")
      expectThrows("\(label) cueAt playback") {
        _ = try MediaCueStreaming.cueAt(segmentCount: store.segmentCount, segments: segments,
                                        loadSegment: { try store.loadSegment($0) }, atMS: 600)
      }
      // No write path may proceed or overwrite the pending journal.
      expectThrows("\(label) planReassignment") { _ = try store.planReassignment(moved, segments: segments) }
      expectThrows("\(label) applyEdit") {
        _ = try MediaCueStreaming.applyEdit(moved, segments: segments, store: store, durationMS: 3000)
      }
      expectThrows("\(label) append") { try store.append(cues: []) }
      expectThrows("\(label) update") { _ = try store.update(moved) }
      check(try Data(contentsOf: journal) == journalBytes, "\(label): pending journal overwritten")
      check(store.isRecoveryRequired, "\(label): still locked after refused operations")
    }

    // A: second rename throws; the SAME store instance stays locked, a
    // recovery retry while the fault persists fails closed, and after
    // the fault clears a retry unlocks with the fully committed state.
    do {
      let seed = try failedCommit()
      defer { try? fm.removeItem(at: seed.dir) }
      // The first rename really landed on disk (source segment emptied):
      // the half-commit exists physically but must never be readable.
      let sourceOnDisk = try JSONDecoder().decode([MediaSubtitleCue].self,
                                                  from: Data(contentsOf: segmentURL(seed.dir, 1)))
      check(sourceOnDisk.isEmpty, "A: first rename landed (source emptied on disk)")
      try assertLockedAndUnexposed(seed.store, seed.dir, seed.moved, "A")
      // Recovery retry while the fault persists: fails, stays locked.
      expectThrows("A recovery retry under fault") { try seed.store.attemptRecovery() }
      try assertLockedAndUnexposed(seed.store, seed.dir, seed.moved, "A retry-under-fault")
      // Fault clears: retry completes the commit and unlocks.
      try unsabotageFinal(seed.dir, 0)
      try seed.store.attemptRecovery()
      check(!seed.store.isRecoveryRequired, "A: unlocked after successful recovery")
      check(!fm.fileExists(atPath: MediaCueStore.journalURL(directory: seed.dir).path), "A: journal removed")
      check(try tempNames(seed.dir).isEmpty, "A: temps consumed")
      check(try seed.store.loadSegment(0).map(\.id) == [seed.c0.id, seed.c1.id], "A: cue committed to target")
      check(try seed.store.loadSegment(1).isEmpty, "A: source empty after commit")
      check(seed.store.count == 2 && seed.store.segmentCount == 3, "A: counts recomputed")
      var chunks: [String] = []
      try MediaCueStreaming.export(segmentCount: seed.store.segmentCount,
                                   loadSegment: { try seed.store.loadSegment($0) },
                                   durationMS: 3000, format: .srt, language: .translation) { chunks.append($0) }
      let exported = chunks.joined()
      check(exported.components(separatedBy: "译C1").count == 2, "A: export contains moved cue exactly once")
      // Editing works again after unlock.
      var back = seed.moved; back.startMS = 1100; back.endMS = 1300
      _ = try MediaCueStreaming.applyEdit(back, segments: segments, store: seed.store, durationMS: 3000)
      check(try seed.store.loadSegment(1).map(\.id) == [seed.c1.id], "A: edit after unlock commits")
      print("PASS R3-03 A: second-rename failure locks the live store; retry under fault fails closed; cleared retry unlocks fully committed")
    }

    // B: journal corrupted at runtime: fail closed, journal and temps
    // retained byte-for-byte, nothing renamed or deleted; restoring the
    // journal bytes lets recovery succeed.
    do {
      let seed = try failedCommit()
      defer { try? fm.removeItem(at: seed.dir) }
      let journal = MediaCueStore.journalURL(directory: seed.dir)
      let goodBytes = try Data(contentsOf: journal)
      let tempsBefore = try tempNames(seed.dir)
      try Data("not-a-journal".utf8).write(to: journal)
      expectThrows("B corrupt journal read") { _ = try seed.store.loadSegment(0) }
      check(seed.store.isRecoveryRequired, "B: locked on corrupt journal")
      check(try Data(contentsOf: journal) == Data("not-a-journal".utf8), "B: corrupt journal not deleted or rewritten")
      check(try tempNames(seed.dir) == tempsBefore, "B: temps retained under corrupt journal")
      expectThrows("B recovery with corrupt journal") { try seed.store.attemptRecovery() }
      check(try Data(contentsOf: journal) == Data("not-a-journal".utf8), "B: journal still retained after failed recovery")
      try goodBytes.write(to: journal)
      try unsabotageFinal(seed.dir, 0)
      try seed.store.attemptRecovery()
      check(!seed.store.isRecoveryRequired && seed.store.count == 2, "B: restored journal recovers")
      check(try seed.store.loadSegment(0).map(\.id) == [seed.c0.id, seed.c1.id], "B: committed state after restore")
      print("PASS R3-03 B: corrupt journal fails closed and is retained; restored journal recovers")
    }

    // C: unreadable journal at open: init throws and retains journal,
    // temps and finals untouched (no try?-and-delete).
    do {
      let seed = try seededStore()
      defer { try? fm.removeItem(at: seed.dir) }
      let finalsBefore = try (0..<3).map { try Data(contentsOf: segmentURL(seed.dir, $0)) }
      let token = UUID().uuidString
      let temp = MediaCueStore.tempURL(directory: seed.dir, index: 0, token: token)
      try JSONEncoder().encode([seed.c0, seed.moved]).write(to: temp)
      try Data("garbage".utf8).write(to: MediaCueStore.journalURL(directory: seed.dir))
      expectThrows("C open with garbage journal") {
        _ = try MediaCueStore(directory: seed.dir, segmentRanges: segments)
      }
      check(fm.fileExists(atPath: MediaCueStore.journalURL(directory: seed.dir).path), "C: journal retained")
      check(fm.fileExists(atPath: temp.path), "C: temp retained")
      check(try (0..<3).map { try Data(contentsOf: segmentURL(seed.dir, $0)) } == finalsBefore, "C: finals untouched")
      // Empty (zero-byte) journal is equally unreadable.
      try Data().write(to: MediaCueStore.journalURL(directory: seed.dir))
      expectThrows("C open with empty journal") {
        _ = try MediaCueStore(directory: seed.dir, segmentRanges: segments)
      }
      check(fm.fileExists(atPath: temp.path), "C: temp retained under empty journal")
      print("PASS R3-03 C: unreadable journal at open throws and retains journal/temp/finals")
    }

    // D: staged temp lost after the first rename: recovery cannot
    // complete, so the store stays locked forever rather than exposing
    // the half-commit; the journal is retained for diagnosis.
    do {
      let seed = try failedCommit()
      defer { try? fm.removeItem(at: seed.dir) }
      for name in try tempNames(seed.dir) {
        try fm.removeItem(at: seed.dir.appendingPathComponent(name, isDirectory: false))
      }
      try unsabotageFinal(seed.dir, 0)
      expectThrows("D recovery with missing temp") { try seed.store.attemptRecovery() }
      check(seed.store.isRecoveryRequired, "D: locked with missing temp")
      check(fm.fileExists(atPath: MediaCueStore.journalURL(directory: seed.dir).path), "D: journal retained")
      expectThrows("D loadAll") { _ = try seed.store.loadAll() }
      expectThrows("D applyEdit") {
        _ = try MediaCueStreaming.applyEdit(seed.moved, segments: segments, store: seed.store, durationMS: 3000)
      }
      print("PASS R3-03 D: missing staged temp fails closed; half-commit never exposed")
    }

    // E: transaction verification. A v2 journal whose staged temp was
    // tampered with (checksum mismatch) or whose entry names a temp of
    // another segment/transaction is rejected before any rename.
    do {
      func stageV2(_ dir: URL, tamper: Bool, mismatchIndex: Bool) throws {
        let c0 = cue(100, 300, "C0"), c1 = cue(1100, 1300, "C1")
        var moved = c1; moved.startMS = 500; moved.endMS = 700
        let token = UUID().uuidString
        let sourceData = try JSONEncoder().encode([MediaSubtitleCue]())
        let targetData = try JSONEncoder().encode([c0, moved])
        let sourceTemp = MediaCueStore.tempURL(directory: dir, index: 1, token: token)
        let targetTemp = MediaCueStore.tempURL(directory: dir, index: 0, token: token)
        try sourceData.write(to: sourceTemp)
        try (tamper ? JSONEncoder().encode([c0]) : targetData).write(to: targetTemp)
        let journal = MediaCueStore.Journal(entries: [
          .init(index: 1, tempName: sourceTemp.lastPathComponent,
                checksum: MediaJobChecksum.fnv1a(sourceData), cueCount: 0),
          .init(index: mismatchIndex ? 2 : 0, tempName: targetTemp.lastPathComponent,
                checksum: MediaJobChecksum.fnv1a(targetData), cueCount: 2),
        ], transactionID: token, version: 2)
        try JSONEncoder().encode(journal).write(to: MediaCueStore.journalURL(directory: dir), options: [.atomic])
      }
      for (tamper, mismatch, label) in [(true, false, "tampered temp"), (false, true, "index/token mismatch")] {
        let seed = try seededStore()
        defer { try? fm.removeItem(at: seed.dir) }
        let finalsBefore = try (0..<3).map { try Data(contentsOf: segmentURL(seed.dir, $0)) }
        try stageV2(seed.dir, tamper: tamper, mismatchIndex: mismatch)
        expectThrows("E \(label)") { _ = try MediaCueStore(directory: seed.dir, segmentRanges: segments) }
        check(try (0..<3).map { try Data(contentsOf: segmentURL(seed.dir, $0)) } == finalsBefore,
              "E \(label): no rename performed")
        check(fm.fileExists(atPath: MediaCueStore.journalURL(directory: seed.dir).path), "E \(label): journal retained")
        check(try !tempNames(seed.dir).isEmpty, "E \(label): temps retained")
      }
      print("PASS R3-03 E: tampered or foreign staging rejected before any rename")
    }

    // F: v2 crash points replay exactly once: crash after journal write
    // (both temps staged) and crash after the first rename (temp gone,
    // final already matches the transaction checksum).
    do {
      let seed = try seededStore()
      defer { try? fm.removeItem(at: seed.dir) }
      func stageV2() throws -> (sourceTemp: URL, targetTemp: URL) {
        let token = UUID().uuidString
        let sourceData = try JSONEncoder().encode([MediaSubtitleCue]())
        let targetData = try JSONEncoder().encode([seed.c0, seed.moved])
        let sourceTemp = MediaCueStore.tempURL(directory: seed.dir, index: 1, token: token)
        let targetTemp = MediaCueStore.tempURL(directory: seed.dir, index: 0, token: token)
        try sourceData.write(to: sourceTemp)
        try targetData.write(to: targetTemp)
        let journal = MediaCueStore.Journal(entries: [
          .init(index: 1, tempName: sourceTemp.lastPathComponent,
                checksum: MediaJobChecksum.fnv1a(sourceData), cueCount: 0),
          .init(index: 0, tempName: targetTemp.lastPathComponent,
                checksum: MediaJobChecksum.fnv1a(targetData), cueCount: 2),
        ], transactionID: token, version: 2)
        try JSONEncoder().encode(journal).write(to: MediaCueStore.journalURL(directory: seed.dir), options: [.atomic])
        return (sourceTemp, targetTemp)
      }
      _ = try stageV2()
      let recovered = try MediaCueStore(directory: seed.dir, segmentRanges: segments)
      check(!recovered.isRecoveryRequired && recovered.count == 2, "F: crash-after-journal recovers")
      check(try recovered.loadSegment(0).map(\.id) == [seed.c0.id, seed.c1.id], "F: committed once")
      // Crash after first rename: source temp already renamed over its
      // final (temp missing, final checksum matches), target still staged.
      let staged = try stageV2()
      check(rename(staged.sourceTemp.path, segmentURL(seed.dir, 1).path) == 0, "F: manual first rename")
      let recovered2 = try MediaCueStore(directory: seed.dir, segmentRanges: segments)
      check(!recovered2.isRecoveryRequired && recovered2.count == 2, "F: crash-after-first-rename recovers")
      check(try recovered2.loadSegment(0).map(\.id) == [seed.c0.id, seed.c1.id]
            && recovered2.loadSegment(1).isEmpty, "F: no duplication after partial rename")
      print("PASS R3-03 F: v2 journal replay is idempotent at both crash points")
    }

    // G: a normal multi-segment commit leaves no journal and no lock.
    do {
      let seed = try seededStore()
      defer { try? fm.removeItem(at: seed.dir) }
      _ = try MediaCueStreaming.applyEdit(seed.moved, segments: segments, store: seed.store, durationMS: 3000)
      check(!seed.store.isRecoveryRequired, "G: unlocked after normal commit")
      check(seed.store.recoveryFailureDescription.isEmpty, "G: no recovery failure recorded")
      check(!fm.fileExists(atPath: MediaCueStore.journalURL(directory: seed.dir).path), "G: journal removed")
      check(seed.store.count == 2, "G: counts correct")
      print("PASS R3-03 G: normal commit path unchanged")
    }
  }
}
