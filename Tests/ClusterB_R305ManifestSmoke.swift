import Foundation

// Cluster B R3-05: a persisted media-job manifest is untrusted input on
// relaunch. Loading must validate the whole recovery state (envelope,
// duration bounds, job/history identity, cursor/pending/flushed/segment
// consistency, window cue structure, legal state/mode/scene values,
// source-path confinement, plan parameters), restore must reconcile the
// durable segment prefix against real segment timelines, and cleanup
// failures must surface instead of being swallowed.
@main struct ClusterB_R305ManifestSmoke {
  static func check(_ ok: Bool, _ label: String = "") { precondition(ok, label) }
  static func cue(_ start: Int, _ end: Int, original: String = "Ciao", translated: String = "你好") -> MediaSubtitleCue {
    MediaSubtitleCue(id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", start))!,
                     startMS: start, endMS: end, original: original, translated: translated)
  }
  // Structurally valid baseline: 3600 ms in three 1200 ms segments,
  // segment 0 committed, cursor 1200 with chunk [1200,1600) pending.
  static func makeManifest(jobID: UUID) -> MediaJobManifest {
    let plan = MediaJobPlanSnapshot(
      fromID: "it-IT", toID: "zh-CN", engineKind: "apple", providerID: nil, providerName: nil,
      model: nil, onDevice: true, custom: "", mode: "balanced", scene: "general", glossary: "")
    return MediaJobManifest(
      version: 1, jobID: jobID, state: "interrupted",
      createdAt: Date(timeIntervalSinceReferenceDate: 1000), updatedAt: Date(timeIntervalSinceReferenceDate: 1000),
      source: MediaJobSourceRecord(kind: "appCopy", fileName: "clip.m4a",
                                   relativePath: "source/clip.m4a", bookmarkFileName: nil,
                                   fileSize: 1234, modified: Date(timeIntervalSinceReferenceDate: 900),
                                   durationMS: 3600),
      plan: plan, durationMS: 3600,
      segments: [
        MediaJobSegmentRecord(index: 0, status: "committed", attempts: 0, cueCount: 1, checksum: "abc123"),
        MediaJobSegmentRecord(index: 1, status: "pending", attempts: 0, cueCount: 0, checksum: ""),
        MediaJobSegmentRecord(index: 2, status: "pending", attempts: 0, cueCount: 0, checksum: ""),
      ],
      cursorMS: 1200, pendingEnd: 1600, flushedSegments: 1,
      windowCues: [cue(1200, 1500)], pendingReview: [],
      skipped: [], reviewedChanges: 0, reviewFailures: 0, historyID: jobID, hasVideo: false)
  }
  static func freshStore() -> (MediaJobManifestStore, URL) {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("clusterb-r305-" + UUID().uuidString, isDirectory: true)
    return (MediaJobManifestStore(root: root), root)
  }
  static func expectCorrupt(_ label: String, _ mutate: (inout MediaJobManifest) -> Void) {
    let (store, root) = freshStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let jobID = UUID()
    var manifest = makeManifest(jobID: jobID)
    mutate(&manifest)
    try! store.save(manifest)
    do {
      _ = try store.load(jobID)
      fatalError("R3-05 \(label): invalid manifest loaded")
    } catch let error as MediaJobManifestError {
      if case .corrupt = error {} else { fatalError("R3-05 \(label): wrong error \(error)") }
    } catch { fatalError("R3-05 \(label): wrong error type \(error)") }
    print("PASS R3-05 load rejects \(label)")
  }
  static func main() throws {
    let ranges = MediaSubtitle.segmentRanges(durationMS: 3600, segmentMS: 1200)

    // Sanity: the valid baseline loads.
    do {
      let (store, root) = freshStore(); defer { try? FileManager.default.removeItem(at: root) }
      let jobID = UUID()
      try store.save(makeManifest(jobID: jobID))
      let loaded = try store.load(jobID)
      check(loaded.cursorMS == 1200 && loaded.flushedSegments == 1)
      print("PASS R3-05 valid baseline loads")
    }

    // Envelope / identity / bounds.
    expectCorrupt("cursor at duration with nothing flushed") { $0.cursorMS = 3600; $0.flushedSegments = 0; $0.pendingEnd = nil; $0.windowCues = []; $0.segments[0] = MediaJobSegmentRecord(index: 0, status: "pending", attempts: 0, cueCount: 0, checksum: "") }
    expectCorrupt("cursor beyond duration") { $0.cursorMS = 3601 }
    expectCorrupt("negative cursor") { $0.cursorMS = -1 }
    expectCorrupt("duration beyond sanity bound") { $0.durationMS = MediaSubtitle.maximumDurationMS + 1; $0.source.durationMS = $0.durationMS }
    expectCorrupt("zero duration") { $0.durationMS = 0; $0.source.durationMS = 0 }
    expectCorrupt("historyID differs from jobID") { $0.historyID = UUID() }
    expectCorrupt("unknown state") { $0.state = "bogus" }
    expectCorrupt("source duration mismatch") { $0.source.durationMS = 3500 }
    expectCorrupt("source size zero") { $0.source.fileSize = 0 }
    expectCorrupt("unknown source kind") { $0.source.kind = "ftp" }
    expectCorrupt("source path escapes job directory") { $0.source.relativePath = "../escape.m4a" }
    expectCorrupt("source path nested escape") { $0.source.relativePath = "source/../../escape.m4a" }
    expectCorrupt("source path absolute") { $0.source.relativePath = "/etc/passwd" }
    expectCorrupt("source path not the recorded file") { $0.source.relativePath = "source/other.m4a" }
    expectCorrupt("bookmark name escapes") { $0.source.kind = "bookmark"; $0.source.relativePath = nil; $0.source.bookmarkFileName = "../secret" }

    // Segment records / flushed prefix.
    expectCorrupt("flushed beyond segment count") { $0.flushedSegments = 4 }
    expectCorrupt("segment index gap") { $0.segments[1].index = 7 }
    expectCorrupt("segment records out of order") { $0.segments.swapAt(1, 2) }
    expectCorrupt("flushed prefix not committed") { $0.segments[0] = MediaJobSegmentRecord(index: 0, status: "pending", attempts: 0, cueCount: 0, checksum: "") }
    expectCorrupt("committed segment without checksum") { $0.segments[0].checksum = "" }
    expectCorrupt("pending segment claiming cues") { $0.segments[1].cueCount = 3 }
    expectCorrupt("unknown segment status") { $0.segments[1].status = "done" }
    expectCorrupt("segment cue count beyond budget") { $0.segments[0].cueCount = MediaSubtitle.maximumCues + 1 }
    expectCorrupt("negative attempts") { $0.segments[1].attempts = -1 }
    expectCorrupt("all flushed but cursor short of duration") {
      $0.flushedSegments = 3; $0.pendingEnd = nil; $0.windowCues = []
      $0.segments[1] = MediaJobSegmentRecord(index: 1, status: "committed", attempts: 0, cueCount: 0, checksum: "def456")
      $0.segments[2] = MediaJobSegmentRecord(index: 2, status: "committed", attempts: 0, cueCount: 0, checksum: "789abc")
    }
    expectCorrupt("empty segment list") { $0.segments = []; $0.flushedSegments = 0; $0.cursorMS = 0; $0.pendingEnd = nil; $0.windowCues = [] }

    // Cursor / pending / window / skipped consistency.
    expectCorrupt("pendingEnd not after cursor") { $0.pendingEnd = 1200 }
    expectCorrupt("pendingEnd beyond duration") { $0.pendingEnd = 3601 }
    expectCorrupt("window cue with inverted times") { $0.windowCues = [cue(1500, 1400)] }
    expectCorrupt("window cue starting at pendingEnd") { $0.windowCues = [cue(1600, 1900)] }
    expectCorrupt("window cue ending past pendingEnd") { $0.windowCues = [cue(1200, 1700)] }
    expectCorrupt("window cue empty original") { $0.windowCues = [cue(1200, 1500, original: "  ")] }
    expectCorrupt("window cue overlapping") { $0.windowCues = [cue(1200, 1500), cue(1400, 1550)] }
    expectCorrupt("window cue duplicate id") { var c = cue(1200, 1500); $0.windowCues = [c, { c.startMS = 1500; c.endMS = 1590; return c }()] }
    expectCorrupt("window cues with zero cursor and no pending") { $0.cursorMS = 0; $0.pendingEnd = nil; $0.flushedSegments = 0; $0.segments[0] = MediaJobSegmentRecord(index: 0, status: "pending", attempts: 0, cueCount: 0, checksum: "") }
    expectCorrupt("skipped at cursor") { $0.skipped = [1200] }
    expectCorrupt("skipped beyond duration") { $0.skipped = [4000] }
    expectCorrupt("skipped unsorted") { $0.skipped = [800, 400] }
    expectCorrupt("skipped duplicated") { $0.skipped = [400, 400] }
    expectCorrupt("review without pending chunk") { $0.pendingEnd = nil; $0.windowCues = [cue(1200, 1500)]; $0.pendingReview = [MediaJobReviewCandidate(cue: cue(1200, 1500), confidence: 0.5)] }
    expectCorrupt("review cue outside window") { $0.pendingReview = [MediaJobReviewCandidate(cue: cue(200, 500), confidence: 0.5)] }
    expectCorrupt("review confidence out of range") { $0.pendingReview = [MediaJobReviewCandidate(cue: cue(1200, 1500), confidence: 1.5)] }
    expectCorrupt("negative review counters") { $0.reviewedChanges = -1 }

    // Plan parameters (rebuilt through the initializer so the plan hash
    // is valid; rejection must come from parameter validation).
    expectCorrupt("unknown recognition mode") {
      $0.plan = MediaJobPlanSnapshot(fromID: "it-IT", toID: "zh-CN", engineKind: "apple", providerID: nil,
        providerName: nil, model: nil, onDevice: true, custom: "", mode: "turbo", scene: "general", glossary: "")
    }
    expectCorrupt("unknown scene") {
      $0.plan = MediaJobPlanSnapshot(fromID: "it-IT", toID: "zh-CN", engineKind: "apple", providerID: nil,
        providerName: nil, model: nil, onDevice: true, custom: "", mode: "balanced", scene: "space", glossary: "")
    }
    expectCorrupt("unknown engine kind") {
      $0.plan = MediaJobPlanSnapshot(fromID: "it-IT", toID: "zh-CN", engineKind: "quantum", providerID: nil,
        providerName: nil, model: nil, onDevice: true, custom: "", mode: "balanced", scene: "general", glossary: "")
    }
    expectCorrupt("same source and target language") {
      $0.plan = MediaJobPlanSnapshot(fromID: "it-IT", toID: "it-IT", engineKind: "apple", providerID: nil,
        providerName: nil, model: nil, onDevice: true, custom: "", mode: "balanced", scene: "general", glossary: "")
    }
    expectCorrupt("apple plan allowing network speech") {
      $0.plan = MediaJobPlanSnapshot(fromID: "it-IT", toID: "zh-CN", engineKind: "apple", providerID: nil,
        providerName: nil, model: nil, onDevice: false, custom: "", mode: "balanced", scene: "general", glossary: "")
    }
    expectCorrupt("cloud plan without provider") {
      $0.plan = MediaJobPlanSnapshot(fromID: "it-IT", toID: "zh-CN", engineKind: "cloud", providerID: nil,
        providerName: "P", model: "m", onDevice: false, custom: "", mode: "balanced", scene: "general", glossary: "")
    }
    expectCorrupt("cloud plan without model") {
      $0.plan = MediaJobPlanSnapshot(fromID: "it-IT", toID: "zh-CN", engineKind: "cloud", providerID: UUID(),
        providerName: "P", model: "", onDevice: false, custom: "", mode: "balanced", scene: "general", glossary: "")
    }
    expectCorrupt("oversized custom prompt") {
      $0.plan = MediaJobPlanSnapshot(fromID: "it-IT", toID: "zh-CN", engineKind: "apple", providerID: nil,
        providerName: nil, model: nil, onDevice: true, custom: String(repeating: "x", count: 2001),
        mode: "balanced", scene: "general", glossary: "")
    }
    expectCorrupt("oversized glossary") {
      $0.plan = MediaJobPlanSnapshot(fromID: "it-IT", toID: "zh-CN", engineKind: "apple", providerID: nil,
        providerName: nil, model: nil, onDevice: true, custom: "", mode: "balanced", scene: "general",
        glossary: String(repeating: "x", count: 4001))
    }

    // Restore: segment-count mismatch against the plan ranges is corrupt.
    do {
      let (store, root) = freshStore(); defer { try? FileManager.default.removeItem(at: root) }
      let jobID = UUID()
      let manifest = makeManifest(jobID: jobID)
      try store.save(manifest)
      do {
        _ = try MediaJobRestore.restore(manifest: manifest, store: store,
                                        segmentRanges: MediaSubtitle.segmentRanges(durationMS: 3600, segmentMS: 1800))
        fatalError("R3-05 restore accepted mismatched segment count")
      } catch let error as MediaJobManifestError {
        if case .corrupt = error {} else { fatalError("R3-05 wrong restore error \(error)") }
      }
      print("PASS R3-05 restore rejects segment-count mismatch")
    }

    // Restore: a committed segment whose cues violate the timeline
    // (cue filed under the wrong segment) rolls back even when its
    // checksum matches the manifest record.
    do {
      let (store, root) = freshStore(); defer { try? FileManager.default.removeItem(at: root) }
      let jobID = UUID()
      var manifest = makeManifest(jobID: jobID)
      let segDir = store.segmentsDirectory(jobID)
      try FileManager.default.createDirectory(at: segDir, withIntermediateDirectories: true)
      let badCues = [cue(1500, 1800)] // belongs to segment 1, filed in segment 0
      let data = try JSONEncoder().encode(badCues)
      try data.write(to: segDir.appendingPathComponent("segment-00000.json"))
      manifest.segments[0] = MediaJobSegmentRecord(index: 0, status: "committed", attempts: 0,
                                                   cueCount: 1, checksum: MediaJobChecksum.fnv1a(data))
      try store.save(manifest)
      let restored = try MediaJobRestore.restore(manifest: manifest, store: store, segmentRanges: ranges)
      check(restored.flushedSegments == 0 && restored.cursorMS == 0,
            "timeline-invalid segment must roll back (flushed \(restored.flushedSegments), cursor \(restored.cursorMS))")
      check(restored.cueStore.segmentCount == 0)
      print("PASS R3-05 restore rolls back timeline-invalid segment")
    }

    // Restore: a committed segment with an untranslated cue rolls back.
    do {
      let (store, root) = freshStore(); defer { try? FileManager.default.removeItem(at: root) }
      let jobID = UUID()
      var manifest = makeManifest(jobID: jobID)
      let segDir = store.segmentsDirectory(jobID)
      try FileManager.default.createDirectory(at: segDir, withIntermediateDirectories: true)
      let data = try JSONEncoder().encode([cue(100, 400, translated: "")])
      try data.write(to: segDir.appendingPathComponent("segment-00000.json"))
      manifest.segments[0] = MediaJobSegmentRecord(index: 0, status: "committed", attempts: 0,
                                                   cueCount: 1, checksum: MediaJobChecksum.fnv1a(data))
      try store.save(manifest)
      let restored = try MediaJobRestore.restore(manifest: manifest, store: store, segmentRanges: ranges)
      check(restored.flushedSegments == 0 && restored.cursorMS == 0, "untranslated segment must roll back")
      print("PASS R3-05 restore rolls back untranslated segment")
    }

    // Restore: an extra segment file beyond the plan is corrupt, never
    // a cue store whose next append would land on the wrong index.
    do {
      let (store, root) = freshStore(); defer { try? FileManager.default.removeItem(at: root) }
      let jobID = UUID()
      var manifest = makeManifest(jobID: jobID)
      let segDir = store.segmentsDirectory(jobID)
      try FileManager.default.createDirectory(at: segDir, withIntermediateDirectories: true)
      let data = try JSONEncoder().encode([cue(100, 400)])
      try data.write(to: segDir.appendingPathComponent("segment-00000.json"))
      try JSONEncoder().encode([MediaSubtitleCue]()).write(to: segDir.appendingPathComponent("segment-00007.json"))
      manifest.segments[0] = MediaJobSegmentRecord(index: 0, status: "committed", attempts: 0,
                                                   cueCount: 1, checksum: MediaJobChecksum.fnv1a(data))
      try store.save(manifest)
      do {
        _ = try MediaJobRestore.restore(manifest: manifest, store: store, segmentRanges: ranges)
        fatalError("R3-05 restore accepted stray segment file")
      } catch let error as MediaJobManifestError {
        if case .corrupt = error {} else { fatalError("R3-05 wrong stray-file error \(error)") }
      }
      print("PASS R3-05 restore rejects stray segment file")
    }

    // Restore: removing a corrupt tail segment fails visibly when
    // removal fails (injected through the store's removal seam; the
    // test host runs as root, so permission bits cannot fail a
    // delete). The manifest and the corrupt file stay put for a
    // later retry, which then succeeds.
    do {
      let (store, root) = freshStore(); defer { try? FileManager.default.removeItem(at: root) }
      let jobID = UUID()
      var manifest = makeManifest(jobID: jobID)
      manifest.flushedSegments = 2; manifest.cursorMS = 2400; manifest.pendingEnd = nil; manifest.windowCues = []
      let segDir = store.segmentsDirectory(jobID)
      try FileManager.default.createDirectory(at: segDir, withIntermediateDirectories: true)
      let good = try JSONEncoder().encode([cue(100, 400)])
      try good.write(to: segDir.appendingPathComponent("segment-00000.json"))
      try Data("corrupt".utf8).write(to: segDir.appendingPathComponent("segment-00001.json"))
      manifest.segments[0] = MediaJobSegmentRecord(index: 0, status: "committed", attempts: 0,
                                                   cueCount: 1, checksum: MediaJobChecksum.fnv1a(good))
      manifest.segments[1] = MediaJobSegmentRecord(index: 1, status: "committed", attempts: 0,
                                                   cueCount: 1, checksum: "deadbeef")
      try store.save(manifest)
      let manifestBytes = try Data(contentsOf: store.manifestURL(jobID))
      let failingStore = MediaJobManifestStore(root: root) { _ in throw CocoaError(.fileWriteUnknown) }
      do {
        _ = try MediaJobRestore.restore(manifest: manifest, store: failingStore, segmentRanges: ranges)
        fatalError("R3-05 restore swallowed segment-removal failure")
      } catch let error as MediaJobManifestError {
        if case .corrupt = error { fatalError("R3-05 removal failure misreported as corrupt manifest") }
      } catch { fatalError("R3-05 removal failure not a manifest error: \(error)") }
      check(FileManager.default.fileExists(atPath: segDir.appendingPathComponent("segment-00001.json").path),
            "corrupt tail file must survive failed cleanup")
      check(try Data(contentsOf: store.manifestURL(jobID)) == manifestBytes,
            "manifest must be untouched by failed restore")
      let restored = try MediaJobRestore.restore(manifest: manifest, store: store, segmentRanges: ranges)
      check(restored.flushedSegments == 1 && restored.cursorMS == 1200 && restored.cueStore.segmentCount == 1,
            "retry with working removal rolls back cleanly")
      print("PASS R3-05 segment-removal failure is visible and retryable")
    }

    // Delete failures surface: a failing removal keeps the job
    // directory and the caller learns the delete did not happen.
    do {
      let (store, root) = freshStore(); defer { try? FileManager.default.removeItem(at: root) }
      let jobID = UUID()
      try store.save(makeManifest(jobID: jobID))
      let failingStore = MediaJobManifestStore(root: root) { _ in throw CocoaError(.fileWriteUnknown) }
      var reported = false
      do { try failingStore.deleteJob(jobID) } catch { reported = true }
      check(reported, "deleteJob must report failure")
      check(FileManager.default.fileExists(atPath: store.jobDirectory(jobID).path),
            "failed deleteJob keeps the job directory")
      try store.deleteJob(jobID)
      check(!FileManager.default.fileExists(atPath: store.jobDirectory(jobID).path), "retry deleteJob succeeds")
      print("PASS R3-05 deleteJob failure is visible and retryable")
    }
    do {
      let (store, root) = freshStore(); defer { try? FileManager.default.removeItem(at: root) }
      let jobID = UUID()
      try store.save(makeManifest(jobID: jobID))
      let failingStore = MediaJobManifestStore(root: root) { _ in throw CocoaError(.fileWriteUnknown) }
      var reported = false
      do { try failingStore.deleteManifest(jobID) } catch { reported = true }
      check(reported, "deleteManifest must report failure")
      check(FileManager.default.fileExists(atPath: store.manifestURL(jobID).path),
            "failed deleteManifest keeps the manifest")
      try store.deleteManifest(jobID)
      check(!FileManager.default.fileExists(atPath: store.manifestURL(jobID).path), "retry deleteManifest succeeds")
      print("PASS R3-05 deleteManifest failure is visible and retryable")
    }
  }
}
