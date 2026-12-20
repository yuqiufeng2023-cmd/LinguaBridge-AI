import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Real request serialization through URLProtocol; no live API or secret.
private final class AuthorizationFixture: URLProtocol {
  final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [String] = []
    func reset() { lock.lock(); defer { lock.unlock() }; bodies = [] }
    func append(_ body: String) { lock.lock(); defer { lock.unlock() }; bodies.append(body) }
    var snapshot: [String] { lock.lock(); defer { lock.unlock() }; return bodies }
  }
  static let recorder = Recorder()
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    var data = request.httpBody ?? Data()
    if data.isEmpty, let stream = request.httpBodyStream {
      stream.open(); defer { stream.close() }
      var b = [UInt8](repeating: 0, count: 4096)
      while true { let n = stream.read(&b, maxLength: b.count); if n <= 0 { break }; data.append(contentsOf: b.prefix(n)) }
    }
    Self.recorder.append(String(decoding: data, as: UTF8.self))
    let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type":"application/json"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(#"{"choices":[{"message":{"content":"translated"}}],"data":{"translations":[{"translatedText":"translated"}]}}"#.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
}
@main @MainActor struct Consolidated8AuthorizationSmoke {
  static var checks = 0
  static func check(_ condition: Bool, _ label: String) { precondition(condition, label); checks += 1 }
  static func reject(_ label: String, _ work: () async throws -> String) async {
    do { _ = try await work(); fatalError("unexpected success: \(label)") }
    catch let error as AppError { check(error.recovery == .pause, label) }
    catch { fatalError("unexpected error: \(label): \(error)") }
  }
  static func main() async throws {
    let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [AuthorizationFixture.self]
    let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
    let recorder = AuthorizationFixture.recorder
    let chat = Provider(name: "fixture", base: "https://fixture.invalid/v1", model: "fixture", mode: .chat)
    let settings = CloudTextSettings(prompt: "frozen-prompt", style: "", scene: "legal", glossary: "ciao => old-term", credentialRevision: UUID())
    let key = "fixture-key-never-live"
    let long = String(repeating: "ciao ", count: 1000)
    for provider in [chat, Provider.googleTranslatePreset] {
      let request = AuthorizedCloudTranslation(provider: provider, key: key, settings: settings)
      check(!request.description.contains(key) && !request.debugDescription.contains(key), "redacted request")
      for positioned in [false, true] {
        let input = positioned ? #"[{"id":1,"text":"ciao"}]"# : "ciao"
        recorder.reset()
        await reject("before first request") {
          try await request.translate(input, from: "Italian", to: "English", positioned: positioned, session: session, isCurrent: { false }, currentKey: { key })
        }
        check(recorder.snapshot.isEmpty, "no unauthorized HTTP")
        recorder.reset()
        await reject("key changed while single request in flight") {
          try await request.translate(input, from: "Italian", to: "English", positioned: positioned, session: session, isCurrent: { true }, currentKey: { recorder.snapshot.isEmpty ? key : "new-key" })
        }
        check(recorder.snapshot.count == 1, "one sent request, no accepted result")
      }
      for change in 0..<3 {
        recorder.reset()
        await reject("revoked between chunks \(change)") {
          try await request.translate(long, from: "Italian", to: "English", session: session, isCurrent: { change != 0 || recorder.snapshot.isEmpty }, currentKey: {
            if recorder.snapshot.isEmpty || change == 0 { return key }
            return change == 1 ? "changed-key" : nil
          })
        }
        check(recorder.snapshot.count == 1, "no second paid request")
      }
      recorder.reset()
      let result = try await request.translate(long, from: "Italian", to: "English", session: session, isCurrent: { true }, currentKey: { key })
      check(!result.isEmpty && recorder.snapshot.count == 2, "valid two-part request")
      if provider.mode == .chat {
        check(recorder.snapshot.allSatisfy { $0.contains("frozen-prompt") && $0.contains("old-term") }, "real frozen glossary in both HTTP bodies")
      }
      recorder.reset()
      // The core API also rejects stale final responses for existing authorized callers.
      await reject("core final authorization") {
        try await TranslationAPI(provider: provider, key: key, session: session).translate("ciao", from: "Italian", to: "English", authorizePart: { recorder.snapshot.isEmpty })
      }
      check(recorder.snapshot.count == 1, "core final gate")
    }
    let local = Provider(name: "local", base: "http://192.168.1.1:11434/v1", model: "fixture", mode: .localChat)
    let keyless = AuthorizedCloudTranslation(provider: local, key: "", settings: settings)
    recorder.reset()
    await reject("keyless cannot use inaccessible vault") {
      try await keyless.translate("ciao", from: "Italian", to: "English", session: session, isCurrent: { true }, currentKey: { nil })
    }
    check(recorder.snapshot.isEmpty, "no keyless fallback")
    check(try await keyless.translate("ciao", from: "Italian", to: "English", session: session, isCurrent: { true }, currentKey: { "" }) == "translated", "explicit keyless local route")
    let unicode = AuthorizedCloudTranslation(provider: chat, key: "fixture-é-key", settings: settings)
    recorder.reset()
    await reject("byte-distinct Unicode key") {
      try await unicode.translate("ciao", from: "Italian", to: "English", session: session, isCurrent: { true }, currentKey: { "fixture-e\u{301}-key" })
    }
    check(recorder.snapshot.isEmpty, "Unicode credential identity")
    check(!MediaTranslationAuthorization.matches(engine: .cloud(chat), key: "fixture-é-key", current: .cloud(chat), currentKey: "fixture-e\u{301}-key"), "media byte exact")
    let region = try RegionCloudConfiguration(provider: chat, key: "fixture-é-key", preferences: settings.preferences)
    check(!region.matches(provider: chat, key: "fixture-e\u{301}-key", preferences: settings.preferences), "region byte exact")

    // Drain lease is not released by cancellation or a stale completion.
    let lease = TranslationRunLease(), id = UUID(), next = UUID()
    for scope in [TranslationRunLease.Scope.comparison, .camera, .screen] {
      check(lease.begin(scope, id: id), "first lease")
      var continuation: CheckedContinuation<Void, Never>?
      let worker = Task { @MainActor in
        defer { lease.finish(scope, id: id) }
        await withCheckedContinuation { continuation = $0 }
      }
      while continuation == nil { await Task.yield() }
      worker.cancel()
      check(!lease.begin(scope, id: next), "cancelled worker still draining")
      lease.finish(scope, id: next)
      check(!lease.begin(scope, id: next), "stale finish cannot release")
      continuation?.resume(); await worker.value
      check(lease.begin(scope, id: next), "new run after drain")
      lease.finish(scope, id: id)
      check(!lease.begin(scope, id: id), "late old finish cannot release new owner")
      lease.finish(scope, id: next)
    }

    // Real transaction preflight, on-disk recovery disposition and screenshot ticket.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "LinguaBridge.C8.\(UUID())", defaults = UserDefaults(suiteName: suite)!
    defer { try? FileManager.default.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
    let storage = LocalJSONStorage(directory: dir, defaults: defaults)
    let old = ConfigurationSnapshot.starter
    _ = try old.persisted(in: storage)
    var nextConfig = old; nextConfig.providers[0].name += " updated"
    let edit = ConfigurationCredentialEdit(provider: nextConfig.providers[0], value: "bad\nkey")
    do {
      _ = try ConfigurationCredentialTransaction.commit(previous: old, next: nextConfig, edit: edit, in: storage, mutate: { _,_ in fatalError("invalid key mutated vault") }, applied: { _ in fatalError("invalid key queried vault") })
      fatalError("invalid key accepted")
    } catch { checks += 1 }
    check(try !storage.hasPendingCredentialIntent(), "invalid input leaves no journal")
    check(ConfigurationCredentialTransaction.canRetryWithoutRecovery(previous: old, in: storage, vaultMutationAttempted: false), "ordinary invalid input remains writable")
    check(!ConfigurationCredentialTransaction.canRetryWithoutRecovery(previous: old, in: storage, vaultMutationAttempted: true), "uncertain vault fails closed")
    check(try ConfigurationSnapshot.load(from: storage) == old, "original configuration preserved")
    _ = try nextConfig.persisted(in: storage)
    check(!ConfigurationCredentialTransaction.canRetryWithoutRecovery(previous: old, in: storage, vaultMutationAttempted: false), "divergent configuration locked")
    _ = try old.persisted(in: storage)
    let intent = ConfigurationCredentialIntent(id: UUID(), providerID: edit.provider.id, clears: false, previous: old, next: nextConfig)
    try storage.save(intent, key: ConfigurationCredentialIntent.mirrorKey, maximumBytes: ConfigurationCredentialIntent.maximumBytes)
    check(!ConfigurationCredentialTransaction.canRetryWithoutRecovery(previous: old, in: storage, vaultMutationAttempted: false), "mirror journal blocks")
    try storage.removeFile(key: ConfigurationCredentialIntent.mirrorKey)
    try Data("corrupt".utf8).write(to: storage.url(ConfigurationSnapshot.key))
    check(!ConfigurationCredentialTransaction.canRetryWithoutRecovery(previous: old, in: storage, vaultMutationAttempted: false), "corrupt configuration locked")
    try storage.removeFile(key: ConfigurationSnapshot.key)
    check(!ConfigurationCredentialTransaction.canRetryWithoutRecovery(previous: old, in: storage, vaultMutationAttempted: false), "missing configuration locked")

    let inbox = ScreenshotInboxStorage(file: dir.appendingPathComponent("screenshot"), now: { Date().addingTimeInterval(1) })
    try inbox.put(Data([1,2,3])); let ticket = try inbox.peek()!
    check(inbox.claimAutomaticAttempt(ticket) && inbox.isCurrent(ticket), "automatic attempt marker")
    check(try inbox.matchesContents(ticket), "exact admission")
    check(try inbox.peek()?.identity == ticket.identity && !inbox.claimAutomaticAttempt(ticket), "cancel retains screenshot without automatic replay")
    check(inbox.markConfirmedAttempt(ticket), "manual retry")
    check(try inbox.acknowledge(ticket) && !inbox.isCurrent(ticket), "consume after accepted result")
    try inbox.put(Data([4,5,6])); let replacement = try inbox.peek()!
    check(try !inbox.matchesContents(ticket) && !inbox.acknowledge(ticket), "stale ticket cannot consume replacement")
    check(try inbox.matchesContents(replacement), "replacement retained")
    let route = ScreenResultRoute(mode: "full", sourceID: "it-IT", targetID: "zh-CN", selection: "", engine: .cloud(chat), positioned: false, crop: nil, custom: settings.prompt, cloudSettings: settings)
    var changed = route; changed.cloudSettings = .init(prompt: settings.prompt, style: "", scene: "legal", glossary: settings.preferences.glossary, credentialRevision: UUID())
    check(!route.permits(current: changed, available: true), "screen credential revision invalidates")
    changed = route; changed.configurationAvailable = false
    check(!changed.permits(current: changed, available: true), "locked route cannot authorize")
    print("PASS C8: \(checks) assertions (intercepted HTTP, real storage, task drain, route identity; no native UI/Keychain)")
  }
}
