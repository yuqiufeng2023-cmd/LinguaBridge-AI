import Foundation
@main struct Smoke {
 static func main() {
  var count = 0
  func check(_ condition: @autoclosure () -> Bool, _ why: String) { precondition(condition(), why); count += 1 }
  let pair = RegionDynamicApplePair.resolve(source: "it-IT", target: "zh-CN")!
  for i in 0..<120 {
   let sid = UUID(), time = Double(i)*100 + 10
   var p = RegionNativeOCRPolicy(translationAllowed: true); p.activate()
   let a = p.reserve(now: time, pts: 1)!
   p.finish(a, text: "Buongiorno", now: time+0.1)
   check(p.liveCue(sessionID: sid, pair: pair, now: time+0.2) == nil, "need two frames")
   let b = p.reserve(now: time+1, pts: 2)!
   p.finish(b, text: "Buongiorno", now: time+1.1)
   let cue = p.liveCue(sessionID: sid, pair: pair, now: time+1.2)!
   var g = RegionNativeLiveGate()
   check(g.activate(sid), "activate")
   check(!g.activate(UUID()), "cannot replace session")
   check(g.begin(cue, foreground: false, now: time+1.2) == nil, "background denies")
   check(g.begin(cue, foreground: true, now: time+5.1) == nil, "stale denies")
   let w = g.begin(cue, foreground: true, now: time+1.2)!
   check(g.begin(cue, foreground: true, now: time+1.3) == nil, "single worker")
   let c = p.reserve(now: time+2, pts: 3)!
   p.finish(c, text: "Buongiorno", now: time+2.1)
   let refreshed = p.liveCue(sessionID: sid, pair: pair, now: time+2.2)!
   check(refreshed.matches(cue) && refreshed.capturedAt > cue.capturedAt, "same cue refresh")
   check(g.permits(w, current: refreshed, foreground: true, now: time+2.2), "still current")
   check(g.finish(w, current: refreshed, output: "早上好", foreground: true, now: time+2.2) == "早上好", "publish")
   check(g.caption?.text == "早上好", "caption")
   check(g.begin(refreshed, foreground: true, now: time+2.3) == nil, "no repeat")
   g.observe(refreshed, foreground: true, now: time+6.1)
   check(g.caption == nil, "expired caption")
   let d = p.reserve(now: time+3, pts: 4)!
   p.finish(d, text: "Arrivederci", now: time+3.1)
   check(p.liveCue(sessionID: sid, pair: pair, now: time+3.2) == nil, "new cue not stable")
   let e = p.reserve(now: time+4, pts: 5)!
   p.finish(e, text: "Arrivederci", now: time+4.1)
   let next = p.liveCue(sessionID: sid, pair: pair, now: time+4.2)!
   check(next.id != cue.id, "new identity")
   let w2 = g.begin(next, foreground: true, now: time+4.2)!
   g.observe(nil, foreground: true, now: time+4.3)
   check(!g.permits(w2, current: next, foreground: true, now: time+4.4), "revocation sticky")
   check(g.finish(w, current: next, output: "旧", foreground: true, now: time+4.4) == nil && g.running == w2, "old completion cannot release")
   g.revoke()
   check(!g.activate(UUID()) && g.running == w2, "cancel keeps slot")
   check(g.finish(w2, current: next, output: "再见", foreground: true, now: time+4.5) == nil && g.running == nil, "no late output")
   check(g.activate(UUID()), "new session after drain")
   check(g.begin(next, foreground: true, now: time+4.6) == nil, "wrong session")
  }
  for output in ["", "hello", "中文 LBPIP6E", String(repeating: "中", count: 1400)] {
   let sid = UUID(); let cue = RegionNativeLiveCue(id: UUID(), sessionID: sid, pair: pair, source: "Ciao", capturedAt: 1)
   var g = RegionNativeLiveGate(); check(g.activate(sid), "activate")
   let w = g.begin(cue, foreground: true, now: 1)!
   check(g.finish(w, current: cue, output: output, foreground: true, now: 2) == nil, "unsafe result")
   check(g.begin(cue, foreground: true, now: 2) == nil, "no automatic retry")
  }
  let sid = UUID(); var g = RegionNativeLiveGate(); check(g.activate(sid), "activate")
  let cue = RegionNativeLiveCue(id: UUID(), sessionID: sid, pair: pair, source: "Ciao", capturedAt: 1)
  let w = g.begin(cue, foreground: true, now: 1)!
  let late = RegionNativeLiveCue(id: cue.id, sessionID: sid, pair: pair, source: cue.source, capturedAt: 11)
  check(!g.permits(w, current: late, foreground: true, now: 11), "deadline independent of refresh")
  check(g.finish(w, current: late, output: "你好", foreground: true, now: 11) == nil, "deadline denies publish")
  var diag = RegionNativeOCRPolicy(); diag.activate()
  for i in 1...2 { let t = diag.reserve(now: Double(i), pts: Double(i))!; diag.finish(t, text: "Ciao", now: Double(i)+0.1) }
  check(diag.liveCue(sessionID: sid, pair: pair, now: 2.2) == nil, "diagnostic no text")
  print("PASS \(count) continuous translation assertions")
 }
}
