import Foundation

// Cluster B R3-02: resuming a persisted media job must never silently
// send the remaining recognized text to a changed server
// configuration. The job freezes a non-secret authorization snapshot
// (normalized scope, provider, mode, model, credential revision,
// request parameters); resume compares the current configuration
// item by item and stops on any mismatch until the user explicitly
// re-authorizes or restarts. These tests drive the production
// decision function and the production scope normalization; the
// "outbound" counter stands in for any cloud request the resume
// path would make.
@main struct ClusterB_R302AuthorizationSmoke {
  static func check(_ ok: Bool, _ label: String = "") { precondition(ok, label) }
  static let providerID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
  static func provider(base: String = "https://api.example.com/v1", model: String = "model-a",
                       mode: Provider.Mode = .chat, temperature: Double? = nil,
                       maxOutputTokens: Int? = nil) -> Provider {
    Provider(id: providerID, name: "Example", base: base, model: model, mode: mode,
             temperature: temperature, maxOutputTokens: maxOutputTokens)
  }
  static func config(for provider: Provider, revision: String? = "rev-1") -> MediaJobAuthorizationConfig {
    MediaJobAuthorizationConfig(
      engineKind: "cloud", providerID: provider.id, providerName: provider.name,
      scope: TranslationAPI.credentialScope(provider), providerMode: provider.mode.rawValue,
      model: provider.model, credentialRevision: revision,
      temperature: provider.temperature, maxOutputTokens: provider.maxOutputTokens)
  }
  static func snapshot(for provider: Provider, revision: String = "rev-1") -> MediaJobPlanSnapshot {
    MediaJobPlanSnapshot(
      fromID: "it-IT", toID: "zh-CN", engineKind: "cloud", providerID: provider.id,
      providerName: provider.name, model: provider.model, onDevice: false,
      custom: "", mode: "balanced", scene: "general", glossary: "",
      scope: TranslationAPI.credentialScope(provider), providerMode: provider.mode.rawValue,
      credentialRevision: revision, temperature: provider.temperature,
      maxOutputTokens: provider.maxOutputTokens)
  }
  // The resume gate: an outbound request happens only on .allowed.
  static func attemptResume(snapshot: MediaJobPlanSnapshot, current: MediaJobAuthorizationConfig?,
                            outbound: inout Int) -> MediaJobResumeAuthorization.Decision {
    let decision = MediaJobResumeAuthorization.decide(snapshot: snapshot, current: current)
    if decision == .allowed { outbound += 1 }
    return decision
  }
  static func expectBlocked(_ label: String, snapshot: MediaJobPlanSnapshot,
                            current: MediaJobAuthorizationConfig?) {
    var outbound = 0
    let decision = attemptResume(snapshot: snapshot, current: current, outbound: &outbound)
    check(decision != .allowed, "R3-02 \(label): resume allowed")
    check(outbound == 0, "R3-02 \(label): outbound request made")
    print("PASS R3-02 \(label) blocked with zero outbound")
  }
  static func main() throws {
    let base = provider()
    let snap = snapshot(for: base)
    check(snap.hasValidHash && snap.hasAuthorizationSnapshot)

    // Unchanged configuration resumes.
    do {
      var outbound = 0
      let decision = attemptResume(snapshot: snap, current: config(for: base), outbound: &outbound)
      check(decision == .allowed && outbound == 1)
      print("PASS R3-02 unchanged configuration resumes")
    }
    // Cosmetic base-URL differences normalize to the same scope.
    do {
      let cosmetic = provider(base: "https://API.Example.COM:443/v1/")
      check(TranslationAPI.credentialScope(cosmetic) == TranslationAPI.credentialScope(base),
            "scope normalization")
      var outbound = 0
      let decision = attemptResume(snapshot: snap, current: config(for: cosmetic), outbound: &outbound)
      check(decision == .allowed, "normalized scope must not false-mismatch")
      print("PASS R3-02 scope normalization avoids false mismatch")
    }

    // Same provider UUID, changed configuration: every axis blocks.
    expectBlocked("base URL changed", snapshot: snap,
                  current: config(for: provider(base: "https://other.example.com/v1")))
    expectBlocked("base path changed", snapshot: snap,
                  current: config(for: provider(base: "https://api.example.com/v2")))
    expectBlocked("mode changed", snapshot: snap,
                  current: config(for: provider(mode: .responses)))
    expectBlocked("model changed", snapshot: snap,
                  current: config(for: provider(model: "model-b")))
    expectBlocked("credential revision changed", snapshot: snap,
                  current: config(for: base, revision: "rev-2"))
    expectBlocked("temperature changed", snapshot: snap,
                  current: config(for: provider(temperature: 0.7)))
    expectBlocked("max output tokens changed", snapshot: snap,
                  current: config(for: provider(maxOutputTokens: 2048)))
    expectBlocked("provider deleted", snapshot: snap, current: nil)
    expectBlocked("credential unreadable", snapshot: snap,
                  current: config(for: base, revision: nil))
    expectBlocked("endpoint now invalid", snapshot: snap,
                  current: config(for: provider(base: "http://api.example.com/v1")))

    // Mismatch reports name the changed axes for the user choice UI.
    do {
      let decision = MediaJobResumeAuthorization.decide(
        snapshot: snap, current: config(for: provider(model: "model-b"), revision: "rev-9"))
      guard case .mismatch(let changed) = decision else { fatalError("expected mismatch, got \(decision)") }
      check(changed.contains("模型") && changed.contains("密钥"), "changed axes named: \(changed)")
      print("PASS R3-02 mismatch names changed axes")
    }

    // Apple offline and cloud are never interchangeable.
    do {
      let appleSnap = MediaJobPlanSnapshot(
        fromID: "it-IT", toID: "zh-CN", engineKind: "apple", providerID: nil, providerName: nil,
        model: nil, onDevice: true, custom: "", mode: "balanced", scene: "general", glossary: "")
      let appleConfig = MediaJobAuthorizationConfig(
        engineKind: "apple", providerID: nil, providerName: nil, scope: nil, providerMode: nil,
        model: nil, credentialRevision: nil, temperature: nil, maxOutputTokens: nil)
      var outbound = 0
      check(attemptResume(snapshot: appleSnap, current: appleConfig, outbound: &outbound) == .allowed)
      expectBlocked("apple job with cloud current", snapshot: appleSnap, current: config(for: base))
      expectBlocked("cloud job with apple current", snapshot: snap, current: appleConfig)
      expectBlocked("apple job with no current engine", snapshot: appleSnap, current: nil)
      print("PASS R3-02 apple/cloud switching blocked")
    }

    // A legacy cloud snapshot (pre-R3-02 manifest: hash valid under
    // the legacy formula, no authorization fields) cannot prove its
    // original configuration and must not resume silently.
    do {
      var legacy = MediaJobPlanSnapshot(
        fromID: "it-IT", toID: "zh-CN", engineKind: "cloud", providerID: providerID,
        providerName: "Example", model: "model-a", onDevice: false,
        custom: "", mode: "balanced", scene: "general", glossary: "")
      legacy.planHash = legacy.legacyComputedHash
      check(legacy.hasValidHash, "legacy hash still validates the envelope")
      check(!legacy.hasAuthorizationSnapshot)
      expectBlocked("legacy cloud snapshot", snapshot: legacy, current: config(for: base))
      print("PASS R3-02 legacy cloud snapshot requires re-authorization")
    }

    // Explicit re-authorization rebuilds the snapshot from the
    // current configuration; only then does resume proceed.
    do {
      let changed = provider(base: "https://other.example.com/v1", model: "model-b")
      let current = config(for: changed, revision: "rev-7")
      let reauthorized = MediaJobResumeAuthorization.reauthorizedSnapshot(snap, current: current)
      check(reauthorized.hasValidHash && reauthorized.hasAuthorizationSnapshot)
      check(reauthorized.scope == TranslationAPI.credentialScope(changed))
      check(reauthorized.model == "model-b" && reauthorized.credentialRevision == "rev-7")
      var outbound = 0
      check(attemptResume(snapshot: reauthorized, current: current, outbound: &outbound) == .allowed)
      print("PASS R3-02 explicit re-authorization rebuilds the snapshot")
    }

    // The snapshot survives a manifest round trip; tampering with
    // the frozen scope breaks the plan hash and the manifest is
    // rejected as corrupt instead of resuming under a forged scope.
    do {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("clusterb-r302-" + UUID().uuidString, isDirectory: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let store = MediaJobManifestStore(root: root)
      let jobID = UUID()
      let manifest = MediaJobManifest(
        version: 1, jobID: jobID, state: "interrupted",
        createdAt: Date(timeIntervalSinceReferenceDate: 1000), updatedAt: Date(timeIntervalSinceReferenceDate: 1000),
        source: MediaJobSourceRecord(kind: "appCopy", fileName: "clip.m4a",
                                     relativePath: "source/clip.m4a", bookmarkFileName: nil,
                                     fileSize: 1234, modified: Date(timeIntervalSinceReferenceDate: 900),
                                     durationMS: 3600),
        plan: snap, durationMS: 3600,
        segments: (0..<3).map { MediaJobSegmentRecord(index: $0, status: "pending", attempts: 0, cueCount: 0, checksum: "") },
        cursorMS: 0, pendingEnd: nil, flushedSegments: 0, windowCues: [], pendingReview: [],
        skipped: [], reviewedChanges: 0, reviewFailures: 0, historyID: jobID, hasVideo: false)
      try store.save(manifest)
      let loaded = try store.load(jobID)
      check(loaded.plan == snap, "authorization snapshot round trips")
      var outbound = 0
      check(attemptResume(snapshot: loaded.plan, current: config(for: base), outbound: &outbound) == .allowed)
      var tampered = loaded
      tampered.plan.scope = "https://evil.example.com:443/v1|chat"
      try store.save(tampered)
      do {
        _ = try store.load(jobID)
        fatalError("R3-02 tampered scope loaded")
      } catch let error as MediaJobManifestError {
        if case .corrupt = error {} else { fatalError("R3-02 wrong tamper error \(error)") }
      }
      print("PASS R3-02 snapshot round trip; tampered scope rejected")
    }
  }
}
