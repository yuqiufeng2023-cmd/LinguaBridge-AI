import Foundation
@main struct Fix12ASmoke {
  static func main() throws {
    var count = 0
    func check(_ value: Bool, _ label: String) { precondition(value, label); count += 1 }
    let local = Provider(name: "Local", base: "http://192.168.1.10:11434/v1", model: "local-model", mode: .localChat)
    let https = Provider(name: "Local TLS", base: "https://192.168.1.10:11434/v1", model: "local-model", mode: .localChat)
    let cloud = Provider(name: "Cloud", base: "https://api.openai.com/v1", model: "gpt-4o", mode: .chat)
    let secret = "test-secret-12345"
    for p in [local, https, cloud] {
      check(!TranslationAPI.canAuthenticate(p, key: nil), "unavailable must fail closed")
    }
    check(TranslationAPI.canAuthenticate(local, key: ""), "keyless HTTP allowed")
    check(TranslationAPI.canAuthenticate(https, key: ""), "keyless HTTPS allowed")
    check(!TranslationAPI.canAuthenticate(cloud, key: ""), "cloud requires key")
    check(!TranslationAPI.canAuthenticate(local, key: secret), "HTTP cannot send key")
    check(TranslationAPI.canAuthenticate(https, key: secret), "TLS key allowed")
    check(TranslationAPI.canAuthenticate(cloud, key: secret), "cloud key allowed")
    check(try CredentialAccess.require("") == "", "absent remains empty")
    check(try CredentialAccess.require(secret) == secret, "available preserved")
    do { _ = try CredentialAccess.require(nil); preconditionFailure("unavailable accepted") }
    catch { check(!error.localizedDescription.contains(secret), "safe failure") }
    let keyless = try RegionCloudConfiguration(provider: local, key: "")
    check(keyless.matches(provider: local, key: ""), "keyless cached authorization")
    check(!keyless.matches(provider: local, key: nil), "unavailable invalidates cached authorization")
    check(!keyless.matches(provider: local, key: secret), "credential changed")
    let keyed = try RegionCloudConfiguration(provider: cloud, key: secret)
    check(keyed.matches(provider: cloud, key: secret), "same credential")
    check(!keyed.matches(provider: cloud, key: nil), "keyed unavailable")
    check(!keyed.matches(provider: cloud, key: ""), "deleted credential")
    print("PASS \(count) credential availability assertions")
  }
}
