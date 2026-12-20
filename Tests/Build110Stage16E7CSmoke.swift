import Foundation
@main struct Smoke {
 static func main() {
  var checks = 0
  func check(_ condition: @autoclosure () -> Bool, _ why: String) { precondition(condition(), why); checks += 1 }
  let pair = RegionDynamicApplePair.resolve(source: "it-IT", target: "zh-CN")!
  let sid = UUID()
  func stable(_ enabled: Bool, text: String = "Buongiorno", at: Double = 10) -> RegionNativeOCRPolicy {
   var p = RegionNativeOCRPolicy(translationAllowed: enabled); p.activate()
   let a = p.reserve(now: at, pts: 1)!
   p.finish(a, text: text, now: at+0.1)
   let b = p.reserve(now: at+1, pts: 2)!
   p.finish(b, text: text, now: at+1.1)
   return p
  }
  var diag = stable(false)
  check(diag.stable(now: 11.1), "status-only remains stable")
  check(diag.takeTranslation(sessionID: sid, pair: pair, now: 11.1) == nil, "diagnostic cannot hand off")
  for text in ["LBPIP6E", "中文", "12345", String(repeating: "a", count: 513), ""] {
   var p = stable(true, text: text)
   check(p.takeTranslation(sessionID: sid, pair: pair, now: 11.1) == nil, "unsafe source")
  }
  for i in 0..<120 {
   let t = Double(i)*100 + 10
   var p = stable(true, at: t)
   let cue = p.takeTranslation(sessionID: sid, pair: pair, now: t+1.1)!
   check(cue.source == "Buongiorno" && cue.sessionID == sid && cue.pair == pair, "frozen cue")
   check(!p.active && !p.stable(now: t+1.1), "capture revoked")
   check(p.takeTranslation(sessionID: sid, pair: pair, now: t+1.2) == nil, "single take")
   check(p.reserve(now: t+2, pts: 3) == nil, "no more frames")
   var g = RegionNativeTranslationGate()
   check(!g.offer(cue, sessionID: UUID(), now: t+1.2), "wrong session")
   check(!g.offer(cue, sessionID: sid, now: t+5.1), "expired cue")
   check(g.offer(cue, sessionID: sid, now: t+1.2), "offer")
   check(!g.offer(cue, sessionID: sid, now: t+1.2), "no replacement")
   let work = g.begin(stopped: true, drained: true, foreground: true, now: t+1.3)!
   check(g.pending == nil && g.running == work, "consumed")
   check(g.begin(stopped: true, drained: true, foreground: true, now: t+1.4) == nil, "one work")
   check(g.permits(work, foreground: true, now: t+1.4), "publication authorization")
   check(!g.permits(work, foreground: false, now: t+1.4), "background deny")
   check(!g.permits(work, foreground: true, now: t+1.2), "clock reversal")
   check(!g.permits(work, foreground: true, now: t+11.4), "deadline")
   check(g.finish(work, output: "早上好", foreground: true, now: t+2) == "早上好", "valid result")
   check(g.finish(work, output: "早上好", foreground: true, now: t+2) == nil && g.running == nil, "no repeat")
   check(!g.offer(cue, sessionID: sid, now: t+2), "no session replay")
   for flags in [(false,true,true),(true,false,true),(true,true,false)] {
    var a = RegionNativeTranslationGate()
    check(a.offer(cue, sessionID: sid, now: t+1.2), "offer")
    check(a.begin(stopped: flags.0, drained: flags.1, foreground: flags.2, now: t+1.3) == nil && a.pending == nil, "failed preconditions consume")
   }
   var c = RegionNativeTranslationGate()
   check(c.offer(cue, sessionID: sid, now: t+1.2), "offer")
   let w = c.begin(stopped: true, drained: true, foreground: true, now: t+1.3)!
   c.cancel()
   check(c.running == w && !c.permits(w, foreground: true, now: t+2), "cancel retains slot")
   check(!c.offer(cue, sessionID: sid, now: t+2), "cancelled worker still owns slot")
   check(c.finish(w, output: "早上好", foreground: true, now: t+2) == nil && c.running == nil, "drain cancelled worker")
   var bad = stable(true, at: t)
   bad.rejectFrame(); check(bad.takeTranslation(sessionID: sid, pair: pair, now: t+1.2) == nil, "bad frame revokes cue")
   var busy = stable(true, at: t)
   _ = busy.reserve(now: t+2, pts: 3)
   check(busy.takeTranslation(sessionID: sid, pair: pair, now: t+2.1) == nil, "no stale take during OCR")
   var expired = stable(true, at: t)
   check(expired.takeTranslation(sessionID: sid, pair: pair, now: t+5.1) == nil, "expired take")
  }
  for result in ["", "hello", "中文 LBPIP6E", String(repeating: "中", count: 1366)] {
   var p = stable(true); let cue = p.takeTranslation(sessionID: sid, pair: pair, now: 11.1)!
   var g = RegionNativeTranslationGate(); check(g.offer(cue, sessionID: sid, now: 11.2), "offer")
   let w = g.begin(stopped: true, drained: true, foreground: true, now: 11.3)!
   check(g.finish(w, output: result, foreground: true, now: 12) == nil, "reject invalid result")
  }
  print("PASS \(checks) native one-shot handoff assertions (portable)")
 }
}
