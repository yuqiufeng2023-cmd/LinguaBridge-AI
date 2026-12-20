import Foundation

// Cluster C P2: long-media streaming. Exercises the production
// MediaCueStreaming logic (extracted from MediaTranslationView.swift) and
// HistoryTools.MediaHistoryAccumulator against a real MediaCueStore.
@main struct ClusterC_P2StreamingSmoke {
  static func cue(_ start: Int, original: String? = nil, translated: String? = nil) -> MediaSubtitleCue {
    MediaSubtitleCue(startMS: start, endMS: start + 500,
                     original: original ?? "Ciao \(start)", translated: translated ?? "你好 \(start)")
  }
  static func main() throws {
    // Three persisted segments over a 3000 ms timeline (1000 ms segments).
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("clusterc-p2-" + UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try MediaCueStore(directory: dir)
    let seg0 = [cue(0, original: "A & <B> {x} \\", translated: "甲 & <乙>"),
                cue(500, original: "Due", translated: "二")]
    let seg1 = [cue(1000), cue(1500)]
    let seg2 = [cue(2000), cue(2500, original: "Fine", translated: "结束")]
    try store.append(cues: seg0); try store.append(cues: seg1); try store.append(cues: seg2)
    let all = seg0 + seg1 + seg2
    let segments = MediaSubtitle.segmentRanges(durationMS: 3000, segmentMS: 1000)

    // A: streaming export is byte-identical to the whole-array export for
    // every format/language, writes incrementally, and only ever loads one
    // segment at a time.
    for format in MediaSubtitleFormat.allCases {
      for language in MediaSubtitleLanguage.allCases {
        var loadCalls: [Int] = []
        var maxBatch = 0
        let loader: (Int) throws -> [MediaSubtitleCue] = { index in
          loadCalls.append(index)
          let loaded = try store.loadSegment(index)
          maxBatch = max(maxBatch, loaded.count)
          return loaded
        }
        var chunks: [String] = []
        try MediaCueStreaming.export(segmentCount: store.segmentCount, loadSegment: loader,
                                     durationMS: 3000, format: format, language: language) { chunks.append($0) }
        let streamed = chunks.joined()
        let expected = try MediaSubtitle.export(all, durationMS: 3000, format: format, language: language)
        precondition(streamed == expected, "streaming export mismatch for \(format)/\(language)")
        precondition(chunks.count > 1 && chunks.allSatisfy { $0.count < streamed.count },
                     "export must write incrementally")
        precondition(maxBatch == 2, "loader must only materialize one segment at a time")
        precondition(Set(loadCalls) == Set([0, 1, 2]))
      }
    }
    print("PASS P2 A: streaming export byte-identical, incremental, one segment at a time")

    // B: streaming validation matches whole-timeline validation.
    let validCount = try MediaCueStreaming.validate(segmentCount: 3, loadSegment: { try store.loadSegment($0) },
                                                    durationMS: 3000, requireTranslation: true)
    precondition(validCount == 6)
    func rejects(_ loader: @escaping (Int) throws -> [MediaSubtitleCue], count: Int = 3,
                 requireTranslation: Bool = false) {
      do {
        _ = try MediaCueStreaming.validate(segmentCount: count, loadSegment: loader,
                                           durationMS: 3000, requireTranslation: requireTranslation)
        fatalError("streaming validate accepted an invalid timeline")
      } catch { }
    }
    // Cross-boundary overlap (segment 1 starts before segment 0 ends).
    rejects { index in index == 1 ? [cue(400)] : try store.loadSegment(index) }
    // Duplicate id across segments.
    rejects { index in index == 2 ? [seg0[0]] : try store.loadSegment(index) }
    // Missing translation when required.
    rejects({ index in index == 0 ? [cue(0, translated: " ")] : try store.loadSegment(index) }, requireTranslation: true)
    // Per-segment cap: 4001 cues in one segment reject; spread across
    // segments they validate (duration covers two 2-hour segments).
    let crowded = (0..<4001).map { cue($0 * 100) }
    do {
      _ = try MediaCueStreaming.validate(segmentCount: 1, loadSegment: { _ in crowded }, durationMS: 500_000)
      fatalError("per-segment cap not enforced")
    } catch { }
    let spread = (0..<4001).map { i in cue(i < 4000 ? i * 1000 : 7_200_000) }
    let spreadCount = try MediaCueStreaming.validate(
      segmentCount: 2, loadSegment: { $0 == 0 ? Array(spread.prefix(4000)) : Array(spread.suffix(1)) },
      durationMS: 7_201_000, requireTranslation: true)
    precondition(spreadCount == 4001)
    print("PASS P2 B: streaming validation matches whole-timeline rules")

    // C: windowed cueAt matches the global lookup and loads only the
    // containing segment (plus the previous tail across a boundary).
    for ms in [-1, 0, 250, 499, 500, 750, 999, 1000, 1200, 1750, 2000, 2600, 2999, 3000] {
      var loads: [Int] = []
      let found = try MediaCueStreaming.cueAt(segmentCount: 3, segments: segments, loadSegment: { index in
        loads.append(index)
        return try store.loadSegment(index)
      }, atMS: ms)
      precondition(found?.id == MediaSubtitle.cueAt(in: all, atMS: ms)?.id, "cueAt mismatch at \(ms)")
      if let containing = MediaCueStreaming.segmentIndex(forMS: ms, segments: segments) {
        precondition(Set(loads).isSubset(of: [containing, containing - 1].filter { $0 >= 0 }),
                     "cueAt loaded unrelated segments at \(ms)")
      } else {
        precondition(loads.isEmpty, "cueAt outside the timeline must not load")
      }
    }
    // Edited cue crossing a segment boundary is still found past it.
    var crossing = cue(900); crossing.endMS = 1500
    let crossingFound = try MediaCueStreaming.cueAt(segmentCount: 2, segments: segments, loadSegment: { index in
      index == 0 ? [crossing] : [cue(2000)]
    }, atMS: 1200)
    precondition(crossingFound?.id == crossing.id)
    print("PASS P2 C: windowed playback lookup matches global lookup")

    // D: export failures write nothing (validation pass first).
    var wrote = false
    do {
      try MediaCueStreaming.export(segmentCount: 3, loadSegment: { index in
        index == 1 ? [cue(400)] : try store.loadSegment(index)
      }, durationMS: 3000, format: .srt, language: .bilingual) { _ in wrote = true }
      fatalError("invalid timeline exported")
    } catch { precondition(!wrote) }
    var shortCue = cue(0); shortCue.endMS = 5
    do {
      try MediaCueStreaming.export(segmentCount: 1, loadSegment: { _ in [shortCue] },
                                   durationMS: 3000, format: .ass, language: .translation) { _ in wrote = true }
      fatalError("sub-centisecond ASS cue exported")
    } catch { precondition(!wrote) }
    do {
      try MediaCueStreaming.export(segmentCount: 1, loadSegment: { _ in [] },
                                   durationMS: 3000, format: .srt, language: .translation) { _ in wrote = true }
      fatalError("empty timeline exported")
    } catch { precondition(!wrote) }
    print("PASS P2 D: failed exports write nothing")

    // E: history keeps every cue across entries (4500 cues -> 4000 + 500).
    let baseID = UUID()
    var accumulator = HistoryTools.MediaHistoryAccumulator(
      baseID: baseID, from: "意大利语", to: "中文", model: "Model", isVideo: false, skippedCount: 1)
    let many = (0..<4500).map { cue($0 * 1000) }
    for chunkStart in stride(from: 0, to: many.count, by: 1500) {
      try accumulator.add(cues: Array(many[chunkStart..<min(chunkStart + 1500, many.count)]).map {
        HistoryCue(startMS: $0.startMS, endMS: $0.endMS, original: $0.original, translated: $0.translated)
      })
    }
    let entries = try accumulator.finish()
    precondition(entries.count == 2 && accumulator.totalCueCount == 4500)
    precondition(entries[0].id == baseID && entries[0].cues?.count == 4000 && entries[1].cues?.count == 500)
    let flattened = entries.flatMap { $0.cues ?? [] }
    precondition(flattened.map(\.startMS) == many.map(\.startMS), "history must preserve every cue in order")
    for entry in entries {
      try HistoryTools.validate([entry])
      precondition(entry.original.contains("[手动跳过 1 段"))
      precondition(entry.original.contains("共 4500 条字幕"))
    }
    precondition(entries[0].original.contains("第 1/2 部分") && entries[1].original.contains("第 2/2 部分"))
    // Deterministic part ids: same base re-derives, different base differs.
    var again = HistoryTools.MediaHistoryAccumulator(
      baseID: baseID, from: "意大利语", to: "中文", model: "Model", isVideo: false, skippedCount: 0)
    try again.add(cues: flattened)
    let againIDs = try again.finish().map(\.id)
    precondition(againIDs == entries.map(\.id))
    print("PASS P2 E: history preserves all 4500 cues across entries")

    // F: byte-bound splitting, single-part compatibility, loud failure.
    var byteAccumulator = HistoryTools.MediaHistoryAccumulator(
      baseID: UUID(), from: "意大利语", to: "中文", model: "Model", isVideo: true, skippedCount: 0)
    let bigText = String(repeating: "字", count: 10_000) // 30_000 UTF-8 bytes
    try byteAccumulator.add(cues: (0..<100).map {
      HistoryCue(startMS: $0 * 1000, endMS: $0 * 1000 + 500, original: bigText, translated: bigText)
    })
    let byteEntries = try byteAccumulator.finish()
    precondition(byteEntries.count >= 2 && byteEntries.flatMap { $0.cues ?? [] }.count == 100)
    for entry in byteEntries { try HistoryTools.validate([entry]) }
    var single = HistoryTools.MediaHistoryAccumulator(
      baseID: baseID, from: "意大利语", to: "中文", model: "Model", isVideo: false, skippedCount: 0)
    try single.add(cues: [HistoryCue(startMS: 0, endMS: 500, original: "Ciao", translated: "你好")])
    let singleEntries = try single.finish()
    precondition(singleEntries.count == 1 && singleEntries[0].id == baseID
                 && singleEntries[0].original == "Ciao" && singleEntries[0].kind == .audio)
    var oversized = HistoryTools.MediaHistoryAccumulator(
      baseID: UUID(), from: "意大利语", to: "中文", model: "Model", isVideo: false, skippedCount: 0)
    do {
      try oversized.add(HistoryCue(startMS: 0, endMS: 500,
                                   original: String(repeating: "a", count: 2_100_000), translated: "你好"))
      fatalError("oversized single cue accepted")
    } catch is HistoryValidationError {}
    print("PASS P2 F: byte-bound splitting, single-part compatibility, loud oversized failure")

    // G: re-saving parts replaces in place (date/star preserved); a
    // capacity failure commits nothing.
    let savedDate = Date(timeIntervalSinceReferenceDate: 42)
    var existingEntries = entries
    existingEntries[0].date = savedDate
    existingEntries[0].starred = true
    var editedParts = entries
    editedParts[0] = HistoryTools.mediaEntry(
      id: entries[0].id, original: "edited", translated: "已编辑", from: "意大利语", to: "中文",
      model: "Model", isVideo: false, cues: entries[0].cues ?? [])
    let replaced = try HistoryTools.replacingOrMergingMediaEntries(editedParts, into: existingEntries)
    precondition(replaced.count == 2 && replaced[0].original == "edited"
                 && replaced[0].date == savedDate && replaced[0].starred == true)
    let full = (0..<5000).map { _ in
      Entry(original: "a", translated: "b", from: "it", to: "zh", model: "m", starred: true)
    }
    do {
      _ = try HistoryTools.replacingOrMergingMediaEntries(entries, into: full)
      fatalError("capacity failure accepted")
    } catch is HistoryValidationError {}
    print("PASS P2 G: media re-save replaces parts atomically")
  }
}
