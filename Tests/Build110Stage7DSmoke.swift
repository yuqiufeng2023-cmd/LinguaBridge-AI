import Foundation
@main struct Stage7DSmoke {
  static func main() {
    var transcript = LiveAudioTranscript()
    let cue = MediaSubtitleCue(startMS: 100, endMS: 200, original: "ciao", translated: "你好")
    func append(_ cue: MediaSubtitleCue, _ clock: Int, engine: String = "Apple") {
      transcript.append(cue, playedThrough: clock, source: "it-IT", target: "zh-CN", engine: engine)
    }
    append(cue, 199); precondition(transcript.isEmpty)
    append(cue, 200); precondition(transcript.records.count == 1)
    var replay = cue; replay.id = UUID(); append(replay, 200)
    precondition(transcript.records.count == 1)
    append(replay, 200, engine: "Other"); precondition(transcript.records.count == 2)
    replay.translated = "您好"; append(replay, 200); precondition(transcript.records.count == 3)
    replay.endMS = 99; append(replay, 200); precondition(transcript.records.count == 3)
    let later = MediaSubtitleCue(startMS: 86_400_000, endMS: 86_401_000, original: "domani", translated: "明天")
    append(later, later.endMS); precondition(transcript.text(language: .bilingual).contains("24:00:00.000"))
    let earlier = MediaSubtitleCue(startMS: 0, endMS: 50, original: "prima", translated: "之前")
    append(earlier, 50); precondition(transcript.records.last?.startMS == 0)
    precondition(transcript.text(language: .original).contains("ciao") && !transcript.text(language: .original).contains("你好"))
    precondition(transcript.text(language: .translation).contains("你好") && !transcript.text(language: .translation).contains("ciao"))
    for i in 0..<20_000 {
      let c = MediaSubtitleCue(startMS: i * 1000, endMS: i * 1000 + 500, original: "word \(i)", translated: "文字 \(i)")
      append(c, c.endMS)
    }
    precondition(transcript.full && transcript.records.count <= LiveAudioTranscript.maxRecords && transcript.bytes <= LiveAudioTranscript.maxBytes)
    precondition(transcript.records.first?.original == "ciao")
    precondition(transcript.text(language: .bilingual).contains("后续内容未收录"))
    precondition(transcript.text(language: .original).utf8.count + transcript.text(language: .translation).utf8.count <= 256_000)
    transcript = LiveAudioTranscript(); precondition(transcript.isEmpty && !transcript.full && transcript.bytes == 0)
    let huge = MediaSubtitleCue(startMS: 0, endMS: 100, original: String(repeating: "a", count: 200_000), translated: "b")
    append(huge, 100); precondition(transcript.full && transcript.isEmpty)
    print("Stage 7D: played-only transcript, exact replay dedup, language/engine metadata, 24-hour timestamps, payload bounds and reset PASS")
  }
}
