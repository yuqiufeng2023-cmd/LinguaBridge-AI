import Foundation

@main struct Build110Stage16F4Smoke {
  static func main() {
    var checks = 0
    func check(_ condition: Bool, _ label: String) { precondition(condition, label); checks += 1 }
    let provider = Provider(name: "Example", base: "https://api.openai.com/v1", model: "gpt-4o-mini", mode: .chat)
    let selected = FeatureTranslationEngine.cloud(provider)
    let key = "test-secret-not-a-real-key"
    func matches(_ current: FeatureTranslationEngine?, _ currentKey: String?) -> Bool {
      MediaTranslationAuthorization.matches(engine: selected, key: key, current: current, currentKey: currentKey)
    }
    check(matches(selected, key), "matching cloud authorization")
    check(!matches(nil, key), "deleted provider")
    check(!matches(.apple, key), "no automatic engine switch")
    check(!matches(selected, nil), "locked or invalid vault")
    check(!matches(selected, ""), "deleted key")
    check(!matches(selected, "different-test-key"), "rotated key")
    var edited = provider; edited.model = "gpt-4.1-mini"
    check(!matches(.cloud(edited), key), "model changed")
    edited = provider; edited.id = UUID()
    check(!matches(.cloud(edited), key), "provider replaced")
    edited = provider; edited.base = "https://example.com/v1"
    check(!matches(.cloud(edited), key), "endpoint changed")
    edited = provider; edited.temperature = 0.2
    check(!matches(.cloud(edited), key), "provider settings changed")
    check(MediaTranslationAuthorization.matches(engine: .apple, key: "", current: .apple, currentKey: nil), "offline engine requires no key")
    check(!MediaTranslationAuthorization.matches(engine: .apple, key: "", current: selected, currentKey: key), "offline cannot fall back to paid engine")
    check(!MediaTranslationAuthorization.matches(engine: .apple, key: key, current: .apple, currentKey: nil), "unexpected offline credential")
    var local = Provider.ollamaPreset; local.model = "local-test-model"
    let localEngine = FeatureTranslationEngine.cloud(local)
    check(MediaTranslationAuthorization.matches(engine: localEngine, key: "", current: localEngine, currentKey: ""), "explicit no-key local server")
    check(!MediaTranslationAuthorization.matches(engine: localEngine, key: "", current: localEngine, currentKey: nil), "local vault failure is not an absent key")
    check(!MediaTranslationAuthorization.matches(engine: localEngine, key: "", current: localEngine, currentKey: key), "local key changed")
    check(!MediaTranslationAuthorization.matches(engine: selected, key: "", current: selected, currentKey: ""), "cloud requires key")
    edited = provider; edited.model = ""
    check(!MediaTranslationAuthorization.matches(engine: .cloud(edited), key: key, current: .cloud(edited), currentKey: key), "empty model")
    for seconds in [Double.nan, .infinity, -.infinity, -1, 12, 12.1, Double.greatestFiniteMagnitude] {
      check(MediaPlaybackClock.displayMS(seconds: seconds, ready: true, durationMS: 12_000) == nil, "invalid/out-of-range time")
    }
    check(MediaPlaybackClock.displayMS(seconds: 1, ready: true, durationMS: 0) == nil, "empty media")
    check(MediaPlaybackClock.displayMS(seconds: 1, ready: false, durationMS: 12_000) == nil, "item not ready")
    check(MediaPlaybackClock.displayMS(seconds: Double(Int.max), ready: true, durationMS: Int.max) == nil, "overflow prevented")
    check(MediaPlaybackClock.displayMS(seconds: 11.9995, ready: true, durationMS: 12_000) == 11999, "floor before end")
    let cues = [MediaSubtitleCue(startMS: 1000, endMS: 2000, original: "ciao", translated: "你好"), MediaSubtitleCue(startMS: 2000, endMS: 3000, original: "si", translated: "是")]
    let window = LiveVideoWindow(startMS: 1000, endMS: 3000)
    for tick in 0..<4_000 {
      // Fractional binary-exact native seconds; expected by independent integer arithmetic.
      let seconds = Double(tick) / 1024
      let expected = tick * 1000 / 1024
      let ms = MediaPlaybackClock.displayMS(seconds: seconds, ready: true, durationMS: 12_000)
      check(ms == expected, "native clock floor")
      let expectedCue = expected >= 1000 && expected < 2000 ? cues[0] : expected >= 2000 && expected < 3000 ? cues[1] : nil
      check(ms.flatMap { window.caption(at: $0, cues: cues) } == expectedCue, "window half-open boundary")
      check(ms.flatMap { MediaSubtitle.activeCue(in: cues, atMS: $0) } == expectedCue, "batch half-open boundary")
      check(MediaPlaybackClock.displayMS(seconds: seconds, ready: false, durationMS: 12_000) == nil, "stale unready clock suppressed")
    }
    print("PASS Stage16F4 \(checks) assertions (production portable authorization and subtitle clock)")
  }
}
