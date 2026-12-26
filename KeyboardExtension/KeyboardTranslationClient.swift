import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

#if canImport(Security)
  import Security
#endif

enum KeyboardClientError: Error {
  case unsupportedProvider
  case appleOfflineUnavailable
  case invalidConfiguration
  case missingKey
  case credentialMismatch
  case authorizationRevoked
  case httpStatus(Int)
  case invalidResponse
  case network

  var chineseMessage: String {
    switch self {
    case .unsupportedProvider:
      return "键盘暂不支持当前服务商类型，请打开 LinguaBridge 主 App 检查服务商设置。"
    case .appleOfflineUnavailable:
      return "主 App 当前使用 Apple 离线翻译。Apple 离线翻译在键盘中待真机验证，键盘不会改用云端发送；请打开 LinguaBridge 主 App 使用离线翻译，或在主 App 中切换为云端服务商后再用键盘。"
    case .invalidConfiguration:
      return "服务商配置不完整，请打开 LinguaBridge 主 App 检查接口地址与模型。"
    case .missingKey:
      return "未找到可用的密钥。重签后请打开主 App 重新同步密钥，或在主 App 设置中重新填写。"
    case .credentialMismatch:
      return "共享密钥与当前服务商配置不一致，已拒绝发送。请打开 LinguaBridge 主 App 重新同步后再试。"
    case .authorizationRevoked:
      return "主 App 配置当前不可用，键盘授权已被撤销，已拒绝发送。请打开 LinguaBridge 主 App 处理配置问题后重试。"
    case .httpStatus(let status):
      if status == 429 { return "请求频率或配额受限，请稍后手动重试。" }
      if status == 401 || status == 403 { return "服务商拒绝请求，请打开主 App 检查密钥与模型权限。" }
      if status >= 500 { return "服务端暂时异常，请稍后手动重试。" }
      return "服务商返回错误（HTTP \(status)），请检查模型、余额与接口。"
    case .invalidResponse:
      return "服务商返回的译文无效，请重试或在主 App 中更换模型。"
    case .network:
      return "网络请求失败，请检查网络后手动重试（上次请求可能已计费）。"
    }
  }
}

