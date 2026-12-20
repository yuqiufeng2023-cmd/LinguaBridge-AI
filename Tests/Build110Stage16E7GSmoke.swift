import Foundation
@main struct Smoke {
  static func main() {
    var count = 0
    func check(_ condition: @autoclosure () -> Bool, _ why: String) { precondition(condition(), why); count += 1 }
    for mask in 0..<16 {
      let b = (0..<4).map { mask & (1 << $0) != 0 }
      check(RegionNativePiPPolicy.canKeep(foreground: b[0], sessionAllowed: b[1], backgroundGranted: b[2], systemActive: b[3]) == (b[1] && (b[0] || (b[2] && b[3]))), "foreground and confirmed background")
    }
    let pair = RegionDynamicApplePair.resolve(source: "it-IT", target: "zh-CN")!
    for i in 0..<100 {
      let now = Double(i)*100 + 1, session = UUID(), renderer = UUID(), other = UUID()
      let cue = RegionNativeLiveCue(id: UUID(), sessionID: session, pair: pair, source: "Ciao", capturedAt: now)
      var gate = RegionNativeLiveGate(); check(gate.activate(session), "session")
      check(gate.renderCue(current: cue, session: session, renderer: renderer, allowed: true, now: now) == nil, "no translation yet")
      let work = gate.begin(cue, foreground: true, now: now)!
      check(gate.finish(work, current: cue, output: "你好", foreground: true, now: now+0.1) == "你好", "translate once")
      let fresh = gate.renderCue(current: cue, session: session, renderer: renderer, allowed: true, now: now+0.2)!
      check(fresh.run.sessionID == session && fresh.generation == session && fresh.rendererID == renderer && fresh.cueID == cue.id && fresh.text == "你好", "identity")
      check(gate.renderCue(current: cue, session: other, renderer: renderer, allowed: true, now: now+0.2) == nil, "wrong root session")
      check(gate.renderCue(current: cue, session: session, renderer: renderer, allowed: false, now: now+0.2) == nil, "revoked authorization")
      check(gate.renderCue(current: nil, session: session, renderer: renderer, allowed: true, now: now+0.2) == nil, "no current frame")
      check(gate.renderCue(current: cue, session: session, renderer: renderer, allowed: true, now: now+4.001) == nil, "expired frame without polling")
      check(gate.renderCue(current: cue, session: session, renderer: renderer, allowed: true, now: now-0.1) == nil, "clock rollback")
      for bad in [Double.nan, Double.infinity] { check(gate.renderCue(current: cue, session: session, renderer: renderer, allowed: true, now: bad) == nil, "invalid clock") }
      let changed = RegionNativeLiveCue(id: UUID(), sessionID: session, pair: pair, source: "Ciao", capturedAt: now+0.3)
      check(gate.renderCue(current: changed, session: session, renderer: renderer, allowed: true, now: now+0.3) == nil, "same text new cue cannot reuse")
      let refreshed = RegionNativeLiveCue(id: cue.id, sessionID: session, pair: pair, source: cue.source, capturedAt: now+3)
      check(gate.renderCue(current: refreshed, session: session, renderer: renderer, allowed: true, now: now+4.5) == fresh, "same fresh cue identity")
      let wrongSource = RegionNativeLiveCue(id: cue.id, sessionID: session, pair: pair, source: "Arrivederci", capturedAt: now+3)
      check(gate.renderCue(current: wrongSource, session: session, renderer: renderer, allowed: true, now: now+3) == nil, "changed source")
      let wrongSession = RegionNativeLiveCue(id: cue.id, sessionID: other, pair: pair, source: cue.source, capturedAt: now+3)
      check(gate.renderCue(current: wrongSession, session: session, renderer: renderer, allowed: true, now: now+3) == nil, "wrong producer session")
      var render = RegionLiveRenderGate(); check(render.select(fresh), "select")
      check(render.permits(fresh, current: fresh, allowed: true), "enqueue current")
      check(!render.permits(fresh, current: nil, allowed: true), "recheck changed producer")
      check(!render.permits(fresh, current: fresh, allowed: false), "recheck revoked")
      check(gate.begin(refreshed, foreground: true, now: now+3) == nil, "renderer never causes repeat translation")
      gate.revoke(); check(gate.renderCue(current: refreshed, session: session, renderer: renderer, allowed: true, now: now+3) == nil, "cancel clears")
      check(gate.activate(other), "new session")
      check(gate.renderCue(current: refreshed, session: session, renderer: renderer, allowed: true, now: now+3) == nil, "old renderer no new session")
      check(RegionDynamicAppleText.source("LBPIP6E Ciao") == nil && RegionDynamicAppleText.source("你好 Ciao") == nil, "marker/CJK rejection")
    }
    print("PASS \(count) native PiP authorization and current-caption assertions")
  }
}
