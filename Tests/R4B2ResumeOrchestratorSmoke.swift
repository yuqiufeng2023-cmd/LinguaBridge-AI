import Foundation

// R4 P1-B (R3-02 remainder): the resume authorization gate must
// compare the user's REAL current engine selection against the
// frozen snapshot. The previous wiring rewrote the picker selection
// back to the manifest's old provider before comparing, so a
// cloud<->Apple switch compared the old configuration against
// itself and resumed without any re-authorization prompt.
//
// These tests drive the production orchestration layer
// (MediaResumeOrchestrator, the exact type MediaTranslationJob and
// the View call) with real picker selections, real provider lists
// and the production FeatureTranslationEngine resolver. The
// outbound counter is hung on the orchestrator's exit
// (perform's outbound closure, the same exit the job uses to enter
// its launch path): it must stay at zero until the user has made
// an explicit, authorized choice. The pure decide() function is
// covered separately by ClusterB_R302AuthorizationSmoke; nothing
// here calls it directly.
@main struct R4B2ResumeOrchestratorSmoke {
  nonisolated(unsafe) static var assertions = 0
  static func check(_ ok: Bool, _ label: String = "") {
    assertions += 1
    precondition(ok, label)
  }
  final class OutboundBox { var count = 0 }

  static let idA = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
  static let idB = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
  static func providerA(base: String = "https://api.example.com/v1", model: String = "model-a",
                        mode: Provider.Mode = .chat) -> Provider {
    Provider(id: idA, name: "Example", base: base, model: model, mode: mode)
  }
  static func providerB() -> Provider {
    Provider(id: idB, name: "Other", base: "https://other.example.com/v1", model: "model-b", mode: .chat)
  }
  static func cloudSnapshot(_ provider: Provider, revision: String = "rev-1",
                            onDevice: Bool = false) -> MediaJobPlanSnapshot {
    MediaJobPlanSnapshot(
      fromID: "it-IT", toID: "zh-CN", engineKind: "cloud", providerID: provider.id,
      providerName: provider.name, model: provider.model, onDevice: onDevice,
      custom: "", mode: "balanced", scene: "general", glossary: "",
      scope: TranslationAPI.credentialScope(provider), providerMode: provider.mode.rawValue,
      credentialRevision: revision, temperature: provider.temperature,
      maxOutputTokens: provider.maxOutputTokens)
  }
  static func appleSnapshot(onDevice: Bool) -> MediaJobPlanSnapshot {
    MediaJobPlanSnapshot(
      fromID: "it-IT", toID: "zh-CN", engineKind: "apple", providerID: nil, providerName: nil,
      model: nil, onDevice: onDevice, custom: "", mode: "balanced", scene: "general", glossary: "")
  }
  static func input(snapshot: MediaJobPlanSnapshot, selection: String,
                    providers: [Provider], current: Provider,
                    writable: Bool = true, consent: Bool = false,
                    choice: MediaResumeUserChoice = .none,
                    confirmation: MediaResumeConfirmation? = nil,
                    revisions: [UUID: String?] = [idA: "rev-1", idB: "rev-b"],
                    keyUsable: Bool = true) -> MediaResumeInput {
    MediaResumeInput(
      snapshot: snapshot, selection: selection, providers: providers, current: current,
      configurationWritable: writable, cloudConsent: consent, choice: choice,
      confirmation: confirmation,
      credentialRevision: { revisions[$0.id] ?? nil },
      cloudKeyUsable: { _ in keyUsable })
  }
  static func run(_ input: MediaResumeInput, _ outbound: OutboundBox) -> MediaResumeOutcome {
    MediaResumeOrchestrator.perform(input) { _ in outbound.count += 1 }
  }
  static func presentation(_ outcome: MediaResumeOutcome, _ label: String) -> MediaResumePresentation {
    switch outcome {
    case .needsChoice(let p), .needsConsent(let p): return p
    default: fatalError("R4B2 \(label): expected presentation, got \(outcome)")
    }
  }
  static func proceed(_ outcome: MediaResumeOutcome, _ label: String) -> MediaResumeProceed {
    guard case .proceed(let payload) = outcome else {
      fatalError("R4B2 \(label): expected proceed, got \(outcome)")
    }
    return payload
  }

