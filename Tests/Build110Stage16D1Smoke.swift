import Foundation

@main struct Build110Stage16D1Smoke {
  static func main() throws {
    var checks = 0
    func check(_ condition: Bool, _ label: String) {
      precondition(condition, label); checks += 1
    }
    func frame(_ sample: (Int) -> Int16) -> Data {
      Data((0..<2400).flatMap { i -> [UInt8] in
        let n = UInt16(bitPattern: sample(i))
        return [UInt8(truncatingIfNeeded: n), UInt8(truncatingIfNeeded: n >> 8)]
      })
    }
    let quiet = frame { _ in 0 }
    let dc = frame { _ in 100 }
    let steady = frame { $0 % 2 == 0 ? 20 : -20 }
    let strong = frame { $0 % 2 == 0 ? 300 : -300 }
    // Synthetic 200 Hz weak waveform, not recorded speech.
    func weak(_ amplitude: Double) -> Data {
      frame { Int16((amplitude * sin(2 * Double.pi * Double($0) / 120)).rounded()) }
    }
    for amp in [16.0, 20, 24, 28, 32] {
      for useVAD in [false, true] {
        let activity: (([Int16]) -> Bool?)? = useVAD ? { _ in false } : nil
        var gate = LockedSpeechGate(), submitted = 0, captured = 0, commits = 0
        // Unclassified weak energy must not progressively raise the floor.
        for pcm in Array(repeating: steady, count: 40) + Array(repeating: weak(amp), count: 5) + Array(repeating: quiet, count: 15) {
          let result = try gate.append(pcm, activity: activity)
          captured += pcm.count
          submitted += result.frames.reduce(0) { $0 + $1.count }
          if result.commit {
            check(gate.hasSignal, "weak signal metadata")
            check(gate.maxRMS >= 10, "weak RMS")
            check(gate.sentBytes <= LockedAudioBoundary.maxTurnBytes, "turn cap")
            commits += 1; gate.committed()
          }
        }
        check(commits == 1, "weak utterance must be admitted and committed")
        check(submitted >= 5 * weak(amp).count, "weak audio uploaded")
        gate.discardIdleTail()
        check(captured == submitted + gate.discardedBytes, "capture accounting")
      }
    }
    var gate = LockedSpeechGate()
    for _ in 0..<20 {
      let out = try gate.append(quiet, activity: { _ in true })
      check(out.frames.isEmpty && !out.commit, "VAD hangover on silence")
    }
    for _ in 0..<8 {
      let out = try gate.append(dc)
      check(out.frames.isEmpty && !out.commit, "DC rejection")
    }
    for i in 1...8 {
      let out = try gate.append(steady)
      check(out.frames.isEmpty && !out.commit, "stationary weak background")
      check(gate.weakInputWarning == (i >= 6), "weak-input warning threshold")
    }
    let opened = try gate.append(strong)
    check(opened.frames.count == 9, "800 ms pre-roll plus current frame")
    check(opened.frames == Array(repeating: steady, count: 8) + [strong], "pre-roll exact PCM")
    check(!gate.weakInputWarning && gate.hasSignal, "warning clears when admitted")
    gate.committed()
    check(!gate.hasSignal && !gate.weakInputWarning, "commit resets metadata")
    // Retained short candidate is rescued once, and isolated impulse is not.
    let w = weak(24)
    let candidate = Data(w.prefix(1920)) + Data(repeating: 0, count: 2880)
    var tail = LockedSpeechGate()
    let held = try tail.append(candidate)
    check(held.frames.isEmpty && !held.commit, "40 ms is held")
    check(tail.finishIdleTail() == [candidate] && tail.hasSignal, "weak short reply rescue")
    check(tail.finishIdleTail().isEmpty, "no duplicate rescue")
    var impulse = LockedSpeechGate()
    _ = try impulse.append(Data(w.prefix(960)) + Data(repeating: 0, count: 3840))
    for _ in 0..<10 { _ = try impulse.append(quiet) }
    check(impulse.finishIdleTail().isEmpty, "single weak click not rescued")
    print("PASS Stage16D1: \(checks) assertions; synthetic weak audio, injected VAD, stationary/DC rejection, pre-roll, short tail, accounting and diagnostic state (no native VAD or microphone)")
  }
}
