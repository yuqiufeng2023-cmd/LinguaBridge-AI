import Foundation
@main struct Stage10ASmoke {
  static func main() throws {
    func rejects(_ body: () throws -> String) {
      do { _ = try body(); preconditionFailure("Expected rejection") } catch { }
    }
    var t = LiveAudioTranscript()
    func add(_ start: Int, _ end: Int, _ source: String, _ target: String, played: Int, from: String = "Italiano", to: String = "中文", engine: String = "Apple") {
      t.append(.init(startMS: start, endMS: end, original: source, translated: target), playedThrough: played, source: from, target: to, engine: engine)
    }
    precondition(LiveMediaKind.audio.transcriptModel != LiveMediaKind.video.transcriptModel)
    rejects { try t.srt(durationMS: 1000, language: .translation) }
    add(2000, 3000, "dopo", "后来", played: 2999)
    precondition(t.isEmpty)
    add(2000, 3000, "dopo", "后来", played: 3000)
    add(0, 1000, "<ciao>&", "你好", played: 1000)
    add(0, 1000, "<ciao>&", "你好", played: 1000)
    precondition(t.records.count == 2 && t.records[0].startMS == 2000)
    let s = try t.srt(durationMS: 4000, language: .bilingual)
    precondition(s == "1\n00:00:00,000 --> 00:00:01,000\n&lt;ciao&gt;&amp;\n你好\n\n2\n00:00:02,000 --> 00:00:03,000\ndopo\n后来\n\n")
    let original = try t.srt(durationMS: 4000, language: .original)
    let translated = try t.srt(durationMS: 4000, language: .translation)
    precondition(!original.contains("你好") && !translated.contains("ciao"))
    rejects { try t.srt(durationMS: 2999, language: .bilingual) }
    add(86_400_000, 86_401_000, "domani", "明天", played: 86_401_000)
    let long = try t.srt(durationMS: 86_401_000, language: .bilingual)
    precondition(long.contains("24:00:00,000 --> 24:00:01,000"))
    add(500, 1200, "overlap", "重叠", played: 1200)
    rejects { try t.srt(durationMS: 86_401_000, language: .bilingual) }
    precondition(t.text(language: .bilingual).contains("overlap"))
    t = LiveAudioTranscript()
    add(0, 1000, "ciao", "你好", played: 1000)
    add(1000, 2000, "hello", "你好", played: 2000, from: "English")
    rejects { try t.srt(durationMS: 2000, language: .translation) }
    t = LiveAudioTranscript()
    add(0, 1000, "ciao", "你好", played: 1000)
    add(0, 1000, "ciao", "您好", played: 1000)
    rejects { try t.srt(durationMS: 1000, language: .translation) }
    t = LiveAudioTranscript()
    for i in 0..<20_000 { add(i*1000, i*1000+500, "cue \(i)", "字幕 \(i)", played: i*1000+500) }
    precondition(t.full && t.records.count <= LiveAudioTranscript.maxRecords && t.bytes <= LiveAudioTranscript.maxBytes)
    let partial = try t.srt(durationMS: 20_000_000, language: .translation)
    precondition(partial.contains("字幕 0") && !partial.contains("字幕 19999"))
    print("Stage 10A PASS: video/audio model labels; played-only, sorted, exact replay dedup, language selection, escaping, long timestamps, conflict and mixed-language rejection; 20,000 bounded append attempts")
  }
}
