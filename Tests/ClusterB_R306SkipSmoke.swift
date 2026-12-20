import Foundation

// Cluster B R3-06: manually skipping a failed speech chunk is one
// recoverable transaction. The skip intent is persisted before any
// segment append, and a single manifest write advances the cursor,
// records the skip and clears the intent. Killing the process (or
// refusing the completion write) at any point must restore to a
// state where the skip marker, the cursor and the exported timeline
// agree — never a cursor that advanced past a chunk nobody recorded
// as skipped, and never a duplicated skip record on retry.
@main struct ClusterB_R306SkipSmoke {
  static func check(_ ok: Bool, _ label: String = "") { precondition(ok, label) }
  static func cue(_ start: Int) -> MediaSubtitleCue {
    MediaSubtitleCue(id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", start))!,
                     startMS: start, endMS: start + 300, original: "Ciao \(start)", translated: "你好 \(start)")
  }
  static func makeManifest(jobID: UUID) -> MediaJobManifest {
    let plan = MediaJobPlanSnapshot(
      fromID: "it-IT", toID: "zh-CN", engineKind: "apple", providerID: nil, providerName: nil,
      model: nil, onDevice: true, custom: "", mode: "balanced", scene: "general", glossary: "")
    return MediaJobManifest(
      version: 1, jobID: jobID, state: "running",
      createdAt: Date(timeIntervalSinceReferenceDate: 1000), updatedAt: Date(timeIntervalSinceReferenceDate: 1000),
      source: MediaJobSourceRecord(kind: "appCopy", fileName: "clip.m4a",
                                   relativePath: "source/clip.m4a", bookmarkFileName: nil,
                                   fileSize: 1234, modified: Date(timeIntervalSinceReferenceDate: 900),
                                   durationMS: 3600),
      plan: plan, durationMS: 3600,
      segments: (0..<3).map { MediaJobSegmentRecord(index: $0, status: "pending", attempts: 0, cueCount: 0, checksum: "") },
      cursorMS: 0, pendingEnd: nil, flushedSegments: 0, windowCues: [], pendingReview: [],
      skipped: [], reviewedChanges: 0, reviewFailures: 0, historyID: jobID, hasVideo: false)
  }
  struct SimJob {
    var store: MediaCueStore
    var manifest: MediaJobManifest
    var cursorMS = 0
    var flushed = 0
    var window: [MediaSubtitleCue] = []
    var skipped: [Int] = []
    var pendingSkip: MediaJobSkipIntent?
    let segments: [Range<Int>]
    let durationMS = 3600
    let chunkMS = 400
    mutating func persist(_ manifestStore: MediaJobManifestStore) throws {
      manifest.cursorMS = cursorMS; manifest.pendingEnd = nil
      manifest.flushedSegments = flushed; manifest.windowCues = window
      manifest.skipped = skipped; manifest.pendingSkip = pendingSkip
      manifest.segments = MediaJobRestore.segmentRecords(manifest: manifest, store: manifestStore)
      try manifestStore.save(manifest)
    }
    mutating func recognizeChunk(_ manifestStore: MediaJobManifestStore) throws {
      window += [ClusterB_R306SkipSmoke.cue(cursorMS)]
      var state = MediaSegmentCommitState(cursorMS: cursorMS, pendingEnd: cursorMS + chunkMS, flushedSegments: flushed)
      var win = window
      try MediaSegmentCommit.commit(state: &state, window: &win, segments: segments,
                                    durationMS: durationMS, to: cursorMS + chunkMS) { cues in
        try store.append(cues: cues)
      }
      cursorMS = state.cursorMS; flushed = state.flushedSegments; window = win
      try persist(manifestStore)
    }
    mutating func runToEnd(_ manifestStore: MediaJobManifestStore) throws {
      while cursorMS < durationMS { try recognizeChunk(manifestStore) }
      var state = MediaSegmentCommitState(cursorMS: cursorMS, pendingEnd: nil, flushedSegments: flushed)
      var win = window
      try MediaSegmentCommit.commit(state: &state, window: &win, segments: segments,
                                    durationMS: durationMS, to: durationMS) { cues in
        try store.append(cues: cues)
      }
      flushed = state.flushedSegments; window = win
      try MediaSegmentCommit.requireFullyPersisted(
        state: MediaSegmentCommitState(cursorMS: cursorMS, pendingEnd: nil, flushedSegments: flushed),
        window: window, segments: segments)
    }
    func timeline() throws -> [Int] { try store.loadAll().map(\.startMS) }
  }
  static func freshRoot() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("clusterb-r306-" + UUID().uuidString, isDirectory: true)
  }
  static func restoredJob(_ restored: MediaJobRestoredJob, segments: [Range<Int>]) -> SimJob {
    SimJob(store: restored.cueStore, manifest: restored.manifest, cursorMS: restored.cursorMS,
           flushed: restored.flushedSegments, window: restored.windowCues,
           skipped: restored.manifest.skipped, pendingSkip: restored.manifest.pendingSkip,
           segments: segments)
  }
  static func main() throws {
    let segments = MediaSubtitle.segmentRanges(durationMS: 3600, segmentMS: 1200)

    // A: boundary skip, kill after the intent write (before any
    // segment append). Restore applies the intent: segment 0 is
    // appended from the window, cursor and skip marker agree.
    do {
      let root = freshRoot(); defer { try? FileManager.default.removeItem(at: root) }
      let ms = MediaJobManifestStore(root: root)
      let jobID = UUID()
      var job = SimJob(store: try MediaCueStore(directory: ms.segmentsDirectory(jobID), segmentRanges: segments),
                       manifest: makeManifest(jobID: jobID), segments: segments)
      try ms.save(job.manifest)
      try job.recognizeChunk(ms); try job.recognizeChunk(ms) // cursor 800, window [0,400]
      var state = MediaJobSkipState(cursorMS: job.cursorMS, flushedSegments: job.flushed,
                                    skipped: job.skipped, pendingSkip: nil)
      let window = job.window
      let intent = try MediaJobSkipCommit.recordIntent(state: &state, window: window,
                                                       manifest: &job.manifest, store: ms, chunkMS: 400, durationMS: 3600)
      check(intent == MediaJobSkipIntent(startMS: 800, endMS: 1200))
      check(state.pendingSkip == intent)
      // Kill: drop all in-memory state; relaunch from disk.
      let loaded = try ms.load(jobID)
      check(loaded.pendingSkip == intent && loaded.cursorMS == 800 && loaded.skipped.isEmpty)
      let restored = try MediaJobRestore.restore(manifest: loaded, store: ms, segmentRanges: segments)
      check(restored.cursorMS == 1200 && restored.flushedSegments == 1,
            "intent applied on restore (cursor \(restored.cursorMS), flushed \(restored.flushedSegments))")
      check(restored.manifest.skipped == [800] && restored.manifest.pendingSkip == nil)
      check(restored.cueStore.segmentCount == 1)
      var resumed = restoredJob(restored, segments: segments)
      try resumed.runToEnd(ms)
      check(try resumed.timeline() == [0, 400, 1200, 1600, 2000, 2400, 2800, 3200],
            "timeline after intent-restore skip")
      check(resumed.skipped == [800])
      print("PASS R3-06 A: kill after skip intent restores marker, cursor and timeline consistently")
    }

    // B: boundary skip, kill after the segment append landed but the
    // completion save never recorded the skip. Restore reconciles
    // from the segment file and applies the intent exactly once.
    do {
      let root = freshRoot(); defer { try? FileManager.default.removeItem(at: root) }
      let ms = MediaJobManifestStore(root: root)
      let jobID = UUID()
      var job = SimJob(store: try MediaCueStore(directory: ms.segmentsDirectory(jobID), segmentRanges: segments),
                       manifest: makeManifest(jobID: jobID), segments: segments)
      try ms.save(job.manifest)
      try job.recognizeChunk(ms); try job.recognizeChunk(ms)
      var state = MediaJobSkipState(cursorMS: job.cursorMS, flushedSegments: job.flushed,
                                    skipped: job.skipped, pendingSkip: nil)
      var window = job.window
      _ = try MediaJobSkipCommit.recordIntent(state: &state, window: window,
                                              manifest: &job.manifest, store: ms, chunkMS: 400, durationMS: 3600)
      // Append lands, then the completion path dies before recording.
      var died = false
      do {
        try MediaJobSkipCommit.complete(state: &state, window: &window, manifest: &job.manifest,
                                        store: ms, segments: segments, durationMS: 3600) { cues in
          try job.store.append(cues: cues)
          throw CocoaError(.fileWriteUnknown) // process death right after the append
        }
      } catch { died = true }
      check(died && state.pendingSkip != nil, "failed completion keeps the intent for retry")
      // Kill: relaunch from disk (intent manifest + appended segment).
      let loaded = try ms.load(jobID)
      check(loaded.pendingSkip == MediaJobSkipIntent(startMS: 800, endMS: 1200))
      let restored = try MediaJobRestore.restore(manifest: loaded, store: ms, segmentRanges: segments)
      check(restored.cursorMS == 1200 && restored.flushedSegments == 1)
      check(restored.manifest.skipped == [800] && restored.manifest.pendingSkip == nil)
      check(restored.cueStore.segmentCount == 1, "no duplicate segment append on restore")
      var resumed = restoredJob(restored, segments: segments)
      try resumed.runToEnd(ms)
      check(try resumed.timeline() == [0, 400, 1200, 1600, 2000, 2400, 2800, 3200])
      print("PASS R3-06 B: kill after append restores skip exactly once, no duplication")
    }

    // C: non-boundary skip, kill after the intent write. Restore
    // advances the cursor inside the segment without appending, and
    // the segment later flushes with the surrounding cues intact.
    do {
      let root = freshRoot(); defer { try? FileManager.default.removeItem(at: root) }
      let ms = MediaJobManifestStore(root: root)
      let jobID = UUID()
      var job = SimJob(store: try MediaCueStore(directory: ms.segmentsDirectory(jobID), segmentRanges: segments),
                       manifest: makeManifest(jobID: jobID), segments: segments)
      try ms.save(job.manifest)
      try job.recognizeChunk(ms) // cursor 400, window [0]
      var state = MediaJobSkipState(cursorMS: job.cursorMS, flushedSegments: job.flushed,
                                    skipped: job.skipped, pendingSkip: nil)
      let window = job.window
      _ = try MediaJobSkipCommit.recordIntent(state: &state, window: window,
                                              manifest: &job.manifest, store: ms, chunkMS: 400, durationMS: 3600)
      let loaded = try ms.load(jobID)
      let restored = try MediaJobRestore.restore(manifest: loaded, store: ms, segmentRanges: segments)
      check(restored.cursorMS == 800 && restored.flushedSegments == 0)
      check(restored.manifest.skipped == [400] && restored.manifest.pendingSkip == nil)
      check(restored.windowCues.map(\.startMS) == [0])
      var resumed = restoredJob(restored, segments: segments)
      try resumed.runToEnd(ms)
      check(try resumed.timeline() == [0, 800, 1200, 1600, 2000, 2400, 2800, 3200])
      print("PASS R3-06 C: non-boundary skip intent restores inside the segment")
    }

    // D: completion write refused in-process (manifest path blocked
    // after the intent landed). The failure is visible, the intent
    // survives in state, and the retry records the skip once.
    do {
      let root = freshRoot(); defer { try? FileManager.default.removeItem(at: root) }
      let ms = MediaJobManifestStore(root: root)
      let jobID = UUID()
      var job = SimJob(store: try MediaCueStore(directory: ms.segmentsDirectory(jobID), segmentRanges: segments),
                       manifest: makeManifest(jobID: jobID), segments: segments)
      try ms.save(job.manifest)
      try job.recognizeChunk(ms); try job.recognizeChunk(ms)
      var state = MediaJobSkipState(cursorMS: job.cursorMS, flushedSegments: job.flushed,
                                    skipped: job.skipped, pendingSkip: nil)
      var window = job.window
      _ = try MediaJobSkipCommit.recordIntent(state: &state, window: window,
                                              manifest: &job.manifest, store: ms, chunkMS: 400, durationMS: 3600)
      var refused = false
      do {
        try MediaJobSkipCommit.complete(state: &state, window: &window, manifest: &job.manifest,
                                        store: ms, segments: segments, durationMS: 3600) { cues in
          try job.store.append(cues: cues)
          // Block the completion write: manifest path becomes a directory.
          try FileManager.default.removeItem(at: ms.manifestURL(jobID))
          try FileManager.default.createDirectory(at: ms.manifestURL(jobID), withIntermediateDirectories: false)
        }
      } catch { refused = true }
      check(refused, "refused completion write must surface")
      check(state.pendingSkip != nil && state.cursorMS == 1200 && state.skipped == [800],
            "in-memory state keeps intent + advanced cursor for retry")
      try FileManager.default.removeItem(at: ms.manifestURL(jobID))
      try MediaJobSkipCommit.complete(state: &state, window: &window, manifest: &job.manifest,
                                      store: ms, segments: segments, durationMS: 3600) { cues in
        try job.store.append(cues: cues)
      }
      check(state.pendingSkip == nil && state.skipped == [800], "retry records the skip exactly once")
      let loaded = try ms.load(jobID)
      check(loaded.skipped == [800] && loaded.pendingSkip == nil && loaded.cursorMS == 1200 && loaded.flushedSegments == 1)
      job.cursorMS = state.cursorMS; job.flushed = state.flushedSegments
      job.window = window; job.skipped = state.skipped; job.pendingSkip = state.pendingSkip
      job.manifest = loaded
      try job.runToEnd(ms)
      check(try job.timeline() == [0, 400, 1200, 1600, 2000, 2400, 2800, 3200])
      print("PASS R3-06 D: refused completion write is visible; retry is idempotent")
    }

    // E: uninterrupted skip commit (intent + completion in one call)
    // and a repeated commit call stay idempotent.
    do {
      let root = freshRoot(); defer { try? FileManager.default.removeItem(at: root) }
      let ms = MediaJobManifestStore(root: root)
      let jobID = UUID()
      var job = SimJob(store: try MediaCueStore(directory: ms.segmentsDirectory(jobID), segmentRanges: segments),
                       manifest: makeManifest(jobID: jobID), segments: segments)
      try ms.save(job.manifest)
      try job.recognizeChunk(ms); try job.recognizeChunk(ms)
      var state = MediaJobSkipState(cursorMS: job.cursorMS, flushedSegments: job.flushed,
                                    skipped: job.skipped, pendingSkip: nil)
      var window = job.window
      try MediaJobSkipCommit.commit(state: &state, window: &window, manifest: &job.manifest,
                                    store: ms, segments: segments, durationMS: 3600, chunkMS: 400) { cues in
        try job.store.append(cues: cues)
      }
      check(state.cursorMS == 1200 && state.flushedSegments == 1 && state.skipped == [800] && state.pendingSkip == nil)
      // A second commit with no new failure is a no-op for the marker:
      // the same chunk is never recorded twice.
      var again = MediaJobSkipState(cursorMS: state.cursorMS, flushedSegments: state.flushedSegments,
                                    skipped: state.skipped, pendingSkip: MediaJobSkipIntent(startMS: 800, endMS: 1200))
      var windowAgain = window
      try MediaJobSkipCommit.complete(state: &again, window: &windowAgain, manifest: &job.manifest,
                                      store: ms, segments: segments, durationMS: 3600) { cues in
        try job.store.append(cues: cues)
      }
      check(again.skipped == [800] && again.pendingSkip == nil && job.store.segmentCount == 1)
      job.cursorMS = state.cursorMS; job.flushed = state.flushedSegments
      job.window = window; job.skipped = state.skipped
      try job.runToEnd(ms)
      check(try job.timeline() == [0, 400, 1200, 1600, 2000, 2400, 2800, 3200])
      print("PASS R3-06 E: skip commit is atomic and idempotent")
    }
  }
}
