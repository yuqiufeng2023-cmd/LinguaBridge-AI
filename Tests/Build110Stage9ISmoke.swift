import Foundation

@main struct Build110Stage9ISmoke {
  typealias Plan = RegionOCRLanguagePlan

  static func config(_ id: String, diagnostic: Bool = false) -> RegionCaptureConfig {
    RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1,
                        landscape: true, language: id, diagnosticsOnly: diagnostic)
  }

  static func main() {
    // All current app language IDs. Lists are injected; no assertion here
    // implies a particular Vision language is present on a particular device.
    let codes = ["zh-CN", "it-IT", "en-US", "zh-TW", "fr-FR", "de-DE", "es-ES",
                 "pt-PT", "ja-JP", "ko-KR", "ar-SA", "ur-PK", "ru-RU"]
    for id in codes {
      var probes: [Plan.Level] = []
      let fast = Plan.resolve(for: config(id)) { level in
        probes.append(level)
        return Array(codes.reversed())
      }
      precondition(fast == .fast(id) && probes == [.fast])
      probes.removeAll()
      let slow = Plan.resolve(for: config(id)) { level in
        probes.append(level)
        return level == .fast ? ["nl-NL"] : codes
      }
      precondition(slow == .accurate(id) && probes == [.fast, .accurate])
      let unsupported = Plan.resolve(for: config(id)) { _ in ["nl-NL", "sv-SE"] }
      precondition(unsupported == nil)
    }

    precondition(Plan.resolve(for: config("auto")) { _ in fatalError() } == .automatic)
    precondition(Plan.resolve(for: config("zh-TW", diagnostic: true)) { _ in fatalError() } == nil)
    precondition(Plan.resolve(for: config("auto", diagnostic: true)) { _ in fatalError() } == nil)
    precondition(Plan.resolve(for: config("")) { _ in fatalError() } == nil)
    precondition(Plan.resolve(for: config("zh-CN")) { _ in ["zh-Hant", "zh-Hans"] } == .fast("zh-Hans"))
    precondition(Plan.resolve(for: config("zh-TW")) {
      $0 == .fast ? ["zh-Hans", "zh", "en-US"] : ["zh-Hans", "zh_Hant"]
    } == .accurate("zh_Hant"))
    precondition(Plan.resolve(for: config("zh-TW")) { _ in ["zh", "zh-CN", "zh-Hans"] } == nil)
    precondition(Plan.resolve(for: config("zh-CN")) { _ in ["zh", "zh-TW", "zh-Hant"] } == nil)
    precondition(Plan.resolve(for: config("zh-TW")) { _ in ["zh-Hans-CN", "zh-Hant-HK"] } == .fast("zh-Hant-HK"))
    precondition(Plan.resolve(for: config("zh-CN")) { _ in ["zh-Hant-HK", "zh-Hans-CN"] } == .fast("zh-Hans-CN"))
    precondition(Plan.resolve(for: config("pt-PT")) { _ in ["pt-BR", "pt", "pt-PT"] } == .fast("pt-PT"))
    precondition(Plan.resolve(for: config("pt-PT")) { _ in ["pt-BR", "pt"] } == .fast("pt"))
    precondition(Plan.resolve(for: config("pt-PT")) { _ in ["pt-BR"] } == .fast("pt-BR"))
    precondition(Plan.resolve(for: config("it-IT")) { _ in ["ita-IT", "en-US"] } == nil)
    precondition(Plan.resolve(for: config("en-US")) { _ in ["en-GB", "en_us"] } == .fast("en_us"))
    // Unknown capability is distinct from a definite negative. Keep the
    // pre-9I fast path with the original input on a thrown/empty query.
    for missing: [String]? in [nil, []] {
      precondition(Plan.resolve(for: config("zh-TW")) { level in
        precondition(level == .fast)
        return missing
      } == .fast("zh-TW"))
      precondition(Plan.resolve(for: config("zh-TW")) {
        $0 == .fast ? ["en-US"] : missing
      } == .fast("zh-TW"))
    }

    // One session-level resolution per plan, one admission per accepted
    // callback. Simulate 24 hours at four callback opportunities/second.
    var probes = 0
    let plan = Plan.resolve(for: config("ja-JP")) { level in
      probes += 1
      return level == .fast ? ["en-US"] : ["ja-JP"]
    }!
    let slow = plan.minimumInterval
    let fast = Plan.fast("en-US").minimumInterval
    precondition(slow == 1 && fast == 0.5 && Plan.automatic.minimumInterval == fast)
    var accurateGate = RegionCaptureWorkGate(), fastGate = RegionCaptureWorkGate()
    var accurateCount = 0, fastCount = 0
    for tick in 0..<345_600 {
      let time = Double(tick) / 4
      if accurateGate.begin(at: time, minimumInterval: plan.minimumInterval) {
        accurateCount += 1; accurateGate.finish(at: time + 0.125)
      }
      if fastGate.begin(at: time, minimumInterval: fast) {
        fastCount += 1; fastGate.finish(at: time + 0.125)
      }
    }
    precondition(probes == 2 && accurateCount == 86_400 && fastCount == 172_800)
    accurateGate.reset()
    precondition(!accurateGate.begin(at: 0, minimumInterval: .nan))
    precondition(!accurateGate.begin(at: 0, minimumInterval: .infinity))
    precondition(!accurateGate.begin(at: 0, minimumInterval: -1))
    precondition(accurateGate.begin(at: 0, minimumInterval: slow))
    accurateGate.finish(at: 1.5)
    precondition(!accurateGate.begin(at: 1.749, minimumInterval: slow))
    precondition(accurateGate.begin(at: 1.75, minimumInterval: slow))
    precondition(!accurateGate.begin(at: 2, minimumInterval: 0))
    print("PASS Stage 9I: 13 app languages, script isolation, probe failures, diagnostic/auto bypass, simulated 24h admissions fast=172800 accurate=86400, slow-work cooldown")
  }
}
