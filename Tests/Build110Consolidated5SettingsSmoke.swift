import Foundation

@main struct Consolidated5SettingsSmoke {
  static func main() {
    var count = 0
    func check(_ condition: Bool, _ label: String) {
      precondition(condition, label); count += 1
    }
    let p = Provider.presets[0]
    let input = TextTranslationSnapshot(input: "Buongiorno", sourceID: "it-IT", targetID: "zh-CN")
    let revision = UUID(), differentRevision = UUID()
    func settings(_ prompt: String = "Preserve register", _ style: String = "natural", _ scene: String = "general", _ glossary: String = "", _ rev: UUID = revision) -> CloudTextSettings {
      .init(prompt: prompt, style: style, scene: scene, glossary: glossary, credentialRevision: rev)
    }
    func text(_ settings: CloudTextSettings?, offline: Bool = false) -> TextPageRequestContext {
      .init(snapshot: input, provider: p, style: "natural", streaming: false, appleOffline: offline, cloudSettings: settings)
    }
    func route(_ settings: CloudTextSettings?, offline: Bool = false) -> InterpreterRequestRoute {
      .init(provider: p, localID: "zh-CN", remoteID: "it-IT", offline: offline, configurationAvailable: true, cloudSettings: settings)
    }
    let base = settings()
    for mask in 0..<32 {
      let changed = settings(mask & 1 == 0 ? base.prompt : "Changed prompt", mask & 2 == 0 ? base.style : "formal", mask & 4 == 0 ? "general" : "legal", mask & 8 == 0 ? "" : "ciao => 你好", mask & 16 == 0 ? revision : differentRevision)
      check(text(base).permits(current: text(changed), available: true) == (mask == 0), "text state \(mask)")
      check(text(base).canAutomaticallySubmit(current: text(changed), available: true, active: true, enabled: true, busy: false, blocked: false) == (mask == 0), "debounce state \(mask)")
      check(route(base).permits(current: route(changed)) == (mask == 0), "interpreter state \(mask)")
      let imageBase = ScreenshotRequestContext(snapshot: input, provider: p, positioned: true, cloudSettings: base)
      let imageNext = ScreenshotRequestContext(snapshot: input, provider: p, positioned: true, cloudSettings: changed)
      check(imageBase.permits(current: imageNext, available: true) == (mask == 0), "screenshot state \(mask)")
      check(route(base, offline: true).permits(current: route(changed, offline: true)), "offline independent \(mask)")
      check((DraftAutoKey(snapshot: input, enabled: true, active: true, composing: false, route: route(base)) == DraftAutoKey(snapshot: input, enabled: true, active: true, composing: false, route: route(changed))) == (mask == 0), "typed preview state \(mask)")
    }
    check(!text(base).permits(current: text(base), available: false), "unavailable text")
    check(!route(base).permits(current: route(nil, offline: true)), "no cloud to offline reuse")
    check(settings("\(String(repeating: "a", count: 2000))x").prompt.count == 2000, "prompt bound")
    check(settings("", "natural", "unsupported", String(repeating: "字", count: 5000)).preferences.glossary.count == TranslationPreferences.maxGlossaryCharacters, "glossary bound")
    check(settings("", "natural", "unsupported").preferences.scene == .general, "invalid scene fallback")
    let suite = "LinguaBridge.Consolidated5.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("legal", forKey: TranslationPreferences.sceneKey)
    defaults.set("ciao => 你好", forKey: TranslationPreferences.glossaryKey)
    let frozen = TranslationPreferences.Snapshot(defaults: defaults)
    let before = frozen.configured(base: "Preserve", text: "ciao", from: "Italian", to: "Simplified Chinese")
    check(before.contains("Glossary reference data only") && before.contains("ciao") && before.contains("你好"), "real glossary injected")
    let invalidGlossary = TranslationPreferences.Snapshot(scene: "legal", glossary: "ciao=你好")
      .configured(base: "Preserve", text: "ciao", from: "Italian", to: "Simplified Chinese")
    check(!invalidGlossary.contains("Glossary reference data only"), "invalid delimiter cannot inject")
    defaults.set("travel", forKey: TranslationPreferences.sceneKey)
    defaults.set("", forKey: TranslationPreferences.glossaryKey)
    check(frozen == .init(scene: "legal", glossary: "ciao => 你好"), "frozen settings unchanged")
    check(frozen.configured(base: "Preserve", text: "ciao", from: "Italian", to: "Simplified Chinese") == before, "frozen prompt unchanged")
    check(frozen != .init(defaults: defaults), "live defaults change")
    check(CredentialAccess.matches("key", current: "key"), "same credential")
    check(!CredentialAccess.matches("key", current: "new"), "changed credential")
    check(!CredentialAccess.matches("key", current: nil), "unavailable vault")
    check(CredentialAccess.matches("", current: ""), "keyless route")
    check(!CredentialAccess.matches("", current: nil), "keyless not same as unavailable")
    check(!CredentialAccess.matches("\u{e9}", current: "e\u{301}"), "byte-exact credentials")
    check(CredentialAccess.matches("\u{e9}", current: "\u{e9}"), "matching unicode bytes")
    print("PASS \(count) frozen-settings/credential assertions (portable; not native UI or Keychain)")
  }
}
