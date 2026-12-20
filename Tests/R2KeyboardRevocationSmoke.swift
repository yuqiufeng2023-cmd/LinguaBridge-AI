import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

// R2-03: when the main app enters an untrusted configuration state, the
// keyboard must not keep sending with a previously published shared
// authorization. The host writes a monotonic-generation authorization
// manifest (credential-auth.json) as the security boundary, notifies
// the keyboard, and only then deletes mirrors as hygiene. The keyboard
// re-reads the latest manifest before sending and before applying or
// copying a result, and fails closed on a missing, corrupt or
// rolled-back manifest. Portable logic only; no real key, network
// call or paid request is used.
// Compile with: swiftc -swift-version 5 KeyboardExtension/KeyboardCore.swift \
//   KeyboardExtension/KeyboardTranslationClient.swift \
//   Tests/R2KeyboardRevocationSmoke.swift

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
}

@main struct R2KeyboardRevocationSmoke {
  static func main() {
    let t = CheckRunner()
    func check(_ c: Bool, _ n: String) { t.check(c, n) }

    let providerA = "11111111-1111-1111-1111-111111111111"
    let credentialVersion = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"

    func configJSON(generation: Int?, appleOffline: Bool = false) -> String {
      var fields = [
        "\"name\":\"Test\"", "\"base\":\"https://api.openai.com/v1\"",
        "\"model\":\"gpt-test\"", "\"mode\":\"responses\"",
        "\"providerID\":\"\(providerA)\"", "\"credentialVersion\":\"\(credentialVersion)\"",
        "\"appleOffline\":\(appleOffline)",
      ]
      if let generation { fields.append("\"authGeneration\":\(generation)") }
      return "{" + fields.joined(separator: ",") + "}"
    }

    func manifestJSON(
      generation: Int, revokedThrough: Int = 0, state: String = "active",
      config: KeyboardProviderConfig
    ) -> String {
      let manifest = KeyboardAuthorizationManifest(
        authGeneration: generation, revokedThroughGeneration: revokedThrough,
        credentialState: KeyboardAuthorizationManifest.CredentialState(rawValue: state)!,
        credentialFingerprint: KeyboardCore.credentialFingerprint(config: config) ?? "",
        configDigest: KeyboardCore.configDigest(config: config),
        issuedAt: "2026-12-19T00:00:00Z",
        revokedAt: state == "revoked" ? "2026-12-19T00:00:00Z" : nil,
        revocationReason: state == "revoked" ? "configurationUntrusted" : nil)
      let data = try! JSONEncoder().encode(manifest)
      return String(decoding: data, as: UTF8.self)
    }

    // A usable mirror exists and the host published generation 5.
    let publishedJSON = configJSON(generation: 5)
    let published = KeyboardProviderConfig.decode(json: publishedJSON)!
    let activeManifest = manifestJSON(generation: 5, config: published)
    check(
      KeyboardCore.authorizationDecision(freshJSON: publishedJSON, manifestJSON: activeManifest)
        == .authorized(published),
      "R2-03 published generation is authorized")
    check(
      KeyboardCore.authorizationDecision(
        freshJSON: publishedJSON, manifestJSON: activeManifest,
        highestSeenGeneration: 5, highestRevokedThrough: 0)
        == .authorized(published),
      "R2-03 current generation passes rollback check")

    // Host configuration becomes unreadable / a credential transaction
    // is undecided: the host writes a revoked manifest (generation 6,
    // revokedThrough 5) and clears the shared JSON. Even if the JSON
    // removal were lost and the mirror delete failed, the manifest
    // alone must refuse the send.
    let revokedManifest = manifestJSON(
      generation: 6, revokedThrough: 5, state: "revoked", config: published)
    check(
      KeyboardCore.authorizationDecision(freshJSON: nil, manifestJSON: revokedManifest)
        == .revoked,
      "R2-03 revoked manifest refuses send")
    check(
      KeyboardCore.authorizationDecision(freshJSON: publishedJSON, manifestJSON: revokedManifest)
        == .revoked,
      "R2-03 revoked-through covers the cached generation")
    check(
      KeyboardCore.authorizationDecision(freshJSON: publishedJSON, manifestJSON: nil)
        == .missing,
      "R2-03 missing manifest fails closed")
    check(
      KeyboardCore.authorizationDecision(freshJSON: publishedJSON, manifestJSON: "not json")
        == .missing,
      "R2-03 corrupt manifest fails closed")
    check(
      KeyboardCore.authorizationDecision(
        freshJSON: publishedJSON, manifestJSON: activeManifest,
        highestSeenGeneration: 6, highestRevokedThrough: 5)
        == .revoked,
      "R2-03 rolled-back manifest fails closed")
    check(
      KeyboardCore.authorizationDecision(
        freshJSON: configJSON(generation: nil), manifestJSON: activeManifest)
        == .mismatch,
      "R2-03 legacy JSON without generation refuses send")
    check(
      KeyboardCore.authorizationDecision(
        freshJSON: configJSON(generation: 4), manifestJSON: activeManifest)
        == .mismatch,
      "R2-03 stale generation refuses send")

    // The keyboard holds a cached snapshot of generation 5 while the
    // host revokes and the mirror delete fails (fault injection): the
    // mirrored credential still matches the cached config, yet no
    // request may be built because the manifest check runs first.
    let scope = KeyboardCore.credentialScope(base: published.base, mode: published.mode)!
    let survivingMirror = MirroredCredential(
      account: providerA, scope: scope, key: "sk-test-key-1", version: credentialVersion,
      generation: 5, fingerprint: KeyboardCore.credentialFingerprint(config: published))
    check(
      KeyboardCore.selectCredential(candidates: [survivingMirror], config: published)
        == .key("sk-test-key-1"),
      "R2-03 fault injection: mirror survives failed delete")
    check(
      KeyboardCore.sendDecision(
        cached: published, freshJSON: publishedJSON, manifestJSON: revokedManifest)
        == .revoked,
      "R2-03 cached snapshot cannot authorize a send after revocation")
    // A mirror from another generation, or a tombstone, never matches.
    var staleMirror = survivingMirror
    staleMirror.generation = 4
    check(
      KeyboardCore.selectCredential(candidates: [staleMirror], config: published) == .mismatch,
      "R2-03 mirror from another generation is refused")
    let tombstone = MirroredCredential(
      account: providerA, scope: "revoked", key: "", version: credentialVersion)
    check(
      KeyboardCore.selectCredential(candidates: [tombstone], config: published) == .mismatch,
      "R2-03 tombstone mirror is refused")

    // After repair the host republishes under generation 7: sends are
    // authorized again, but only with the fresh configuration.
    let republishedJSON = configJSON(generation: 7)
    let republished = KeyboardProviderConfig.decode(json: republishedJSON)!
    let republishedManifest = manifestJSON(
      generation: 7, revokedThrough: 5, config: republished)
    check(
      KeyboardCore.sendDecision(
        cached: published, freshJSON: republishedJSON, manifestJSON: republishedManifest,
        highestSeenGeneration: 6, highestRevokedThrough: 5)
        == .authorized(republished),
      "R2-03 republished generation authorizes send with fresh config")

    // Switching the host to Apple offline republishes with a new
    // generation and appleOffline=true: the old cloud authorization is
    // superseded, so a result produced under it is stale.
    let offlineJSON = configJSON(generation: 8, appleOffline: true)
    let offline = KeyboardProviderConfig.decode(json: offlineJSON)!
    let offlineManifest = manifestJSON(generation: 8, revokedThrough: 5, config: offline)
    check(
      KeyboardCore.sendDecision(
        cached: republished, freshJSON: offlineJSON, manifestJSON: offlineManifest)
        == .authorized(offline),
      "R2-03 apple offline republish is the current authorization")
    check(
      KeyboardCore.engineAvailability(config: offline) == .appleOfflineUnavailable,
      "R2-03 apple offline authorization refuses cloud sending")

    // A finished result may be replaced/copied only while its
    // generation and fingerprint still match the latest manifest.
    let fingerprint5 = KeyboardCore.providerFingerprint(config: published)
    check(
      KeyboardCore.resultIsCurrent(
        resultGeneration: 5, resultFingerprint: fingerprint5,
        freshJSON: publishedJSON, manifestJSON: activeManifest),
      "R2-03 current result may be applied")
    check(
      !KeyboardCore.resultIsCurrent(
        resultGeneration: 5, resultFingerprint: fingerprint5,
        freshJSON: publishedJSON, manifestJSON: revokedManifest),
      "R2-03 result under revoked authorization must not replace or copy")
    check(
      !KeyboardCore.resultIsCurrent(
        resultGeneration: 5, resultFingerprint: fingerprint5,
        freshJSON: republishedJSON, manifestJSON: republishedManifest),
      "R2-03 result from superseded generation must not replace or copy")
    check(
      !KeyboardCore.resultIsCurrent(
        resultGeneration: 7, resultFingerprint: KeyboardCore.providerFingerprint(config: republished),
        freshJSON: offlineJSON, manifestJSON: offlineManifest),
      "R2-03 cloud result must not apply after apple offline switch")
    check(
      !KeyboardCore.resultIsCurrent(
        resultGeneration: nil, resultFingerprint: fingerprint5,
        freshJSON: publishedJSON, manifestJSON: activeManifest),
      "R2-03 result without generation must not replace or copy")

    // Observed generations never decrease, so a later rollback is
    // detectable even across keyboard restarts.
    let observed = KeyboardCore.observedGenerations(
      manifestJSON: revokedManifest, highestSeenGeneration: 5, highestRevokedThrough: 0)
    check(observed.seen == 6 && observed.revokedThrough == 5,
      "R2-03 observed generations advance")
    let observedRollback = KeyboardCore.observedGenerations(
      manifestJSON: activeManifest, highestSeenGeneration: observed.seen,
      highestRevokedThrough: observed.revokedThrough)
    check(observedRollback.seen == 6 && observedRollback.revokedThrough == 5,
      "R2-03 observed generations never decrease")

    // Normal keyboard language-menu operations never touch the shared
    // authorization: the same published generation stays authorized.
    // (Language changes still invalidate the pending translation
    // through GenerationGuard; they are not an authorization
    // revocation.)
    check(
      KeyboardCore.authorizationDecision(freshJSON: publishedJSON, manifestJSON: activeManifest)
        == .authorized(published),
      "R2-03 language switching does not revoke authorization")
    check(
      KeyboardCore.providerFingerprint(config: republished) != fingerprint5,
      "R2-03 fingerprint changes with authorization generation")

    // The revoked state surfaces a Chinese prompt that sends the user
    // back to the main app instead of a generic failure.
    check(
      KeyboardClientError.authorizationRevoked.chineseMessage.contains("主 App"),
      "R2-03 revoked error guides user to main app")

    if t.failures > 0 {
      print("R2KeyboardRevocation: \(t.failures) failure(s)")
      exit(1)
    }
    print("R2KeyboardRevocation: all checks passed")
  }
}
