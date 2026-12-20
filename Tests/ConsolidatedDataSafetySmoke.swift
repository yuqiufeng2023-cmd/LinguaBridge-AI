import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main struct ConsolidatedDataSafetySmoke {
  static func main() async throws {
    var count = 0
    func check(_ ok: Bool, _ why: String) { precondition(ok, why); count += 1 }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "LinguaBridge.C11.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let store = LocalJSONStorage(directory: root, defaults: defaults)
    let io = HistoryIO(storage: store)
    var current = [Entry]()
    for i in 0..<32 {
      let entry = Entry(original: "ciao \(i)", translated: "你好", from: "it", to: "zh", model: "fixture")
      current = try await io.commit(HistoryTools.mergingNew([entry], into: current), previous: current)
      check(try HistoryTools.load(in: store) == current, "committed snapshot")
    }
    let snapshot = current
    do { _ = try await io.commit([], previous: []); fatalError("stale commit accepted") }
    catch is HistoryConflictError { count += 1 }
    check(try HistoryTools.load(in: store) == snapshot, "stale commit preserved disk")
    let first = current[0]; current = try await io.commit(HistoryTools.deleting(current, ids: [first.id]), previous: current)
    check(current.count == 31 && !current.contains(first), "delete exactly one")
    try store.synchronizeFiles(["history"]); count += 1
    do { try store.synchronizeFiles(["missing"]); fatalError("missing barrier passed") } catch { count += 1 }
    check(try HistoryTools.load(in: store) == current, "failed barrier preserves data")
    let p = Provider.presets[0]
    let prefs = BackupPreferences(theme: "经典蓝", fontSize: 23, speechRate: 0.5, speechPitch: 1, autoTextDirection: true, flipRemote: true)
    var backup = ConfigurationBackup(providers: [p], favorites: [:], phrases: [], preferences: prefs)
    let plain = try backup.encoded()
    check(try !BackupEncryption.isEncrypted(plain), "legacy compatibility")
    check(try ConfigurationBackup.decode(plain).providers == [p], "legacy decode")
    let hidden = "fixture-orphan-key-123456"
    backup.providers[0].name = hidden
    let secretPlain = try backup.encoded()
    do { _ = try ConfigurationBackup.decode(secretPlain, knownKeys: [hidden]); fatalError("import leaked known key") } catch { count += 1 }
    do { _ = try backup.encoded(knownKeys: [hidden]); fatalError("export leaked known key") } catch { count += 1 }
    backup.providers[0].name = "prefix%66ixture-orphan-key-123456"
    do { _ = try backup.encoded(knownKeys: [hidden]); fatalError("encoded secret escaped check") } catch { count += 1 }
    check(!BackupEncryption.validPassword("short"), "short password")
    check(!BackupEncryption.validPassword(String(repeating: " ", count: 12)), "blank password")
    check(BackupEncryption.validPassword("fixture-password-1234"), "valid password")
    let envelope = BackupEncryption.Envelope(format: BackupEncryption.format, salt: Data(repeating: 3, count: 16), sealed: Data(repeating: 5, count: 28))
    let encoded = try JSONEncoder().encode(envelope)
    check(try BackupEncryption.isEncrypted(encoded), "envelope detection")
    let malformed = BackupEncryption.Envelope(format: "v99", salt: envelope.salt, sealed: envelope.sealed)
    do { _ = try BackupEncryption.isEncrypted(JSONEncoder().encode(malformed)); fatalError("unknown format accepted") } catch { count += 1 }
    if BackupEncryption.available {
      let password = "fixture-password-1234"
      let sealed = try BackupEncryption.seal(plain, password: password)
      let sealed2 = try BackupEncryption.seal(plain, password: password)
      check(sealed != sealed2, "random salt and nonce")
      check(try BackupEncryption.open(sealed, password: password) == plain, "native crypto roundtrip")
      do { _ = try BackupEncryption.open(sealed, password: "wrong-password-1234"); fatalError("wrong password accepted") } catch { count += 1 }
    } else {
      do { _ = try BackupEncryption.seal(plain, password: "fixture-password-1234"); fatalError("plaintext fallback") } catch { count += 1 }
    }
    check(TranslationAPI.shortCredentialWarning(p, key: "abc") != nil, "short cloud key warning")
    check(TranslationAPI.shortCredentialWarning(p, key: "long-fixture-key") == nil, "long cloud key no warning")
    check(TranslationAPI.shortCredentialWarning(p, key: "") == nil, "empty key warning handled separately")
    check(TranslationAPI.localKeyIssue("abc") != nil, "local key still restricted")
    check(TranslationStreamAccumulator.safePreview("abc", keys: ["abc"]).isEmpty, "short key still redacted")
    print("PASS C11 data safety: \(count) assertions (native encryption exercised: \(BackupEncryption.available))")

    guard CommandLine.arguments.count == 2, let base = URL(string: CommandLine.arguments[1]) else { fatalError("local fixture URL required") }
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 4; config.timeoutIntervalForResource = 5
    config.httpShouldSetCookies = false; config.urlCache = nil
    let session = BoundedJSONReceiver.session(configuration: config)
    defer { session.invalidateAndCancel() }
    func request(_ route: String) -> URLRequest { URLRequest(url: base.appendingPathComponent(route)) }
    let (ok, response) = try await BoundedJSONReceiver.receive(request("ok"), session: session, limit: 32)
    check(ok == Data("0123456789".utf8) && (response as? HTTPURLResponse)?.statusCode == 200, "exact decoded data")
    let (atLimit, _) = try await BoundedJSONReceiver.receive(request("limit"), session: session, limit: 32)
    check(atLimit.count == 32, "exact limit accepted")
    do { _ = try await BoundedJSONReceiver.receive(request("large"), session: session, limit: 32); fatalError("oversized accepted") }
    catch let error as AppError { check(error.message.contains("过大"), "bounded chunk rejection") }
    do { _ = try await BoundedJSONReceiver.receive(request("overload"), session: session); fatalError("truncated overload accepted") }
    catch let error as AppError { check(error.recovery == .pause, "overload fails closed") }
    let (rejected, rejection) = try await BoundedJSONReceiver.receive(request("rejected"), session: session)
    check(rejected.isEmpty && (rejection as? HTTPURLResponse)?.statusCode == 401, "large nonretryable body discarded")
    let (_, redirect) = try await BoundedJSONReceiver.receive(request("redirect"), session: session)
    check((redirect as? HTTPURLResponse)?.statusCode == 302, "redirect refused")
    let slow = request("slow")
    let task = Task { try await BoundedJSONReceiver.receive(slow, session: session) }
    try await Task.sleep(nanoseconds: 80_000_000); task.cancel()
    do { _ = try await task.value; fatalError("cancelled request accepted") } catch is CancellationError { count += 1 }
    try await withThrowingTaskGroup(of: Bool.self) { group in
      for _ in 0..<12 {
        group.addTask {
          let (value, _) = try await BoundedJSONReceiver.receive(URLRequest(url: base.appendingPathComponent("ok")), session: session, limit: 32)
          return value == Data("0123456789".utf8)
        }
      }
      for try await valid in group { check(valid, "concurrent task isolation") }
    }
    print("PASS C11 combined data and local HTTP: \(count) assertions")
  }
}
