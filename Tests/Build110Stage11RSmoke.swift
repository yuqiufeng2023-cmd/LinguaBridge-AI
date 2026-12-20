import Foundation
@main struct Build110Stage11RSmoke {
  static func main() {
    typealias T = RegionDynamicAppleText
    typealias P = RegionDynamicPageState
    let run = RegionCaptureRun(sessionID: UUID(), segmentID: UUID())
    let cue = RegionDynamicAppleCue(run: run, cueID: UUID(), source: "Andiamo in centro")
    var complete = 0, abbreviated = 0
    for n in 1...300 {
      let raw = String(repeating: "中", count: n)
      let text = T.target(raw)!
      precondition(text.count == min(240,n))
      precondition(text.hasSuffix("…") == (n > 240))
      precondition(T.target(text) == text)
      let caption = RegionDynamicAppleCaption(cue: cue, text: text)
      for capacity in [1, 15, 30, 45, 60, 90, 120, 300] {
        var state = P(); state.select(caption, font: 32) { $0.count <= capacity }
        state.select(caption, font: 32) { _ in fatalError("unchanged cue/font replanned") }
        var pages: [String] = []
        for i in 0..<4 {
          let t = Double(i * 10 + 1)
          let (j, page) = state.proposed(at: t)!
          if j != i { break }
          precondition(page.count <= 120 && P.safePages([page]))
          precondition(state.permits(caption,index:j,text:page,at:t))
          precondition(!state.permits(caption,index:j,text:page+"x",at:t))
          pages.append(page); state.didEnqueue(j,at:t,enqueuedAt:t+0.1)
        }
        if pages.joined() == text { complete += 1 }
        else { precondition(pages == [T.preview(text)!]); abbreviated += 1 }
        state.select(nil, font: 32) { _ in true }
        precondition(state.proposed(at:100) == nil)
      }
    }
    let mixed = "中文" + String(repeating:"a",count:200)
    var state = P(); let caption = RegionDynamicAppleCaption(cue: cue,text:T.target(mixed)!)
    state.select(caption,font:32) { $0.count <= 60 }
    precondition(state.proposed(at:1)?.1 == T.preview(mixed)) // reject Latin-only pages
    precondition(T.target(String(repeating:"a", count:119)+"中文") == nil)
    precondition(T.target(String(repeating:"中",count:250)+" LBPIP6E") == nil)
    precondition(T.target(String(repeating:"中",count:1500)) == nil)
    let emoji = "中文" + String(repeating:"👨‍👩‍👧‍👦中",count:100)
    let normalized = T.target(emoji)!
    precondition(normalized == emoji)
    state.select(.init(cue:cue,text:normalized),font:32) { $0.count <= 60 }
    precondition(state.proposed(at:2)?.1.count ?? 0 <= 120)
    var gate = RegionDynamicAppleGate(); gate.select(cue)
    let work = gate.begin()!; precondition(gate.finish(work,result: String(repeating:"中",count:220),current:cue))
    precondition(gate.caption?.text.count == 220)
    var cache = RegionDynamicReusePolicy(); cache.remember(gate.caption!,now:1)
    let next = RegionDynamicAppleCue(run:run,cueID:UUID(),source:cue.source)
    gate.select(next); precondition(gate.reuse(cache.lookup(next,now:2)!,current:next))
    precondition(gate.caption?.cue == next && gate.caption?.text.count == 220)
    precondition(gate.visible(current:cue) == nil)
    print("PASS Stage 11R: \(complete) complete and \(abbreviated) abbreviated plans (2400 total); 240-character dynamic cue, 120-character safe page, Unicode, marker, cache and cue identity")
  }
}
