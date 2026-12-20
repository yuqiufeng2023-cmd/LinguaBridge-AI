// Compiled in the same file as the exact CompareSlot/RunContext/Job declarations extracted from Extras.swift.
@main struct Fix12GComparisonSmoke {
  static func main() throws {
    let suite = "LinguaBridge.Fix12G.Compare.\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let p = Provider(name: "Local", base: "http://192.168.1.1:11434/v1", model: "m", mode: .localChat)
    let a = CompareSlot(providerID: p.id)
    let b = CompareSlot(providerID: p.id, model: "m2")
    let prefs = TranslationPreferences.Snapshot(defaults: defaults)
    let revision = UUID()
    let original = CompareRunContext(source: "ciao", fromID: "it-IT", toID: "zh-CN", slots: [a,b], providers: [p], writable: true, prompt: "P1", preferences: prefs, credentialRevision: revision)
    var count = 0
    func check(_ condition: Bool) { precondition(condition); count += 1 }
    func context(source: String = "ciao", from: String = "it-IT", to: String = "zh-CN", slots: [CompareSlot] = [a,b], providers: [Provider] = [p], writable: Bool = true, prompt: String = "P1", preferences: TranslationPreferences.Snapshot = prefs, credentialRevision: UUID = revision) -> CompareRunContext {
      .init(source: source, fromID: from, toID: to, slots: slots, providers: providers, writable: writable, prompt: prompt, preferences: preferences, credentialRevision: credentialRevision)
    }
    check(original == context()); check(original != context(credentialRevision: UUID()))
    check(original != context(source: "grazie")); check(original != context(from: "en-US")); check(original != context(to: "en-US"))
    check(original != context(slots: [b,a])); var changed = b; changed.model = "m3"; check(original != context(slots: [a,changed]))
    changed = b; changed.useApple = true; check(original != context(slots: [a,changed]))
    var updated = p; updated.model = "m4"; check(original != context(providers: [updated]))
    check(original != context(writable: false)); check(original != context(prompt: "P2"))
    defaults.set("business", forKey: TranslationPreferences.sceneKey)
    defaults.set("ciao = 你好", forKey: TranslationPreferences.glossaryKey)
    let newer = TranslationPreferences.Snapshot(defaults: defaults)
    check(original.preferences == prefs); check(original != context(preferences: newer))
    let elapsed = CompareJob.elapsed(ContinuousClock.now); check(elapsed.isFinite && elapsed >= 0)
    print("PASS Fix12G: \(count) comparison snapshot and elapsed time assertions (production declarations, no native UI)")
  }
}
