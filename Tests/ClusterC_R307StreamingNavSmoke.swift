import Foundation

// Cluster C R3-07: segment browsing must survive empty segments, and
// reopening a complete store must repair misplaced cues streaming —
// one segment resident at a time — instead of loading every segment
// into an array. Navigation binds to segmentCount/storedSegmentCount
// (production MediaSegmentNavigationState), never to the shown segment
// being non-empty; repair residency is asserted through the store's
// production counters (segments read, peak resident segments).
@main struct ClusterC_R307StreamingNavSmoke {
  static func check(_ ok: Bool, _ label: String = "") { precondition(ok, label) }
  static func cue(_ start: Int, _ end: Int, _ text: String) -> MediaSubtitleCue {
    MediaSubtitleCue(startMS: start, endMS: end, original: text, translated: "译\(text)")
  }
  static func main() throws {
    let fm = FileManager.default

    // A: portable navigation state — empty segments stay browsable.
    do {
      func nav(_ segmentCount: Int, _ stored: Int, _ shown: Int, _ shownCues: Int, _ recovery: Bool = false) -> MediaSegmentNavigationState {
        MediaSegmentNavigationState(segmentCount: segmentCount, storedSegmentCount: stored,
                                    shownSegmentIndex: shown, shownCueCount: shownCues,
                                    recoveryRequired: recovery)
      }
      let middle = nav(3, 3, 1, 0)
      check(middle.isSectionVisible && middle.isNavigationVisible, "A empty middle: section+nav visible")
      check(middle.canGoPrevious && middle.canGoNext, "A empty middle: both directions usable")
      check(middle.showsEmptySegmentNote, "A empty middle: empty note shown")
      let first = nav(3, 3, 0, 0)
      check(first.isNavigationVisible && !first.canGoPrevious && first.canGoNext && first.showsEmptySegmentNote,
            "A empty first: next usable")
      let last = nav(3, 3, 2, 0)
      check(last.canGoPrevious && !last.canGoNext && last.showsEmptySegmentNote, "A empty last: previous usable")
      let single = nav(1, 1, 0, 0)
      check(single.isSectionVisible && !single.isNavigationVisible && single.showsEmptySegmentNote,
            "A single empty segment: note without nav")
      let none = nav(3, 0, 0, 0)
      check(!none.isSectionVisible && !none.isNavigationVisible && !none.showsEmptySegmentNote,
            "A nothing stored: section hidden")
      let live = nav(3, 0, 0, 5)
      check(live.isSectionVisible && !live.isNavigationVisible && !live.showsEmptySegmentNote,
            "A live window cues: section without stored nav")
      let partial = nav(5, 2, 1, 0)
      check(partial.isNavigationVisible && partial.canGoPrevious && !partial.canGoNext,
            "A partially stored: next bounded by storedSegmentCount")
      let locked = nav(3, 3, 1, 0, true)
      check(locked.isNavigationVisible && !locked.canGoPrevious && !locked.canGoNext && locked.showsEmptySegmentNote,
            "A recovery-required: nav visible but disabled")
      let nonempty = nav(3, 3, 1, 4)
      check(nonempty.canGoPrevious && nonempty.canGoNext && !nonempty.showsEmptySegmentNote,
            "A non-empty middle: no empty note")
      print("PASS R3-07 A: navigation state binds to segment counts; empty segments browsable")
    }

    // B: production store with an empty middle segment, and an edit
    // that empties a segment — browsing state stays usable throughout.
    do {
      let segments = MediaSubtitle.segmentRanges(durationMS: 3000, segmentMS: 1000)
      let dir = fm.temporaryDirectory.appendingPathComponent("clusterc-r307-" + UUID().uuidString, isDirectory: true)
      defer { try? fm.removeItem(at: dir) }
      let store = try MediaCueStore(directory: dir, segmentRanges: segments)
      let c0 = cue(100, 300, "C0"), c1 = cue(1100, 1300, "C1"), c2 = cue(2100, 2300, "C2")
      try store.append(cues: [c0]); try store.append(cues: []); try store.append(cues: [c2])
      func state(shown: Int) throws -> MediaSegmentNavigationState {
        MediaSegmentNavigationState(segmentCount: segments.count, storedSegmentCount: store.segmentCount,
                                    shownSegmentIndex: shown, shownCueCount: try store.loadSegment(shown).count,
                                    recoveryRequired: store.isRecoveryRequired)
      }
      let emptyMiddle = try state(shown: 1)
      check(emptyMiddle.isNavigationVisible && emptyMiddle.canGoPrevious && emptyMiddle.canGoNext
            && emptyMiddle.showsEmptySegmentNote, "B: empty stored segment browsable")
      check(try store.loadSegment(0).map(\.id) == [c0.id] && store.loadSegment(2).map(\.id) == [c2.id],
            "B: neighbours of the empty segment load")
      // Move C2's neighbour in: give segment 1 a cue, then edit it out
      // again so the edit itself empties the segment.
      let reopened = try MediaCueStore(directory: dir, segmentRanges: segments)
      check(reopened.segmentCount == 3 && reopened.count == 2, "B: empty segment survives reopen")
      let dir2 = fm.temporaryDirectory.appendingPathComponent("clusterc-r307b-" + UUID().uuidString, isDirectory: true)
      defer { try? fm.removeItem(at: dir2) }
      let store2 = try MediaCueStore(directory: dir2, segmentRanges: segments)
      try store2.append(cues: [c0]); try store2.append(cues: [c1]); try store2.append(cues: [c2])
      var moved = c1; moved.startMS = 500; moved.endMS = 700
      _ = try MediaCueStreaming.applyEdit(moved, segments: segments, store: store2, durationMS: 3000)
      check(try store2.loadSegment(1).isEmpty, "B: edit emptied segment 1")
      let emptied = MediaSegmentNavigationState(segmentCount: segments.count, storedSegmentCount: store2.segmentCount,
                                                shownSegmentIndex: 1, shownCueCount: try store2.loadSegment(1).count,
                                                recoveryRequired: store2.isRecoveryRequired)
      check(emptied.isNavigationVisible && emptied.canGoPrevious && emptied.canGoNext && emptied.showsEmptySegmentNote,
            "B: edit-emptied segment still browsable")
      print("PASS R3-07 B: empty and edit-emptied segments remain browsable on the production store")
    }

    // C: sound large store reopen is a single streaming pass.
    do {
      let segmentCount = 60
      let ranges = MediaSubtitle.segmentRanges(durationMS: segmentCount * 1000, segmentMS: 1000)
      let dir = fm.temporaryDirectory.appendingPathComponent("clusterc-r307c-" + UUID().uuidString, isDirectory: true)
      defer { try? fm.removeItem(at: dir) }
      let store = try MediaCueStore(directory: dir, segmentRanges: ranges)
      for index in 0..<segmentCount {
        try store.append(cues: [cue(index * 1000 + 100, index * 1000 + 300, "S\(index)A"),
                                cue(index * 1000 + 500, index * 1000 + 700, "S\(index)B")])
      }
      let bytesBefore = try (0..<segmentCount).map {
        try Data(contentsOf: dir.appendingPathComponent(String(format: "segment-%05d.json", $0)))
      }
      let reopened = try MediaCueStore(directory: dir, segmentRanges: ranges)
      check(reopened.count == segmentCount * 2, "C: count preserved")
      check(reopened.lastRepairSegmentsRead == segmentCount,
            "C: sound reopen reads each segment exactly once (got \(reopened.lastRepairSegmentsRead))")
      check(reopened.lastRepairPeakResidentSegments <= 2,
            "C: streaming check peak residency <= 2 (got \(reopened.lastRepairPeakResidentSegments))")
      let bytesAfter = try (0..<segmentCount).map {
        try Data(contentsOf: dir.appendingPathComponent(String(format: "segment-%05d.json", $0)))
      }
      check(bytesBefore == bytesAfter, "C: sound store files untouched by reopen")
      print("PASS R3-07 C: sound large-store reopen is one streaming pass, peak residency bounded")
    }

    // D: misplaced cue in a large legacy store is repaired with bounded
    // staging: peak residency stays <= 2 segments and the work stays
    // proportional to the dirty buckets, not the whole store squared.
    do {
      let segmentCount = 60
      let ranges = MediaSubtitle.segmentRanges(durationMS: segmentCount * 1000, segmentMS: 1000)
      let dir = fm.temporaryDirectory.appendingPathComponent("clusterc-r307d-" + UUID().uuidString, isDirectory: true)
      defer { try? fm.removeItem(at: dir) }
      let legacy = try MediaCueStore(directory: dir) // no ranges: pre-reassignment behaviour
      var cuesBySegment: [[MediaSubtitleCue]] = []
      for index in 0..<segmentCount {
        let cues = [cue(index * 1000 + 100, index * 1000 + 300, "S\(index)A"),
                    cue(index * 1000 + 500, index * 1000 + 700, "S\(index)B")]
        cuesBySegment.append(cues)
        try legacy.append(cues: cues)
      }
      // Legacy edit: move segment 30's first cue into segment 5's range;
      // the legacy update keeps it filed under segment 30.
      var moved = cuesBySegment[30][0]; moved.startMS = 5_800; moved.endMS = 5_950
      _ = try legacy.update(moved)
      check(try legacy.loadSegment(30).contains { $0.id == moved.id }, "D: legacy store misplaces the cue")
      let repaired = try MediaCueStore(directory: dir, segmentRanges: ranges)
      check(repaired.count == segmentCount * 2, "D: no cue lost or duplicated in repair")
      check(try repaired.loadSegment(5).map(\.id) == [cuesBySegment[5][0].id, cuesBySegment[5][1].id, moved.id],
            "D: cue redistributed to its true segment")
      check(try repaired.loadSegment(30).map(\.id) == [cuesBySegment[30][1].id], "D: source segment cleaned")
      check(repaired.lastRepairPeakResidentSegments <= 2,
            "D: repair peak residency <= 2 (got \(repaired.lastRepairPeakResidentSegments))")
      check(repaired.lastRepairSegmentsRead <= segmentCount * 4 + 4,
            "D: repair reads bounded by dirty buckets (got \(repaired.lastRepairSegmentsRead))")
      // Every segment is sorted and correctly filed after repair.
      for index in 0..<segmentCount {
        let segment = try repaired.loadSegment(index)
        check(segment == MediaCueStore.sortedCues(segment), "D: segment \(index) sorted")
        check(segment.allSatisfy { ranges[index].contains($0.startMS) }, "D: segment \(index) correctly filed")
      }
      print("PASS R3-07 D: misplaced cue repaired streaming with bounded residency and reads")
    }

    // E: unsorted segment file and a duplicated cue are healed by the
    // streaming repair without losing the global timeline.
    do {
      let segments = MediaSubtitle.segmentRanges(durationMS: 3000, segmentMS: 1000)
      let dir = fm.temporaryDirectory.appendingPathComponent("clusterc-r307e-" + UUID().uuidString, isDirectory: true)
      defer { try? fm.removeItem(at: dir) }
      let store = try MediaCueStore(directory: dir, segmentRanges: segments)
      let c0 = cue(100, 300, "C0"), c1 = cue(500, 700, "C1"), c2 = cue(1100, 1300, "C2")
      try store.append(cues: [c0, c1]); try store.append(cues: [c2]); try store.append(cues: [])
      // Hand-corrupt: segment 0 unsorted, C2 duplicated into segment 0's
      // file as well (filed under the wrong segment).
      try JSONEncoder().encode([c1, c2, c0]).write(
        to: dir.appendingPathComponent("segment-00000.json"), options: [.atomic])
      let repaired = try MediaCueStore(directory: dir, segmentRanges: segments)
      check(repaired.count == 3, "E: duplicate removed, nothing lost")
      check(try repaired.loadSegment(0).map(\.id) == [c0.id, c1.id], "E: segment 0 sorted and cleaned")
      check(try repaired.loadSegment(1).map(\.id) == [c2.id], "E: duplicated cue kept once in its true segment")
      check(repaired.lastRepairPeakResidentSegments <= 2, "E: peak residency bounded")
      print("PASS R3-07 E: unsorted and duplicated segments healed by streaming repair")
    }
  }
}
