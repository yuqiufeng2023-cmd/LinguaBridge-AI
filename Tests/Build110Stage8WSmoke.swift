import Foundation

@main struct Build110Stage8WSmoke {
  static func main() throws {
    let one = Provider(name: "test", base: "https://example.com/v1", model: "model", mode: .chat)
    let name = "Stage8W-\(UUID())"
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    let initial = TranslationPreferences.Snapshot(defaults: defaults)
    let config = try RegionCloudConfiguration(provider: one, key: "secret-test-value", preferences: initial)
    precondition(config.matches(provider: one, key: "secret-test-value", preferences: initial))
    precondition(!config.matches(provider: one, key: "changed-key", preferences: initial))
    precondition(!config.matches(provider: one, key: "", preferences: initial))
    var changed = one; changed.model = "changed-model"
    precondition(!config.matches(provider: changed, key: "secret-test-value", preferences: initial))
    defaults.set("business", forKey: TranslationPreferences.sceneKey)
    let scene = TranslationPreferences.Snapshot(defaults: defaults)
    precondition(!config.matches(provider: one, key: "secret-test-value", preferences: scene))
    defaults.set("ciao=>你好", forKey: TranslationPreferences.glossaryKey)
    let glossary = TranslationPreferences.Snapshot(defaults: defaults)
    precondition(!config.matches(provider: one, key: "secret-test-value", preferences: glossary))
    precondition(config.preferences == initial)
    precondition(config.preferences.configured(base: "", text: "ciao").isEmpty)
    precondition(!glossary.configured(base: "", text: "ciao").isEmpty)
    precondition(!String(describing: config).contains("secret-test-value"))
    precondition(!String(reflecting: config).contains("secret-test-value"))
    do { _ = try RegionCloudConfiguration(provider: one, key: "", preferences: initial); fatalError("missing credential accepted") } catch is AppError {}
    do { _ = try FeatureTranslationEngine.resolve("", providers: [changed], current: one); fatalError("stale provider accepted") } catch is AppError {}
    let resolved = try FeatureTranslationEngine.resolve("", providers: [changed], current: changed)
    precondition(resolved == .cloud(changed))
    let explicit = try FeatureTranslationEngine.resolve(one.id.uuidString, providers: [changed], current: one)
    precondition(explicit == .cloud(changed))
    let apple = try FeatureTranslationEngine.resolve(FeatureTranslationEngine.appleID, providers: [], current: one)
    precondition(apple == .apple)
    print("PASS: frozen credential/provider/preferences, invalid credentials, stale global configuration, explicit/Apple isolation, redacted descriptions")
  }
}
