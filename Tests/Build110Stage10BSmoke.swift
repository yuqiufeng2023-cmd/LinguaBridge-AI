import Foundation

@main struct Build110Stage10BSmoke {
  static func main() throws {
    let quiet = Data(repeating: 0, count: 960)
    let voiced = Data((0..<480).flatMap { i -> [UInt8] in
      let n = UInt16(bitPattern: i % 2 == 0 ? Int16(300) : Int16(-300))
      return [UInt8(truncatingIfNeeded: n), UInt8(truncatingIfNeeded: n >> 8)]
    })
    let vad: ([Int16]) -> Bool? = { $0.contains { $0 != 0 } }
    let idle = Data(repeating: 0, count: 4800)
    // All possible alignments within a 100 ms transport frame, including
    // two 20 ms windows straddling a transport boundary. Check exact PCM.
    var framesChecked = 0
    for cycle in 0..<1000 {
      var gate = LockedSpeechGate()
      let offset = cycle % 5 + 10
      var windows = Array(repeating: quiet, count: 45)
      windows[offset] = voiced; windows[offset + 1] = voiced
      var sent = Data(), commits = 0
      for i in stride(from: 0, to: windows.count, by: 5) {
        let frame = windows[i..<i+5].reduce(into: Data()) { $0.append($1) }
        let out = try gate.append(frame, activity: vad)
        framesChecked += 1
        if i+5 < offset+2+15 { precondition(out.frames.isEmpty && !out.commit) }
        for item in out.frames { sent.append(item) }
        if out.commit {
          precondition(gate.voiceBytes == 1920 && gate.maxRMS >= 300)
          precondition(gate.sentBytes == sent.count)
          commits += 1; gate.committed()
        }
      }
      precondition(commits == 1 && sent.range(of: voiced + voiced) != nil)
      precondition(gate.finishIdleTail().isEmpty)
      gate.discardIdleTail()
      precondition(sent.count + gate.discardedBytes == windows.count * 960)
    }
    // A single impulse, two nonadjacent windows, and VAD hangover on digital
    // silence are not eligible for the new automatic short reply path.
    for candidate in [voiced + quiet + quiet + quiet + quiet,
                      voiced + quiet + voiced + quiet + quiet, idle] {
      var gate = LockedSpeechGate()
      let out = try gate.append(candidate, activity: vad)
      precondition(out.frames.isEmpty && !out.commit)
      for _ in 0..<20 {
        let r = try gate.append(idle, activity: { _ in true })
        precondition(r.frames.isEmpty && !r.commit)
      }
      precondition(gate.finishIdleTail().isEmpty)
      gate.discardIdleTail()
      precondition(gate.discardedBytes == 21 * idle.count)
    }
    // Normal 60 ms admission must not be delayed by short-reply confirmation.
    var regular = LockedSpeechGate()
    let out = try regular.append(voiced + voiced + voiced + quiet + quiet, activity: vad)
    precondition(out.frames.count == 1 && !out.commit && regular.voiceBytes == 2880)
    // Explicit stop still rescues without waiting for silence.
    var stop = LockedSpeechGate()
    let two = voiced + voiced + quiet + quiet + quiet
    let pending = try stop.append(two, activity: vad)
    precondition(pending.frames.isEmpty && !pending.commit)
    precondition(stop.finishIdleTail() == [two])
    precondition(stop.finishIdleTail().isEmpty)
    // Fallback energy classifier must also recognize a synthetic short reply.
    var fallback = LockedSpeechGate(), count = 0
    _ = try fallback.append(two)
    for _ in 0..<5 {
      let r = try fallback.append(idle)
      if r.commit { count += 1; fallback.committed() }
    }
    precondition(count == 1)
    // Repeated short replies in one session, including new speech while the
    // previous candidate is awaiting silence. The regular gate wins if it
    // obtains 60 ms evidence. Preserve exact capture/send/discard accounting.
    var session = LockedSpeechGate(), totalSent = 0, totalCaptured = 0, totalCommits = 0
    for _ in 0..<100 {
      for frame in [idle, two, idle, idle, idle, idle] {
        let r = try session.append(frame, activity: vad)
        totalCaptured += frame.count
        totalSent += r.frames.reduce(0) { $0 + $1.count }
        if r.commit { totalCommits += 1; session.committed() }
      }
    }
    session.discardIdleTail()
    precondition(totalCommits == 100 && totalSent + session.discardedBytes == totalCaptured)
    var extending = LockedSpeechGate()
    _ = try extending.append(two, activity: vad)
    let next = try extending.append(voiced + quiet + quiet + quiet + quiet, activity: vad)
    precondition(next.frames == [two, voiced + quiet + quiet + quiet + quiet] && !next.commit)
    print("PASS 10B: 100 consecutive short replies in one session, normal gate wins on resumed speech")
    print("PASS 10B: 1000 short-reply sessions, \(framesChecked) frames; alignment, exact PCM/accounting, silence, click, nonadjacent windows, normal admission, manual stop and energy fallback")
  }
}
