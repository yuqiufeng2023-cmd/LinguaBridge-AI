import Foundation

@main struct HistorySmoke {
  struct OldEntry: Codable {
    var id: UUID
    var date: Date
    let original: String
    let translated: String
    let from: String
    let to: String
    let model: String
  }
  static func main() throws {
    let a = Entry(
      original: "Buongiorno", translated: "你好", from: "意大利语", to: "中文", model: "Model-A",
      starred: true)
    let b = Entry(original: "Grazie", translated: "谢谢", from: "意大利语", to: "中文", model: "Model-B")
    let c = Entry(original: "ciao", translated: "再见", from: "意大利语", to: "中文", model: "Model-C")
    let old = OldEntry(
      id: b.id, date: b.date, original: b.original, translated: b.translated, from: b.from,
      to: b.to, model: b.model)
    let migrated = try JSONDecoder().decode(Entry.self, from: JSONEncoder().encode(old))
    precondition(migrated.id == b.id && migrated.starred == nil)
    let roundTrip = try JSONDecoder().decode(Entry.self, from: JSONEncoder().encode(a))
    precondition(roundTrip.starred == true)
    let all = [c, b, a]
    var published = all
    enum WriteFailure: Error { case simulated }
    do {
      published = try HistoryTools.persisted([]) { _ in throw WriteFailure.simulated }
      fatalError("failed write incorrectly succeeded")
    } catch WriteFailure.simulated {}
    precondition(published.map(\.id) == all.map(\.id))
    published = try HistoryTools.persisted([]) { precondition($0.isEmpty) }
    precondition(published.isEmpty)
    print("PASS: failed deletion retains published records; successful deletion clears them")
    precondition(
      HistoryTools.filtered(all, query: "  BUONGIORNO ", starred: false).map(\.id) == [a.id])
    precondition(HistoryTools.filtered(all, query: "谢谢", starred: false).map(\.id) == [b.id])
    precondition(HistoryTools.filtered(all, query: "model-b", starred: false).map(\.id) == [b.id])
    precondition(HistoryTools.filtered(all, query: "", starred: true).map(\.id) == [a.id])
    precondition(HistoryTools.retaining(all, limit: 2).map(\.id) == [c.id, b.id, a.id])
    precondition(HistoryTools.deleting(all, ids: [b.id]).map(\.id) == [c.id, a.id])
    precondition(HistoryTools.retaining([c, a], limit: 1).map(\.id) == [c.id, a.id])
    precondition(HistoryTools.retaining([c, a], limit: 0).map(\.id) == [a.id])
    let saved = (0..<500).map { _ in
      Entry(original: "a", translated: "b", from: "it", to: "zh", model: "m", starred: true)
    }
    precondition(HistoryTools.retaining([c] + saved).count == 501)
    precondition(HistoryTools.retaining([c] + saved, limit: 0).map(\.id) == saved.map(\.id))
    let batch = try HistoryTools.mergingNew([b, c, c], into: [a])
    precondition(batch.map(\.id) == [c.id, b.id, a.id])
    let retry = try HistoryTools.mergingNew([b, c], into: batch)
    precondition(retry == batch)
    let stable = Entry(id: a.id, date: a.date, original: a.original, translated: a.translated, from: a.from, to: a.to, model: a.model)
    let repeated = try HistoryTools.mergingNew([stable], into: [a])
    precondition(repeated.first?.starred == true)
    let legacyStars = (0..<4600).map { _ in
      Entry(original: "a", translated: "b", from: "it", to: "zh", model: "m", starred: true)
    }
    let ordinary = (0..<400).map { _ in
      Entry(original: "a", translated: "b", from: "it", to: "zh", model: "m")
    }
    let legacy = ordinary + legacyStars
    let fullMerge = try HistoryTools.mergingNew([b], into: legacy)
    precondition(fullMerge.count == 5000 && fullMerge.first?.id == b.id)
    precondition(fullMerge.filter { $0.starred == true } == legacyStars)
    precondition(!fullMerge.contains { $0.id == ordinary.last!.id })
    let onlyStars = (0..<5000).map { _ in
      Entry(original: "a", translated: "b", from: "it", to: "zh", model: "m", starred: true)
    }
    do {
      _ = try HistoryTools.mergingNew([b], into: onlyStars)
      fatalError("full favorites must reject new entry")
    } catch is HistoryValidationError {}
    let excessive = (0..<501).map { _ in
      Entry(original: "a", translated: "b", from: "it", to: "zh", model: "m")
    }
    do {
      _ = try HistoryTools.mergingNew(excessive, into: [a])
      fatalError("partial new batch must fail")
    } catch is HistoryValidationError {}
    let boundedBatch = try HistoryTools.mergingNew(Array(excessive.prefix(500)), into: [a])
    precondition(boundedBatch.count == 501 && boundedBatch.contains(a))
    print("PASS: legacy capacity, all favorites, full refusal and atomic new batch")
    print("PASS: batch order, stable ID retry deduplication and favorites preservation")
    // Kind inference from legacy model strings (conservative, specific first).
    precondition(HistoryKind.inferred(fromModel: "区域翻译 · GPT") == .region)
    precondition(HistoryKind.inferred(fromModel: "屏幕翻译") == .region)
    precondition(HistoryKind.inferred(fromModel: "截图翻译") == .screenshot)
    precondition(HistoryKind.inferred(fromModel: "拍照扫描") == .photo)
    precondition(HistoryKind.inferred(fromModel: "实时视频声音翻译") == .video)
    precondition(HistoryKind.inferred(fromModel: "实时音频翻译") == .audio)
    precondition(HistoryKind.inferred(fromModel: "音视频翻译") == .audio)
    precondition(HistoryKind.inferred(fromModel: "同传模式") == .interpreter)
    precondition(HistoryKind.inferred(fromModel: "实时对话") == .live)
    precondition(HistoryKind.inferred(fromModel: "gpt-4o") == .text)
    // Legacy JSON without kind/cues decodes with inferred kind and nil cues.
    let legacyLive = OldEntry(
      id: UUID(), date: Date(), original: "x", translated: "y", from: "it", to: "zh",
      model: "实时视频声音翻译")
    let migratedLive = try JSONDecoder().decode(Entry.self, from: JSONEncoder().encode(legacyLive))
    precondition(migratedLive.kind == .video && migratedLive.cues == nil)
    precondition(migrated.kind == .text && migrated.cues == nil)
    // Unknown future kind raw value degrades to inference instead of throwing.
    var futureJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(b)) as! [String: Any]
    futureJSON["kind"] = "hologram"
    let future = try JSONDecoder().decode(
      Entry.self, from: JSONSerialization.data(withJSONObject: futureJSON))
    precondition(future.kind == .text)
    // Cues round-trip and kind survive encoding; explicit kind beats inference.
    let cue = HistoryCue(startMS: 1000, endMS: 2500, original: "Ciao", translated: "你好")
    let media = HistoryTools.mediaEntry(
      id: UUID(), original: "Ciao", translated: "你好", from: "意大利语", to: "中文",
      model: "实时音频翻译", isVideo: true, cues: [cue])
    precondition(media.kind == .video && media.cues == [cue])
    let mediaRoundTrip = try JSONDecoder().decode(Entry.self, from: JSONEncoder().encode(media))
    precondition(mediaRoundTrip == media)
    // Invalid cues are rejected by validation.
    var badCue = media
    badCue.cues = [HistoryCue(startMS: 500, endMS: 500, original: "x", translated: "y")]
    precondition((try? HistoryTools.validate([badCue])) == nil)
    // Kind filtering combines with search and starred.
    precondition(HistoryTools.filtered(all + [media], query: "", starred: false, kinds: [.video]).map(\.id) == [media.id])
    precondition(HistoryTools.filtered(all + [media], query: "视频", starred: false).map(\.id) == [media.id])
    precondition(HistoryTools.filtered(all, query: "", starred: false, kinds: [.audio]).isEmpty)
    // Display deduplication: newest wins, starred beats newer ordinary.
    let base = Date(timeIntervalSinceReferenceDate: 1000)
    func dup(_ offset: Double, starred: Bool? = nil) -> Entry {
      Entry(date: base.addingTimeInterval(offset), original: "same", translated: "相同",
        from: "it", to: "zh", model: "m", starred: starred)
    }
    let older = dup(0), newer = dup(10), starredOlder = dup(5, starred: true), distinct = dup(20)
    var distinctEntry = distinct
    distinctEntry = Entry(date: distinct.date, original: "other", translated: "相同", from: "it", to: "zh", model: "m")
    precondition(HistoryTools.deduplicatedForDisplay([newer, older]).map(\.id) == [newer.id])
    precondition(HistoryTools.deduplicatedForDisplay([newer, starredOlder, older]).map(\.id) == [starredOlder.id])
    precondition(
      HistoryTools.deduplicatedForDisplay([distinctEntry, newer, older]).map(\.id)
        == [distinctEntry.id, newer.id])
    // Clear scopes return the retained set.
    precondition(HistoryTools.cleared(all, scope: .all).isEmpty)
    precondition(HistoryTools.cleared(all, scope: .ordinaryOnly).map(\.id) == [a.id])
    // Region factory naming stays inferable as .region.
    let region = HistoryTools.regionEntry(
      original: "Grazie", translated: "谢谢", from: "意大利语", to: "中文", engine: "GPT")
    precondition(region.kind == .region && region.model == "区域翻译 · GPT")
    precondition(HistoryKind.inferred(fromModel: region.model) == .region)
    // Backup merge: later date wins per id, tie keeps backup, starred is sticky.
    let existingStar = Entry(
      id: newer.id, date: base, original: "same", translated: "旧", from: "it", to: "zh",
      model: "m", starred: true)
    let backupNewer = Entry(
      id: newer.id, date: base.addingTimeInterval(60), original: "same", translated: "新",
      from: "it", to: "zh", model: "m")
    let backupOnly = Entry(
      date: base.addingTimeInterval(30), original: "solo", translated: "单独", from: "it",
      to: "zh", model: "m", kind: .photo)
    let merged = try HistoryTools.mergedHistory(backup: [backupNewer, backupOnly], into: [existingStar])
    precondition(merged.count == 2 && merged[0].id == backupNewer.id)
    precondition(merged[0].translated == "新" && merged[0].starred == true)
    precondition(merged[1].id == backupOnly.id && merged[1].kind == .photo)
    let tieBackup = Entry(
      id: newer.id, date: base, original: "same", translated: "备份", from: "it", to: "zh", model: "m")
    let tieMerged = try HistoryTools.mergedHistory(backup: [tieBackup], into: [existingStar])
    precondition(tieMerged[0].translated == "备份" && tieMerged[0].starred == true)
    // Rebuild restore replaces wholesale, newest first.
    let rebuilt = try HistoryTools.restoredHistory(backup: [backupOnly, backupNewer])
    precondition(rebuilt.map(\.id) == [backupNewer.id, backupOnly.id])
    print("PASS: kind inference, legacy decode, cues, kind filter, dedup display, clear scopes, region factory, backup merge/restore")
    print(
      "PASS: 12 history migration, serialization, multilingual search, favorites, retention and deletion cases."
    )
  }
}
