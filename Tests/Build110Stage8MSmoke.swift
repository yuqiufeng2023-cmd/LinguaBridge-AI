import Foundation
@main struct Stage8MSmoke {
  static func main() throws {
    let ticket = UUID(), old = UUID()
    precondition(RegionTranslationAuthorization.ticketMatches(expected: ticket, presented: ticket))
    precondition(!RegionTranslationAuthorization.ticketMatches(expected: ticket, presented: old))
    precondition(!RegionTranslationAuthorization.ticketMatches(expected: nil, presented: ticket))
    let p = Provider(name: "fixture", base: "https://example.com/v1", model: "model-a", mode: .chat)
    let selected = FeatureTranslationEngine.cloud(p)
    var edited = p; edited.model = "model-b"
    let alternatives: [FeatureTranslationEngine?] = [nil, .apple, .cloud(edited), selected]
    for current in alternatives {
      for live in [false, true] {
        for foreground in [false, true] {
          precondition(RegionTranslationAuthorization.matches(expected: selected, current: current, live: live, foreground: foreground) == (current == selected && live && foreground))
        }
      }
    }
    precondition(RegionTranslationAuthorization.matches(expected: .apple, current: .apple, live: true, foreground: true))
    let c = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it")
    for state: RegionCaptureSnapshot.State in [.running, .paused, .wrongOrientation, .unavailable, .overlayDetected, .stopped] {
      var l = RegionCaptureLifecycle()
      let outcome = l.observe(expected: c, actual: c, snapshot: .init(id: c.id, time: 100, state: state, text: ""), now: 100, uptime: 100)
      precondition(RegionTranslationAuthorization.matches(expected: selected, current: selected, live: outcome == .live, foreground: true) == (state == .running))
    }
    print("PASS Stage 8M: single-use ticket identity, full engine identity, missing provider, foreground and live approval, all six capture states")
  }
}
