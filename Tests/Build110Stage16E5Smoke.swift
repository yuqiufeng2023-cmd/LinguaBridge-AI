import Foundation
@main struct Build110Stage16E5Smoke {
  static func main() {
    var count = 0
    func enumerate(_ prefix: [RegionSceneCaptureEvidence], _ remaining: Int) {
      if remaining == 0 {
        let expected = !prefix.isEmpty && !prefix.contains(.active) && !prefix.contains(.unknown)
        precondition(RegionSceneCapturePolicy.permitsIndependentCapture(prefix) == expected)
        count += 1
      } else {
        for state in RegionSceneCaptureEvidence.allCases { enumerate(prefix + [state], remaining - 1) }
      }
    }
    for size in 0...6 { enumerate([], size) }
    print("PASS \(count) scene capture policy assertions (portable; not UIKit runtime)")
  }
}
