import Foundation
@main struct Stage8ZSmoke {
  static func main() throws {
    var gate = RegionCaptureWorkGate()
    precondition(!gate.begin(at: .nan) && !gate.begin(at: -.infinity) && !gate.begin(at: -1))
    precondition(gate.begin(at: 0)); gate.finish(at: 3)
    precondition(!gate.begin(at: 0.5) && !gate.begin(at: 3.249))
    precondition(gate.begin(at: 3.25)); gate.finish(at: 3.3)
    precondition(!gate.begin(at: 3.749) && gate.begin(at: 3.75))
    gate.reset(); precondition(gate.begin(at: 0)); gate.finish(at: 0)
    var count = 0
    for tick in 1...172800 {
      let t = Double(tick) * 0.5
      if gate.begin(at: t) { count += 1; gate.finish(at: t + 0.125) }
    }
    precondition(count == 172800)
    gate.reset(); count = 0
    for tick in 0..<10000 {
      let t = Double(tick) * 0.5
      if gate.begin(at: t) { count += 1; gate.finish(at: t + 1.5) }
    }
    precondition(count == 2500)
    let c = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0.1, y: 0.1, width: 0.5, height: 0.5, landscape: true, language: "it")
    let rect = RegionCaptureGeometry.crop(config: c, extent: CGRect(x: 0, y: 0, width: 1920, height: 1080))!
    precondition(abs(rect.width - 960) < 0.001 && abs(rect.height - 540) < 0.001)
    for invalid in [CGRect.null, CGRect.infinite, CGRect.zero, CGRect(x: 0, y: 0, width: 9000, height: 1080), CGRect(x: 0, y: 0, width: 1080, height: 1920), CGRect(x: 20000, y: 0, width: 1920, height: 1080)] {
      precondition(RegionCaptureGeometry.crop(config: c, extent: invalid) == nil)
    }
    print("PASS Stage 8Z: 172800 fast callbacks, 10000 slow callbacks (2500 admitted), invalid time and crop geometry checks")
  }
}
