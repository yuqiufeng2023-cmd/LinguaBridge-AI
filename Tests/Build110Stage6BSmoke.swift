import Foundation

@main struct Build110Stage6BSmoke {
  static func main() {
    var gate = RegionSubtitleGate()
    precondition(gate.nextRequest() == nil)
    gate.observe("  Ciao\n   mondo "); precondition(gate.nextRequest() == nil)
    gate.observe("Ciao mondo"); let a = gate.nextRequest()!
    precondition(a.source == "Ciao mondo" && gate.nextRequest() == nil)
    for _ in 0..<1000 { gate.observe("Ciao mondo"); precondition(gate.nextRequest() == nil) }
    precondition(gate.finish(a, output: "你好，世界"))
    precondition(gate.translation == "你好，世界" && gate.nextRequest() == nil)
    gate.observe("Different"); precondition(gate.translation.isEmpty)
    gate.observe("Different"); let b = gate.nextRequest()!
    gate.observe("New subtitle"); gate.observe("New subtitle")
    precondition(gate.nextRequest() == nil)
    precondition(!gate.finish(b, output: "不同")); precondition(gate.translation.isEmpty)
    let c = gate.nextRequest()!
    precondition(!gate.finish(b, output: "late")); precondition(gate.outstanding == c)
    gate.observe(""); precondition(gate.source.isEmpty && gate.translation.isEmpty)
    precondition(!gate.finish(c, output: "新字幕"))
    gate.observe("Ciao mondo"); gate.observe("Ciao mondo")
    precondition(gate.translation == "你好，世界" && gate.nextRequest() == nil)
    gate.observe("Different"); gate.observe("Different"); precondition(gate.translation == "不同")
    gate.reset(keepCache: true); gate.observe("Different"); gate.observe("Different"); precondition(gate.translation == "不同")
    gate.reset(); gate.observe("Different"); gate.observe("Different"); let d = gate.nextRequest()!
    gate.reset(); gate.observe("Different"); gate.observe("Different"); let e = gate.nextRequest()!
    precondition(!gate.finish(d, output: "stale")); precondition(gate.outstanding == e)
    gate.fail(d); precondition(gate.outstanding == e)
    gate.fail(e); precondition(gate.nextRequest() != nil)
    gate.reset()
    gate.observe("e\u{301}"); gate.observe("é"); let f = gate.nextRequest()!
    precondition(f.source == "é"); precondition(!gate.finish(f, output: " \n "))
    let g = gate.nextRequest()!; precondition(!gate.finish(g, output: String(repeating: "中", count: 1500)))
    gate.reset(); gate.observe(String(repeating: "中", count: 1500)); gate.observe(String(repeating: "中", count: 1500)); precondition(gate.nextRequest() == nil)
    for i in 0..<5000 {
      let text = "subtitle \(i)"
      gate.observe(text); gate.observe(text)
      let request = gate.nextRequest()!
      precondition(gate.finish(request, output: "译文 \(i)"))
      precondition(gate.translation == "译文 \(i)" && gate.cacheCount <= RegionSubtitleGate.capacity)
    }
    precondition(gate.cacheCount == 128)
    gate.observe("subtitle 4999"); gate.observe("subtitle 4999"); precondition(gate.nextRequest() == nil)
    gate.observe("subtitle 0"); gate.observe("subtitle 0"); precondition(gate.nextRequest() != nil)
    print("PASS: production region OCR gate, 1000 duplicate observations, stale/empty/invalid callbacks, canonical Unicode, reset/cache isolation, 5000 unique subtitles, bounded 128-entry cache")
  }
}
