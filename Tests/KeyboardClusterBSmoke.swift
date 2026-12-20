import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

// Cluster B (keyboard & credentials) portable logic tests.
// No real API key, network call or paid request is used by this test.
// Compile with: swiftc -swift-version 5 KeyboardExtension/KeyboardCore.swift \
//   KeyboardExtension/KeyboardTranslationClient.swift Tests/KeyboardClusterBSmoke.swift

final class CheckRunner {
  var failures = 0
  func check(_ condition: Bool, _ name: String) {
    if condition {
      print("ok - \(name)")
    } else {
      failures += 1
      print("FAIL - \(name)")
    }
  }
  func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ name: String) {
    check(actual == expected, "\(name) (expected \(expected), got \(actual))")
  }
}

@main struct KeyboardClusterBSmoke {
  static func main() {
    let t = CheckRunner()
    func check(_ c: Bool, _ n: String) { t.check(c, n) }
    func checkEqual<T: Equatable>(_ a: T, _ e: T, _ n: String) { t.checkEqual(a, e, n) }

    // MARK: - P1-02    : credential UUID + scope + version binding

    let providerA = "11111111-1111-1111-1111-111111111111"
    let providerB = "22222222-2222-2222-2222-222222222222"
    let version1 = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
    let version2 = "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"

    func config(
      base: String = "https://api.openai.com/v1", mode: KeyboardProviderMode = .responses,
      providerID: String? = providerA, version: String? = version1, model: String = "gpt-test"
    ) -> KeyboardProviderConfig {
      var c = KeyboardProviderConfig(name: "Test", base: base, model: model, mode: mode, providerID: providerID)
      c.credentialVersion = version
      return c
    }

    let scopeA = KeyboardCore.credentialScope(base: "https://api.openai.com/v1", mode: .responses)!
    checkEqual(scopeA, "https://api.openai.com:443/v1|responses", "P1-02 scope canonical form")
    checkEqual(
      KeyboardCore.credentialScope(base: "https://API.OpenAI.com/v1/", mode: .responses), scopeA,
      "P1-02 scope host case and trailing slash canonicalized")

    func cred(
      account: String = providerA, scope: String = scopeA, key: String = "sk-test-key-1",
      version: String? = version1
    ) -> MirroredCredential {
      MirroredCredential(account: account, scope: scope, key: key, version: version)
    }

    // Happy path: UUID + scope + version all agree.
    checkEqual(
      KeyboardCore.selectCredential(candidates: [cred()], config: config()),
      .key("sk-test-key-1"), "P1-02 bound credential accepted")

    // UUID shortcut must not bypass scope: mirror still holds the old scope
    // (address changed in config, mirror not yet updated) -> refuse, never use.
    let scopeOther = KeyboardCore.credentialScope(base: "https://other.example.com/v1", mode: .responses)!
    checkEqual(
      KeyboardCore.selectCredential(
        candidates: [cred(scope: scopeOther)], config: config()),
      .mismatch, "P1-02 UUID hit with stale scope refused")

    // Mirror write failed after config published a new version: old mirror
    // (version1) under new config (version2) -> refuse.
    checkEqual(
      KeyboardCore.selectCredential(candidates: [cred()], config: config(version: version2)),
      .mismatch, "P1-02 stale mirror version refused after failed re-mirror")

    // Recovery: mirror rewritten with the published version -> usable again.
    checkEqual(
      KeyboardCore.selectCredential(
        candidates: [cred(version: version2)], config: config(version: version2)),
      .key("sk-test-key-1"), "P1-02 recovered mirror usable")

    // Legacy mirror without a version stamp -> refuse (fail closed).
    checkEqual(
      KeyboardCore.selectCredential(candidates: [cred(version: nil)], config: config()),
      .mismatch, "P1-02 unversioned legacy mirror refused")

    // Config without a credential version (old main app) -> refuse.
    checkEqual(
      KeyboardCore.selectCredential(candidates: [cred()], config: config(version: nil)),
      .mismatch, "P1-02 unversioned config refused")

    // Address change: config moved to a new base; mirror scope is the old one.
    checkEqual(
      KeyboardCore.selectCredential(
        candidates: [cred()], config: config(base: "https://other.example.com/v1")),
      .mismatch, "P1-02 address change invalidates old mirror")

    // UUID present but mirror item missing -> absent (no silent scope fallback
    // to another provider's item that happens to share the scope).
    checkEqual(
      KeyboardCore.selectCredential(
        candidates: [cred(account: providerB, key: "sk-other-provider")], config: config()),
      .absent, "P1-02 UUID miss does not fall back to another provider")

    // Duplicate scope without UUID binding: two different keys claim the same
    // scope+version -> ambiguous, refuse rather than pick one arbitrarily.
    checkEqual(
      KeyboardCore.selectCredential(
        candidates: [cred(key: "sk-one"), cred(account: providerB, key: "sk-two")],
        config: config(providerID: nil)),
      .ambiguous, "P1-02 duplicate scope with different keys refused")

    // Duplicate scope with UUID binding: the bound provider wins deterministically.
    checkEqual(
      KeyboardCore.selectCredential(
        candidates: [cred(account: providerB, key: "sk-two"), cred(key: "sk-one")],
        config: config()),
      .key("sk-one"), "P1-02 duplicate scope resolved by UUID binding")

    // Scope-only path (no providerID) with a single matching credential works.
    checkEqual(
      KeyboardCore.selectCredential(candidates: [cred()], config: config(providerID: nil)),
      .key("sk-test-key-1"), "P1-02 scope-only single match accepted")

    // Scope-only path with matching scope but wrong version -> mismatch, not absent.
    checkEqual(
      KeyboardCore.selectCredential(
        candidates: [cred(version: version2)], config: config(providerID: nil)),
      .mismatch, "P1-02 scope-only version mismatch refused")

    // No candidates at all -> absent.
    checkEqual(
      KeyboardCore.selectCredential(candidates: [], config: config()),
      .absent, "P1-02 no mirror is absent")

    // Invalid endpoint in config -> invalid configuration, never a key.
    checkEqual(
      KeyboardCore.selectCredential(candidates: [cred()], config: config(base: "http://api.openai.com/v1")),
      .invalidConfiguration, "P1-02 non-HTTPS config refused")

    // Empty / malformed keys never selected.
    checkEqual(
      KeyboardCore.selectCredential(candidates: [cred(key: "  ")], config: config()),
      .mismatch, "P1-02 blank key refused")
    checkEqual(
      KeyboardCore.selectCredential(candidates: [cred(key: "bad\nkey")], config: config()),
      .mismatch, "P1-02 control-character key refused")

    // MARK: - P1-02: redirects are never followed (main API NoRedirect semantics)

    let original = URL(string: "https://api.openai.com/v1/responses")!
    check(
      !KeyboardCore.shouldFollowRedirect(from: original, to: URL(string: "https://evil.example.com/steal")!),
      "P1-02 cross-domain redirect refused")
    check(
      !KeyboardCore.shouldFollowRedirect(from: original, to: URL(string: "https://api.openai.com/v1/other")!),
      "P1-02 same-domain redirect refused")
    check(
      !KeyboardCore.shouldFollowRedirect(from: original, to: URL(string: "http://api.openai.com/v1/responses")!),
      "P1-02 https-to-http downgrade redirect refused")

    // MARK: - P1-07: selection truncation must never fall back to deleting text before the cursor

    let fingerprintA = KeyboardCore.providerFingerprint(config: config())
    let fingerprintB = KeyboardCore.providerFingerprint(
      config: config(base: "https://other.example.com/v1"))
    check(fingerprintA != fingerprintB, "P1-07 provider fingerprint changes with endpoint")
    checkEqual(
      KeyboardCore.providerFingerprint(config: config()), fingerprintA,
      "P1-07 provider fingerprint stable for same config")

    func snapshot(
      doc: String = "doc-1", selected: String? = nil, before: String = ""
    ) -> ContextSnapshot {
      ContextSnapshot(documentID: doc, selectedText: selected, beforeInput: before)
    }
    func capture(
      _ snap: ContextSnapshot, generation: Int = 7, fullAccess: Bool = true,
      source: String = "it-IT", target: String = "zh-CN", fingerprint: String = fingerprintA
    ) -> ContextCapture {
      KeyboardCore.captureContext(
        snapshot: snap, sourceID: source, targetID: target,
        providerFingerprint: fingerprint, fullAccess: fullAccess, generation: generation)
    }
    func plan(
      _ binding: ReplacementBinding, _ snap: ContextSnapshot, generation: Int = 7,
      fullAccess: Bool = true, source: String = "it-IT", target: String = "zh-CN",
      fingerprint: String = fingerprintA, translation: String = "译文"
    ) -> ReplacementPlan? {
      KeyboardCore.replacementPlan(
        binding: binding, current: snap, sourceID: source, targetID: target,
        providerFingerprint: fingerprint, fullAccess: fullAccess,
        generation: generation, translation: translation)
    }
    func readyBinding(_ capture: ContextCapture) -> ReplacementBinding? {
      if case .ready(let captured) = capture { return captured.binding }
      return nil
    }

    // Grapheme-cluster counting: combined emoji, flags and accents count once.
    checkEqual("👨‍👩‍👧‍👦".count, 1, "P1-07 family emoji is one grapheme cluster")
    checkEqual("🇮🇹".count, 1, "P1-07 flag is one grapheme cluster")
    checkEqual("e\u{301}".count, 1, "P1-07 combining accent is one grapheme cluster")
    checkEqual(ContextDigest("👨‍👩‍👧‍👦🇮🇹e\u{301}").graphemeCount, 3, "P1-07 digest counts grapheme clusters")

    // A 501-cluster selection is refused outright; it is never truncated
    // into a delete-before-cursor plan.
    let sel501 = String(repeating: "👨‍👩‍👧‍👦", count: 501)
    checkEqual(capture(snapshot(selected: sel501)), .tooLongSelection(graphemeCount: 501),
      "P1-07 501-cluster selection refused")
    let sel500 = String(repeating: "a", count: 500)
    check(readyBinding(capture(snapshot(selected: sel500))) != nil,
      "P1-07 500-cluster selection accepted")

    // Two different over-long selections sharing a 500-cluster suffix are
    // both refused at capture time (no suffix comparison can equate them).
    let suffix500 = String(repeating: "x", count: 500)
    checkEqual(capture(snapshot(selected: "甲" + suffix500)), .tooLongSelection(graphemeCount: 501),
      "P1-07 over-long selection A refused")
    checkEqual(capture(snapshot(selected: "乙" + suffix500)), .tooLongSelection(graphemeCount: 501),
      "P1-07 over-long selection B refused")

    // Same suffix, different selection (within the limit): the plan for the
    // first selection must not delete the second.
    let selA = "甲" + String(repeating: "x", count: 499)
    let selB = "乙" + String(repeating: "x", count: 499)
    let bindingA = readyBinding(capture(snapshot(selected: selA)))!
    checkEqual(plan(bindingA, snapshot(selected: selA)), .replaceSelection(translation: "译文"),
      "P1-07 unchanged selection replaces selection")
    check(plan(bindingA, snapshot(selected: selB)) == nil,
      "P1-07 same-suffix different selection not deleted")

    // Same text in a different input field (document) invalidates the plan.
    check(plan(bindingA, snapshot(doc: "doc-2", selected: selA)) == nil,
      "P1-07 cross-field same text invalidated")

    // Permission, language, provider and generation changes invalidate.
    check(plan(bindingA, snapshot(selected: selA), fullAccess: false) == nil,
      "P1-07 full-access loss invalidates")
    check(plan(bindingA, snapshot(selected: selA), target: "en-US") == nil,
      "P1-07 language change invalidates")
    check(plan(bindingA, snapshot(selected: selA), fingerprint: fingerprintB) == nil,
      "P1-07 provider change invalidates")
    check(plan(bindingA, snapshot(selected: selA), generation: 8) == nil,
      "P1-07 stale generation invalidates")

    // Selection cleared or replaced by different text invalidates.
    check(plan(bindingA, snapshot(selected: nil, before: selA)) == nil,
      "P1-07 cleared selection never falls back to before-cursor deletion")
    check(plan(bindingA, snapshot(selected: "完全不同的文字")) == nil,
      "P1-07 changed selection invalidates")

    // Before-cursor context: only the trailing 500 clusters are translated,
    // and the plan is pinned to the full before-input text.
    let before600 = String(repeating: "y", count: 100) + suffix500
    let beforeCapture = capture(snapshot(before: before600))
    let beforeBinding = readyBinding(beforeCapture)!
    if case .ready(let captured) = beforeCapture {
      checkEqual(captured.text, suffix500, "P1-07 before-cursor text capped to suffix")
    } else {
      check(false, "P1-07 before-cursor capture ready")
    }
    checkEqual(plan(beforeBinding, snapshot(before: before600)),
      .deleteBeforeCursor(count: 500, translation: "译文"),
      "P1-07 unchanged before-cursor plan deletes translated suffix")
    // Same suffix but different preceding text: must not delete.
    let beforeChanged = String(repeating: "z", count: 100) + suffix500
    check(plan(beforeBinding, snapshot(before: beforeChanged)) == nil,
      "P1-07 same-suffix different before-text not deleted")
    // A selection appearing after a before-cursor capture invalidates.
    check(plan(beforeBinding, snapshot(selected: "新选区", before: before600)) == nil,
      "P1-07 new selection invalidates before-cursor plan")
    // Text appended after capture invalidates.
    check(plan(beforeBinding, snapshot(before: before600 + "新")) == nil,
      "P1-07 appended text invalidates before-cursor plan")

    // Empty context captures as empty; whitespace-only selection still counts
    // as a selection of its exact clusters.
    checkEqual(capture(snapshot()), .empty, "P1-07 empty context")
    check(readyBinding(capture(snapshot(selected: "  "))) != nil,
      "P1-07 whitespace selection captured exactly")

    // MARK: - P2: Google Translate v2 in the keyboard

    let googleBase = "https://translation.googleapis.com/language/translate"
    func googleConfig(
      base: String = googleBase, model: String = "nmt", appleOffline: Bool? = nil
    ) -> KeyboardProviderConfig {
      var c = config(base: base, mode: .googleTranslate, model: model)
      c.appleOffline = appleOffline
      return c
    }

    // Language mapping matches the main API's googleLanguage table.
    let expectedGoogleCodes = [
      "zh-CN": "zh-CN", "it-IT": "it", "en-US": "en", "zh-TW": "zh-TW",
      "fr-FR": "fr", "de-DE": "de", "es-ES": "es", "pt-PT": "pt",
      "ja-JP": "ja", "ko-KR": "ko", "ar-SA": "ar", "ur-PK": "ur", "ru-RU": "ru",
    ]
    for language in KeyboardLanguage.all {
      checkEqual(
        KeyboardCore.googleLanguageCode(english: language.english),
        expectedGoogleCodes[language.id], "P2 google code for \(language.id)")
    }
    check(KeyboardCore.googleLanguageCode(english: "Klingon") == nil,
      "P2 unknown google language refused")

    // Endpoint pinning mirrors the main API: only the official HTTPS
    // v2 base may ever receive the key.
    checkEqual(
      KeyboardCore.requestURL(config: googleConfig())?.absoluteString,
      "https://translation.googleapis.com/language/translate/v2", "P2 google v2 URL")
    check(KeyboardCore.requestURL(config: googleConfig(base: "https://evil.example.com/language/translate")) == nil,
      "P2 google non-official host refused")
    check(KeyboardCore.requestURL(config: googleConfig(base: "http://translation.googleapis.com/language/translate")) == nil,
      "P2 google http refused")
    check(KeyboardCore.requestURL(config: googleConfig(base: "https://translation.googleapis.com:8443/language/translate")) == nil,
      "P2 google non-443 port refused")
    check(KeyboardCore.requestURL(config: googleConfig(base: "https://translation.googleapis.com/language/translate/v3")) == nil,
      "P2 google wrong path refused")
    checkEqual(
      KeyboardCore.credentialScope(base: googleBase, mode: .googleTranslate),
      "https://translation.googleapis.com:443/language/translate|googleTranslate",
      "P2 google scope matches main API")

    // Request shape: x-goog-api-key header, NMT body, no Authorization.
    let googleRequest = KeyboardCore.makeRequest(
      config: googleConfig(), key: "AIza-test-key", text: "  Buongiorno  ",
      from: "Italian", to: "Simplified Chinese")
    check(googleRequest != nil, "P2 google request built")
    checkEqual(googleRequest?.value(forHTTPHeaderField: "x-goog-api-key"), "AIza-test-key",
      "P2 google api key header")
    check(googleRequest?.value(forHTTPHeaderField: "Authorization") == nil,
      "P2 google sends no Authorization header")
    checkEqual(googleRequest?.httpMethod, "POST", "P2 google POST")
    if let body = googleRequest?.httpBody,
      let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
    {
      checkEqual(json["q"] as? [String], ["Buongiorno"], "P2 google q is trimmed core")
      checkEqual(json["target"] as? String, "zh-CN", "P2 google target code")
      checkEqual(json["source"] as? String, "it", "P2 google source code")
      checkEqual(json["format"] as? String, "text", "P2 google format text")
      checkEqual(json["model"] as? String, "nmt", "P2 google model nmt")
    } else {
      check(false, "P2 google body JSON")
    }
    check(
      KeyboardCore.makeRequest(
        config: googleConfig(model: "base"), key: "AIza-test-key", text: "Ciao",
        from: "Italian", to: "English") == nil,
      "P2 google non-NMT model refused")
    check(
      KeyboardCore.makeRequest(
        config: googleConfig(), key: "AIza-test-key", text: "   ",
        from: "Italian", to: "English") == nil,
      "P2 google whitespace-only text refused")
    check(
      KeyboardCore.makeRequest(
        config: googleConfig(), key: "AIza-test-key", text: "Ciao",
        from: "Klingon", to: "English") == nil,
      "P2 google unknown source language refused")

    // Outer whitespace is preserved around the translated core.
    let split = KeyboardCore.splitOuterWhitespace("  Buongiorno\n")
    checkEqual(split.prefix, "  ", "P2 whitespace prefix")
    checkEqual(split.core, "Buongiorno", "P2 whitespace core")
    checkEqual(split.suffix, "\n", "P2 whitespace suffix")

    // Response parsing: exactly one translation, entities decoded once.
    func googleData(_ translations: [[String: Any]]) -> Data {
      try! JSONSerialization.data(withJSONObject: ["data": ["translations": translations]])
    }
    checkEqual(
      KeyboardCore.parseTranslation(
        mode: .googleTranslate,
        data: googleData([["translatedText": "你好 &amp; 朋友&#39;s"]])),
      "你好 & 朋友's", "P2 google parse decodes entities")
    check(
      KeyboardCore.parseTranslation(mode: .googleTranslate, data: googleData([])) == nil,
      "P2 google zero translations refused")
    check(
      KeyboardCore.parseTranslation(
        mode: .googleTranslate,
        data: googleData([["translatedText": "一"], ["translatedText": "二"]])) == nil,
      "P2 google two translations refused")
    check(
      KeyboardCore.parseTranslation(
        mode: .googleTranslate, data: googleData([["detectedSourceLanguage": "it"]])) == nil,
      "P2 google missing translatedText refused")
    check(
      KeyboardCore.parseTranslation(
        mode: .googleTranslate, data: googleData([["translatedText": "  "]])) == nil,
      "P2 google blank translation refused")
    checkEqual(KeyboardCore.googleDecodeEntities("&amp;lt;"), "&lt;",
      "P2 entities decoded exactly once")

    // A translation echoing the key is never surfaced.
    check(!KeyboardCore.translationIsSafe("leaked AIza-test-key here", key: "AIza-test-key"),
      "P2 key echo refused")
    check(KeyboardCore.translationIsSafe("正常译文", key: "AIza-test-key"),
      "P2 clean translation accepted")

    // MARK: - P2: Apple offline is disclosed, never silently replaced by cloud

    checkEqual(
      KeyboardCore.engineAvailability(config: googleConfig(appleOffline: true)),
      .appleOfflineUnavailable, "P2 apple offline config unavailable in keyboard")
    checkEqual(
      KeyboardCore.engineAvailability(config: googleConfig(appleOffline: false)),
      .cloud, "P2 cloud config available")
    checkEqual(
      KeyboardCore.engineAvailability(config: googleConfig()),
      .cloud, "P2 legacy config without flag treated as cloud")
    check(
      KeyboardClientError.appleOfflineUnavailable.chineseMessage.contains("主 App"),
      "P2 apple offline message guides to main app")
    check(
      KeyboardCore.providerFingerprint(config: googleConfig(appleOffline: true))
        != KeyboardCore.providerFingerprint(config: googleConfig(appleOffline: false)),
      "P2 fingerprint changes with apple offline flag")

    // Shared-config JSON round-trips the new fields and tolerates old JSON.
    let sharedJSON = """
      {"name":"Google 翻译","base":"https://translation.googleapis.com/language/translate","model":"nmt","mode":"googleTranslate","providerID":"\(providerA)","credentialVersion":"\(version1)","appleOffline":true}
      """
    let decodedShared = KeyboardProviderConfig.decode(json: sharedJSON)
    checkEqual(decodedShared?.appleOffline, true, "P2 shared JSON appleOffline decoded")
    checkEqual(decodedShared?.credentialVersion, version1, "P2 shared JSON version decoded")
    let legacyJSON = """
      {"name":"OpenAI","base":"https://api.openai.com/v1","model":"gpt-test","mode":"responses"}
      """
    let decodedLegacy = KeyboardProviderConfig.decode(json: legacyJSON)
    check(decodedLegacy != nil && decodedLegacy?.appleOffline == nil
      && decodedLegacy?.credentialVersion == nil,
      "P2 legacy shared JSON still decodes")

    if t.failures > 0 {
      print("KeyboardClusterB: \(t.failures) failure(s)")
      exit(1)
    }
    print("KeyboardClusterB: all checks passed")
  }
}
