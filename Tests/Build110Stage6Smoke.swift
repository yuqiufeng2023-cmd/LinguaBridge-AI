import Foundation

@main struct Build110Stage6Smoke {
  static func main() throws {
    let one = Provider(name: "First", base: "https://example.com/v1", model: "model1", mode: .chat)
    let two = Provider(name: "Second", base: "https://example.net/v1", model: "model2", mode: .chat)
    let list = [one, two]
    func require(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }
    let apple = try FeatureTranslationEngine.resolve(FeatureTranslationEngine.appleID, providers: [], current: one)
    require(apple == .apple && apple.modelName == "Apple 离线翻译", "Apple must work without any provider")
    let explicit = try FeatureTranslationEngine.resolve(two.id.uuidString, providers: list, current: one)
    require(explicit == .cloud(two), "explicit selection must not follow global")
    let global = try FeatureTranslationEngine.resolve("", providers: list, current: one)
    require(global == .cloud(one), "legacy global selection")
    for selection in [two.id.uuidString, UUID().uuidString, "corrupt", "apple", ""] {
      let providers = selection.isEmpty ? [] : [one]
      do { _ = try FeatureTranslationEngine.resolve(selection, providers: providers, current: one); fatalError("unavailable provider silently replaced") }
      catch is AppError { }
    }
    let changed = try FeatureTranslationEngine.resolve(two.id.uuidString, providers: list, current: two)
    require(changed == explicit, "explicit choice stable")
    print("PASS: Apple without providers, independent explicit provider, legacy global option, deleted or invalid selection fails closed")
  }
}
