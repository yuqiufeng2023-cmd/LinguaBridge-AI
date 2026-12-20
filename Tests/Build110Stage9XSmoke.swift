import Foundation

@main struct Build110Stage9XSmoke {
  static func main() throws {
    let legacy = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0.1, y: 0.2, width: 0.8, height: 0.5, landscape: true, language: "it", diagnosticsOnly: true, ocrDiagnostic: true, appleDynamicDiagnostic: true)
    precondition(legacy.valid && legacy.appleDynamicPair == .init(source: .italian, target: .simplified))
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let channel = RegionCaptureChannel(directory: dir)
    var pairCount = 0
    for source in RegionDynamicApplePair.Source.allCases {
      for target in RegionDynamicApplePair.Target.allCases {
        let pair = RegionDynamicApplePair(source: source, target: target)
        let config = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0.1, y: 0.2, width: 0.8, height: 0.5, landscape: true, language: source.rawValue, diagnosticsOnly: true, ocrDiagnostic: true, appleDynamicDiagnostic: true, appleDynamicTarget: target.rawValue)
        precondition(config.valid && config.appleDynamicPair == pair)
        let roundtrip = try JSONDecoder().decode(RegionCaptureConfig.self, from: JSONEncoder().encode(config))
        precondition(roundtrip == config)
        precondition(RegionOCRLanguagePlan.resolve(for: config, supported: { _ in [source.rawValue] }) == .fast(source.rawValue))
        precondition(RegionOCRLanguagePlan.resolve(for: config, supported: { _ in ["ja-JP"] }) == nil)
        try channel.arm(config); precondition(channel.claim(config, now: 100))
        let frame = RegionCaptureSnapshot(id: config.id, time: 101, state: .running, text: "A valid caption", previousMatchingTime: 100.5, diagnosticFrame: true, segmentID: UUID(), cueID: UUID(), diagnosticOCRCompleted: true)
        try channel.publish(frame)
        precondition(RegionDynamicAppleCue.current(channel.latest(for: config, now: 101), config: config, now: 101) != nil)
        var switched = config; switched.appleDynamicTarget = target == .simplified ? "zh-TW" : "zh-CN"
        precondition(switched.valid && switched != config && channel.latest(for: switched, now: 101) == nil)
        for bad in ["en-US", "auto", "zh", "zh-Hant", "", "ja-JP"] {
          var malformed = config; malformed.appleDynamicTarget = bad; precondition(!malformed.valid)
        }
        var ordinary = config; ordinary.diagnosticsOnly = nil; ordinary.ocrDiagnostic = nil; ordinary.appleDynamicDiagnostic = nil
        precondition(!ordinary.valid)
        var missing = config; missing.appleDynamicTarget = nil; precondition(!missing.valid)
        var wrong = config; wrong.fixtureDiagnostic = true; precondition(!wrong.valid)
        try channel.stop(ifMatching: switched); precondition(channel.config() == config)
        try channel.stop(ifMatching: config); precondition(channel.configurationIsAbsent)
        pairCount += 1
      }
    }
    precondition(pairCount == 12)
    for value in ["auto", "zh-CN", "ja-JP", "it", "xx", "ru-RU"] {
      precondition(RegionDynamicApplePair.resolve(source: value, target: "zh-CN") == nil)
    }
    let a = RegionDynamicApplePair(source: .italian, target: .simplified)
    let b = RegionDynamicApplePair(source: .english, target: .traditional)
    for _ in 0..<20_000 {
      let first = RegionDynamicPackTicket(pair: a), second = RegionDynamicPackTicket(pair: b), third = RegionDynamicPackTicket(pair: a)
      precondition(first.permits(current: first, selected: a, foregroundReady: true))
      precondition(!first.permits(current: nil, selected: a, foregroundReady: true))
      precondition(!first.permits(current: first, selected: a, foregroundReady: false))
      precondition(!first.permits(current: first, selected: b, foregroundReady: true))
      precondition(!first.permits(current: second, selected: b, foregroundReady: true))
      precondition(!first.permits(current: third, selected: a, foregroundReady: true))
      precondition(third.permits(current: third, selected: a, foregroundReady: true))
    }
    print("PASS Stage 9X: 12 configured pairs, actual mailbox roundtrip and pair tampering, legacy and invalid modes, OCR capability policy, 20000 pack ticket cancellation/ABA transitions")
  }
}
