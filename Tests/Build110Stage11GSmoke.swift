import Foundation
@main struct Build110Stage11GSmoke {
  static func main() {
    typealias K = RegionVideoPresentationKeys
    typealias S = RegionVideoCaptionStyle
    precondition(Set(K.all).count == 5 && K.all.allSatisfy { $0.hasPrefix("regionVideo.presentation.v1.") })
    let suite = "LinguaBridge.Stage11G.\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.register(defaults: [K.language: "translation", K.visible: K.defaultVisible, K.top: K.defaultTop, K.font: S.defaultFont, K.opacity: S.defaultOpacity])
    precondition(defaults.bool(forKey: K.visible) && !defaults.bool(forKey: K.top))
    for (index, language) in MediaSubtitleLanguage.allCases.enumerated() {
      defaults.set(language.rawValue, forKey: K.language)
      defaults.set(index % 2 == 0, forKey: K.visible)
      defaults.set(index % 2 != 0, forKey: K.top)
      defaults.set(21.0 + Double(index), forKey: K.font)
      defaults.set(0.42, forKey: K.opacity)
      let reopened = UserDefaults(suiteName: suite)!
      precondition(MediaSubtitleLanguage.regionVideoPreference(reopened.string(forKey: K.language)!) == language)
      precondition(reopened.bool(forKey: K.visible) == (index % 2 == 0))
      precondition(reopened.bool(forKey: K.top) == (index % 2 != 0))
      precondition(S(fontSize: reopened.double(forKey: K.font), opacity: reopened.double(forKey: K.opacity)) == S(fontSize: 21 + Double(index), opacity: 0.42))
    }
    for raw in ["", "future", "BILINGUAL"] { precondition(MediaSubtitleLanguage.regionVideoPreference(raw) == .translation) }
    for i in -10_000...10_000 {
      let value = S(fontSize: Double(i) / 100, opacity: Double(i) / 1_000)
      precondition(S.fontRange.contains(value.fontSize) && S.opacityRange.contains(value.opacity))
      precondition(S(fontSize: value.fontSize, opacity: value.opacity) == value)
      _ = Int(value.fontSize); _ = Int((value.opacity * 100).rounded())
    }
    for bad in [Double.nan, .infinity, -.infinity] { precondition(S(fontSize: bad, opacity: bad) == S(fontSize: S.defaultFont, opacity: S.defaultOpacity)) }
    for key in K.all { defaults.removeObject(forKey: key) }
    precondition(defaults.string(forKey: K.language) == "translation" && defaults.bool(forKey: K.visible) && !defaults.bool(forKey: K.top))
    precondition(defaults.double(forKey: K.font) == S.defaultFont && defaults.double(forKey: K.opacity) == S.defaultOpacity)
    print("PASS Stage 11G: five independent preference keys, three language modes, isolated UserDefaults reopen/reset, unknown values, 20,001 style inputs and nonfinite numbers")
  }
}
