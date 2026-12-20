import Foundation
@main struct Build110Stage9DSmoke {
 @MainActor static func main() {
  let gate = MediaWorkerGate()
  for i in 0..<10_000 {
   let root = gate.acquire()!, worker = gate.acquireChild(of: root)!, renderer = gate.acquireRenderer(of: root)!
   precondition(gate.ownsRenderer(renderer, of: root) && gate.holdsRenderer(renderer))
   precondition(!gate.owns(renderer) && gate.acquireRenderer(of: root) == nil)
   precondition(gate.acquireChild(of: root) == nil && gate.acquireRenderer(of: UUID()) == nil)
   if i.isMultiple(of: 2) {
    gate.release(root); gate.release(worker)
    precondition(gate.isBusy && !gate.ownsRenderer(renderer, of: root) && gate.holdsRenderer(renderer))
    precondition(gate.acquire() == nil && gate.acquireRenderer(of: root) == nil)
    gate.release(renderer)
   } else {
    gate.release(renderer); gate.release(renderer)
    let next = gate.acquireRenderer(of: root)!
    gate.release(renderer); precondition(gate.ownsRenderer(next, of: root))
    gate.release(root); gate.release(next)
    precondition(gate.isBusy && gate.acquire() == nil)
    gate.release(worker)
   }
   precondition(!gate.isBusy)
  }
  let session = UUID(), generation = UUID(), other = UUID()
  for i in 0..<20_000 {
   let t = Double(i) * 5 + 100, u = t + 1000
   let caption = RegionCaptionRelay.Caption(sessionID: session, generation: generation, source: "ciao", text: "你好", frameTime: t, receivedUptime: u, expiresUptime: u + 4)
   func display(published: String? = "你好", id: UUID = session, gen: UUID = generation, now: Double? = nil, uptime: Double? = nil, authorized: Bool = true) -> String? {
    RegionLivePiPPolicy.display(caption: caption, published: published, sessionID: id, generation: gen, now: now ?? t, uptime: uptime ?? u, authorized: authorized)
   }
   precondition(display() == "你好")
   precondition(display(now: t + 3.9, uptime: u + 3.9) == "你好")
   precondition(display(uptime: u + 4) == nil && display(now: t + 4.1) == nil)
   precondition(display(now: t - 0.1) == nil && display(uptime: u - 0.1) == nil)
   precondition(display(now: .nan) == nil && display(uptime: .infinity) == nil)
   precondition(display(published: nil) == nil && display(published: "旧字幕") == nil)
   precondition(display(id: other) == nil && display(gen: other) == nil && display(authorized: false) == nil)
   precondition(RegionLivePiPPolicy.display(caption: nil, published: "你好", sessionID: session, generation: generation, now: t, uptime: u, authorized: true) == nil)
  }
  print("PASS Stage 9D: 10000 dual-child ownership cycles, 20000 live caption authorization/freshness cases")
 }
}
