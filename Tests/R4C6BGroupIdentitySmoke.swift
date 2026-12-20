import Foundation

// R4 §6(b) P2-1 (cluster C): a media part-group identity is valid only
// when Entry.id is deterministically derived from (groupID, partIndex)
// exactly as MediaHistoryAccumulator.partID generates it (part 0 id ==
// base id; part N shares bytes 0-12, byte 13 ^= 0xA5, bytes 14-15 hold
// N), and every member of one group shares one kind (a job's isVideo is
// fixed). An unrelated media entry carrying an existing groupID and an
// unoccupied index — or the derived id of another kind's group — must
// downgrade to a single entry: retained, never counted as a member, and
// never removed by a whole-group replace. Legacy entries without
// metadata but with derived ids keep the legacy grouping behavior.
// Compile with: swiftc -swift-version 5 LinguaBridge/API.swift \
//   LinguaBridge/MediaSubtitle.swift LinguaBridge/HistoryTools.swift \
//   Tests/R4C6BGroupIdentitySmoke.swift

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

@main struct R4C6BGroupIdentitySmoke {
  static func main() {
    let t = CheckRunner()
    func check(_ c: Bool, _ n: String) { t.check(c, n) }

    let base = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
    let impostorID = UUID(uuidString: "EEEEEEEE-EEEE-EEEE-EEEE-EEEEEEEEEEEE")!

    // Mirror of MediaHistoryAccumulator.partID (HistoryTools.swift).
    func derivedID(_ base: UUID, _ index: Int) -> UUID {
      guard index > 0 else { return base }
      var bytes = base.uuid
      bytes.13 ^= 0xA5
      bytes.14 = UInt8(truncatingIfNeeded: index >> 8)
      bytes.15 = UInt8(truncatingIfNeeded: index)
      return UUID(uuid: bytes)
    }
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
    func mediaPart(_ index: Int, text: String, isVideo: Bool = false, cues: [HistoryCue] = []) -> Entry {
      HistoryTools.mediaEntry(
        id: derivedID(base, index), original: text, translated: "译\(text)", from: "it-IT", to: "zh-CN",
        model: "test", isVideo: isVideo, cues: cues, groupID: base, partIndex: index)
    }
    func members(_ entries: [Entry]) -> [Entry] { entries.filter { $0.mediaGroupID == base } }

    // --- 1. Unrelated audio entry squatting on groupID + free index ---
    do {
      let existing = try decode([
        entryJSON(id: derivedID(base, 0), kind: "audio", groupID: base.uuidString, partIndex: 0, original: "p0"),
        entryJSON(id: derivedID(base, 1), kind: "audio", groupID: base.uuidString, partIndex: 1, original: "p1"),
        entryJSON(id: derivedID(base, 2), kind: "audio", groupID: base.uuidString, partIndex: 2, original: "p2"),
        entryJSON(id: impostorID, kind: "audio", groupID: base.uuidString, partIndex: 5, original: "squatter"),
      ])
      let squatter = existing.first { $0.id == impostorID }
      check(squatter != nil && squatter?.mediaGroupID == nil && squatter?.mediaPartIndex == nil,
        "R4C6B non-derived id carrying groupID+free index downgrades at decode")
      check(squatter.map { !HistoryTools.hasValidMediaMetadata($0) } == true,
        "R4C6B hasValidMediaMetadata rejects the squatter")
      check(members(existing).count == 3, "R4C6B squatter is not counted as a group member")
      let newParts = [mediaPart(0, text: "new0"), mediaPart(1, text: "new1")]
      let result = try HistoryTools.replacingOrMergingMediaEntries(newParts, into: existing)
      check(result.contains { $0.id == impostorID && $0.original == "squatter" && $0.mediaGroupID == nil },
        "R4C6B squatter survives whole-group replace as a single entry")
      check(!result.contains { $0.id == derivedID(base, 2) },
        "R4C6B whole-group replace still removes the stale derived part")
      check(members(result).map(\.mediaPartIndex) == [0, 1],
        "R4C6B group holds exactly the new derived parts after replace")
    } catch {
      check(false, "R4C6B squatter scenario threw: \(error)")
    }

    // --- 2. Squatter arriving as the incoming save must not replace ---
    do {
      let existing = try decode([
        entryJSON(id: derivedID(base, 0), kind: "audio", groupID: base.uuidString, partIndex: 0, original: "p0"),
        entryJSON(id: derivedID(base, 1), kind: "audio", groupID: base.uuidString, partIndex: 1, original: "p1"),
      ])
      let incoming = try decode([
        entryJSON(id: impostorID, kind: "audio", groupID: base.uuidString, partIndex: 0, original: "incoming-squatter"),
      ])
      let result = try HistoryTools.replacingOrMergingMediaEntries(incoming, into: existing)
      check(result.contains { $0.id == derivedID(base, 0) && $0.original == "p0" }
          && result.contains { $0.id == derivedID(base, 1) && $0.original == "p1" },
        "R4C6B incoming squatter does not replace the existing group")
      check(result.contains { $0.id == impostorID && $0.mediaGroupID == nil },
        "R4C6B incoming squatter merges as a single entry")
      check(members(result).count == 2, "R4C6B group membership unchanged by incoming squatter")
    } catch {
      check(false, "R4C6B incoming-squatter scenario threw: \(error)")
    }

    // --- 3. Derived id with a mismatched claimed index ----------------
    do {
      let decoded = try decode([
        entryJSON(id: derivedID(base, 1), kind: "audio", groupID: base.uuidString, partIndex: 2, original: "mismatch"),
      ])
      check(decoded.count == 1 && decoded[0].mediaGroupID == nil && decoded[0].mediaPartIndex == nil,
        "R4C6B derived id with mismatched partIndex downgrades")
      check(decoded[0].original == "mismatch", "R4C6B mismatched entry is retained, not dropped")
    } catch {
      check(false, "R4C6B mismatched-index scenario threw: \(error)")
    }

    // --- 4. Cross-kind squatter with a derived id ---------------------
    do {
      let existing = try decode([
        entryJSON(id: derivedID(base, 0), kind: "audio", groupID: base.uuidString, partIndex: 0, original: "p0"),
        entryJSON(id: derivedID(base, 1), kind: "audio", groupID: base.uuidString, partIndex: 1, original: "p1"),
        entryJSON(id: derivedID(base, 2), kind: "audio", groupID: base.uuidString, partIndex: 2, original: "p2"),
        entryJSON(id: derivedID(base, 3), kind: "video", groupID: base.uuidString, partIndex: 3, original: "video-squatter"),
      ])
      let sanitized = HistoryTools.sanitizingMediaMetadata(existing)
      let videoSquatter = sanitized.first { $0.id == derivedID(base, 3) }
      check(videoSquatter != nil && videoSquatter?.mediaGroupID == nil && videoSquatter?.mediaPartIndex == nil,
        "R4C6B cross-kind derived entry downgrades to a single entry")
      check(members(sanitized).count == 3 && members(sanitized).allSatisfy { $0.kind == .audio },
        "R4C6B sanitized group is kind-uniform audio")
      let newParts = [mediaPart(0, text: "new0"), mediaPart(1, text: "new1")]
      let result = try HistoryTools.replacingOrMergingMediaEntries(newParts, into: existing)
      check(result.contains { $0.id == derivedID(base, 3) && $0.original == "video-squatter" && $0.kind == .video },
        "R4C6B cross-kind squatter survives whole-group replace")
      check(members(result).map(\.mediaPartIndex) == [0, 1],
        "R4C6B audio group replaced 3->2 with no stale part")
    } catch {
      check(false, "R4C6B cross-kind scenario threw: \(error)")
    }

    // --- 5. Legacy cross-kind derived id must not join via legacy path -
    do {
      var legacy = [mediaPart(0, text: "p0"), mediaPart(1, text: "p1"), mediaPart(2, text: "p2")]
      for i in legacy.indices { legacy[i].mediaGroupID = nil; legacy[i].mediaPartIndex = nil }
      var videoLegacy = mediaPart(3, text: "video-legacy", isVideo: true)
      videoLegacy.mediaGroupID = nil; videoLegacy.mediaPartIndex = nil
      let existing = legacy + [videoLegacy]
      let newParts = [mediaPart(0, text: "new0"), mediaPart(1, text: "new1")]
      let result = try HistoryTools.replacingOrMergingMediaEntries(newParts, into: existing)
      check(result.contains { $0.id == derivedID(base, 3) && $0.original == "video-legacy" },
        "R4C6B legacy cross-kind derived entry is not removed by the audio group replace")
      check(!result.contains { $0.id == derivedID(base, 2) },
        "R4C6B legacy same-kind stale part is still removed")
      check(members(result).map(\.mediaPartIndex) == [0, 1],
        "R4C6B legacy audio group replaced 3->2")
    } catch {
      check(false, "R4C6B legacy cross-kind scenario threw: \(error)")
    }

    // --- 6. Legitimate derived group: shrink + star migration ---------
    do {
      var existing = [mediaPart(0, text: "p0"), mediaPart(1, text: "p1"), mediaPart(2, text: "p2")]
      existing[1].starred = true
      existing[2].starred = true
      let newParts = [mediaPart(0, text: "new0"), mediaPart(1, text: "new1")]
      let result = try HistoryTools.replacingOrMergingMediaEntries(newParts, into: existing)
      let group = members(result)
      check(group.count == 2 && !result.contains { $0.id == derivedID(base, 2) },
        "R4C6B legitimate 3->2 replace leaves no stale part")
      check(group.first { $0.mediaPartIndex == 1 }?.starred == true,
        "R4C6B star migrates by part index")
      check(group.first { $0.mediaPartIndex == 0 }?.starred == true,
        "R4C6B star of removed part falls back to part 0 (never dropped)")
    } catch {
      check(false, "R4C6B legitimate-group scenario threw: \(error)")
    }

    // --- 7. validate is the backstop for mutated metadata -------------
    do {
      var mutated = mediaPart(1, text: "p1")
      mutated.mediaPartIndex = 2
      var threw = false
      do { try HistoryTools.validate([mutated]) } catch { threw = true }
      check(threw, "R4C6B validate rejects non-derived (id, groupID, partIndex) triple")
      var crossKind = mediaPart(1, text: "p1", isVideo: true)
      crossKind.mediaGroupID = base; crossKind.mediaPartIndex = 1
      var mixedThrew = false
      do { try HistoryTools.validate([mediaPart(0, text: "p0"), crossKind]) } catch { mixedThrew = true }
      check(mixedThrew, "R4C6B validate rejects a kind-mixed group")
    }

    // --- 8. Direct construction with derived identity stays valid -----
    let direct = Entry(
      id: derivedID(base, 2), original: "x", translated: "y", from: "it-IT", to: "zh-CN",
      model: "test", kind: .video, mediaGroupID: base, mediaPartIndex: 2)
    check(direct.mediaGroupID == base && direct.mediaPartIndex == 2,
      "R4C6B direct derived construction keeps valid metadata")
    let directSquatter = Entry(
      id: impostorID, original: "x", translated: "y", from: "it-IT", to: "zh-CN",
      model: "test", kind: .video, mediaGroupID: base, mediaPartIndex: 2)
    check(directSquatter.mediaGroupID == nil && directSquatter.mediaPartIndex == nil,
      "R4C6B direct non-derived construction drops group metadata")

    if t.failures > 0 {
      print("R4C6BGroupIdentitySmoke: \(t.failures) failure(s) / \(t.checks) checks")
      exit(1)
    }
    print("R4C6BGroupIdentitySmoke: all \(t.checks) checks passed")
  }
}
