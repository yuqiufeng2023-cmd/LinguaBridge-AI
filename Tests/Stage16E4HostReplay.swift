import Foundation
// Extract the production authorization predicates, substituting only UI storage
// and the native Keychain read. The real API/configuration types remain in use.
private struct ReplayStore {
  var providers: [Provider]; var current: Provider; var configurationWritable = true
}
private struct ReplayHost {
  var store: ReplayStore
  var regionEngineID: String; var independentEngineID = FeatureTranslationEngine.appleID; var followsRegion = true
  var sourceID = "it-IT"; var targetID = "zh-CN"
  var dynamicFollowsRegion = true; var dynamicCloudProviderID = ""
  var dynamicSource = RegionDynamicApplePair.Source.italian; var dynamicTarget = RegionDynamicApplePair.Target.simplified
  var selectedEngine: FeatureTranslationEngine?; var selectedTargetID: String?; var selectedCloud: RegionCloudConfiguration?
  var armed: RegionCaptureConfig?; var key: String? = "fixture-not-real-key"
  private func currentKey(_ provider: Provider) -> String? { key }
  // PREDICATES
  func active() -> Bool { activeEngineAuthorized }
  func dynamic(_ config: RegionCaptureConfig, _ cloud: RegionDynamicCloudAuthorization?) -> Bool { dynamicAuthorizationCurrent(config, cloud: cloud) }
}
@main struct Stage16E4HostReplay {
  static func main() throws {
    let p = Provider(name: "fixture", base: "https://example.invalid/v1", model: "model", mode: .chat)
    let q = Provider(name: "fixture2", base: "https://example.invalid/v1", model: "model2", mode: .chat)
    var h = ReplayHost(store: .init(providers: [p,q], current: p), regionEngineID: p.id.uuidString)
    let key = h.key!, id = UUID()
    let cloud = try RegionDynamicCloudAuthorization(sessionID: id, sourceID: "it-IT", targetID: "zh-CN", provider: p, key: key)
    let config = RegionCaptureConfig(id: id, armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it-IT", diagnosticsOnly: true, ocrDiagnostic: true, appleDynamicDiagnostic: true, appleDynamicTarget: "zh-CN", cloudDynamicDiagnostic: true)
    var apple = config; apple.cloudDynamicDiagnostic = nil
    h.armed = config; h.selectedEngine = .cloud(p); h.selectedTargetID = "zh-CN"; h.selectedCloud = try .init(provider: p, key: key)
    var count = 0
    func check(_ ok: Bool) { precondition(ok, "host assertion \(count+1)"); count += 1 }
    let original = h
    check(h.active()); check(h.dynamic(config,cloud)); check(!h.dynamic(apple,nil)); check(!h.dynamic(config,nil))
    h.targetID = "zh-TW"; check(!h.active()); check(!h.dynamic(config,cloud)); h = original
    h.sourceID = "en-US"; check(!h.active()); check(!h.dynamic(config,cloud)); h = original
    h.regionEngineID = q.id.uuidString; check(!h.active()); check(!h.dynamic(config,cloud)); h = original
    h.key = nil; check(!h.active()); check(!h.dynamic(config,cloud)); h = original
    h.key = ""; check(!h.active()); check(!h.dynamic(config,cloud)); h = original
    h.key = "new-key"; check(!h.active()); check(!h.dynamic(config,cloud)); h = original
    h.store.configurationWritable = false; check(!h.active()); check(!h.dynamic(config,cloud)); h = original
    h.store.providers.removeFirst(); check(!h.active()); check(!h.dynamic(config,cloud)); h = original
    h.store.providers[0].model = "updated"; check(!h.active()); check(!h.dynamic(config,cloud)); h = original
    h.regionEngineID = FeatureTranslationEngine.currentID; check(h.active()); check(h.dynamic(config,cloud))
    h.store.current = q; check(!h.active()); check(!h.dynamic(config,cloud)); h = original
    h.regionEngineID = FeatureTranslationEngine.appleID; check(!h.active()); check(!h.dynamic(config,cloud)); check(h.dynamic(apple,nil))
    h.selectedEngine = .apple; check(h.active()); h.targetID = "en-US"; check(!h.active()); check(!h.dynamic(apple,nil)); h = original
    h.followsRegion = false; check(!h.active()); check(!h.dynamic(config,cloud)); check(h.dynamic(apple,nil))
    h.dynamicFollowsRegion = false; h.dynamicCloudProviderID = p.id.uuidString; check(h.dynamic(config,cloud)); check(h.dynamic(apple,nil))
    h.dynamicSource = .english; check(!h.dynamic(config,cloud)); check(!h.dynamic(apple,nil)); h = original
    let wrong = RegionCaptureConfig(id: UUID(), armedAt: 100, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it-IT", diagnosticsOnly: true, ocrDiagnostic: true, appleDynamicDiagnostic: true, appleDynamicTarget: "zh-CN", cloudDynamicDiagnostic: true); check(!h.dynamic(wrong,cloud))
    print("PASS Stage 16E4 host replay: \(count) real extracted predicate assertions (mock UI and Keychain)")
  }
}
