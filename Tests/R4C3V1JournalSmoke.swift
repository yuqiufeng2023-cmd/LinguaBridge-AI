import Foundation

// R4 R3-03 P2-2 (cluster C): legacy v1 journal compatibility boundary.
// A v1 journal carries no transaction id and no per-entry checksum, so
// when a staged temp is missing, a merely decodable final cannot prove
// it belongs to that old transaction (the rename may never have landed
// and the final may be pre-transaction content). Such an
// indistinguishable legacy missing-staging scene must quarantine:
// recovery-required with the journal, temps and finals retained and a
// visible legacy-specific error — never silently adopted (which would
// delete the journal and unlock a possibly half-committed timeline)
// and never silently deleted. A complete v1 scene (every temp present
// and decodable) still replays and unlocks, and v2 behavior is
// unchanged. Faults are injected through real file I/O on the
// production MediaCueStore.

final class CheckRunner {
  var failures = 0
  var checks = 0
  func check(_ condition: Bool, _ name: String) {
    checks += 1
    if condition {
      print("ok - \(name)")
    } else {
      failures += 1
      print("FAIL - \(name)")
    }
  }
}

@main struct R4C3V1JournalSmoke {
  static func main() throws {
    let t = CheckRunner()
    func check(_ c: Bool, _ n: String) { t.check(c, n) }
    let fm = FileManager.default
    let segments = MediaSubtitle.segmentRanges(durationMS: 3000, segmentMS: 1000)

    func cue(_ start: Int, _ end: Int, _ text: String) -> MediaSubtitleCue {
      MediaSubtitleCue(startMS: start, endMS: end, original: text, translated: "译\(text)")
    }
    func segmentURL(_ dir: URL, _ index: Int) -> URL {
      dir.appendingPathComponent(String(format: "segment-%05d.json", index), isDirectory: false)
    }
    func tempURL(_ dir: URL, _ index: Int, _ token: String) -> URL {
      dir.appendingPathComponent(String(format: "segment-%05d.json.tmp-%@", index, token), isDirectory: false)
    }
    // Seed a healthy 3-segment store: seg0=[C0], seg1=[C1], seg2=[].
    func seededDir() throws -> (dir: URL, c0: MediaSubtitleCue, c1: MediaSubtitleCue, moved: MediaSubtitleCue) {
      let dir = fm.temporaryDirectory
        .appendingPathComponent("r4c3v1-" + UUID().uuidString, isDirectory: true)
      let store = try MediaCueStore(directory: dir, segmentRanges: segments)
      let c0 = cue(100, 300, "C0"), c1 = cue(1100, 1300, "C1")
      try store.append(cues: [c0]); try store.append(cues: [c1]); try store.append(cues: [])
      var moved = c1; moved.startMS = 500; moved.endMS = 700
      return (dir, c0, c1, moved)
    }
    // A v1 journal: entries only — no version, no transactionID, no
    // checksum/cueCount. `includeSourceTemp` stages the source temp;
    // omitting it creates the indistinguishable missing-staging scene.
    func stageV1(_ dir: URL, _ c0: MediaSubtitleCue, _ moved: MediaSubtitleCue,
                 includeSourceTemp: Bool) throws {
      let targetTemp = tempURL(dir, 0, "legacy")
      try JSONEncoder().encode([c0, moved]).write(to: targetTemp)
      var entries = ["{\"index\":0,\"tempName\":\"\(targetTemp.lastPathComponent)\"}"]
      if includeSourceTemp {
        let sourceTemp = tempURL(dir, 1, "legacy")
        try JSONEncoder().encode([MediaSubtitleCue]()).write(to: sourceTemp)
        entries.append("{\"index\":1,\"tempName\":\"\(sourceTemp.lastPathComponent)\"}")
      } else {
        entries.append("{\"index\":1,\"tempName\":\"segment-00001.json.tmp-legacy\"}")
      }
      let journal = "{\"entries\":[\(entries.joined(separator: ","))]}"
      try Data(journal.utf8).write(to: MediaCueStore.journalURL(directory: dir))
    }

    // --- A. v1 + missing temp + decodable final: quarantine at open ---
    do {
      let seed = try seededDir()
      defer { try? fm.removeItem(at: seed.dir) }
      let finalsBefore = try (0..<3).map { try Data(contentsOf: segmentURL(seed.dir, $0)) }
      try stageV1(seed.dir, seed.c0, seed.moved, includeSourceTemp: false)
      let journal = MediaCueStore.journalURL(directory: seed.dir)
      let journalBytes = try Data(contentsOf: journal)
      var openError: Error?
      do { _ = try MediaCueStore(directory: seed.dir, segmentRanges: segments) }
      catch { openError = error }
      check(openError != nil, "R4C3V1 A: v1 missing-temp open does not silently unlock")
      let message = openError?.localizedDescription ?? ""
      check(message.contains("旧版") && message.contains("无法确认"),
        "R4C3V1 A: error visibly names the unverifiable legacy scene (got: \(message))")
      check(try Data(contentsOf: journal) == journalBytes,
        "R4C3V1 A: journal retained byte-for-byte")
      check(try (0..<3).map { try Data(contentsOf: segmentURL(seed.dir, $0)) } == finalsBefore,
        "R4C3V1 A: finals untouched (decodable final not adopted, staged temp not renamed)")
      check(fm.fileExists(atPath: tempURL(seed.dir, 0, "legacy").path),
        "R4C3V1 A: surviving staged temp retained")
    } catch {
      check(false, "R4C3V1 A scenario threw unexpectedly: \(error)")
    }

    // --- B. v1 + missing temp at runtime: live store locks ------------
    do {
      let seed = try seededDir()
      defer { try? fm.removeItem(at: seed.dir) }
      let store = try MediaCueStore(directory: seed.dir, segmentRanges: segments)
      check(!store.isRecoveryRequired, "R4C3V1 B: healthy store starts unlocked")
      let finalsBefore = try (0..<3).map { try Data(contentsOf: segmentURL(seed.dir, $0)) }
      try stageV1(seed.dir, seed.c0, seed.moved, includeSourceTemp: false)
      let journal = MediaCueStore.journalURL(directory: seed.dir)
      let journalBytes = try Data(contentsOf: journal)
      var readThrew = false
      do { _ = try store.loadSegment(0) } catch { readThrew = true }
      check(readThrew, "R4C3V1 B: read path refuses the unverifiable legacy scene")
      check(store.isRecoveryRequired, "R4C3V1 B: store is recovery-required (locked)")
      check(store.recoveryFailureDescription.contains("旧版")
          && store.recoveryFailureDescription.contains("无法确认"),
        "R4C3V1 B: recovery failure description is visible and legacy-specific")
      var retryThrew = false
      do { try store.attemptRecovery() } catch { retryThrew = true }
      check(retryThrew && store.isRecoveryRequired, "R4C3V1 B: recovery retry stays locked while temp is missing")
      check(try Data(contentsOf: journal) == journalBytes, "R4C3V1 B: journal retained while locked")
      check(try (0..<3).map { try Data(contentsOf: segmentURL(seed.dir, $0)) } == finalsBefore,
        "R4C3V1 B: finals retained while locked")
      // Supplying the missing temp makes the scene verifiable again:
      // the now-complete v1 transaction replays and unlocks.
      try JSONEncoder().encode([MediaSubtitleCue]()).write(to: tempURL(seed.dir, 1, "legacy"))
      try store.attemptRecovery()
      check(!store.isRecoveryRequired, "R4C3V1 B: completed v1 staging recovers and unlocks")
      check(try store.loadSegment(0).map(\.id) == [seed.c0.id, seed.c1.id]
          && store.loadSegment(1).isEmpty && store.count == 2,
        "R4C3V1 B: completed v1 transaction commits exactly once")
    } catch {
      check(false, "R4C3V1 B scenario threw unexpectedly: \(error)")
    }

    // --- C. v1 complete at open: normal recovery ----------------------
    do {
      let seed = try seededDir()
      defer { try? fm.removeItem(at: seed.dir) }
      try stageV1(seed.dir, seed.c0, seed.moved, includeSourceTemp: true)
      let store = try MediaCueStore(directory: seed.dir, segmentRanges: segments)
      check(!store.isRecoveryRequired, "R4C3V1 C: complete v1 journal recovers unlocked")
      check(!fm.fileExists(atPath: MediaCueStore.journalURL(directory: seed.dir).path),
        "R4C3V1 C: journal removed after complete v1 recovery")
      check(try store.loadSegment(0).map(\.id) == [seed.c0.id, seed.c1.id]
          && store.loadSegment(1).isEmpty && store.count == 2,
        "R4C3V1 C: complete v1 transaction commits exactly once")
    } catch {
      check(false, "R4C3V1 C scenario threw unexpectedly: \(error)")
    }

    // --- D. v1 + missing temp + missing final: still fails closed -----
    do {
      let seed = try seededDir()
      defer { try? fm.removeItem(at: seed.dir) }
      try stageV1(seed.dir, seed.c0, seed.moved, includeSourceTemp: false)
      try fm.removeItem(at: segmentURL(seed.dir, 1))
      var threw = false
      do { _ = try MediaCueStore(directory: seed.dir, segmentRanges: segments) } catch { threw = true }
      check(threw, "R4C3V1 D: v1 missing temp and final fails closed")
      check(fm.fileExists(atPath: MediaCueStore.journalURL(directory: seed.dir).path),
        "R4C3V1 D: journal retained")
    } catch {
      check(false, "R4C3V1 D scenario threw unexpectedly: \(error)")
    }

    // --- E. v2 unchanged: crash after first rename still recovers -----
    do {
      let seed = try seededDir()
      defer { try? fm.removeItem(at: seed.dir) }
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
      // First rename already landed: source temp gone, final checksum
      // proves the transaction content — v2 may adopt it.
      check(rename(sourceTemp.path, segmentURL(seed.dir, 1).path) == 0, "R4C3V1 E: manual first rename")
      let store = try MediaCueStore(directory: seed.dir, segmentRanges: segments)
      check(!store.isRecoveryRequired && store.count == 2,
        "R4C3V1 E: v2 missing-temp with checksum-proven final still recovers")
      check(try store.loadSegment(0).map(\.id) == [seed.c0.id, seed.c1.id]
          && store.loadSegment(1).isEmpty,
        "R4C3V1 E: v2 committed state correct, no duplication")
    } catch {
      check(false, "R4C3V1 E scenario threw unexpectedly: \(error)")
    }

    if t.failures > 0 {
      print("R4C3V1JournalSmoke: \(t.failures) failure(s) / \(t.checks) checks")
      exit(1)
    }
    print("R4C3V1JournalSmoke: all \(t.checks) checks passed")
  }
}
