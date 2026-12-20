import Foundation

@main struct Stage16I2ASmoke {
  static func main() throws {
    var count = 0
    func check(_ condition: Bool, _ label: String) {
      precondition(condition, label); count += 1
    }
    func parse(_ backend: LiveBackend, _ event: [String: Any]) throws -> [LiveEvent] {
      try backend.events(JSONSerialization.data(withJSONObject: event), expectedTarget: "it")
    }
    func failed(_ events: [LiveEvent]) -> Bool {
      guard case .failure = events.first else { return false }; return events.count == 1
    }
    let payloads: [LiveEvent] = [.source("你好"), .target("ciao"), .audio(Data([0,1])), .interrupted, .turnEnd]
    let controls: [LiveEvent] = [.ready, .closed, .failure("fixture")]
    for event in payloads + controls {
      check(LiveNativeInboundPolicy.accepts(event, ready: true), "ready event")
      check(LiveNativeInboundPolicy.accepts(event, ready: false) == controls.contains(event), "pre-ready event")
    }
    let badValues: [Any] = [true, false, NSNull(), "24000", "1", [24000], ["rate":24000], 0, -1, 0.5, 1.5, 48000]
    for field in ["sample_rate", "channels"] {
      for value in badValues {
        for delta in ["AAE=", ""] {
          let parsed = try parse(.openAI, ["type":"session.output_audio.delta", "delta":delta, field:value])
          check(failed(parsed), "invalid explicit metadata \(field)")
        }
      }
    }
    for fields: [String:Any] in [[:], ["sample_rate":24000], ["channels":1], ["sample_rate":24000,"channels":1]] {
      var event = fields; event["type"] = "session.output_audio.delta"; event["delta"] = "AAE="
      check(try parse(.openAI,event) == [.audio(Data([0,1]))], "valid audio")
      event["delta"] = ""; check(try parse(.openAI,event).isEmpty, "valid empty audio")
    }
    for value: Any in [NSNull(), true, false, 1, "", [1], "{}"] {
      check(failed(try parse(.gemini,["setupComplete":value])), "malformed setupComplete")
    }
    check(try parse(.gemini,["setupComplete":[:]]) == [.ready], "valid setupComplete")
    // Fix 2 closes the previously deferred bare-ack and planned-disconnect cases.
    check(failed(try parse(.openAI,["type":"session.updated"])), "OpenAI bare ack rejected")
    check(try parse(.openAI,["type":"session.updated","session":["type":"translation","audio":["output":["language":"it"]]]]) == [.ready], "OpenAI matching target")
    check(try parse(.gemini,["goAway":["timeLeft":"10s"]]) == [.goAway(10)], "planned disconnect")
    print("PASS: \(count) Stage16I2A inbound protocol assertions")
  }
}
