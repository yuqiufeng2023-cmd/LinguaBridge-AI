// Compiled beside the extracted exact controller with synthetic Apple API objects.
extension SpeechController {
  @MainActor static func runStage16D6() async throws {
    var checks = 0
    func check(_ condition: @autoclosure () -> Bool, _ label: String) {
      precondition(condition(), label); checks += 1
    }
    func wait(_ condition: @escaping @MainActor () -> Bool) async throws {
      for _ in 0..<100 {
        if condition() { return }
        try await Task.sleep(nanoseconds: 2_000_000)
      }
      fatalError("callback not received")
    }
    AVAudioApplication.granted = true
    let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, channels: 1, interleaved: false)!
    func frame(_ count: UInt32, _ tag: Int16) -> AVAudioPCMBuffer {
      let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
      b.fillTestPCM(count, tag: tag); return b
    }
    for value: Int16 in [0, 1, -1, 32, -32, 33, -33, 100, -100, .min, .max] {
      check(SpeechCaptureActivity.isQuiet(frame(1024, value), channels: 1) == (abs(Int(value)) <= 32), "PCM threshold \(value)")
    }
    let floatFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
    let floats = AVAudioPCMBuffer(pcmFormat: floatFormat, frameCapacity: 1024)!
    for (sample, expected) in [(Float(0), true), (0.001, true), (-0.001, true), (0.0011, false), (-0.0011, false), (.nan, false), (.infinity, false)] {
      var samples = Array(repeating: Float(0), count: 1024); samples[997] = sample
      floats.fillTestFloatPCM(samples)
      check(SpeechCaptureActivity.isQuiet(floats, channels: 1) == expected, "float PCM peak and nonfinite sample")
    }
    let unknown = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
    unknown.frameLength = 1024
    check(!SpeechCaptureActivity.isQuiet(unknown, channels: 1), "unknown format not quiet")
    check(!SpeechCaptureActivity.isQuiet(frame(1024, 0), channels: 0), "invalid channel count")
    let activity = SpeechCaptureActivity()
    for i in 1...100 {
      activity.record(now: Double(i) * 0.02, duration: 0.02, quiet: true)
      check(abs(activity.snapshot().quietDuration - Double(i)*0.02) < 0.00001, "quiet measured from captured duration")
    }
    activity.record(now: 2.02, duration: 0.02, quiet: false)
    check(activity.snapshot().quietDuration == 0 && activity.snapshot().lastNonQuiet == 2.02, "active PCM resets quiet")
    activity.record(now: 2.04, duration: 0.02, quiet: true)
    activity.record(now: 3, duration: 0.02, quiet: true)
    check(activity.snapshot().quietDuration == 0.02, "gap breaks quiet continuity")
    activity.record(now: 2, duration: 0.02, quiet: true)
    check(activity.snapshot().lastCapture == 3 && activity.snapshot().quietDuration == 0.02, "stale timestamp rejected")
    activity.resetQuiet(); check(activity.snapshot().quietDuration == 0 && activity.snapshot().lastCapture == 3, "recognizer rotates without resetting capture clock")
    activity.record(now: 4, duration: .nan, quiet: true)
    check(activity.snapshot().lastCapture == 3, "invalid duration rejected")
    let c = SpeechController(); var turns: [String] = []
    await c.start(locale: "it-IT", autoSegment: true, silence: 1.5) { turns.append($0) }
    let r = c.recognizer!, old = c.req!, start = c.captureStartedAt
    r.emit(.init("Vorrei parlare")); try await wait { c.text == "Vorrei parlare" }
    c.textProgressAt = start
    for i in 1...100 {
      let now = start + Double(i) * 0.1
      c.activity.record(now: now, duration: 0.1, quiet: false)
      c.checkCapture(now: now)
      check(c.recording && !c.ending && old.endCalls == 0, "stagnant text but active mic cannot cut")
    }
    // Blank intermediate callback must not erase the existing partial.
    r.emit(.init("  ")); try await Task.sleep(nanoseconds: 10_000_000)
    check(c.text == "Vorrei parlare", "empty partial preserved")
    for i in 1...14 { c.activity.record(now: start+10+Double(i)*0.1, duration: 0.1, quiet: true) }
    c.checkCapture(now: start+11.4)
    check(!c.ending, "less than configured actual silence")
    c.activity.record(now: start+11.5, duration: 0.1, quiet: true)
    c.checkCapture(now: start+11.5)
    check(c.rotationPending && c.ending && old.endCalls == 1, "real quiet plus text pause rotates")
    check(c.requestRouter.append(frame(100, 100)), "buffer next sentence")
    r.emit(.init("Vorrei parlare", final: true)); try await wait { turns.count == 1 }
    check(turns == ["Vorrei parlare"] && c.req !== old && c.req!.appended == [100], "ordered handoff")
    check(c.activity.snapshot().quietDuration == 0, "new recognizer needs new quiet")
    c.cancel(); check(!c.recording && c.captureWatchTask == nil, "watch cancelled")
    // No PCM callbacks: both manual and continuous modes stop and preserve partial.
    for auto in [false, true] {
      let x = SpeechController(); var submitted = 0
      await x.start(locale: "it-IT", autoSegment: auto) { _ in submitted += 1 }
      // This scenario drives checkCapture on a synthetic clock. The real
      // 250ms watch task reads the wall clock and would race the synthetic
      // deadline under CI load, so isolate the policy check from it.
      x.captureWatchTask?.cancel()
      x.recognizer!.emit(.init("Una frase")); try await wait { x.text == "Una frase" }
      x.checkCapture(now: x.captureStartedAt + 3.99)
      check(x.recording, "before capture deadline")
      // +4.001, not +4: (start + 4) - start can round to just under 4 in
      // Double arithmetic for some captureStartedAt values, which would
      // leave the >= 4 watchdog unfired. 1ms past the deadline is the
      // same policy assertion without the floating-point boundary.
      x.checkCapture(now: x.captureStartedAt + 4.001)
      try await wait { !x.recording }
      check(submitted == 0 && x.takeInterruptedText() == "Una frase" && x.error.contains("4秒"), "capture watchdog preserves draft, no paid submission")
    }
    // Actual tap fixture exercises energy monitor wiring, not just policy.
    let tapped = SpeechController()
    await tapped.start(locale: "it-IT") { _ in fatalError("unexpected completion") }
    tapped.engine.inputNode.testTap!(frame(1024, 100), AVAudioTime())
    check(tapped.activity.snapshot().lastCapture != nil && tapped.activity.snapshot().lastNonQuiet != nil, "tap observes PCM")
    check(tapped.req!.appended == [1024], "quiet detector does not discard PCM")
    tapped.cancel()
    // A stagnant recognizer is advisory, not a cut; new text clears only this warning.
    let stalled = SpeechController()
    await stalled.start(locale: "it-IT", autoSegment: true) { _ in fatalError("unexpected submission") }
    let t = stalled.captureStartedAt
    stalled.activity.record(now: t+21, duration: 0.02, quiet: false)
    stalled.textProgressAt = t
    stalled.checkCapture(now: t+21)
    check(stalled.recording && !stalled.ending && stalled.warning == Self.recognitionStallWarning, "no text progress warning only")
    stalled.recognizer!.emit(.init("Finalmente")); try await wait { stalled.text == "Finalmente" }
    check(stalled.warning.isEmpty, "new result clears stall warning")
    stalled.cancel()
    // Actual controller watchdog: one automatic rotation; next stall stops
    // without auto-submitting a second unconfirmed manual/continuous draft.
    let recovering = SpeechController(); var recoveredTurns: [String] = []
    await recovering.start(locale: "it-IT", autoSegment: true) { recoveredTurns.append($0) }
    let firstRec = recovering.recognizer!, firstReq = recovering.req!, began = recovering.captureStartedAt
    for j in 0...40 { recovering.activity.record(now: began+31+Double(j)*0.1, duration: 0.1, quiet: false) }
    recovering.textProgressAt = began
    // +35.001: same floating-point boundary guard as the capture deadline
    // above; (began + 35) - began can round to just under the policy's
    // >= 35 stall threshold.
    recovering.checkCapture(now: began+35.001)
    check(recovering.recording && recovering.rotationPending && recovering.stallRecoveryUsed, "automatic stall recovery")
    check(recovering.requestRouter.append(frame(106, 100)), "fresh PCM buffered during recovery")
    recovering.finishOrSalvage(recovering.sessionID, failure: "timeout fixture")
    check(recovering.recording && recovering.req !== firstReq && recovering.req!.appended == [106] && recoveredTurns.isEmpty, "only new PCM is replayed")
    let nextStart = recovering.textProgressAt
    let secondDeadline = max(began+40, nextStart+35)
    for j in 0...40 { recovering.activity.record(now: secondDeadline-4+Double(j)*0.1, duration: 0.1, quiet: false) }
    recovering.checkCapture(now: secondDeadline + 0.001)
    try await wait { !recovering.recording }
    check(!recovering.error.isEmpty && recoveredTurns.isEmpty, "second stall stops without endless retry")
    firstRec.emit(.init("obsolete", final: true))
    try await Task.sleep(nanoseconds: 10_000_000)
    check(recoveredTurns.isEmpty, "retired callback ignored")
    let manualStall = SpeechController(); var manualOutputs = 0
    await manualStall.start(locale: "it-IT") { _ in manualOutputs += 1 }
    manualStall.recognizer!.emit(.init("Testo parziale")); try await wait { manualStall.text == "Testo parziale" }
    let manualStart = manualStall.textProgressAt
    manualStall.activity.record(now: manualStart+35, duration: 0.02, quiet: false)
    manualStall.checkCapture(now: manualStart+35)
    check(manualStall.recording, "single sound after quiet cannot stop recording")
    for j in 1...40 { manualStall.activity.record(now: manualStart+35+Double(j)*0.1, duration: 0.1, quiet: false) }
    manualStall.checkCapture(now: manualStart+39)
    check(!manualStall.recording && manualStall.takeInterruptedText() == "Testo parziale" && manualOutputs == 0, "manual stall saves unconfirmed draft")
    // Empty final on an unrequested service termination is not confirmed or translated.
    let empty = SpeechController(); var emptySubmissions = 0
    await empty.start(locale: "it-IT") { _ in emptySubmissions += 1 }
    empty.recognizer!.emit(.init("Un testo")); try await wait { empty.text == "Un testo" }
    empty.recognizer!.emit(.init("", final: true)); try await wait { !empty.recording }
    check(emptySubmissions == 0 && empty.takeInterruptedText() == "Un testo" && !empty.error.isEmpty, "unexpected empty final preserves unconfirmed draft")
    // Old segment finalization failure with no text must not erase unsent tail.
    for stopDuringRotation in [false, true] {
      let x = SpeechController(); var outputs: [String] = []
      await x.start(locale: "it-IT", autoSegment: true) { outputs.append($0) }
      let rec = x.recognizer!, oldRequest = x.req!
      check(x.requestRouter.append(frame(101, 100)), "old PCM")
      x.rotateSegment()
      check(x.requestRouter.append(frame(102, 120)), "unsent tail")
      if stopDuringRotation { x.stop() }
      x.finishOrSalvage(x.sessionID, failure: "timeout fixture")
      check(x.recording && x.req !== oldRequest && oldRequest.appended == [101] && x.req!.appended == [102], "timeout forwards only unsent PCM")
      check(outputs.isEmpty && !x.warning.isEmpty, "old unconfirmed audio not translated")
      if stopDuringRotation { check(x.req!.endCalls == 1, "tail request ended") }
      rec.emit(.init("Ultima frase", final: true)); try await wait { outputs.count == 1 }
      check(outputs == ["Ultima frase"], "tail recognized once")
      x.cancel()
    }
    let ordinary = SpeechController(); var ordinaryTurns: [String] = []
    await ordinary.start(locale: "it-IT") { ordinaryTurns.append($0) }
    let o = ordinary.recognizer!, gate = ordinary.inputGate
    o.emit(.init("Ciao")); try await wait { ordinary.text == "Ciao" }
    check(gate.beginInput(), "in flight before stop")
    ordinary.stop(); o.emit(.init("Ciao", final: true)); try await wait { ordinary.deferredFinal }
    check(ordinary.recording && ordinaryTurns.isEmpty && !ordinary.warning.isEmpty, "ordinary final waits for admitted callback and warns")
    gate.endInput(); try await wait { !ordinary.recording }
    check(ordinaryTurns == ["Ciao"], "ordinary final delivered once after drain")
    print("PASS Stage16D6: \(checks) assertions (exact controller; synthetic PCM and recognition callbacks)")
  }
}
@main struct Build110Stage16D6Smoke {
  @MainActor static func main() async throws { try await SpeechController.runStage16D6() }
}
