import Foundation
@main struct StorageLimitBoundaryProbe {
  static func main() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "LinguaBridge.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
    let storage = LocalJSONStorage(directory: dir, defaults: defaults)
    let value = ["ciao", "你好"]
    let bytes = try JSONEncoder().encode(value)
    let key = "limit"
    func rejects(_ f: () throws -> Void) {
      do { try f(); fatalError("unexpected success") } catch { print("rejected: \(error)") }
    }
    defaults.set(bytes, forKey: key)
    rejects { _ = try storage.load([String].self, key: key, empty: [], maximumBytes: bytes.count - 1) }
    precondition(defaults.data(forKey: key) == bytes && !fm.fileExists(atPath: storage.url(key).path))
    print("PASS oversized legacy preserved without canonical file")
    let actual = try storage.load([String].self, key: key, empty: [], maximumBytes: bytes.count)
    precondition(actual == value && defaults.data(forKey: key) == nil)
    let canonical = try Data(contentsOf: storage.url(key))
    print("PASS exact-limit migration")
    defaults.set(bytes, forKey: key)
    rejects { _ = try storage.load([String].self, key: key, empty: [], maximumBytes: canonical.count - 1) }
    let saved = try Data(contentsOf: storage.url(key))
    precondition(saved == canonical && defaults.data(forKey: key) == bytes)
    print("PASS oversized canonical blocks legacy fallback")
    rejects { try storage.save(value + [String(repeating: "a", count: 100)], key: key, maximumBytes: canonical.count) }
    let after = try Data(contentsOf: storage.url(key))
    precondition(after == canonical && defaults.data(forKey: key) == bytes)
    print("PASS rejected write retains both copies")
    let blocked = dir.appendingPathComponent("blocked")
    try Data("file".utf8).write(to: blocked)
    let broken = LocalJSONStorage(directory: blocked, defaults: defaults)
    rejects { try broken.save(value, key: key, maximumBytes: bytes.count) }
    precondition(defaults.data(forKey: key) == bytes)
    print("PASS directory creation failure preserves legacy")
  }
}
