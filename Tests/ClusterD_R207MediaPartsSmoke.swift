import Foundation

// Cluster D R2-07: re-saving a media job atomically replaces the whole
// part group. Shrinking parts must not leave stale entries, growing must
// not duplicate, stars migrate (same part index, else cue match, else
// group fallback), and a capacity rejection commits nothing.
@main struct ClusterD_R207MediaPartsSmoke {
  static func check(_ ok: Bool, _ label: String = "") { precondition(ok, label) }
  static func makeCues(count: Int, textBytes: Int = 8) -> [HistoryCue] {
    (0..<count).map { i in
      let text = "C\(i)-" + String(repeating: "x", count: max(0, textBytes - 4))
      return HistoryCue(startMS: i * 1000, endMS: i * 1000 + 500, original: text, translated: "译\(text)")
    }
  }
  static func makeParts(baseID: UUID, cues: [HistoryCue]) throws -> [Entry] {
    var accumulator = HistoryTools.MediaHistoryAccumulator(
      baseID: baseID, from: "意大利语", to: "中文", model: "Model", isVideo: false, skippedCount: 0)
    try accumulator.add(cues: cues)
    return try accumulator.finish()
  }
  static func group(_ entries: [Entry], _ baseID: UUID) -> [Entry] {
    entries.filter { $0.mediaGroupID == baseID }
  }
  static func main() throws {
    let baseID = UUID()
    let cues9001 = makeCues(count: 9001)
    let cues8000 = Array(cues9001.prefix(8000))
    let three = try makeParts(baseID: baseID, cues: cues9001)
    let two = try makeParts(baseID: baseID, cues: cues8000)
    check(three.count == 3 && two.count == 2, "fixture part counts")

    // A: metadata is stamped on every part and survives Codable.
    check(three.allSatisfy { $0.mediaGroupID == baseID })
    check(three.map(\.mediaPartIndex) == [0, 1, 2])
    check(three[0].id == baseID)
    let roundTripped = try JSONDecoder().decode([Entry].self, from: JSONEncoder().encode(three))
    check(roundTripped == three, "metadata round-trip")
    // Legacy JSON without the new fields decodes with nil metadata.
    let legacyJSON = #"[{"id":"\#(baseID.uuidString)","date":0,"original":"a","translated":"b","from":"it","to":"zh","model":"m","kind":"audio"}]"#
    let legacyDecoded = try JSONDecoder().decode([Entry].self, from: Data(legacyJSON.utf8))
    check(legacyDecoded.count == 1 && legacyDecoded[0].mediaGroupID == nil && legacyDecoded[0].mediaPartIndex == nil)
    print("PASS R2-07 A: part metadata stamped, Codable round-trip, legacy decode")

    // B: 3 -> 2 parts removes the stale part; its star migrates to the
    // group (its cues are gone, so the fallback stars part 0).
    var existingB = three
    existingB[2].starred = true
    let savedDate = Date(timeIntervalSinceReferenceDate: 42)
    existingB[0].date = savedDate
    let shrunk = try HistoryTools.replacingOrMergingMediaEntries(two, into: existingB)
    let shrunkGroup = group(shrunk, baseID)
    check(shrunkGroup.count == 2, "stale part survived shrink: \(shrunkGroup.count)")
    check(!shrunk.contains { $0.id == three[2].id }, "stale part id still present")
    check(shrunkGroup.filter { $0.starred == true }.map(\.mediaPartIndex) == [0],
          "star from removed part must migrate to part 0")
    check(shrunkGroup.first { $0.mediaPartIndex == 0 }?.date == savedDate, "part date preserved")
    check(shrunkGroup.flatMap { $0.cues ?? [] }.map(\.startMS) == cues8000.map(\.startMS))
    print("PASS R2-07 B: 3->2 shrink removes stale part, star migrates")

    // C: 2 -> 3 grow adds exactly one part; index star stays put.
    var existingC = two
    existingC[0].starred = true
    let grown = try HistoryTools.replacingOrMergingMediaEntries(three, into: existingC)
    let grownGroup = group(grown, baseID)
    check(grownGroup.count == 3 && Set(grownGroup.map(\.id)).count == 3)
    check(grownGroup.filter { $0.starred == true }.map(\.mediaPartIndex) == [0])
    // Re-saving the identical set is a no-op for membership.
    let again = try HistoryTools.replacingOrMergingMediaEntries(three, into: grown)
    check(group(again, baseID).count == 3 && again.count == grown.count)
    print("PASS R2-07 C: 2->3 grow and idempotent re-save")

    // D: cue-match migration beats the group fallback. Byte packing:
    // 200 cues x ~30 KB -> 4 parts; re-packed at ~15 KB -> 2 parts.
    // The starred last part's cues land in new part 1.
    let byteBase = UUID()
    let heavy = makeCues(count: 200, textBytes: 10_000) // ~30 KB UTF-8 each side
    let heavyParts = try makeParts(baseID: byteBase, cues: heavy)
    check(heavyParts.count >= 3, "byte fixture parts: \(heavyParts.count)")
    var existingD = heavyParts
    existingD[existingD.count - 1].starred = true
    let starredCues = Set((existingD.last?.cues ?? []).map(\.startMS))
    // Index migration: prepend one huge cue (every boundary shifts, cue
    // times move +1000 ms so no cue-match is possible); the star must
    // follow its part index.
    let huge = HistoryCue(startMS: 0, endMS: 1,
                          original: String(repeating: "h", count: 900_000),
                          translated: String(repeating: "译", count: 300_000))
    let shiftedCues = [huge] + heavy.map {
      HistoryCue(startMS: $0.startMS + 1000, endMS: $0.endMS + 1000, original: $0.original, translated: $0.translated)
    }
    let shifted = try makeParts(baseID: byteBase, cues: shiftedCues)
    let shiftedResult = try HistoryTools.replacingOrMergingMediaEntries(shifted, into: existingD)
    let shiftedGroup = group(shiftedResult, byteBase)
    check(shiftedGroup.count == shifted.count)
    check(shiftedGroup.filter { $0.starred == true }.map(\.mediaPartIndex) == [existingD.count - 1],
          "index star migration on re-pack")
    // Cue-match migration: keep only cues 90..<200 with identical
    // times+texts. The starred tail cues land in new part 1 while their
    // old index (last) no longer exists — cue match must star part 1,
    // not the group fallback part 0.
    let tailOnly = Array(heavy[90..<200])
    let tailParts = try makeParts(baseID: byteBase, cues: tailOnly)
    check(tailParts.count == 2, "tail fixture parts: \(tailParts.count)")
    check(starredCues.isSubset(of: Set(tailOnly.map(\.startMS))))
    check(Set((tailParts[1].cues ?? []).map(\.startMS)).isSuperset(of: starredCues))
    let tailResult = try HistoryTools.replacingOrMergingMediaEntries(tailParts, into: existingD)
    let tailGroup = group(tailResult, byteBase)
    check(tailGroup.count == 2)
    check(tailGroup.filter { $0.starred == true }.map(\.mediaPartIndex) == [1],
          "cue-match star migration")
    print("PASS R2-07 D: star migration by index and by cue match")

    // E: legacy stored parts (metadata stripped, derived ids) are
    // recognized as one group and replaced wholesale.
    var legacyExisting = three
    for i in legacyExisting.indices { legacyExisting[i].mediaGroupID = nil; legacyExisting[i].mediaPartIndex = nil }
    legacyExisting[1].starred = true
    let legacyResult = try HistoryTools.replacingOrMergingMediaEntries(two, into: legacyExisting)
    check(!legacyResult.contains { $0.id == three[2].id }, "legacy stale part survived")
    let legacyGroup = group(legacyResult, baseID)
    check(legacyGroup.count == 2)
    check(legacyGroup.filter { $0.starred == true }.map(\.mediaPartIndex) == [1],
          "legacy star must migrate by part index")
    print("PASS R2-07 E: legacy group recognized via derived ids")

    // F: capacity rejection commits nothing; same-size replace in a
    // full history still succeeds because removal frees the room.
    let filler = (0..<4998).map { _ in
      Entry(original: "a", translated: "b", from: "it", to: "zh", model: "m", starred: true)
    }
    let full = two + filler
    check(full.count == 5000)
    do {
      _ = try HistoryTools.replacingOrMergingMediaEntries(three, into: full)
      fatalError("over-capacity group grow accepted")
    } catch is HistoryValidationError { }
    let sameSize = try HistoryTools.replacingOrMergingMediaEntries(two, into: full)
    check(sameSize.count == 5000 && group(sameSize, baseID).count == 2)
    print("PASS R2-07 F: capacity rejection is atomic; same-size replace fits")

    // G: non-group media entries keep legacy behavior (merge new,
    // same-id replace preserves star/date).
    let single = HistoryTools.mediaEntry(
      id: UUID(), original: "live", translated: "实时", from: "意大利语", to: "中文",
      model: "Model", isVideo: false, cues: [HistoryCue(startMS: 0, endMS: 500, original: "a", translated: "b")])
    check(single.mediaGroupID == nil && single.mediaPartIndex == nil)
    let mergedSingle = try HistoryTools.replacingOrMergingMediaEntries([single], into: [])
    check(mergedSingle.count == 1)
    var starredSingle = single; starredSingle.starred = true; starredSingle.date = savedDate
    var editedSingle = single
    editedSingle = HistoryTools.mediaEntry(
      id: single.id, original: "edited", translated: "改", from: "意大利语", to: "中文",
      model: "Model", isVideo: false, cues: single.cues ?? [])
    let replacedSingle = try HistoryTools.replacingOrMergingMediaEntries([editedSingle], into: [starredSingle])
    check(replacedSingle.count == 1 && replacedSingle[0].original == "edited"
          && replacedSingle[0].starred == true && replacedSingle[0].date == savedDate)
    print("PASS R2-07 G: non-group entries keep legacy replace/merge behavior")
  }
}
