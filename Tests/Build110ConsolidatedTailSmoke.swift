// Appended to the production controller for tests with Apple platform mocks.
extension LiveController {
  @MainActor static func smokeConsolidated() async throws {
    var count = 0
    func check(_ condition: Bool, _ label: String) { precondition(condition, label); count += 1 }
    func parse(_ backend: LiveBackend, _ event: [String: Any]) throws -> [LiveEvent] {
      try backend.events(JSONSerialization.data(withJSONObject: event))
    }
    func failed(_ events: [LiveEvent]) -> Bool {
      guard events.count == 1, case .failure = events[0] else { return false }; return true
    }
    for type in ["session.input_transcript.delta", "session.output_transcript.delta"] {
      check(failed(try parse(.openAI,["type":type])), "missing delta")
      for value: Any in [NSNull(), 1, true, ["word"], [:]] {
        check(failed(try parse(.openAI,["type":type,"delta":value])), "malformed delta")
      }
      check(try parse(.openAI,["type":type,"delta":""]).isEmpty, "empty delta")
      check(try parse(.openAI,["type":type,"delta":"ciao"]) == (type.contains("input_") ? [.source("ciao")] : [.target("ciao")]), "valid delta")
    }
    for key in ["inputTranscription","outputTranscription"] {
      for value: Any in [NSNull(), 1, true, ["word"], "ciao", ["text":false], ["text":1], ["text":NSNull()], ["finished":1], ["finished":"true"]] {
        check(failed(try parse(.gemini,["serverContent":[key:value]])), "malformed Gemini transcript")
      }
      check(try parse(.gemini,["serverContent":[key:["finished":true]]]).isEmpty, "metadata-only")
      check(try parse(.gemini,["serverContent":[key:["text":"ciao","finished":false]]]) == (key.hasPrefix("input") ? [.source("ciao")] : [.target("ciao")]), "valid Gemini transcript")
    }
    for key in ["turnComplete","interrupted"] {
      for value: Any in [0,1,"true",NSNull(),[]] { check(failed(try parse(.gemini,["serverContent":[key:value]])), "malformed flag") }
      check(try parse(.gemini,["serverContent":[key:false]]).isEmpty, "false flag")
      check(try parse(.gemini,["serverContent":[key:true]]) == (key == "turnComplete" ? [.turnEnd] : [.interrupted]), "true flag")
    }
    check(failed(try parse(.gemini,["serverContent":true])), "invalid serverContent")
    check(try parse(.gemini,["usageMetadata":[:]]).isEmpty, "unknown optional metadata")
    check(try parse(.gemini,["serverContent":["inputTranscription":["text":"a"],"outputTranscription":["text":"b"],"turnComplete":true]]) == [.source("a"),.target("b"),.turnEnd], "combined event ordering")
    let t = ContinuousClock.now
    var tail = GeminiTailWindow()
    tail.noteTurnEnd(requested:false,now:t); tail.notePayload(now:t)
    check(tail.quietDeadline == nil && !tail.mayFinish(endSent:true,now:t.advanced(by:.seconds(50))), "old turn ignored")
    tail.noteTurnEnd(requested:true,now:t)
    check(!tail.mayFinish(endSent:false,now:t.advanced(by:.seconds(10))), "send completion required")
    check(!tail.mayFinish(endSent:true,now:t.advanced(by:.milliseconds(1999))), "quiet window")
    check(tail.mayFinish(endSent:true,now:t.advanced(by:.seconds(2))), "quiet boundary")
    tail.notePayload(now:t.advanced(by:.milliseconds(1500)))
    check(!tail.mayFinish(endSent:true,now:t.advanced(by:.seconds(3))), "late transcript extends")
    check(tail.mayFinish(endSent:true,now:t.advanced(by:.milliseconds(3500))), "extended boundary")
    // Actual controller: a boundary before local send completes stays pending;
    // when the send completes it opens a fresh quiet period.
    let c = LiveController(); c.active = true; c.ready = true; c.finishing = true; c.backend = .gemini
    c.endRequested = true; c.geminiTail.noteTurnEnd(requested:true,now:t.advanced(by:.seconds(-3)))
    c.startGeminiTailWait(id:c.generation)
    check(c.geminiTailTask == nil && c.active, "pre-send boundary does not close")
    c.endSent = true; c.geminiTail.notePayload(); c.startGeminiTailWait(id:c.generation)
    check(c.geminiTailTask != nil && c.active, "post-send quiet wait")
    let task = c.geminiTailTask!
    c.stop("manual")
    await task.value
    check(c.geminiTailTask == nil && !c.active && c.status == "manual", "cancel and retire")
    let d = LiveController(); d.active = true; d.ready = true; d.finishing = true; d.backend = .gemini
    d.endRequested = true; d.endSent = true; d.geminiTail.noteTurnEnd(requested:true,now:.now.advanced(by:.seconds(-3)))
    d.sourceCaption.append("late source"); d.targetCaption.append("late target")
    d.startGeminiTailWait(id:UUID()); check(d.geminiTailTask == nil, "stale generation")
    d.startGeminiTailWait(id:d.generation); let done = d.geminiTailTask!; await done.value
    check(!d.active && d.geminiTailTask == nil && d.source == "late source" && d.target == "late target", "bounded finish preserves captions")
    check(d.status.contains("完整性未确认"), "not falsely confirmed")
    print("PASS consolidated: \(count) protocol, monotonic tail and actual mocked controller assertions")
  }
}
@main struct ConsolidatedSmoke { @MainActor static func main() async throws { try await LiveController.smokeConsolidated() } }
