import Foundation

// Cluster D (P2 media streaming): the streaming subtitle exporter must be
// byte-identical to the batch exporter, validate with the same accept/reject
// semantics, and emit output incrementally without materializing all cues.
@main struct Build110ClusterDStreamSmoke {
  static func main() throws {
    var checks = 0
    func check(_ condition: Bool, _ label: String) { precondition(condition, label); checks += 1 }
    func throwsError(_ label: String, _ body: () throws -> Void) {
      do { try body(); fatalError("expected throw: \(label)") } catch { checks += 1 }
    }
    func streamed(_ cues: [MediaSubtitleCue], durationMS: Int, format: MediaSubtitleFormat,
                  language: MediaSubtitleLanguage) throws -> String {
      var exporter = try MediaSubtitleStreamingExporter(format: format, language: language, durationMS: durationMS)
      var output = exporter.header
      for cue in cues { output += try exporter.write(cue) }
      output += try exporter.finish()
      return output
    }

    let fixture = [
      MediaSubtitleCue(startMS: 1000, endMS: 2500, original: "ciao <mondo> & tutti", translated: "你好，世界"),
      MediaSubtitleCue(startMS: 3000, endMS: 4000, original: "seconda riga\ncon {graffe}", translated: "第二行"),
    ]
    // Golden batch output pins the format; streaming must match byte for byte.
    let goldenSRT = "1\n00:00:01,000 --> 00:00:02,500\nciao &lt;mondo&gt; &amp; tutti\n你好，世界\n\n2\n00:00:03,000 --> 00:00:04,000\nseconda riga\ncon {graffe}\n第二行\n\n"
    check(try MediaSubtitle.export(fixture, durationMS: 10_000, format: .srt, language: .bilingual) == goldenSRT, "golden SRT bilingual")
    check(try streamed(fixture, durationMS: 10_000, format: .srt, language: .bilingual) == goldenSRT, "streamed SRT bilingual matches golden")
    check(try MediaSubtitle.export(fixture, durationMS: 10_000, format: .vtt, language: .translation)
      == "WEBVTT\n\n1\n00:00:01.000 --> 00:00:02.500\n你好，世界\n\n2\n00:00:03.000 --> 00:00:04.000\n第二行\n\n", "golden VTT translation")
    check(try MediaSubtitle.export(fixture, durationMS: 10_000, format: .txt, language: .original)
      == "00:00:01.000 – 00:00:02.500\nciao <mondo> & tutti\n\n00:00:03.000 – 00:00:04.000\nseconda riga\ncon {graffe}\n", "golden TXT original")
    let ass = try MediaSubtitle.export(fixture, durationMS: 10_000, format: .ass, language: .bilingual)
    check(ass.hasPrefix("[Script Info]\nScriptType: v4.00+\nPlayResX: 1920\nPlayResY: 1080\n"), "golden ASS header")
    check(ass.contains("[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,"), "golden ASS events preamble")
    check(ass.contains("Dialogue: 0,0:00:01.00,0:00:02.50,Default,,0,0,0,,ciao <mondo> & tutti\\N你好，世界"), "golden ASS first event")
    check(ass.contains("seconda riga\\Ncon ｛graffe｝\\N第二行"), "golden ASS escaping")

    for format in MediaSubtitleFormat.allCases {
      for language in MediaSubtitleLanguage.allCases {
        check(try streamed(fixture, durationMS: 10_000, format: format, language: language)
          == MediaSubtitle.export(fixture, durationMS: 10_000, format: format, language: language),
          "streaming equals batch \(format.rawValue)/\(language.rawValue)")
      }
    }

    // Multi-segment timeline: budgets are per segment, output stays identical.
    let segment = MediaSubtitle.segmentDurationMS
    var multi: [MediaSubtitleCue] = []
    for index in 0..<3000 {
      multi.append(MediaSubtitleCue(startMS: index * 2000, endMS: index * 2000 + 1000,
        original: "seg0-\(index)", translated: "段0-\(index)"))
    }
    for index in 0..<3000 {
      multi.append(MediaSubtitleCue(startMS: segment + index * 2000, endMS: segment + index * 2000 + 1000,
        original: "seg1-\(index)", translated: "段1-\(index)"))
    }
    for index in 0..<50 {
      multi.append(MediaSubtitleCue(startMS: 2 * segment + index * 2000, endMS: 2 * segment + index * 2000 + 1000,
        original: "seg2-\(index)", translated: "段2-\(index)"))
    }
    let multiDuration = 2 * segment + 200_000
    for format in MediaSubtitleFormat.allCases {
      check(try streamed(multi, durationMS: multiDuration, format: format, language: .bilingual)
        == MediaSubtitle.export(multi, durationMS: multiDuration, format: format, language: .bilingual),
        "multi-segment streaming equals batch \(format.rawValue)")
    }

    // Validation parity: same accept/reject set as batch validate/export.
    let overlap = [MediaSubtitleCue(startMS: 0, endMS: 2000, original: "a", translated: "甲"),
                   MediaSubtitleCue(startMS: 1000, endMS: 3000, original: "b", translated: "乙")]
    throwsError("overlap batch") { _ = try MediaSubtitle.export(overlap, durationMS: 10_000, format: .srt, language: .bilingual) }
    throwsError("overlap streaming") { _ = try streamed(overlap, durationMS: 10_000, format: .srt, language: .bilingual) }
    let beyond = [MediaSubtitleCue(startMS: 9000, endMS: 11_000, original: "a", translated: "甲")]
    throwsError("beyond duration streaming") { _ = try streamed(beyond, durationMS: 10_000, format: .srt, language: .bilingual) }
    let emptyOriginal = [MediaSubtitleCue(startMS: 0, endMS: 1000, original: "  ", translated: "甲")]
    throwsError("empty original streaming") { _ = try streamed(emptyOriginal, durationMS: 10_000, format: .srt, language: .original) }
    let missingTranslation = [MediaSubtitleCue(startMS: 0, endMS: 1000, original: "a", translated: "")]
    throwsError("missing translation streaming") { _ = try streamed(missingTranslation, durationMS: 10_000, format: .srt, language: .translation) }
    check(try streamed(missingTranslation, durationMS: 10_000, format: .srt, language: .original).contains("a"), "original-only export needs no translation")
    var duplicate = fixture[0]
    duplicate.startMS = 5000; duplicate.endMS = 6000
    throwsError("duplicate id streaming") { _ = try streamed([fixture[0], duplicate], durationMS: 10_000, format: .srt, language: .bilingual) }
    throwsError("duplicate id batch") { _ = try MediaSubtitle.export([fixture[0], duplicate], durationMS: 10_000, format: .srt, language: .bilingual) }
    throwsError("empty streaming") { _ = try streamed([], durationMS: 10_000, format: .srt, language: .bilingual) }
    throwsError("invalid duration streaming") { _ = try MediaSubtitleStreamingExporter(format: .srt, language: .bilingual, durationMS: 0) }
    let subCentisecond = [MediaSubtitleCue(startMS: 1001, endMS: 1009, original: "a", translated: "甲")]
    throwsError("ASS sub-centisecond streaming") { _ = try streamed(subCentisecond, durationMS: 10_000, format: .ass, language: .bilingual) }
    throwsError("ASS sub-centisecond batch") { _ = try MediaSubtitle.export(subCentisecond, durationMS: 10_000, format: .ass, language: .bilingual) }
    check(try streamed(subCentisecond, durationMS: 10_000, format: .srt, language: .bilingual).contains("00:00:01,001"), "SRT keeps millisecond precision")

    // Per-segment cue budget: 4001 cues in one segment rejects; split passes.
    var crowded: [MediaSubtitleCue] = []
    for index in 0...MediaSubtitle.maximumCues {
      crowded.append(MediaSubtitleCue(startMS: index * 100, endMS: index * 100 + 50, original: "x", translated: "译"))
    }
    throwsError("segment budget streaming") { _ = try streamed(crowded, durationMS: segment, format: .srt, language: .bilingual) }
    throwsError("segment budget batch") { _ = try MediaSubtitle.export(crowded, durationMS: segment, format: .srt, language: .bilingual) }

    // Streaming window: output is produced cue by cue; the exporter never
    // needs later cues to emit earlier chunks.
    var exporter = try MediaSubtitleStreamingExporter(format: .srt, language: .bilingual, durationMS: 10_000)
    check(exporter.header.isEmpty && exporter.cueCount == 0, "SRT header empty before cues")
    let firstChunk = try exporter.write(fixture[0])
    check(firstChunk.hasPrefix("1\n00:00:01,000"), "first chunk emitted after one cue")
    check(exporter.cueCount == 1, "exporter counts consumed cues")
    let secondChunk = try exporter.write(fixture[1])
    check(secondChunk.hasPrefix("\n\n2\n"), "separator rides with the following block")
    check(try exporter.finish() == "\n\n", "SRT trailer")
    var vtt = try MediaSubtitleStreamingExporter(format: .vtt, language: .bilingual, durationMS: 10_000)
    check(vtt.header == "WEBVTT\n\n", "VTT header available before cues")
    _ = try vtt.write(fixture[0])
    check(try vtt.finish() == "\n\n", "VTT trailer")

    // Mid-stream failure: earlier chunks were emitted, the bad cue throws,
    // and finish() must not be treated as success by the caller.
    var failing = try MediaSubtitleStreamingExporter(format: .srt, language: .bilingual, durationMS: 10_000)
    _ = try failing.write(fixture[0])
    throwsError("mid-stream overlap") { _ = try failing.write(overlap[1]) }

    // Standalone streaming validator mirrors batch validate.
    var validator = try MediaSubtitleStreamingValidator(durationMS: multiDuration, requireTranslation: true)
    for cue in multi { try validator.consume(cue) }
    check(validator.cueCount == multi.count, "validator counts all cues")
    var rejecting = try MediaSubtitleStreamingValidator(durationMS: 10_000)
    try rejecting.consume(overlap[0])
    throwsError("validator overlap") { try rejecting.consume(overlap[1]) }
    throwsError("validator invalid duration") { _ = try MediaSubtitleStreamingValidator(durationMS: -1) }

    // Cue store: segment-at-a-time iteration and streaming export from disk.
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("clusterd-stream-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try MediaCueStore(directory: directory)
    let seg0 = Array(multi.prefix(3000)), seg1 = Array(multi.dropFirst(3000).prefix(3000)), seg2 = Array(multi.suffix(50))
    try store.append(cues: seg0); try store.append(cues: []); try store.append(cues: seg1); try store.append(cues: seg2)
    var segmentSizes: [Int] = []
    try store.forEachSegment { segmentSizes.append($0.count) }
    check(segmentSizes == [3000, 0, 3000, 50], "forEachSegment visits stored segments in order")
    var visited = 0
    try store.forEachCue { cue in
      check(cue == multi[visited], "forEachCue preserves timeline order")
      visited += 1
    }
    check(visited == multi.count, "forEachCue visits every cue")
    var chunks = 0
    var diskOutput = ""
    try store.exportStreaming(format: .vtt, language: .bilingual, durationMS: multiDuration) { chunk in
      chunks += 1; diskOutput += chunk
    }
    check(chunks > 3, "store export emits incrementally, not one blob")
    check(diskOutput == (try MediaSubtitle.export(multi, durationMS: multiDuration, format: .vtt, language: .bilingual)),
      "store streaming export equals batch export")

    print("PASS ClusterD stream: \(checks) streaming-export assertions")
  }
}