  static func main() throws {
    let a = providerA()
    let b = providerB()
    let cloudSnap = cloudSnapshot(a)
    check(cloudSnap.hasValidHash && cloudSnap.hasAuthorizationSnapshot)

    // Production resolver semantics (the same resolver the View's
    // live gate uses): explicit IDs, follow-current, deleted IDs
    // and the configuration-writable gate.
    do {
      check(MediaResumeOrchestrator.resolveSelection(
        FeatureTranslationEngine.appleID, providers: [a], current: a,
        configurationWritable: false) == .apple, "apple resolves without writable config")
      check(MediaResumeOrchestrator.resolveSelection(
        a.id.uuidString, providers: [a], current: a,
        configurationWritable: true) == .cloud(a), "explicit provider resolves")
      check(MediaResumeOrchestrator.resolveSelection(
        a.id.uuidString, providers: [a], current: a,
        configurationWritable: false) == nil, "cloud blocked when configuration unreadable")
      check(MediaResumeOrchestrator.resolveSelection(
        FeatureTranslationEngine.currentID, providers: [a, b], current: a,
        configurationWritable: true) == .cloud(a), "follow-current resolves to current provider")
      check(MediaResumeOrchestrator.resolveSelection(
        FeatureTranslationEngine.currentID, providers: [b], current: a,
        configurationWritable: true) == nil, "follow-current with deleted current fails closed")
      check(MediaResumeOrchestrator.resolveSelection(
        b.id.uuidString, providers: [a], current: a,
        configurationWritable: true) == nil, "deleted explicit provider fails closed")
      print("PASS R4B2 production resolver semantics")
    }

    // Production authorization-config mapping: scope/mode/model/
    // parameters come from the resolved provider through
    // TranslationAPI.credentialScope; only the vault revision is
    // injected at the credential boundary.
    do {
      let config = MediaResumeOrchestrator.authorizationConfig(
        engine: .cloud(a), credentialRevision: { _ in "rev-1" })
      check(config?.scope == TranslationAPI.credentialScope(a), "scope from production normalization")
      check(config?.providerMode == "chat" && config?.model == "model-a", "mode/model mapped")
      check(config?.credentialRevision == "rev-1", "revision mapped")
      let apple = MediaResumeOrchestrator.authorizationConfig(
        engine: .apple, credentialRevision: { _ in nil })
      check(apple?.engineKind == "apple" && apple?.scope == nil, "apple config mapped")
      check(MediaResumeOrchestrator.authorizationConfig(
        engine: nil, credentialRevision: { _ in nil }) == nil, "nil engine maps to nil config")
      print("PASS R4B2 production authorization config mapping")
    }

    // The P1-B counterexample: cloud snapshot, user switched the
    // picker to Apple offline, taps Continue. The gate must see
    // Apple vs cloud, stop, present the choice and send nothing.
    do {
      let outbound = OutboundBox()
      let outcome = run(input(snapshot: cloudSnap,
                              selection: FeatureTranslationEngine.appleID,
                              providers: [a], current: a), outbound)
      let p = presentation(outcome, "cloud snapshot, apple selection")
      check(outbound.count == 0, "zero outbound before explicit choice")
      check(p.changed.contains("翻译引擎"), "engine change named: \(p.changed)")
      check(p.original.displayName == "Example" && p.original.model == "model-a", "original engine shown")
      check(p.original.scope == TranslationAPI.credentialScope(a), "original scope shown")
      check(p.current?.isApple == true && p.current?.scope == nil, "current apple shown")
      check(p.canUseCurrent && p.canUseOriginal, "both explicit choices offered")
      check(!p.message.contains("rev-1"), "presentation never shows the credential revision")
      print("PASS R4B2 cloud snapshot vs apple selection stops with choice, zero outbound")

      // Explicit original-configuration choice resumes the frozen
      // cloud plan unchanged.
      let original = proceed(run(input(snapshot: cloudSnap,
                                       selection: FeatureTranslationEngine.appleID,
                                       providers: [a], current: a,
                                       choice: .useOriginalConfiguration, confirmation: p.confirmation), outbound),
                             "explicit original choice")
      check(outbound.count == 1, "outbound only after explicit original choice")
      check(original.engine == .cloud(a) && original.usedOriginal, "original engine resumed")
      check(original.effectiveSnapshot == cloudSnap, "original snapshot unchanged")
      check(original.liveSelection == a.id.uuidString, "live gate tracks original provider")
      check(original.effectiveOnDevice == false, "cloud keeps frozen speech preference")
      print("PASS R4B2 explicit original-configuration choice resumes frozen plan")

      // Explicit current-configuration choice re-authorizes to
      // Apple, rebuilds the snapshot and forces on-device speech
      // even though the cloud snapshot froze onDevice=false.
      let reauthorized = proceed(run(input(snapshot: cloudSnap,
                                           selection: FeatureTranslationEngine.appleID,
                                           providers: [a], current: a,
                                           choice: .useCurrentConfiguration, confirmation: p.confirmation), outbound),
                                 "explicit reauthorize to apple")
      check(outbound.count == 2, "outbound only after explicit reauthorization")
      check(reauthorized.engine == .apple && !reauthorized.usedOriginal, "apple engine resumed")
      check(reauthorized.effectiveSnapshot.engineKind == "apple", "snapshot rebuilt as apple")
      check(reauthorized.effectiveSnapshot.providerID == nil
              && reauthorized.effectiveSnapshot.scope == nil
              && reauthorized.effectiveSnapshot.credentialRevision == nil,
            "cloud fields cleared from rebuilt snapshot")
      check(reauthorized.effectiveSnapshot.onDevice == true, "apple snapshot forces on-device")
      check(reauthorized.effectiveOnDevice == true, "apple resume forces on-device speech")
      check(reauthorized.effectiveSnapshot.hasValidHash, "rebuilt snapshot hash valid")
      check(reauthorized.liveSelection == FeatureTranslationEngine.appleID, "live gate tracks apple")
      print("PASS R4B2 explicit reauthorization to apple rebuilds snapshot, forces on-device")
    }

    // Reverse direction: Apple snapshot, user picked a cloud
    // provider. Same stop-and-choose behavior, zero outbound.
    do {
      let appleSnap = appleSnapshot(onDevice: true)
      let outbound = OutboundBox()
      let outcome = run(input(snapshot: appleSnap, selection: a.id.uuidString,
                              providers: [a], current: a), outbound)
      let p = presentation(outcome, "apple snapshot, cloud selection")
      check(outbound.count == 0, "reverse: zero outbound before choice")
      check(p.original.isApple && p.current?.displayName == "Example", "reverse presentation")
      check(p.current?.scope == TranslationAPI.credentialScope(a) && p.current?.model == "model-a",
            "reverse: new scope/model shown")
      check(p.canUseCurrent && p.canUseOriginal, "reverse: both choices offered")
      let reauthorized = proceed(run(input(snapshot: appleSnap, selection: a.id.uuidString,
                                           providers: [a], current: a,
                                           choice: .useCurrentConfiguration, confirmation: p.confirmation), outbound),
                                 "reverse reauthorize to cloud")
      check(outbound.count == 1, "reverse: outbound after explicit choice")
      check(reauthorized.effectiveSnapshot.engineKind == "cloud"
              && reauthorized.effectiveSnapshot.scope == TranslationAPI.credentialScope(a)
              && reauthorized.effectiveSnapshot.credentialRevision == "rev-1",
            "reverse: snapshot rebuilt as cloud")
      check(reauthorized.effectiveOnDevice == true, "reverse: frozen on-device preference kept")
      print("PASS R4B2 apple snapshot vs cloud selection stops; reauthorization rebuilds")

      // An Apple snapshot whose stored onDevice is false (legacy
      // or tampered-but-hash-valid fixture) still forces
      // on-device speech when resumed as Apple.
      let legacyApple = appleSnapshot(onDevice: false)
      let forced = proceed(run(input(snapshot: legacyApple,
                                     selection: FeatureTranslationEngine.appleID,
                                     providers: [a], current: a), outbound),
                           "apple resume forces on-device")
      check(forced.effectiveOnDevice == true, "apple mode never inherits onDevice=false")
      print("PASS R4B2 apple resume forces on-device speech over manifest false")
    }

    // Same provider UUID, changed configuration axes: every axis
    // stops with zero outbound; the original choice is not
    // offered (the original configuration no longer exists), and
    // only explicit reauthorization proceeds.
    do {
      // R5 stale confirmation: config changes again after the choice
      // prompt was presented; the earlier choice must not silently
      // authorize the newer configuration.
      do {
        let outbound = OutboundBox()
        let firstChange = providerA(model: "model-b")
        let prompt = presentation(run(input(snapshot: cloudSnap, selection: idA.uuidString,
                                            providers: [firstChange], current: firstChange), outbound),
                                  "R5 first change prompt")
        check(prompt.canUseCurrent, "R5 first change: reauthorization offered")
        let secondChange = providerA(model: "model-c")
        let stale = run(input(snapshot: cloudSnap, selection: idA.uuidString,
                              providers: [secondChange], current: secondChange,
                              choice: .useCurrentConfiguration, confirmation: prompt.confirmation), outbound)
        check(outbound.count == 0, "R5 stale confirmation: zero outbound")
        if case .proceed = stale { fatalError("R5 stale confirmation proceeded with unseen config") }
        assertions += 1
        let reprompt = presentation(stale, "R5 stale confirmation re-prompts")
        check(reprompt.current?.model == "model-c", "R5 re-prompt shows newest config")
        let confirmed = proceed(run(input(snapshot: cloudSnap, selection: idA.uuidString,
                                          providers: [secondChange], current: secondChange,
                                          choice: .useCurrentConfiguration, confirmation: reprompt.confirmation), outbound),
                                "R5 fresh confirmation proceeds")
        check(outbound.count == 1 && confirmed.effectiveSnapshot.model == "model-c",
              "R5 outbound only after fresh confirmation")
      }
      let axes: [(String, Provider, String)] = [
        ("base URL", providerA(base: "https://other.example.com/v1"), "服务地址"),
        ("base path", providerA(base: "https://api.example.com/v2"), "服务地址"),
        ("model", providerA(model: "model-b"), "模型"),
        ("mode", providerA(mode: .responses), "接口模式"),
      ]
      for (label, changedProvider, axis) in axes {
        let outbound = OutboundBox()
        let outcome = run(input(snapshot: cloudSnap, selection: idA.uuidString,
                                providers: [changedProvider], current: changedProvider), outbound)
        let p = presentation(outcome, "same UUID \(label)")
        check(outbound.count == 0, "same UUID \(label): zero outbound")
        check(p.changed.contains(axis), "same UUID \(label): axis \(axis) named in \(p.changed)")
        check(!p.canUseOriginal, "same UUID \(label): original no longer exists")
        check(p.canUseCurrent, "same UUID \(label): reauthorization offered")
        let refused = run(input(snapshot: cloudSnap, selection: idA.uuidString,
                                providers: [changedProvider], current: changedProvider,
                                choice: .useOriginalConfiguration, confirmation: p.confirmation), outbound)
        check(outbound.count == 0, "same UUID \(label): original choice cannot proceed")
        if case .proceed = refused { fatalError("R4B2 same UUID \(label): original choice proceeded") }
        assertions += 1
        let reauthorized = proceed(run(input(snapshot: cloudSnap, selection: idA.uuidString,
                                             providers: [changedProvider], current: changedProvider,
                                             choice: .useCurrentConfiguration, confirmation: p.confirmation), outbound),
                                   "same UUID \(label) reauthorize")
        check(outbound.count == 1, "same UUID \(label): outbound after reauthorization")
        check(reauthorized.effectiveSnapshot.scope == TranslationAPI.credentialScope(changedProvider)
                && reauthorized.effectiveSnapshot.model == changedProvider.model,
              "same UUID \(label): snapshot rebuilt from current")
      }
      // Credential (key) change under the same UUID: revision moved.
      let outbound = OutboundBox()
      let outcome = run(input(snapshot: cloudSnap, selection: idA.uuidString,
                              providers: [a], current: a,
                              revisions: [idA: "rev-2"]), outbound)
      let p = presentation(outcome, "key changed")
      check(outbound.count == 0 && p.changed.contains("密钥"), "key change stops, zero outbound")
      check(!p.canUseOriginal && p.canUseCurrent, "key change: only reauthorization offered")
      print("PASS R4B2 same-UUID base/model/mode/key changes fail closed")
    }

    // Deleted providers and unreadable configuration fail closed.
    do {
      // Snapshot provider deleted entirely.
      var outbound = OutboundBox()
      var outcome = run(input(snapshot: cloudSnap, selection: idA.uuidString,
                              providers: [b], current: b), outbound)
      check(outbound.count == 0, "deleted snapshot provider: zero outbound")
      if case .unavailable = outcome {} else { fatalError("R4B2 deleted provider: \(outcome)") }
      assertions += 1
      // Current selection deleted, original intact: original
      // choice offered, current choice not.
      outbound = OutboundBox()
      outcome = run(input(snapshot: cloudSnap, selection: idB.uuidString,
                          providers: [a], current: a), outbound)
      let p = presentation(outcome, "current selection deleted")
      check(outbound.count == 0 && p.current == nil, "deleted current selection shown as unavailable")
      check(!p.canUseCurrent && p.canUseOriginal, "only original choice offered")
      let resumed = proceed(run(input(snapshot: cloudSnap, selection: idB.uuidString,
                                      providers: [a], current: a,
                                      choice: .useOriginalConfiguration, confirmation: p.confirmation), outbound),
                            "original after current deleted")
      check(outbound.count == 1 && resumed.engine == .cloud(a), "original resumes explicitly")
      // Vault unreadable (revision nil) for the snapshot provider.
      outbound = OutboundBox()
      outcome = run(input(snapshot: cloudSnap, selection: idA.uuidString,
                          providers: [a], current: a, revisions: [idA: nil]), outbound)
      check(outbound.count == 0, "unreadable vault: zero outbound")
      if case .unavailable = outcome {} else { fatalError("R4B2 unreadable vault: \(outcome)") }
      assertions += 1
      // Configuration not writable gates cloud on both sides.
      outbound = OutboundBox()
      outcome = run(input(snapshot: cloudSnap, selection: idA.uuidString,
                          providers: [a], current: a, writable: false), outbound)
      check(outbound.count == 0, "unwritable configuration: zero outbound")
      if case .unavailable = outcome {} else { fatalError("R4B2 unwritable: \(outcome)") }
      assertions += 1
      // ...but Apple reauthorization remains available then.
      let applePrompt = presentation(run(input(snapshot: cloudSnap,
                                          selection: FeatureTranslationEngine.appleID,
                                          providers: [a], current: a, writable: false), outbound),
                                    "apple prompt while cloud configuration unreadable")
      let appleChoice = proceed(run(input(snapshot: cloudSnap,
                                          selection: FeatureTranslationEngine.appleID,
                                          providers: [a], current: a, writable: false,
                                          choice: .useCurrentConfiguration, confirmation: applePrompt.confirmation), outbound),
                                "apple reauthorization while cloud config unreadable")
      check(outbound.count == 1 && appleChoice.engine == .apple, "apple path unaffected by cloud gate")
      // Unusable key (deleted key / cannot authenticate).
      outbound = OutboundBox()
      outcome = run(input(snapshot: cloudSnap, selection: idA.uuidString,
                          providers: [a], current: a, keyUsable: false), outbound)
      check(outbound.count == 0, "unusable key: zero outbound")
      if case .proceed = outcome { fatalError("R4B2 unusable key proceeded") }
      assertions += 1
      print("PASS R4B2 deleted provider / unreadable config / unusable key fail closed")
    }

    // Consistent configuration: resume proceeds only with the
    // existing cloud-consent switch on; the orchestrator never
    // manufactures consent. Apple needs no cloud consent.
    do {
      let outbound = OutboundBox()
      let needsConsent = run(input(snapshot: cloudSnap, selection: idA.uuidString,
                                   providers: [a], current: a, consent: false), outbound)
      check(outbound.count == 0, "consistent cloud without consent: zero outbound")
      guard case .needsConsent(let p) = needsConsent else {
        fatalError("R4B2 expected needsConsent, got \(needsConsent)")
      }
      check(p.changed.isEmpty && p.canUseCurrent, "needsConsent presentation is consistent")
      let resumed = proceed(run(input(snapshot: cloudSnap, selection: idA.uuidString,
                                      providers: [a], current: a, consent: true), outbound),
                            "consistent cloud with consent")
      check(outbound.count == 1 && resumed.effectiveSnapshot == cloudSnap,
            "consistent consented resume keeps snapshot")
      check(resumed.liveSelection == idA.uuidString, "live gate tracks selection")
      // Follow-current selection consistent with the snapshot.
      let followCurrent = proceed(run(input(snapshot: cloudSnap,
                                            selection: FeatureTranslationEngine.currentID,
                                            providers: [a, b], current: a, consent: true), outbound),
                                  "follow-current consistent")
      check(followCurrent.engine == .cloud(a), "follow-current resumes current provider")
      // Apple consistent: no consent switch involved.
      let appleSnap = appleSnapshot(onDevice: true)
      let appleResumed = proceed(run(input(snapshot: appleSnap,
                                           selection: FeatureTranslationEngine.appleID,
                                           providers: [a], current: a, consent: false), outbound),
                                 "apple consistent")
      check(appleResumed.engine == .apple && appleResumed.effectiveOnDevice == true,
            "apple resumes without cloud consent")
      print("PASS R4B2 consistent resume honors consent switch, never auto-consents")
    }

    // A legacy cloud snapshot without an authorization snapshot
    // cannot be verified or reauthorized in place; it fails
    // closed for every choice except abandon.
    do {
      var legacy = MediaJobPlanSnapshot(
        fromID: "it-IT", toID: "zh-CN", engineKind: "cloud", providerID: idA,
        providerName: "Example", model: "model-a", onDevice: false,
        custom: "", mode: "balanced", scene: "general", glossary: "")
      legacy.planHash = legacy.legacyComputedHash
      check(legacy.hasValidHash && !legacy.hasAuthorizationSnapshot, "legacy fixture valid")
      let outbound = OutboundBox()
      for choice in [MediaResumeUserChoice.none, .useCurrentConfiguration, .useOriginalConfiguration] {
        let outcome = run(input(snapshot: legacy, selection: idA.uuidString,
                                providers: [a], current: a, consent: true, choice: choice), outbound)
        if case .unavailable = outcome {} else { fatalError("R4B2 legacy \(choice): \(outcome)") }
        assertions += 1
      }
      check(outbound.count == 0, "legacy snapshot: zero outbound for all choices")
      let abandoned = run(input(snapshot: legacy, selection: idA.uuidString,
                                providers: [a], current: a, choice: .abandon), outbound)
      check(abandoned == .abandoned && outbound.count == 0, "abandon never sends")
      print("PASS R4B2 legacy snapshot fails closed; abandon sends nothing")
    }

    print("PASS R4B2 resume orchestrator: \(assertions) assertions")
  }
}
