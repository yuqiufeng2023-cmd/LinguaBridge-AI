import Foundation
@main struct Build110Stage11OSmoke {
  static func main() {
    typealias Plan = RegionOCRLanguagePlan
    func config(_ source: String, _ target: String, dynamic: Bool = true) -> RegionCaptureConfig {
      .init(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: source, diagnosticsOnly: dynamic ? true : nil, ocrDiagnostic: dynamic ? true : nil, appleDynamicDiagnostic: dynamic ? true : nil, appleDynamicTarget: dynamic ? target : nil)
    }
    var count = 0
    for source in RegionDynamicApplePair.Source.allCases {
      for target in RegionDynamicApplePair.Target.allCases {
        let c = config(source.rawValue, target.rawValue), zh = target.appleID
        let other = target == .simplified ? "zh-Hant" : "zh-Hans"
        let sc = source.rawValue
        for _ in 0..<200 {
          var calls: [Plan.Level] = []
          let fast = Plan.resolve(for: c) { l in calls.append(l); return [sc, zh] }
          precondition(fast == .bilingual(.fast, source: sc, target: zh) && calls == [.fast] && fast?.minimumInterval == 0.5)
          calls = []
          let accurate = Plan.resolve(for: c) { l in calls.append(l); return l == .fast ? [sc] : [sc, zh] }
          precondition(accurate == .bilingual(.accurate, source: sc, target: zh) && calls == [.fast, .accurate] && accurate?.minimumInterval == 1)
          precondition(Plan.resolve(for: c) { _ in [sc, other] } == .fast(sc))
          precondition(Plan.resolve(for: c) { $0 == .fast ? [other] : [sc, zh] } == .bilingual(.accurate, source: sc, target: zh))
          precondition(Plan.resolve(for: c) { $0 == .fast ? [other] : [sc] } == .accurate(sc))
          precondition(Plan.resolve(for: c) { _ in [other] } == nil)
          precondition(Plan.resolve(for: c) { _ in nil } == .fast(sc))
          precondition(Plan.resolve(for: c) { $0 == .fast ? [sc] : nil } == .fast(sc))
          precondition(Plan.resolve(for: config(sc, target.rawValue, dynamic:false)) { _ in [sc, zh] } == .fast(sc))
          count += 9
        }
      }
    }
    precondition(Plan.resolve(for: config("it-IT", "zh-CN")) { _ in ["it", "zh-CN"] } == .bilingual(.fast, source:"it",target:"zh-CN"))
    let legacy = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it", diagnosticsOnly: true, ocrDiagnostic: true, appleDynamicDiagnostic: true)
    precondition(Plan.resolve(for: legacy) { _ in ["it", "zh-Hans"] } == .bilingual(.fast, source:"it",target:"zh-Hans"))
    for i in 0...200 {
      let text = String(repeating:"A", count:i) + "中文"
      let bounded = RegionDynamicAppleText.preview(text)
      if i >= 119 { precondition(bounded == nil) }
      else { precondition(bounded != nil && bounded!.count <= 120 && RegionDynamicAppleText.hasCJK(bounded!)) }
    }
    precondition(RegionDynamicAppleText.preview(String(repeating:"你", count:130))?.count == 120)
    precondition(RegionDynamicAppleText.target("你好 LBPIP6E") == nil)
    precondition(RegionDynamicOCRClassification.classify("Ciao 中文") { _ in false } == .unavailable)
    precondition(RegionDynamicOCRClassification.classify("Ciao") { _ in false } == .source("Ciao"))
    print("PASS Stage 11O: \(count) capability assertions (12 language pairs, fast/accurate/unsupported paths, source-first, ordinary mode unchanged); 201 bounded target cases; legacy and feedback guards")
  }
}
