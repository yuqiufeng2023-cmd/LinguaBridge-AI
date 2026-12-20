import Foundation
@main struct Stage7CSmoke {
  static func main() {
    for a in -1...4 {
      for v in -1...4 {
        precondition(LiveMediaKind.audio.accepts(audioTracks: a, videoTracks: v) == (a == 1 && v == 0))
        precondition(LiveMediaKind.video.accepts(audioTracks: a, videoTracks: v) == (a == 1 && v > 0))
      }
    }
    let suffixes = ["From", "To", "Engine", "LocalSpeech"]
    let video = suffixes.map { LiveMediaKind.video.settingKey($0) }
    let audio = suffixes.map { LiveMediaKind.audio.settingKey($0) }
    precondition(video == ["liveVideoAudioFromV110", "liveVideoAudioToV110", "liveVideoAudioEngineV110", "liveVideoAudioLocalSpeechV110"])
    precondition(Set(video + audio).count == 8)
    let total = LiveVideoWindow.duration(24 * 3600 + 0.125)!
    var pos = 0, count = 0
    while let window = LiveVideoWindow.next(at: pos, total: total) {
      precondition(window.startMS == pos && window.endMS > pos)
      pos = window.endMS; count += 1
    }
    precondition(pos == total && count == 7201)
    print("Stage 7C: independent media track policy, settings keys, 24-hour rolling timeline PASS")
  }
}
