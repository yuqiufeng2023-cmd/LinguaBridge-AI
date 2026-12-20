import Foundation

// Cluster C P1-03: segment persistence commits before the cursor advances.
// Drives the production MediaSegmentCommit state machine (extracted from
// MediaTranslationView.swift by the run script) with a fault-injecting
// append closure backed by a real MediaCueStore.
@main struct ClusterC_P103SegmentCommitSmoke {
  enum DiskError: Error { case simulated }
  static func cue(_ start: Int) -> MediaSubtitleCue {
    MediaSubtitleCue(startMS: start, endMS: start + 500, original: "Ciao \(start)", translated: "你好 \(start)")
  }
  static func main() throws {
    let segments = MediaSubtitle.segmentRanges(durationMS: 3000, segmentMS: 1000)
    precondition(segments == [0..<1000, 1000..<2000, 2000..<3000])

    // Case A: last-segment append failure keeps the chunk retryable; resume
    // persists the tail and export/history/playback agree on all 3 cues.
    do {
      let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("clusterc-p103-a-" + UUID().uuidString, isDirectory: true)
      defer { try? FileManager.default.removeItem(at: dir) }
      let store = try MediaCueStore(directory: dir)
      var failLast = true
      var appendLog: [Int] = []
      let append: ([MediaSubtitleCue]) throws -> Void = { cues in
        appendLog.append(cues.first?.startMS ?? -1)
        if failLast, cues.contains(where: { $0.startMS >= 2000 }) { throw DiskError.simulated }
        try store.append(cues: cues)
      }
      var state = MediaSegmentCommitState(cursorMS: 0, pendingEnd: nil, flushedSegments: 0)
      var window: [MediaSubtitleCue] = []
      func run() throws {
        while state.cursorMS < 3000 {
          if state.pendingEnd == nil {
            window.append(cue(state.cursorMS))
            state.pendingEnd = min(3000, state.cursorMS + 1000)
          }
          try MediaSegmentCommit.commit(state: &state, window: &window, segments: segments,
                                        durationMS: 3000, to: state.pendingEnd!, append: append)
        }
        try MediaSegmentCommit.commit(state: &state, window: &window, segments: segments,
                                      durationMS: 3000, to: 3000, append: append)
        try MediaSegmentCommit.requireFullyPersisted(state: state, window: window, segments: segments)
      }
      do { try run(); fatalError("expected simulated disk failure") } catch DiskError.simulated {}
      precondition(state.cursorMS == 2000 && state.pendingEnd == 3000 && state.flushedSegments == 2,
                   "cursor must not claim the unpersisted last segment")
      precondition(window.map(\.startMS) == [2000], "last segment cues stay in the retryable window")
      do {
        try MediaSegmentCommit.requireFullyPersisted(state: state, window: window, segments: segments)
        fatalError("finalization gate accepted unpersisted segments")
      } catch is MediaSegmentCommitError {}
      failLast = false
      try run() // resume retries the flush, then the gate passes
      precondition(state.cursorMS == 3000 && state.pendingEnd == nil && state.flushedSegments == 3 && window.isEmpty)
      precondition(store.segmentCount == 3 && store.count == 3)
      precondition(appendLog.filter { $0 == 2000 }.count == 2, "failed append retried exactly once, no duplicates")
      // Three-place consistency from the persisted store.
      let persisted = try store.loadAll()
      precondition(persisted.map(\.startMS) == [0, 1000, 2000])
      let srt = try MediaSubtitle.export(persisted, durationMS: 3000, format: .srt, language: .bilingual)
      precondition(srt.contains("Ciao 2000") && srt.contains("3\n"))
      let historyCues = persisted.map { HistoryCue(startMS: $0.startMS, endMS: $0.endMS, original: $0.original, translated: $0.translated) }
      precondition(historyCues.map(\.startMS) == [0, 1000, 2000] && HistoryTools.validCues(historyCues))
      precondition(MediaSubtitle.cueAt(in: persisted, atMS: 2100)?.original == "Ciao 2000")
      print("PASS P1-03 A: last-segment failure retries and persists; export/history/playback agree")
    }

    // Case B: middle-segment failure; retry appends only the failed segment.
    do {
      let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("clusterc-p103-b-" + UUID().uuidString, isDirectory: true)
      defer { try? FileManager.default.removeItem(at: dir) }
      let store = try MediaCueStore(directory: dir)
      var failuresLeft = 1
      var appendLog: [Int] = []
      let append: ([MediaSubtitleCue]) throws -> Void = { cues in
        appendLog.append(cues.first?.startMS ?? -1)
        if failuresLeft > 0, cues.contains(where: { $0.startMS == 1000 }) {
          failuresLeft -= 1; throw DiskError.simulated
        }
        try store.append(cues: cues)
      }
      var state = MediaSegmentCommitState(cursorMS: 0, pendingEnd: nil, flushedSegments: 0)
      var window: [MediaSubtitleCue] = []
      func run() throws {
        while state.cursorMS < 3000 {
          if state.pendingEnd == nil {
            window.append(cue(state.cursorMS))
            state.pendingEnd = min(3000, state.cursorMS + 1000)
          }
          try MediaSegmentCommit.commit(state: &state, window: &window, segments: segments,
                                        durationMS: 3000, to: state.pendingEnd!, append: append)
        }
        try MediaSegmentCommit.requireFullyPersisted(state: state, window: window, segments: segments)
      }
      do { try run(); fatalError("expected simulated disk failure") } catch DiskError.simulated {}
      precondition(state.cursorMS == 1000 && state.pendingEnd == 2000 && state.flushedSegments == 1)
      precondition(window.map(\.startMS) == [1000])
      try run()
      precondition(store.segmentCount == 3 && store.count == 3)
      precondition(appendLog == [0, 1000, 1000, 2000], "only the failed segment is re-appended")
      print("PASS P1-03 B: middle-segment failure retries without duplication")
    }

    // Case C: one commit spanning several segments fails midway; segments
    // that persisted stay flushed and are never appended twice.
    do {
      var state = MediaSegmentCommitState(cursorMS: 0, pendingEnd: 3000, flushedSegments: 0)
      var window = [cue(0), cue(1000), cue(2000)]
      var stored: [[MediaSubtitleCue]] = []
      var calls = 0
      let append: ([MediaSubtitleCue]) throws -> Void = { cues in
        calls += 1
        if calls == 2 { throw DiskError.simulated }
        stored.append(cues)
      }
      do {
        try MediaSegmentCommit.commit(state: &state, window: &window, segments: segments,
                                      durationMS: 3000, to: 3000, append: append)
        fatalError("expected simulated disk failure")
      } catch DiskError.simulated {}
      precondition(state.flushedSegments == 1 && state.cursorMS == 0 && state.pendingEnd == 3000)
      precondition(window.map(\.startMS) == [1000, 2000] && stored.count == 1)
      try MediaSegmentCommit.commit(state: &state, window: &window, segments: segments,
                                    durationMS: 3000, to: 3000, append: append)
      precondition(state.flushedSegments == 3 && state.cursorMS == 3000 && window.isEmpty)
      precondition(stored.map { $0.first?.startMS ?? -1 } == [0, 1000, 2000])
      print("PASS P1-03 C: partial multi-segment flush resumes without re-appending")
    }

    // Case D: legacy in-session state (cursor already at duration, tail
    // unpersisted) is rescued by the forced finalization flush.
    do {
      var state = MediaSegmentCommitState(cursorMS: 3000, pendingEnd: nil, flushedSegments: 2)
      var window = [cue(2000)]
      var stored: [[MediaSubtitleCue]] = []
      try MediaSegmentCommit.commit(state: &state, window: &window, segments: segments,
                                    durationMS: 3000, to: 3000) { stored.append($0) }
      try MediaSegmentCommit.requireFullyPersisted(state: state, window: window, segments: segments)
      precondition(stored.map { $0.first?.startMS ?? -1 } == [2000] && window.isEmpty)
      print("PASS P1-03 D: forced finalization flush rescues an advanced cursor")
    }
  }
}
