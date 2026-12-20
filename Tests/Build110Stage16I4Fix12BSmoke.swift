import Foundation
@main struct Fix12BSmoke {
  static func main() {
    var count = 0
    func check(_ condition: Bool, _ label: String) { precondition(condition, label); count += 1 }
    let bad: [Double] = [.nan, .infinity, -.infinity]
    for value in bad {
      check(SafeNumericPreference.font(value) == 23, "invalid font")
      check(SafeNumericPreference.bounded(value, in: 0.1...1, fallback: 0.8) == 0.8, "invalid opacity")
      check(OCRNormalizedBox(x: value, bottom: 0.2, width: 0.1, height: 0.1) == nil, "invalid x")
      check(OCRNormalizedBox(x: 0.2, bottom: value, width: 0.1, height: 0.1) == nil, "invalid y")
      check(OCRNormalizedBox(x: 0.2, bottom: 0.2, width: value, height: 0.1) == nil, "invalid width")
      check(OCRNormalizedBox(x: 0.2, bottom: 0.2, width: 0.1, height: value) == nil, "invalid height")
    }
    check(SafeNumericPreference.font(.greatestFiniteMagnitude) == 40, "huge font")
    check(SafeNumericPreference.font(-.greatestFiniteMagnitude) == 16, "negative huge font")
    check(SafeNumericPreference.font(24.5) == 24.5, "valid font")
    check(SafeNumericPreference.bounded(.nan, in: 1...3, fallback: 1.5) == 1.5, "silence")
    check(SafeNumericPreference.bounded(2, in: 0.8...1.2, fallback: 1) == 1.2, "pitch")
    let supported = ["en-US", "zh-Hant", "zh-Hans", "it-IT", "pt-BR", "pt", "ja-JP"]
    check(ImageOCRLanguagePolicy.select(["it-IT", "zh-CN"], supported: supported) == ["it-IT", "zh-Hans", "en-US", "pt-BR", "ja-JP"], "priority, dedup and widened candidates")
    check(ImageOCRLanguagePolicy.select(["zh-TW", "it-IT"], supported: supported) == ["zh-Hant", "it-IT", "en-US", "pt-BR", "ja-JP"], "traditional without simplified default")
    check(ImageOCRLanguagePolicy.select(["zh-TW"], supported: ["zh-Hans"]).isEmpty, "no script substitution")
    check(ImageOCRLanguagePolicy.match("zh-Hans", supported: ["zh-Hant"]) == nil, "no reverse substitution")
    check(ImageOCRLanguagePolicy.match("PT_pt", supported: supported) == "pt", "generic before region")
    check(ImageOCRLanguagePolicy.match("zh_HK", supported: supported) == "zh-Hant", "script alias")
    check(ImageOCRLanguagePolicy.match("JA_jp", supported: supported) == "ja-JP", "normalized tag")
    check(ImageOCRLanguagePolicy.select(["it-IT"], supported: []).isEmpty, "no fabricated support")
    check(ImageOCRLanguagePolicy.select([], supported: supported) == ["zh-Hans", "it-IT", "en-US", "zh-Hant", "pt-BR", "ja-JP"], "default priorities plus widened candidates")
    check(ImageOCRLanguagePolicy.select(["ja-JP"], supported: ["ja-JP"]) == ["ja-JP"], "other languages")
    check(ImageOCRLanguagePolicy.select(["zh-CN", "zh-TW"], supported: supported) == ["zh-Hans", "zh-Hant", "it-IT", "en-US", "pt-BR", "ja-JP"], "explicit both scripts")
    // Widened multilingual candidate set: full input maps to the Vision subset.
    let fullVision = ["zh-Hans", "zh-Hant", "en-US", "it-IT", "es-ES", "fr-FR", "de-DE", "ja-JP", "ko-KR", "pt-BR", "ru-RU", "ar-SA"]
    check(ImageOCRLanguagePolicy.visionLanguages(forIDs: ImageOCRLanguagePolicy.allLanguageIDs) ==
      ["zh-Hans", "it-IT", "en-US", "zh-Hant", "fr-FR", "de-DE", "es-ES", "pt-BR", "ja-JP", "ko-KR", "ar-SA", "ru-RU"], "full mapping skips unsupported Urdu")
    check(ImageOCRLanguagePolicy.visionLanguages(forIDs: ImageOCRLanguagePolicy.allLanguageIDs, preferredID: "ja-JP").first == "ja-JP", "explicit source ranked first")
    check(ImageOCRLanguagePolicy.visionLanguages(forIDs: ["en-US", "en-US", "zh-CN", "xx-YY", "ur-PK"]) == ["en-US", "zh-Hans"], "dedup and invalid ids skipped")
    check(ImageOCRLanguagePolicy.visionLanguages(forIDs: ["en-US"], preferredID: "ur-PK") == ["en-US"], "unsupported preferred not fabricated")
    check(!ImageOCRLanguagePolicy.visionLanguages(forIDs: ImageOCRLanguagePolicy.allLanguageIDs).contains { $0.hasPrefix("ur") }, "no invalid Urdu code")
    let widenedAll = ImageOCRLanguagePolicy.select([], supported: fullVision)
    check(Set(widenedAll) == Set(fullVision) && widenedAll.count == fullVision.count, "select reaches every supported app language")
    check(ImageOCRLanguagePolicy.select(["ko-KR"], supported: fullVision).first == "ko-KR", "requested language first")
    check(!ImageOCRLanguagePolicy.select(["zh-TW"], supported: fullVision).contains("zh-Hans"), "explicit Traditional excludes Simplified")
    check(!ImageOCRLanguagePolicy.select(["zh-CN"], supported: fullVision).contains("zh-Hant"), "explicit Simplified excludes Traditional")
    check(ImageOCRLanguagePolicy.match("zh", supported: ["zh-Hans"]) == nil, "ambiguous script")
    let top = OCRNormalizedBox(x: 0.2, bottom: 0.8, width: 0.3, height: 0.1)!
    let lower = OCRNormalizedBox(x: 0.2, bottom: 0.1, width: 0.3, height: 0.1)!
    check(top.row > lower.row, "top-to-bottom ordering")
    check(abs(top.y - 0.1) < 1e-12, "coordinate origin")
    let clip = OCRNormalizedBox(x: -0.02, bottom: 0.95, width: 0.22, height: 0.1)!
    check(clip.x == 0 && clip.y == 0 && abs(clip.width - 0.2) < 1e-12 && abs(clip.height - 0.05) < 1e-12, "edge clipping")
    check(OCRNormalizedBox(x: 1, bottom: 0.5, width: 0.1, height: 0.1) == nil, "outside")
    check(OCRNormalizedBox(x: 0, bottom: 0, width: -.leastNonzeroMagnitude, height: 1) == nil, "negative width")
    check(OCRNormalizedBox(x: 0, bottom: 0, width: .greatestFiniteMagnitude, height: 1) == nil, "huge width")
    check(OCRNormalizedBox(x: .greatestFiniteMagnitude, bottom: 0, width: 1, height: 1) == nil, "huge coordinate")
    for i in 0..<1000 {
      let x = Double(i % 100) / 100, bottom = Double(i / 100) / 10
      let box = OCRNormalizedBox(x: x, bottom: bottom, width: 0.1, height: 0.1)!
      check((0...100).contains(box.row), "safe quantization")
      check(box.x >= 0 && box.y >= 0 && box.x + box.width <= 1.000000000001 && box.y + box.height <= 1.000000000001, "bounded overlay")
    }
    print("PASS \(count) numeric, language, and geometry assertions")
  }
}
