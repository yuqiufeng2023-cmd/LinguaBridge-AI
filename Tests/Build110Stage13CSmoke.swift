import Foundation

@main struct Build110Stage13CSmoke {
  static func main() throws {
    let quiet = Data(repeating: 0, count: 960)
    let voice = Data((0..<480).flatMap { i -> [UInt8] in
      let n = UInt16(bitPattern: i % 2 == 0 ? Int16(300) : Int16(-300))
      return [UInt8(truncatingIfNeeded: n), UInt8(truncatingIfNeeded: n >> 8)]
    })
    let silent = quiet + quiet + quiet + quiet + quiet
    let spoken = voice + voice + voice + voice + voice
    let vad: ([Int16]) -> Bool? = { $0.contains { $0 != 0 } }
    for _ in 0..<20 {
      var normal = LockedAudioBoundary(), hesitant = LockedAudioBoundary()
      for i in 1...60 {
        let a = try normal.append(spoken, activity: vad)
        let b = try hesitant.append((21...23).contains(i) ? silent : spoken, activity: vad)
        precondition(!a && !b)
      }
      for i in 1...5 {
        if i <= 3 { let a = try normal.append(silent, activity: vad); precondition(a == (i == 3)) }
        let b = try hesitant.append(silent, activity: vad); precondition(b == (i == 5))
      }
      hesitant.reset(keepNoise: true)
      for i in 1...63 { let cut = try hesitant.append(i <= 60 ? spoken : silent, activity: vad); precondition(cut == (i == 63)) }
      var cap = LockedAudioBoundary()
      for i in 1...120 { let cut = try cap.append((11...13).contains(i) ? silent : spoken, activity: vad); precondition(cut == (i == 120)) }
    }
    // A partial terminal frame can push the short reply out of the three-frame
    // count even though the retained PCM and contiguous evidence still exist.
    var rescued = 0
    for n in 1...4 {
      var gate = LockedSpeechGate()
      let first = quiet + quiet + quiet + voice + voice
      let partial = Data(repeating: 0, count: n * 2)
      let all = [first, silent, silent, partial]
      for pcm in all { let out = try gate.append(pcm, activity: vad); precondition(out.frames.isEmpty && !out.commit) }
      precondition(gate.voiceBytes == 0)
      let out = gate.finishIdleTail()
      precondition(out == all && gate.voiceBytes == 1920 && gate.maxRMS >= 300)
      precondition(gate.finishIdleTail().isEmpty)
      gate.committed(); gate.discardIdleTail()
      precondition(out.reduce(0) { $0 + $1.count } + gate.discardedBytes == all.reduce(0) { $0 + $1.count })
      rescued += 1
    }
    for first in [silent, quiet + quiet + quiet + quiet + voice, quiet + voice + quiet + voice + quiet] {
      var gate = LockedSpeechGate()
      for pcm in [first, silent, silent, Data(repeating: 0, count: 2)] { let out = try gate.append(pcm, activity: vad); precondition(out.frames.isEmpty && !out.commit) }
      precondition(gate.finishIdleTail().isEmpty)
    }
    print("PASS 13C: 20 repetitions of normal/hesitant pause, reset and hard cap; \(rescued) retained partial-stop rescues; silence, single click, separated impulses and PCM accounting")
  }
}
