import Foundation

@main struct Stage16G3Smoke {
  static func main() throws {
    var count = 0
    func check(_ actual: Bool, _ label: String) { precondition(actual, label); count += 1 }
    let providers = Provider.presets + [Provider.ollamaPreset, Provider.lmStudioPreset, Provider.googleTranslatePreset, Provider.claudePreset]
    let apple = try FeatureTranslationEngine.resolve(FeatureTranslationEngine.appleID, providers: providers, current: providers[0])
    check(apple == .apple, "explicit Apple selection")
    for saved in [false, true] {
      check(apple.requiresOnDeviceSpeech(preference: saved), "Apple must force on-device even with old false preference")
      for p in providers {
        let cloud = try FeatureTranslationEngine.resolve(p.id.uuidString, providers: [p], current: p)
        check(cloud.requiresOnDeviceSpeech(preference: saved) == saved, "cloud preserves explicit saved preference")
        let global = try FeatureTranslationEngine.resolve(FeatureTranslationEngine.currentID, providers: [p], current: p)
        check(global.requiresOnDeviceSpeech(preference: saved) == saved, "current cloud preserves preference")
        func scope(_ engine: FeatureTranslationEngine, _ setting: Bool) -> LiveMediaCacheScope {
          LiveMediaCacheScope(sourceID: "it-IT", targetID: "zh-CN", engine: engine,
            credentialDigest: Data(), localSpeech: engine.requiresOnDeviceSpeech(preference: setting), custom: "", preferences: .init())
        }
        check(scope(apple, false) == scope(apple, true), "Apple cache uses actual recognition mode")
        check(scope(cloud, false) != scope(cloud, true), "cloud cache separates recognition modes")
        check(scope(cloud, saved) != scope(apple, saved), "cloud cached transcript cannot become offline transcript")
      }
    }
    print("PASS Stage16G3: \(count) production media offline policy assertions")
  }
}