// Reads the mirrored credential the main app writes into the shared
// Keychain access group (see KeyStore in LinguaBridge/API.swift). The
// keyboard's entitlements list only the shared group, so an unscoped query
// can only ever see mirrored items. A credential is used only when the
// provider UUID, the scope derived from the current configuration, and
// the published credential version all agree (KeyboardCore.selectCredential);
// any disagreement refuses the request instead of guessing.
// Reads the latest shared authorization state: the provider JSON
// from the shared defaults and the authorization manifest file from
// the App Group container, plus the keyboard-private highest observed
// generations used for rollback detection. Every read is fresh; no
// part of a send decision may reuse a cached snapshot.
enum KeyboardAuthorizationStore {
  static func manifestJSON() -> String? {
    #if canImport(Darwin)
      guard let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: KeyboardCore.appGroup)
      else { return nil }
      let url = container.appendingPathComponent(KeyboardCore.authorizationManifestFileName)
      return try? String(contentsOf: url, encoding: .utf8)
    #else
      return nil
    #endif
  }

  static func highestSeenGeneration() -> Int {
    UserDefaults.standard.integer(forKey: KeyboardCore.highestSeenGenerationKey)
  }

  static func highestRevokedThrough() -> Int {
    UserDefaults.standard.integer(forKey: KeyboardCore.highestRevokedThroughKey)
  }

  // Persists the highest generations observed so far. Values only
  // ever increase.
  static func observe(manifestJSON: String?) {
    let observed = KeyboardCore.observedGenerations(
      manifestJSON: manifestJSON,
      highestSeenGeneration: highestSeenGeneration(),
      highestRevokedThrough: highestRevokedThrough())
    UserDefaults.standard.set(observed.seen, forKey: KeyboardCore.highestSeenGenerationKey)
    UserDefaults.standard.set(
      observed.revokedThrough, forKey: KeyboardCore.highestRevokedThroughKey)
  }

  static func safariDecision(cached: KeyboardProviderConfig?) -> KeyboardAuthorizationDecision {
    let manifest = manifestJSON()
    let decision = KeyboardCore.safariAuthorizationDecision(
      freshJSON: UserDefaults(suiteName: KeyboardCore.appGroup)?
        .string(forKey: "safariProviderJSON"),
      manifestJSON: manifest,
      catalogJSON: UserDefaults(suiteName: KeyboardCore.appGroup)?
        .string(forKey: "safariProviderCatalogJSON"),
      highestSeenGeneration: highestSeenGeneration(),
      highestRevokedThrough: highestRevokedThrough())
    observe(manifestJSON: manifest)
    return decision
  }

  static func decision(cached: KeyboardProviderConfig?) -> KeyboardAuthorizationDecision {
    let manifest = manifestJSON()
    let decision = KeyboardCore.sendDecision(
      cached: cached,
      freshJSON: UserDefaults(suiteName: KeyboardCore.appGroup)?
        .string(forKey: KeyboardCore.providerJSONKey),
      manifestJSON: manifest,
      highestSeenGeneration: highestSeenGeneration(),
      highestRevokedThrough: highestRevokedThrough())
    observe(manifestJSON: manifest)
    return decision
  }

  static func resultIsCurrent(resultGeneration: Int?, resultFingerprint: String) -> Bool {
    let manifest = manifestJSON()
    let current = KeyboardCore.resultIsCurrent(
      resultGeneration: resultGeneration, resultFingerprint: resultFingerprint,
      freshJSON: UserDefaults(suiteName: KeyboardCore.appGroup)?
        .string(forKey: KeyboardCore.providerJSONKey),
      manifestJSON: manifest,
      highestSeenGeneration: highestSeenGeneration(),
      highestRevokedThrough: highestRevokedThrough())
    observe(manifestJSON: manifest)
    return current
  }
}

enum KeyboardKeyReader {
  private struct Credential: Decodable {
    let scope: String
    let key: String
    let version: String?
    let generation: Int?
    let fingerprint: String?
  }

  static func selection(for config: KeyboardProviderConfig) -> CredentialSelection {
    #if canImport(Security)
      KeyboardCore.selectCredential(candidates: candidates(for: config), config: config)
    #else
      return .absent
    #endif
  }

  #if canImport(Security)
    private static func candidates(for config: KeyboardProviderConfig) -> [MirroredCredential] {
      if let providerID = config.providerID, let id = UUID(uuidString: providerID) {
        // UUID-bound: only this provider's item may ever be considered.
        guard let credential = credential(account: id.uuidString) else { return [] }
        return [
          MirroredCredential(
            account: id.uuidString, scope: credential.scope, key: credential.key,
            version: credential.version, generation: credential.generation,
            fingerprint: credential.fingerprint)
        ]
      }
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "LinguaBridge.API",
        kSecReturnData as String: true,
        kSecReturnAttributes as String: true,
        kSecMatchLimit as String: kSecMatchLimitAll,
      ]
      var out: CFTypeRef?
      guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
        let rows = out as? [[String: Any]]
      else { return [] }
      return rows.compactMap { row in
        guard let account = row[kSecAttrAccount as String] as? String,
          let data = row[kSecValueData as String] as? Data,
          let credential = try? JSONDecoder().decode(Credential.self, from: data)
        else { return nil }
        return MirroredCredential(
          account: account, scope: credential.scope, key: credential.key,
          version: credential.version, generation: credential.generation,
          fingerprint: credential.fingerprint)
      }
    }

    private static func credential(account: String) -> Credential? {
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "LinguaBridge.API",
        kSecAttrAccount as String: account,
        kSecReturnData as String: true,
        kSecMatchLimit as String: kSecMatchLimitOne,
      ]
      var out: CFTypeRef?
      guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
        let data = out as? Data
      else { return nil }
      return try? JSONDecoder().decode(Credential.self, from: data)
    }
  #endif
}

