import Foundation

// R3 §6 (cluster D6b): mediaGroupID/partIndex metadata is valid only
// for audio/video entries with a well-formed group identity (UUID-form
// groupID, partIndex in range, unique within its group, and — R4 P2-1 —
// an id deterministically derived from (groupID, partIndex)). Legit
// group fixtures below therefore use derived part ids; independent
// random ids appear only as forged/squatter entries. Imported or
// restored non-media entries carrying forged media metadata must never
// participate in whole-group replace/delete; illegal metadata is
// downgraded to a single entry instead of poisoning group operations.
// Compile with: swiftc -swift-version 5 LinguaBridge/API.swift \
//   LinguaBridge/MediaSubtitle.swift LinguaBridge/HistoryTools.swift \
//   Tests/R3D6BMediaMetadataSmoke.swift

final class CheckRunner {
  var failures = 0
  func check(_ condition: Bool, _ name: String) {
    if condition {
      print("ok - \(name)")
    } else {
      failures += 1
      print("FAIL - \(name)")
    }
  }
}

@main struct R3D6BMediaMetadataSmoke {
  static func main() {
    let t = CheckRunner()
    func check(_ c: Bool, _ n: String) { t.check(c, n) }

    let base = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
    let base2 = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!
    let base3 = UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC")!
    let forgedID = UUID(uuidString: "DDDDDDDD-DDDD-DDDD-DDDD-DDDDDDDDDDDD")!

    func entryJSON(
      id: UUID, kind: String, groupID: String?, partIndex: Int?,
      original: String = "ciao", date: Double = 700_000_000
    ) -> String {
      var fields = [
        "\"id\":\"\(id.uuidString)\"", "\"date\":\(date)",
        "\"original\":\"\(original)\"", "\"translated\":\"你好\"",
        "\"from\":\"it-IT\"", "\"to\":\"zh-CN\"", "\"model\":\"test\"",
        "\"kind\":\"\(kind)\"",
      ]
      if let groupID { fields.append("\"mediaGroupID\":\"\(groupID)\"") }
      if let partIndex { fields.append("\"mediaPartIndex\":\(partIndex)") }
      return "{" + fields.joined(separator: ",") + "}"
    }
    func decode(_ jsons: [String]) throws -> [Entry] {
      try JSONDecoder().decode([Entry].self, from: Data(("[" + jsons.joined(separator: ",") + "]").utf8))
    }
    // Mirror of MediaHistoryAccumulator.partID: part 0 keeps the base
    // id; part N flips byte 13 and stores N in bytes 14-15.
    func derivedID(_ base: UUID, _ index: Int) -> UUID {
      guard index > 0 else { return base }
      var bytes = base.uuid
      bytes.13 ^= 0xA5
      bytes.14 = UInt8(truncatingIfNeeded: index >> 8)
      bytes.15 = UInt8(truncatingIfNeeded: index)
      return UUID(uuid: bytes)
    }
    func mediaPart(_ id: UUID, _ group: UUID, _ index: Int, text: String) -> Entry {
      HistoryTools.mediaEntry(
        id: id, original: text, translated: "译\(text)", from: "it-IT", to: "zh-CN",
        model: "test", isVideo: false, cues: [], groupID: group, partIndex: index)
    }

    // --- Forged non-media entry must not join a media group ------------
    do {
      let part0 = derivedID(base, 0)
      let part1 = derivedID(base, 1)
      let existing = try decode([
        entryJSON(id: part0, kind: "audio", groupID: base.uuidString, partIndex: 0, original: "p0"),
        entryJSON(id: part1, kind: "audio", groupID: base.uuidString, partIndex: 1, original: "p1"),
        entryJSON(id: forgedID, kind: "text", groupID: base.uuidString, partIndex: 0, original: "forged"),
      ])
      let forged = existing.first { $0.id == forgedID }
      check(forged != nil && forged?.mediaGroupID == nil && forged?.mediaPartIndex == nil,
        "R3D6B decoded non-media entry loses forged media metadata")
      let newParts = [mediaPart(part0, base, 0, text: "new0")]
      let result = try HistoryTools.replacingOrMergingMediaEntries(newParts, into: existing)
      check(result.contains { $0.id == forgedID && $0.original == "forged" },
        "R3D6B whole-group replace does not remove the forged non-media entry")
      check(!result.contains { $0.id == part1 },
        "R3D6B whole-group replace still removes stale media parts")
      check(result.filter { $0.mediaGroupID == base }.count == 1,
        "R3D6B group holds exactly the new media parts after replace")
    } catch {
      check(false, "R3D6B forged-entry scenario threw: \(error)")
    }

    // --- Forged incoming entry must not trigger group replacement ------
    do {
      let part0 = derivedID(base, 0)
      let part1 = derivedID(base, 1)
      let existing = try decode([
        entryJSON(id: part0, kind: "video", groupID: base.uuidString, partIndex: 0, original: "p0"),
        entryJSON(id: part1, kind: "video", groupID: base.uuidString, partIndex: 1, original: "p1"),
      ])
      let incoming = try decode([
        entryJSON(id: forgedID, kind: "photo", groupID: base.uuidString, partIndex: 0, original: "incoming-forged"),
      ])
      let result = try HistoryTools.replacingOrMergingMediaEntries(incoming, into: existing)
      check(result.contains { $0.id == part0 } && result.contains { $0.id == part1 },
        "R3D6B forged incoming entry does not replace the existing media group")
      check(result.contains { $0.id == forgedID && $0.mediaGroupID == nil },
        "R3D6B forged incoming entry merges as a single entry")
    } catch {
      check(false, "R3D6B incoming-forged scenario threw: \(error)")
    }

    // --- Illegal partIndex downgrades to a single entry ----------------
    do {
      let negID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
      let bigID = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!
      let edgeID = derivedID(base2, 9_999)
      let decoded = try decode([
        entryJSON(id: negID, kind: "audio", groupID: base2.uuidString, partIndex: -1, original: "neg"),
        entryJSON(id: bigID, kind: "audio", groupID: base2.uuidString, partIndex: 10_000, original: "big"),
        entryJSON(id: edgeID, kind: "audio", groupID: base2.uuidString, partIndex: 9_999, original: "edge"),
      ])
      check(decoded.first { $0.id == negID }?.mediaGroupID == nil,
        "R3D6B negative partIndex downgrades to single entry")
      check(decoded.first { $0.id == bigID }?.mediaGroupID == nil,
        "R3D6B out-of-range partIndex downgrades to single entry")
      check(decoded.first { $0.id == edgeID }?.mediaPartIndex == 9_999,
        "R3D6B boundary partIndex 9999 stays valid")
      let replacement = [mediaPart(base2, base2, 0, text: "repl")]
      let result = try HistoryTools.replacingOrMergingMediaEntries(replacement, into: decoded)
      check(result.contains { $0.id == negID } && result.contains { $0.id == bigID },
        "R3D6B downgraded entries survive their forged group's replace")
    } catch {
      check(false, "R3D6B illegal-partIndex scenario threw: \(error)")
    }

    // --- Malformed groupID downgrades instead of failing the batch -----
    do {
      let badID = UUID(uuidString: "66666666-6666-6666-6666-666666666666")!
      let decoded = try decode([
        entryJSON(id: badID, kind: "audio", groupID: "not-a-uuid", partIndex: 0, original: "badgroup"),
      ])
      check(decoded.count == 1 && decoded[0].mediaGroupID == nil && decoded[0].mediaPartIndex == nil,
        "R3D6B malformed groupID downgrades to single entry, batch survives")
    } catch {
      check(false, "R3D6B malformed groupID must not fail decoding: \(error)")
    }

    // --- Duplicate partIndex within a group is downgraded --------------
    do {
      let p0 = derivedID(base3, 0)
      let d1 = derivedID(base3, 1)
      let d2 = UUID(uuidString: "99999999-9999-9999-9999-999999999999")!
      let backup = try decode([
        entryJSON(id: p0, kind: "audio", groupID: base3.uuidString, partIndex: 0, original: "p0"),
        entryJSON(id: d1, kind: "audio", groupID: base3.uuidString, partIndex: 1, original: "d1"),
        entryJSON(id: d2, kind: "audio", groupID: base3.uuidString, partIndex: 1, original: "d2"),
      ])
      let restored = try HistoryTools.restoredHistory(backup: backup)
      let indexed = restored.filter { $0.mediaGroupID == base3 && $0.mediaPartIndex == 1 }
      check(indexed.count == 1, "R3D6B duplicate partIndex keeps exactly one group member")
      check(restored.contains { $0.mediaGroupID == nil && ($0.original == "d1" || $0.original == "d2") },
        "R3D6B duplicate partIndex loser is downgraded, not dropped")
      let replacement = [mediaPart(p0, base3, 0, text: "newp0")]
      let result = try HistoryTools.replacingOrMergingMediaEntries(replacement, into: restored)
      check(result.contains { $0.original == "d1" || $0.original == "d2" }
          && result.filter { $0.mediaGroupID == base3 }.count == 1,
        "R3D6B group replace leaves the downgraded duplicate untouched")
    } catch {
      check(false, "R3D6B duplicate-index scenario threw: \(error)")
    }

    // --- Direct construction is sanitized; validate is the backstop ----
    let directText = Entry(
      original: "x", translated: "y", from: "it-IT", to: "zh-CN", model: "test",
      kind: .text, mediaGroupID: base, mediaPartIndex: 0)
    check(directText.mediaGroupID == nil && directText.mediaPartIndex == nil,
      "R3D6B direct non-media construction drops media metadata")
    let directMedia = Entry(
      id: derivedID(base, 2), original: "x", translated: "y", from: "it-IT", to: "zh-CN", model: "test",
      kind: .video, mediaGroupID: base, mediaPartIndex: 2)
    check(directMedia.mediaGroupID == base && directMedia.mediaPartIndex == 2,
      "R3D6B direct media construction keeps valid metadata")
    do {
      var mutated = directText
      mutated.mediaGroupID = base
      mutated.mediaPartIndex = 0
      var threw = false
      do { try HistoryTools.validate([mutated]) } catch { threw = true }
      check(threw, "R3D6B validate rejects non-media entry carrying media metadata")
      var dupB = Entry(
        id: derivedID(base, 3), original: "x2", translated: "y2", from: "it-IT", to: "zh-CN",
        model: "test", kind: .video, mediaGroupID: base, mediaPartIndex: 3)
      dupB.mediaPartIndex = 2 // mutated after construction: duplicates index 2
      var dupThrew = false
      do { try HistoryTools.validate([directMedia, dupB]) } catch { dupThrew = true }
      check(dupThrew, "R3D6B validate rejects duplicate partIndex within a group")
    }

    // --- Legacy derived parts still group-replace (no over-blocking) ---
    do {
      var accumulator = HistoryTools.MediaHistoryAccumulator(
        baseID: base, from: "it-IT", to: "zh-CN", model: "test", isVideo: false, skippedCount: 0)
      try accumulator.add(cues: (0..<4001).map {
        HistoryCue(startMS: $0 * 10, endMS: $0 * 10 + 5, original: "o\($0)", translated: "t\($0)")
      })
      let parts = try accumulator.finish()
      check(parts.count == 2, "R3D6B accumulator still splits long media into parts")
      var legacy = parts
      for i in legacy.indices { legacy[i].mediaGroupID = nil; legacy[i].mediaPartIndex = nil }
      let shrunk = [mediaPart(base, base, 0, text: "only")]
      let result = try HistoryTools.replacingOrMergingMediaEntries(shrunk, into: legacy)
      check(result.count == 1 && result[0].original == "only",
        "R3D6B legacy derived parts still replace as one group")
    } catch {
      check(false, "R3D6B legacy scenario threw: \(error)")
    }

    // --- Backup merge path sanitizes forged metadata -------------------
    do {
      let part0 = derivedID(base, 0)
      let existing = try decode([
        entryJSON(id: part0, kind: "audio", groupID: base.uuidString, partIndex: 0, original: "p0"),
      ])
      let backup = try decode([
        entryJSON(id: forgedID, kind: "live", groupID: base.uuidString, partIndex: 0, original: "backup-forged"),
      ])
      let merged = try HistoryTools.mergedHistory(backup: backup, into: existing)
      check(merged.contains { $0.id == forgedID && $0.mediaGroupID == nil },
        "R3D6B backup merge downgrades forged non-media metadata")
      let replacement = [mediaPart(part0, base, 0, text: "new0")]
      let result = try HistoryTools.replacingOrMergingMediaEntries(replacement, into: merged)
      check(result.contains { $0.id == forgedID },
        "R3D6B backup-imported forged entry survives group replace")
    } catch {
      check(false, "R3D6B backup scenario threw: \(error)")
    }

    if t.failures > 0 {
      print("R3D6BMediaMetadataSmoke: \(t.failures) failure(s)")
      exit(1)
    }
    print("R3D6BMediaMetadataSmoke: all checks passed")
  }
}
