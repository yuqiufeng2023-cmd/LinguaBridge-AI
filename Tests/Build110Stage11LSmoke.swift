import Foundation
@main struct Build110Stage11LSmoke {
  static func main() {
    typealias S = RegionPiPCaptionStyle
    let suite = "Stage11L-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    precondition(S.load(from: defaults) == .standard)
    let sizes = S.Size.allCases, themes = S.Theme.allCases
    for size in sizes { for theme in themes {
      defaults.set(size.rawValue, forKey: S.sizeKey)
      defaults.set(theme.rawValue, forKey: S.themeKey)
      precondition(S.load(from: defaults) == S(size: size, theme: theme))
    }}
    let hints = [Int.min, 20, 44, 56, Int.max]
    for i in 0..<20_000 {
      let size = sizes[i % sizes.count], theme = themes[(i / 5) % themes.count]
      let a = S(size: size, theme: theme)
      precondition(S(sizeRaw: size.rawValue, themeRaw: theme.rawValue) == a)
      let hint = hints[(i / 20) % 5], nextHint = hints[(i / 100) % 5]
      let expected: Int
      switch size {
      case .automatic: expected = min(56, max(20, hint))
      case .small: expected = 28
      case .medium: expected = 36
      case .large: expected = 48
      case .extraLarge: expected = 56
      }
      precondition(a.maximum(renderHint: hint) == expected)
      let b = S(size: sizes[(i / 500) % 5], theme: themes[(i / 2500) % 4])
      precondition(a.samePixels(as: b, renderHint: hint, otherHint: nextHint) == (a.theme == b.theme && expected == b.maximum(renderHint: nextHint)))
      let result = RegionPiPCaptionLayout.choose(text: "长句 Ciao", preferred: expected) { $0.size <= 24 }
      precondition(result != nil && result!.size <= 24 && result!.size >= 20)
    }
    for bad in ["", "unknown", "56", "自动", " automatic "] {
      defaults.set(bad, forKey: S.sizeKey); defaults.set(bad, forKey: S.themeKey)
      precondition(S.load(from: defaults) == .standard)
    }
    defaults.set(56, forKey: S.sizeKey); defaults.set(["bad"], forKey: S.themeKey)
    precondition(S.load(from: defaults) == .standard)
    defaults.set(S.Size.large.rawValue, forKey: S.sizeKey)
    precondition(S.load(from: defaults) == S(size: .large, theme: .whiteOnBlack))
    precondition(S.load(from: UserDefaults(suiteName: suite)!).size == .large)
    defaults.removeObject(forKey: S.sizeKey); defaults.removeObject(forKey: S.themeKey)
    precondition(S.load(from: defaults) == .standard)
    func luminance(_ rgb: UInt32) -> Double {
      func linear(_ v: UInt32) -> Double {
        let c = Double(v & 255) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
      }
      return 0.2126 * linear(rgb >> 16) + 0.7152 * linear(rgb >> 8) + 0.0722 * linear(rgb)
    }
    for theme in themes {
      let a = luminance(theme.foreground), b = luminance(theme.background)
      let ratio = (max(a,b) + 0.05) / (min(a,b) + 0.05)
      precondition(ratio >= 7)
      print("PASS theme \(theme.rawValue): contrast \(String(format: "%.2f", ratio)):1")
    }
    print("PASS Stage 11L: 20,000 preference/geometry/cache-policy cases, 20 defaults combinations, invalid defaults, reopen/reset, four contrast pairs")
  }
}
