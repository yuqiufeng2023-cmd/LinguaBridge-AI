import Foundation
@main struct ConfigurationRecoveryBoundaryProbe {
  static func main() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "LinguaBridge.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
    let store = LocalJSONStorage(directory: dir, defaults: defaults)
    let old = ConfigurationSnapshot.starter
    let key = ConfigurationSnapshot.key
    let legacy = try JSONEncoder().encode(old.providers)
    defaults.set(legacy, forKey: "providers")
    _ = try old.persisted(in: store)
    func rejects(_ f: () throws -> Void) {
      do { try f(); fatalError("unexpected success") } catch { print("rejected: \(error)") }
    }
    let corrupted = Data("not JSON".utf8)
    try corrupted.write(to: store.url(key), options: .atomic)
    rejects { _ = try ConfigurationSnapshot.load(from: store) }
    let bytes = try Data(contentsOf: store.url(key))
    precondition(bytes == corrupted && defaults.data(forKey: "providers") == legacy)
    print("PASS malformed canonical does not fall back or destroy legacy")
    var invalid = old; invalid.favorites[UUID().uuidString] = ["model"]
    let invalidBytes = try JSONEncoder().encode(invalid)
    try invalidBytes.write(to: store.url(key), options: .atomic)
    rejects { _ = try ConfigurationSnapshot.load(from: store) }
    let invalidSaved = try Data(contentsOf: store.url(key))
    precondition(invalidSaved == invalidBytes && defaults.data(forKey: "providers") == legacy)
    print("PASS semantically invalid canonical is preserved")
    _ = try old.persisted(in: store)
    let recovered = try ConfigurationSnapshot.load(from: store)
    precondition(recovered == old && defaults.data(forKey: "providers") == legacy)
    print("PASS valid canonical preferred without legacy mutation")
    var credentialCalls = 0
    let outcome = ConfigurationSnapshot.commit(previous: old, next: invalid, write: { _ = try $0.persisted(in: store) }, credentialChange: { credentialCalls += 1 })
    let after = try ConfigurationSnapshot.load(from: store)
    precondition(outcome == .writeFailed && credentialCalls == 0 && after == old)
    print("PASS invalid new configuration rejected before credential callback")
  }
}