// Refuses every redirect, matching the main app's NoRedirectDelegate, so
// credential headers are never re-sent to a redirected origin.
final class KeyboardNoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(
      KeyboardCore.shouldFollowRedirect(
        from: task.originalRequest?.url ?? request.url ?? URL(fileURLWithPath: "/"),
        to: request.url ?? URL(fileURLWithPath: "/"))
        ? request : nil)
  }
}

// Sends exactly one user-triggered translation request. Actor isolation
// serializes requests so a slow earlier response can never interleave with
// a newer one; the view controller additionally drops stale generations.
actor KeyboardTranslationClient {
  private let session: URLSession
  private let redirectDelegate = KeyboardNoRedirectDelegate()

  init() {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpShouldSetCookies = false
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    configuration.urlCredentialStorage = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.timeoutIntervalForRequest = 30
    configuration.timeoutIntervalForResource = 30
    session = URLSession(
      configuration: configuration, delegate: redirectDelegate, delegateQueue: nil)
  }

  func translate(
    config: KeyboardProviderConfig, text: String, from: KeyboardLanguage, to: KeyboardLanguage,
    safari: Bool = false
  ) async throws -> String {
    // Re-read the latest shared authorization at send time: the
    // passed configuration may be a stale snapshot from before the
    // host revoked or republished it. Only a fresh authorized
    // decision whose generation matches the passed configuration
    // may proceed to build a request.
    switch safari ? KeyboardAuthorizationStore.safariDecision(cached: config)
      : KeyboardAuthorizationStore.decision(cached: config) {
    case .authorized(let fresh):
      guard fresh.authGeneration == config.authGeneration,
        KeyboardCore.providerFingerprint(config: fresh)
          == KeyboardCore.providerFingerprint(config: config)
      else { throw KeyboardClientError.authorizationRevoked }
    case .revoked, .missing:
      throw KeyboardClientError.authorizationRevoked
    case .mismatch:
      throw KeyboardClientError.credentialMismatch
    }
    if KeyboardCore.engineAvailability(config: config) == .appleOfflineUnavailable {
      throw KeyboardClientError.appleOfflineUnavailable
    }
    let key: String
    switch KeyboardKeyReader.selection(for: config) {
    case .key(let selected): key = selected
    case .absent: throw KeyboardClientError.missingKey
    case .mismatch, .ambiguous: throw KeyboardClientError.credentialMismatch
    case .invalidConfiguration: throw KeyboardClientError.invalidConfiguration
    }
    guard let request = KeyboardCore.makeRequest(
      config: config, key: key, text: text, from: from.english, to: to.english)
    else { throw KeyboardClientError.invalidConfiguration }
    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch {
      if Task.isCancelled { throw CancellationError() }
      throw KeyboardClientError.network
    }
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    if status == 401 || status == 403 {
      // The provider rejected the credential: re-check the manifest
      // before reporting, so a revocation that landed mid-flight is
      // surfaced as such instead of a generic auth failure.
      if case .authorized = safari
          ? KeyboardAuthorizationStore.safariDecision(cached: config)
          : KeyboardAuthorizationStore.decision(cached: config) {
        throw KeyboardClientError.httpStatus(status)
      }
      throw KeyboardClientError.authorizationRevoked
    }
    guard (200..<300).contains(status) else { throw KeyboardClientError.httpStatus(status) }
    guard data.count <= 8 * 1024 * 1024,
      let translation = KeyboardCore.parseTranslation(mode: config.mode, data: data),
      KeyboardCore.translationIsSafe(translation, key: key)
    else { throw KeyboardClientError.invalidResponse }
    if config.mode == .googleTranslate {
      let split = KeyboardCore.splitOuterWhitespace(text)
      return split.prefix + translation + split.suffix
    }
    return translation
  }
}
