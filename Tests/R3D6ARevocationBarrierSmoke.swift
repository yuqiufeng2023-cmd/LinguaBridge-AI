import Foundation

// R3 §6 (cluster D6a): keyboard revocation must not silently ignore a
// failed manifest write. Revocation counts as complete only when at
// least one persistent refusal barrier verifiably landed (manifest
// file, shared-defaults refusal marker, or mirror tombstones); a
// manifest failure is recorded persistently either way, and cleanup
// targets the union of current, old-manifest, ever-mirrored and
// pending provider IDs — never only the current provider list.
// The production decision logic is extracted verbatim from
// LinguaBridgeApp.swift between the R3D6A-POLICY markers by the
// runner script; this harness drives it with fault-injected file I/O
// in a temp directory. No real key, network call or paid request.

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

@main struct R3D6ARevocationBarrierSmoke {
  static func main() {
    let t = CheckRunner()
    func check(_ c: Bool, _ n: String) { t.check(c, n) }
    typealias Policy = KeyboardRevocationBarrierPolicy

    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("r3d6a-\(UUID().uuidString)")
    try! fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    // --- Fault-injected manifest file I/O -------------------------------
    // A manifest "write" mirrors the production shape: encode a small
    // JSON document, write atomically, read back and verify fields.
    func writeManifest(to url: URL, generation: Int, revokedThrough: Int) -> Bool {
      let doc: [String: Any] = [
        "authGeneration": generation,
        "revokedThroughGeneration": revokedThrough,
        "credentialState": "revoked",
      ]
      guard let data = try? JSONSerialization.data(withJSONObject: doc) else { return false }
      do { try data.write(to: url, options: .atomic); return true } catch { return false }
    }
    func readManifest(at url: URL) -> (state: String?, generation: Int?, revokedThrough: Int?) {
      guard let data = try? Data(contentsOf: url),
        let doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { return (nil, nil, nil) }
      return (doc["credentialState"] as? String,
              doc["authGeneration"] as? Int,
              doc["revokedThroughGeneration"] as? Int)
    }

    let generation = 7
    let revokedThrough = 5

    // Case 1: manifest write succeeds and readback verifies.
    let okURL = root.appendingPathComponent("credential-auth.json")
    let writtenOK = writeManifest(to: okURL, generation: generation, revokedThrough: revokedThrough)
    let rbOK = readManifest(at: okURL)
    let manifestOK = Policy.manifestBarrierVerified(
      written: writtenOK, readbackState: rbOK.state,
      readbackGeneration: rbOK.generation, readbackRevokedThrough: rbOK.revokedThrough,
      requiredGeneration: generation, requiredRevokedThrough: revokedThrough)
    check(writtenOK && manifestOK, "R3D6A manifest barrier verifies on write+readback")

    // Case 2: manifest write fails (path blocked by a directory, the
    // portable stand-in for an App Group write failure). The barrier
    // must NOT verify, and the failure must be recorded.
    let blockedURL = root.appendingPathComponent("blocked-auth.json")
    try! fm.createDirectory(at: blockedURL, withIntermediateDirectories: true)
    let writtenBad = writeManifest(to: blockedURL, generation: generation, revokedThrough: revokedThrough)
    let rbBad = readManifest(at: blockedURL)
    let manifestBad = Policy.manifestBarrierVerified(
      written: writtenBad, readbackState: rbBad.state,
      readbackGeneration: rbBad.generation, readbackRevokedThrough: rbBad.revokedThrough,
      requiredGeneration: generation, requiredRevokedThrough: revokedThrough)
    check(!writtenBad && !manifestBad, "R3D6A failed manifest write does not verify as a barrier")

    // Stale readback (old active manifest still on disk) must not
    // verify either: state/generation must match the revocation.
    let staleURL = root.appendingPathComponent("stale-auth.json")
    _ = writeManifest(to: staleURL, generation: 5, revokedThrough: 0)
    let rbStale = readManifest(at: staleURL)
    check(
      !Policy.manifestBarrierVerified(
        written: false, readbackState: rbStale.state,
        readbackGeneration: rbStale.generation, readbackRevokedThrough: rbStale.revokedThrough,
        requiredGeneration: generation, requiredRevokedThrough: revokedThrough),
      "R3D6A stale manifest readback does not verify")

    // --- Shared-defaults refusal barrier (file-backed stand-in) --------
    let defaultsURL = root.appendingPathComponent("shared-defaults.json")
    func writeDefaults(_ dict: [String: Any]) {
      let data = try! JSONSerialization.data(withJSONObject: dict)
      try! data.write(to: defaultsURL, options: .atomic)
    }
    func readDefaults() -> [String: Any] {
      guard let data = try? Data(contentsOf: defaultsURL),
        let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { return [:] }
      return dict
    }
    // Revocation removes the provider JSON and sets the refusal marker.
    writeDefaults(["keyboardProviderJSON": "{\"providerID\":\"old\"}"])
    var defaults = readDefaults()
    defaults.removeValue(forKey: "keyboardProviderJSON")
    defaults["keyboardAuthorizationRevokedGeneration"] = generation
    writeDefaults(defaults)
    let afterDefaults = readDefaults()
    let defaultsOK = Policy.sharedDefaultsBarrierVerified(
      providerJSONPresent: afterDefaults["keyboardProviderJSON"] != nil,
      refusalMarkerGeneration: afterDefaults["keyboardAuthorizationRevokedGeneration"] as? Int,
      requiredGeneration: generation)
    check(defaultsOK, "R3D6A shared-defaults refusal barrier verifies after removal+marker")
    check(
      !Policy.sharedDefaultsBarrierVerified(
        providerJSONPresent: true, refusalMarkerGeneration: generation,
        requiredGeneration: generation),
      "R3D6A surviving provider JSON defeats the defaults barrier")
    check(
      !Policy.sharedDefaultsBarrierVerified(
        providerJSONPresent: false, refusalMarkerGeneration: generation - 1,
        requiredGeneration: generation),
      "R3D6A stale refusal marker does not verify")

    // --- Mirror tombstone barrier --------------------------------------
    let presetID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    let oldManifestID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
    let everMirroredID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
    let pendingID = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!

    // Config-corruption startup: current providers are presets only,
    // yet cleanup must still target every historical ID.
    let targets = Policy.cleanupTargets(
      currentProviderIDs: [presetID],
      oldManifestProviderIDs: [oldManifestID],
      everMirroredProviderIDs: [everMirroredID, oldManifestID],
      pendingProviderIDs: [pendingID])
    check(
      Set(targets) == Set([presetID, oldManifestID, everMirroredID, pendingID])
        && targets.count == 4,
      "R3D6A cleanup targets union old-manifest/ever-mirrored/pending IDs, not only current")

    // Simulate the mirror store: every target gets tombstoned.
    var mirrorStore: [String: String] = [
      oldManifestID.uuidString: "secret-old",
      everMirroredID.uuidString: "secret-mirrored",
      pendingID.uuidString: "secret-pending",
    ]
    var failed: Set<UUID> = []
    for id in targets {
      if id == pendingID { failed.insert(id); continue }  // injected keychain failure
      mirrorStore[id.uuidString] = "revoked"
    }
    check(
      mirrorStore[oldManifestID.uuidString] == "revoked"
        && mirrorStore[everMirroredID.uuidString] == "revoked",
      "R3D6A old IDs absent from current provider list are still tombstoned")
    check(
      !Policy.mirrorBarrierVerified(targetIDs: targets, failedIDs: failed),
      "R3D6A mirror barrier fails while any target tombstone failed")
    check(
      Policy.mirrorBarrierVerified(targetIDs: targets, failedIDs: []),
      "R3D6A mirror barrier verifies when every target tombstoned")
    check(
      !Policy.mirrorBarrierVerified(targetIDs: [], failedIDs: []),
      "R3D6A empty target set is not a tombstone barrier")

    // Pending bookkeeping must preserve IDs it cannot resolve to a
    // current provider (the old filter-by-current-list dropped them).
    let pendingStrings = [pendingID.uuidString, "not-a-uuid-legacy", oldManifestID.uuidString]
    let remaining = Policy.remainingPendingIDs(
      pending: pendingStrings, succeededIDs: [oldManifestID])
    check(
      remaining == [pendingID.uuidString, "not-a-uuid-legacy"],
      "R3D6A pending revocations preserve unresolved/unknown IDs")

    // --- Barrier decision matrix ---------------------------------------
    let onlyDefaults = Policy.Barriers(
      manifestVerified: false, sharedDefaultsRefusalVerified: true, mirrorTombstoneVerified: false)
    check(Policy.revocationComplete(onlyDefaults),
      "R3D6A one landed barrier completes revocation despite manifest failure")
    check(Policy.shouldPersistManifestFailure(onlyDefaults),
      "R3D6A manifest failure is recorded even when another barrier lands")
    check(!Policy.requiresVisibleErrorAndRetry(onlyDefaults),
      "R3D6A landed barrier needs no visible revocation error")

    let noneLanded = Policy.Barriers(
      manifestVerified: false, sharedDefaultsRefusalVerified: false, mirrorTombstoneVerified: false)
    check(!Policy.revocationComplete(noneLanded),
      "R3D6A no landed barrier means revocation is not complete")
    check(Policy.requiresVisibleErrorAndRetry(noneLanded),
      "R3D6A no landed barrier requires visible error and scheduled retry")
    check(Policy.shouldPersistManifestFailure(noneLanded),
      "R3D6A total barrier failure persists the manifest failure record")

    let allLanded = Policy.Barriers(
      manifestVerified: true, sharedDefaultsRefusalVerified: true, mirrorTombstoneVerified: true)
    check(Policy.revocationComplete(allLanded) && !Policy.shouldPersistManifestFailure(allLanded),
      "R3D6A verified manifest clears the manifest-failure record")

    // End-to-end fault injection: manifest blocked, defaults barrier
    // lands, one mirror fails -> revocation completes via defaults,
    // manifest failure recorded, failed mirror stays pending.
    let e2e = Policy.Barriers(
      manifestVerified: manifestBad,
      sharedDefaultsRefusalVerified: defaultsOK,
      mirrorTombstoneVerified: Policy.mirrorBarrierVerified(targetIDs: targets, failedIDs: failed))
    check(Policy.revocationComplete(e2e),
      "R3D6A fault-injected run completes through the defaults barrier")
    check(Policy.shouldPersistManifestFailure(e2e),
      "R3D6A fault-injected run still records the manifest write failure")

    if t.failures > 0 {
      print("R3D6ARevocationBarrierSmoke: \(t.failures) failure(s)")
      exit(1)
    }
    print("R3D6ARevocationBarrierSmoke: all checks passed")
  }
}
