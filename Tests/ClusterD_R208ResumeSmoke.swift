import Foundation

// Cluster D R2-08: long media jobs survive process death. A persistent
// manifest (Application Support/Jobs/<jobID>/manifest.json) plus segment
// files with checksums let a relaunched process reconcile cursor/window
// state and continue to a result identical to an uninterrupted run.
@main struct ClusterD_R208ResumeSmoke {
  static func check(_ ok: Bool, _ label: String = "") { precondition(ok, label) }
  static func deterministicID(_ startMS: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", startMS))!
  }
  // Deterministic fake recognition+translation: one cue per 400 ms chunk.
  static func recognize(start: Int, end: Int) -> [MediaSubtitleCue] {
    [MediaSubtitleCue(id: deterministicID(start), startMS: start, endMS: min(end, start + 300),
                      original: "Ciao \(start)", translated: "你好 \(start)")]
  }
  struct SimJob {
    var store: MediaCueStore
    var manifest: MediaJobManifest
    var cursorMS = 0
    var pendingEnd: Int?
    var flushed = 0
    var window: [MediaSubtitleCue] = []
    var recognizeCalls = 0
    let segments: [Range<Int>]
    let durationMS: Int
    mutating func step(manifestStore: MediaJobManifestStore) throws {
      // One chunk: recognize (unless pending), then commit segments.
      if pendingEnd == nil {
        recognizeCalls += 1
        window += ClusterD_R208ResumeSmoke.recognize(start: cursorMS, end: min(durationMS, cursorMS + 400))
        pendingEnd = min(durationMS, cursorMS + 400)
        manifest.windowCues = window
        manifest.pendingEnd = pendingEnd
        try manifestStore.save(manifest) // pre-commit snapshot (window durable)
      }
      var state = MediaSegmentCommitState(cursorMS: cursorMS, pendingEnd: pendingEnd, flushedSegments: flushed)
      var win = window
      try MediaSegmentCommit.commit(state: &state, window: &win, segments: segments,
                                    durationMS: durationMS, to: pendingEnd!) { cues in
        try store.append(cues: cues)
      }
      cursorMS = state.cursorMS; pendingEnd = state.pendingEnd; flushed = state.flushedSegments; window = win
      // Commit order: segment files first, manifest cursor second.
      manifest.cursorMS = cursorMS; manifest.pendingEnd = pendingEnd
      manifest.flushedSegments = flushed; manifest.windowCues = window
      manifest.segments = MediaJobRestore.segmentRecords(manifest: manifest, store: manifestStore)
      try manifestStore.save(manifest)
    }
    mutating func runToEnd(manifestStore: MediaJobManifestStore) throws {
      while cursorMS < durationMS { try step(manifestStore: manifestStore) }
      var state = MediaSegmentCommitState(cursorMS: cursorMS, pendingEnd: pendingEnd, flushedSegments: flushed)
      var win = window
      try MediaSegmentCommit.commit(state: &state, window: &win, segments: segments,
                                    durationMS: durationMS, to: durationMS) { cues in
        try store.append(cues: cues)
      }
      flushed = state.flushedSegments; window = win
      try MediaSegmentCommit.requireFullyPersisted(
        state: MediaSegmentCommitState(cursorMS: cursorMS, pendingEnd: pendingEnd, flushedSegments: flushed),
        window: window, segments: segments)
    }
  }
  static func makeManifest(jobID: UUID, durationMS: Int) -> MediaJobManifest {
    let plan = MediaJobPlanSnapshot(
      fromID: "it-IT", toID: "zh-CN", engineKind: "apple", providerID: nil, providerName: nil,
      model: nil, onDevice: true, custom: "", mode: "balanced", scene: "general", glossary: "")
    return MediaJobManifest(
      version: 1, jobID: jobID, state: "running",
      createdAt: Date(timeIntervalSinceReferenceDate: 1000), updatedAt: Date(timeIntervalSinceReferenceDate: 1000),
      source: MediaJobSourceRecord(kind: "appCopy", fileName: "clip.m4a",
                                   relativePath: "source/clip.m4a", bookmarkFileName: nil,
                                   fileSize: 1234, modified: Date(timeIntervalSinceReferenceDate: 900),
                                   durationMS: durationMS),
      plan: plan, durationMS: durationMS,
      segments: MediaSubtitle.segmentRanges(durationMS: durationMS, segmentMS: 1200).enumerated().map {
        MediaJobSegmentRecord(index: $0.offset, status: "pending", attempts: 0, cueCount: 0, checksum: "")
      },
      cursorMS: 0, pendingEnd: nil, flushedSegments: 0, windowCues: [], pendingReview: [],
      skipped: [], reviewedChanges: 0, reviewFailures: 0, historyID: jobID, hasVideo: false)
  }
  static func timeline(_ store: MediaCueStore) throws -> [String] {
    try store.loadAll().map { "\($0.id)|\($0.startMS)|\($0.endMS)|\($0.original)|\($0.translated)" }
  }
  static func main() throws {
    // Segment length is a whole multiple of the 400 ms chunk, mirroring
    // production geometry (2 h segments = 180 x 40 s chunks), so a
    // rollback to a segment start preserves chunk alignment.
    let durationMS = 3600
    let segments = MediaSubtitle.segmentRanges(durationMS: durationMS, segmentMS: 1200)
    func freshRoot() -> URL {
      FileManager.default.temporaryDirectory.appendingPathComponent("clusterd-r208-" + UUID().uuidString, isDirectory: true)
    }

    // Reference: uninterrupted run.
    let refRoot = freshRoot()
    defer { try? FileManager.default.removeItem(at: refRoot) }
    let refStore = MediaJobManifestStore(root: refRoot)
    let refID = UUID()
    var refJob = SimJob(store: try MediaCueStore(directory: refStore.segmentsDirectory(refID), segmentRanges: segments),
                        manifest: makeManifest(jobID: refID, durationMS: durationMS),
                        segments: segments, durationMS: durationMS)
    try refJob.runToEnd(manifestStore: refStore)
    let reference = try timeline(refJob.store)
    check(reference.count == 9, "reference cue count \(reference.count)")

    // A: process death mid-segment, then resume to an identical result.
    do {
      let root = freshRoot(); defer { try? FileManager.default.removeItem(at: root) }
      let ms = MediaJobManifestStore(root: root)
      let jobID = UUID()
      var job = SimJob(store: try MediaCueStore(directory: ms.segmentsDirectory(jobID), segmentRanges: segments),
                       manifest: makeManifest(jobID: jobID, durationMS: durationMS),
                       segments: segments, durationMS: durationMS)
      try ms.save(job.manifest)
      for _ in 0..<4 { try job.step(manifestStore: ms) } // cursor 1600, segment 0 flushed
      check(job.cursorMS == 1600 && job.flushed == 1)
      // Death: drop all in-memory state; relaunch scan + reconcile.
      let scan = ms.scanOnLaunch()
      check(scan.resumable.count == 1 && scan.resumable[0].state == "interrupted")
      let restored = try MediaJobRestore.restore(manifest: scan.resumable[0], store: ms, segmentRanges: segments)
      check(restored.cursorMS == 1600 && restored.flushedSegments == 1)
      check(restored.windowCues.map(\.startMS) == [1200])
      var resumed = SimJob(store: restored.cueStore, manifest: restored.manifest,
                           cursorMS: restored.cursorMS, pendingEnd: restored.pendingEnd,
                           flushed: restored.flushedSegments, window: restored.windowCues,
                           segments: segments, durationMS: durationMS)
      try resumed.runToEnd(manifestStore: ms)
      check(try timeline(resumed.store) == reference, "resumed timeline differs")
      print("PASS R2-08 A: death mid-segment resumes to identical timeline")
    }

    // B: death after recognition, before commit — pending chunk is not
    // re-recognized.
    do {
      let root = freshRoot(); defer { try? FileManager.default.removeItem(at: root) }
      let ms = MediaJobManifestStore(root: root)
      let jobID = UUID()
      var manifest = makeManifest(jobID: jobID, durationMS: durationMS)
      manifest.cursorMS = 0
      manifest.pendingEnd = 400
      manifest.windowCues = recognize(start: 0, end: 400)
      try ms.save(manifest)
      let restored = try MediaJobRestore.restore(manifest: manifest, store: ms, segmentRanges: segments)
      check(restored.pendingEnd == 400 && restored.windowCues.count == 1)
      var resumed = SimJob(store: restored.cueStore, manifest: restored.manifest,
                           cursorMS: restored.cursorMS, pendingEnd: restored.pendingEnd,
                           flushed: restored.flushedSegments, window: restored.windowCues,
                           segments: segments, durationMS: durationMS)
      try resumed.runToEnd(manifestStore: ms)
      check(resumed.recognizeCalls == 8, "pending chunk re-recognized (\(resumed.recognizeCalls) calls)")
      check(try timeline(resumed.store) == reference)
      print("PASS R2-08 B: pending chunk survives death without re-recognition")
    }

    // C: segment committed but manifest cursor update lost — recovery
    // trusts segment files and advances instead of duplicating.
    do {
      let root = freshRoot(); defer { try? FileManager.default.removeItem(at: root) }
      let ms = MediaJobManifestStore(root: root)
      let jobID = UUID()
      var job = SimJob(store: try MediaCueStore(directory: ms.segmentsDirectory(jobID), segmentRanges: segments),
                       manifest: makeManifest(jobID: jobID, durationMS: durationMS),
                       segments: segments, durationMS: durationMS)
      try ms.save(job.manifest)
      for _ in 0..<3 { try job.step(manifestStore: ms) } // cursor 1200, segment 0 committed
      // Rewind the manifest to its pre-commit snapshot (chunk [800,1200)
      // recognized, segment 0 not yet recorded as flushed) while segment
      // 0's committed file stays on disk: the commit landed, the cursor
      // update did not.
      var stale = job.manifest
      stale.cursorMS = 800; stale.flushedSegments = 0; stale.pendingEnd = 1200
      stale.windowCues = recognize(start: 0, end: 400) + recognize(start: 400, end: 800)
        + recognize(start: 800, end: 1200)
      stale.segments[0] = MediaJobSegmentRecord(index: 0, status: "pending", attempts: 0, cueCount: 0, checksum: "")
      try ms.save(stale)
      let restored = try MediaJobRestore.restore(manifest: stale, store: ms, segmentRanges: segments)
      check(restored.flushedSegments == 1 && restored.cursorMS == 1200,
            "recovery must advance from segment files (flushed \(restored.flushedSegments), cursor \(restored.cursorMS))")
      check(restored.pendingEnd == nil, "chunk ending at the boundary is committed")
      check(restored.windowCues.isEmpty)
      var resumed = SimJob(store: restored.cueStore, manifest: restored.manifest,
                           cursorMS: restored.cursorMS, pendingEnd: restored.pendingEnd,
                           flushed: restored.flushedSegments, window: restored.windowCues,
                           segments: segments, durationMS: durationMS)
      try resumed.runToEnd(manifestStore: ms)
      check(resumed.store.segmentCount == 3, "duplicate segment appended")
      check(try timeline(resumed.store) == reference)
      print("PASS R2-08 C: lost cursor update recovers from segment files, no duplication")
    }

    // D: corrupted segment file rolls back to the segment start and
    // reprocesses; attempts are recorded.
    do {
      let root = freshRoot(); defer { try? FileManager.default.removeItem(at: root) }
      let ms = MediaJobManifestStore(root: root)
      let jobID = UUID()
      var job = SimJob(store: try MediaCueStore(directory: ms.segmentsDirectory(jobID), segmentRanges: segments),
                       manifest: makeManifest(jobID: jobID, durationMS: durationMS),
                       segments: segments, durationMS: durationMS)
      try ms.save(job.manifest)
      for _ in 0..<6 { try job.step(manifestStore: ms) } // cursor 2400, segments 0-1 flushed
      check(job.flushed == 2)
      let seg1 = ms.segmentsDirectory(jobID).appendingPathComponent("segment-00001.json")
      try Data("corrupt".utf8).write(to: seg1)
      let restored = try MediaJobRestore.restore(manifest: job.manifest, store: ms, segmentRanges: segments)
      check(restored.flushedSegments == 1 && restored.cursorMS == 1200,
            "rollback to segment start (flushed \(restored.flushedSegments), cursor \(restored.cursorMS))")
      check(restored.manifest.segments[1].attempts >= 1, "rollback attempts recorded")
      var resumed = SimJob(store: restored.cueStore, manifest: restored.manifest,
                           cursorMS: restored.cursorMS, pendingEnd: restored.pendingEnd,
                           flushed: restored.flushedSegments, window: restored.windowCues,
                           segments: segments, durationMS: durationMS)
      try resumed.runToEnd(manifestStore: ms)
      check(try timeline(resumed.store) == reference)
      print("PASS R2-08 D: corrupt segment rolls back and reprocesses identically")
    }

    // E: corrupt manifest is reported (not silently deleted); source
    // missing is explicit; abandon cleans everything.
    do {
      let root = freshRoot(); defer { try? FileManager.default.removeItem(at: root) }
      let ms = MediaJobManifestStore(root: root)
      let jobID = UUID()
      try ms.save(makeManifest(jobID: jobID, durationMS: durationMS))
      try Data("{\"version\":1,\"jobID\":".utf8).write(to: ms.manifestURL(jobID))
      let scan = ms.scanOnLaunch()
      check(scan.resumable.isEmpty && scan.corruptJobIDs == [jobID])
      check(FileManager.default.fileExists(atPath: ms.jobDirectory(jobID).path), "corrupt job dir must survive scan")
      do {
        _ = try ms.load(jobID)
        fatalError("corrupt manifest loaded")
      } catch let error as MediaJobManifestError {
        if case .corrupt = error {} else { fatalError("wrong error \(error)") }
      }
      // Source resolution: appCopy file absent -> explicit error.
      let goodID = UUID()
      let good = makeManifest(jobID: goodID, durationMS: durationMS)
      try ms.save(good)
      let resolver = MediaJobFileSourceResolver()
      do {
        _ = try resolver.resolve(good, store: ms)
        fatalError("missing source resolved")
      } catch let error as MediaJobManifestError {
        if case .sourceUnavailable = error {} else { fatalError("wrong error \(error)") }
      }
      // Present source resolves; size mismatch is rejected.
      let sourceURL = ms.jobDirectory(goodID).appendingPathComponent("source/clip.m4a")
      try FileManager.default.createDirectory(at: sourceURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(repeating: 7, count: 1234).write(to: sourceURL)
      try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceReferenceDate: 900)],
                                            ofItemAtPath: sourceURL.path)
      let resolved = try resolver.resolve(good, store: ms)
      check(resolved.url == sourceURL)
      var wrongSize = good; wrongSize.source.fileSize = 999
      do {
        _ = try resolver.resolve(wrongSize, store: ms)
        fatalError("size-mismatched source resolved")
      } catch let error as MediaJobManifestError {
        if case .sourceUnavailable = error {} else { fatalError("wrong error \(error)") }
      }
      try ms.deleteJob(goodID)
      check(!FileManager.default.fileExists(atPath: ms.jobDirectory(goodID).path))
      print("PASS R2-08 E: corrupt manifest reported; source checks explicit; abandon cleans")
    }

    // F: completion removes the manifest; launch GC removes the orphan
    // job directory and terminal-state jobs.
    do {
      let root = freshRoot(); defer { try? FileManager.default.removeItem(at: root) }
      let ms = MediaJobManifestStore(root: root)
      let doneID = UUID(), cancelledID = UUID()
      try ms.save(makeManifest(jobID: doneID, durationMS: durationMS))
      var cancelled = makeManifest(jobID: cancelledID, durationMS: durationMS)
      cancelled.state = "cancelled"
      try ms.save(cancelled)
      try ms.deleteManifest(doneID)
      check(!FileManager.default.fileExists(atPath: ms.manifestURL(doneID).path))
      check(FileManager.default.fileExists(atPath: ms.jobDirectory(doneID).path), "segments survive until GC/reset")
      let scan = ms.scanOnLaunch()
      check(scan.resumable.isEmpty && scan.corruptJobIDs.isEmpty)
      check(!FileManager.default.fileExists(atPath: ms.jobDirectory(doneID).path), "orphan GC")
      check(!FileManager.default.fileExists(atPath: ms.jobDirectory(cancelledID).path), "cancelled GC")
      print("PASS R2-08 F: completion cleanup and launch GC")
    }

    // G: plan hash detects tampering; bookmark sources resolve through
    // the injected resolver boundary.
    do {
      var plan = MediaJobPlanSnapshot(
        fromID: "it-IT", toID: "zh-CN", engineKind: "cloud", providerID: UUID(),
        providerName: "P", model: "m", onDevice: false, custom: "", mode: "accuracy",
        scene: "general", glossary: "")
      check(plan.hasValidHash)
      plan.model = "tampered"
      check(!plan.hasValidHash)
      struct FakeBookmarkResolver: MediaJobSourceResolving {
        func resolve(_ manifest: MediaJobManifest, store: MediaJobManifestStore) throws -> MediaJobResolvedSource {
          guard manifest.source.kind == "bookmark" else { throw MediaJobManifestError.sourceUnavailable("kind") }
          return MediaJobResolvedSource(url: URL(fileURLWithPath: "/tmp/fake-\(manifest.source.fileName)"),
                                        refreshedBookmark: nil)
        }
      }
      let root = freshRoot(); defer { try? FileManager.default.removeItem(at: root) }
      let ms = MediaJobManifestStore(root: root)
      var bookmarkManifest = makeManifest(jobID: UUID(), durationMS: durationMS)
      bookmarkManifest.source.kind = "bookmark"
      bookmarkManifest.source.relativePath = nil
      bookmarkManifest.source.bookmarkFileName = "source.bookmark"
      let resolved = try FakeBookmarkResolver().resolve(bookmarkManifest, store: ms)
      check(resolved.url.lastPathComponent == "fake-clip.m4a")
      print("PASS R2-08 G: plan hash integrity; bookmark resolver boundary")
    }
  }
}
