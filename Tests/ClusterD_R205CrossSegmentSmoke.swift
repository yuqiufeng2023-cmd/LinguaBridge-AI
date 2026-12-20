import Foundation

// Cluster D R2-05: cross-segment cue edits. A legal edit that moves a cue
// into another segment's time range must be stored under its true segment
// (atomically), and playback lookup, export and history must agree with
// the global timeline — including cues spanning several segments.
@main struct ClusterD_R205CrossSegmentSmoke {
  static func check(_ ok: Bool, _ label: String = "") { precondition(ok, label) }
  static func cue(_ start: Int, _ end: Int, _ text: String) -> MediaSubtitleCue {
    MediaSubtitleCue(startMS: start, endMS: end, original: text, translated: "译\(text)")
  }
  static func main() throws {
    let segments = MediaSubtitle.segmentRanges(durationMS: 3000, segmentMS: 1000)
    func makeStore() throws -> (MediaCueStore, URL) {
      let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("clusterd-r205-" + UUID().uuidString, isDirectory: true)
      return (try MediaCueStore(directory: dir, segmentRanges: segments), dir)
    }
    func storedIDs(_ store: MediaCueStore, _ index: Int) throws -> [UUID] {
      try store.loadSegment(index).map(\.id)
    }
    func assertPlaybackEquivalence(_ store: MediaCueStore, _ label: String) throws {
      let global = try store.loadAll()
      try MediaSubtitle.validate(global, durationMS: 3000, requireTranslation: true)
      var probes = Array(stride(from: 0, through: 3000, by: 37))
      probes += [0, 99, 100, 499, 500, 899, 900, 999, 1000, 1499, 1500, 1999, 2000, 2499, 2500, 2999, 3000]
      for ms in probes {
        let found = try MediaCueStreaming.cueAt(segmentCount: store.segmentCount, segments: segments,
                                                loadSegment: { try store.loadSegment($0) }, atMS: ms)
        let expected = MediaSubtitle.cueAt(in: global, atMS: ms)
        precondition(found?.id == expected?.id,
                     "\(label): playback mismatch at \(ms): \(found?.original ?? "nil") vs \(expected?.original ?? "nil")")
        // Fullscreen and PiP render through the same lookup + playbackText.
        for language in MediaSubtitleLanguage.allCases {
          let shown = found.map { MediaSubtitle.playbackText($0, language: language) }
          let wanted = expected.map { MediaSubtitle.playbackText($0, language: language) }
          precondition(shown == wanted, "\(label): caption text mismatch at \(ms)/\(language)")
        }
      }
      // Export equivalence: streamed bytes equal the whole-timeline export.
      for format in MediaSubtitleFormat.allCases {
        for language in MediaSubtitleLanguage.allCases {
          var chunks: [String] = []
          try MediaCueStreaming.export(segmentCount: store.segmentCount,
                                       loadSegment: { try store.loadSegment($0) },
                                       durationMS: 3000, format: format, language: language) { chunks.append($0) }
          let expected = try MediaSubtitle.export(global, durationMS: 3000, format: format, language: language)
          precondition(chunks.joined() == expected, "\(label): export mismatch \(format)/\(language)")
        }
      }
      // History equivalence: segment-fed accumulator equals global-fed.
      let baseID = UUID()
      func historyCues(_ cues: [MediaSubtitleCue]) -> [HistoryCue] {
        cues.map { HistoryCue(startMS: $0.startMS, endMS: $0.endMS, original: $0.original, translated: $0.translated) }
      }
      var streamed = HistoryTools.MediaHistoryAccumulator(
        baseID: baseID, from: "意大利语", to: "中文", model: "Model", isVideo: false, skippedCount: 0)
      for index in 0..<store.segmentCount { try streamed.add(cues: historyCues(try store.loadSegment(index))) }
      var whole = HistoryTools.MediaHistoryAccumulator(
        baseID: baseID, from: "意大利语", to: "中文", model: "Model", isVideo: false, skippedCount: 0)
      try whole.add(cues: historyCues(global))
      let streamedEntries = try streamed.finish(), wholeEntries = try whole.finish()
      precondition(streamedEntries.map(\.id) == wholeEntries.map(\.id)
                   && streamedEntries.map(\.original) == wholeEntries.map(\.original)
                   && streamedEntries.map(\.translated) == wholeEntries.map(\.translated),
                   "\(label): history mismatch")
    }

    // A: forward move across two segments, backward move, long cue.
    do {
      let (store, dir) = try makeStore()
      defer { try? FileManager.default.removeItem(at: dir) }
      let c0 = cue(100, 300, "C0"), c1 = cue(1100, 1300, "C1"), c2 = cue(2100, 2300, "C2")
      try store.append(cues: [c0]); try store.append(cues: [c1]); try store.append(cues: [c2])
      // Backward: C1 -> 500-700 (segment 0 range).
      var back = c1; back.startMS = 500; back.endMS = 700
      let backPlan = try MediaCueStreaming.applyEdit(back, segments: segments, store: store, durationMS: 3000)
      precondition(backPlan?.sourceIndex == 1 && backPlan?.targetIndex == 0)
      check(try storedIDs(store, 0) == [c0.id, c1.id] && storedIDs(store, 1).isEmpty)
      // Forward: C0 -> 2400-2600 (segment 2 range, after C2).
      var fwd = c0; fwd.startMS = 2400; fwd.endMS = 2600
      let fwdPlan = try MediaCueStreaming.applyEdit(fwd, segments: segments, store: store, durationMS: 3000)
      precondition(fwdPlan?.sourceIndex == 0 && fwdPlan?.targetIndex == 2)
      check(try storedIDs(store, 2) == [c2.id, c0.id] && storedIDs(store, 0) == [c1.id])
      // Long cue: C1 -> 500-2450 would overlap C2; extend C2 instead:
      // C2 -> 2100-2950 stays segment 2; make C1 span 500-2050 (seg0..seg2
      // boundary at 2000, ending before C2 starts).
      var long = back; long.endMS = 2050
      _ = try MediaCueStreaming.applyEdit(long, segments: segments, store: store, durationMS: 3000)
      check(try storedIDs(store, 0) == [c1.id])
      try assertPlaybackEquivalence(store, "A moves+long")
      print("PASS R2-05 A: forward/backward/long-cue edits stored by true segment; playback/export/history equivalent")
    }

    // B: multi-segment span with empty middle segment (the original bug).
    do {
      let (store, dir) = try makeStore()
      defer { try? FileManager.default.removeItem(at: dir) }
      let a = cue(0, 400, "A"), long = cue(900, 2500, "L"), b = cue(2600, 2900, "B")
      try store.append(cues: [a, long]); try store.append(cues: []); try store.append(cues: [b])
      let found = try MediaCueStreaming.cueAt(segmentCount: 3, segments: segments,
                                              loadSegment: { try store.loadSegment($0) }, atMS: 2200)
      precondition(found?.id == long.id, "long cue missed two segments past its start")
      try assertPlaybackEquivalence(store, "B span")
      print("PASS R2-05 B: cue spanning three segments found from the last one")
    }

    // C: rejected edit (overlap after move) leaves the store untouched.
    do {
      let (store, dir) = try makeStore()
      defer { try? FileManager.default.removeItem(at: dir) }
      let c0 = cue(100, 300, "C0"), c1 = cue(1100, 1300, "C1")
      try store.append(cues: [c0]); try store.append(cues: [c1]); try store.append(cues: [])
      let before = try (0..<3).map { try Data(contentsOf: dir.appendingPathComponent(String(format: "segment-%05d.json", $0))) }
      var illegal = c1; illegal.startMS = 200; illegal.endMS = 400 // overlaps C0
      do {
        _ = try MediaCueStreaming.applyEdit(illegal, segments: segments, store: store, durationMS: 3000)
        fatalError("overlapping cross-segment edit accepted")
      } catch is MediaSubtitleError { }
      let after = try (0..<3).map { try Data(contentsOf: dir.appendingPathComponent(String(format: "segment-%05d.json", $0))) }
      precondition(before == after, "rejected edit mutated segment files")
      precondition(!FileManager.default.fileExists(atPath: MediaCueStore.journalURL(directory: dir).path))
      // Same-segment reorder into a legal gap is accepted and re-sorted.
      var reordered = c0; reordered.startMS = 500; reordered.endMS = 700
      _ = try MediaCueStreaming.applyEdit(reordered, segments: segments, store: store, durationMS: 3000)
      check(try store.loadSegment(0).map(\.startMS) == [500])
      print("PASS R2-05 C: invalid edit rejected atomically; legal reorder committed")
    }

    // D: journal recovery — crash after journal write, and after the
    // first rename. Reopening must finish the commit exactly once.
    do {
      let (store, dir) = try makeStore()
      defer { try? FileManager.default.removeItem(at: dir) }
      let c0 = cue(100, 300, "C0"), c1 = cue(1100, 1300, "C1")
      try store.append(cues: [c0]); try store.append(cues: [c1]); try store.append(cues: [])
      // Stage a move of C1 into segment 0 by hand (crash simulation).
      var moved = c1; moved.startMS = 500; moved.endMS = 700
      let token = UUID().uuidString
      let sourceTemp = MediaCueStore.tempURL(directory: dir, index: 1, token: token)
      let targetTemp = MediaCueStore.tempURL(directory: dir, index: 0, token: token)
      // Production journals are v2 (R3-03): the crash simulation stages
      // the same v2 transaction shape commitStagedLocked writes. A v1
      // journal with a missing temp is indistinguishable from lost
      // staging and is isolated instead (R4 P2-2, covered by r4c3v1).
      let sourceData = try JSONEncoder().encode([MediaSubtitleCue]())
      let targetData = try JSONEncoder().encode([c0, moved])
      try sourceData.write(to: sourceTemp)
      try targetData.write(to: targetTemp)
      let journal = MediaCueStore.Journal(entries: [
        .init(index: 1, tempName: sourceTemp.lastPathComponent,
              checksum: MediaJobChecksum.fnv1a(sourceData), cueCount: 0),
        .init(index: 0, tempName: targetTemp.lastPathComponent,
              checksum: MediaJobChecksum.fnv1a(targetData), cueCount: 2),
      ], transactionID: token, version: 2)
      try JSONEncoder().encode(journal).write(to: MediaCueStore.journalURL(directory: dir), options: [.atomic])
      // Crash point 1: journal + both temps present, no renames yet.
      let recovered = try MediaCueStore(directory: dir, segmentRanges: segments)
      check(try storedIDs(recovered, 0) == [c0.id, c1.id] && storedIDs(recovered, 1).isEmpty)
      precondition(recovered.count == 2)
      precondition(!FileManager.default.fileExists(atPath: MediaCueStore.journalURL(directory: dir).path))
      // Crash point 2: first rename done (segment 1 already emptied),
      // second temp still staged. Replay must not duplicate C1.
      try sourceData.write(to: dir.appendingPathComponent("segment-00001.json"), options: [.atomic])
      try targetData.write(to: targetTemp)
      try JSONEncoder().encode(journal).write(to: MediaCueStore.journalURL(directory: dir), options: [.atomic])
      let recovered2 = try MediaCueStore(directory: dir, segmentRanges: segments)
      check(try storedIDs(recovered2, 0) == [c0.id, c1.id] && recovered2.count == 2)
      // Orphan temp without journal is discarded, finals stay authoritative.
      let orphan = MediaCueStore.tempURL(directory: dir, index: 0, token: "orphan")
      try JSONEncoder().encode([cue(0, 100, "X")]).write(to: orphan)
      let recovered3 = try MediaCueStore(directory: dir, segmentRanges: segments)
      check(try storedIDs(recovered3, 0) == [c0.id, c1.id])
      precondition(!FileManager.default.fileExists(atPath: orphan.path))
      print("PASS R2-05 D: journal replay is idempotent; orphan temps discarded")
    }

    // E: legacy store (cue filed under its old segment by the pre-fix
    // update) is repaired on open with segment ranges.
    do {
      let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("clusterd-r205-legacy-" + UUID().uuidString, isDirectory: true)
      defer { try? FileManager.default.removeItem(at: dir) }
      let legacy = try MediaCueStore(directory: dir) // no ranges: legacy behavior
      let c0 = cue(100, 300, "C0"), c1 = cue(1100, 1300, "C1"), c2 = cue(2100, 2300, "C2")
      try legacy.append(cues: [c0]); try legacy.append(cues: [c1]); try legacy.append(cues: [c2])
      var movedBack = c1; movedBack.startMS = 500; movedBack.endMS = 700
      _ = try legacy.update(movedBack) // stays in segment 1 file (old bug)
      check(try storedIDs(legacy, 1) == [c1.id])
      let repaired = try MediaCueStore(directory: dir, segmentRanges: segments)
      check(try storedIDs(repaired, 0) == [c0.id, c1.id] && storedIDs(repaired, 1).isEmpty)
      let found = try MediaCueStreaming.cueAt(segmentCount: 3, segments: segments,
                                              loadSegment: { try repaired.loadSegment($0) }, atMS: 600)
      precondition(found?.id == c1.id)
      print("PASS R2-05 E: legacy misplaced cue repaired on open")
    }
  }
}
