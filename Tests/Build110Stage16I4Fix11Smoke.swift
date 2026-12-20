import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

@main struct Build110Stage16I4Fix11Smoke {
  static func main() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "LinguaBridge.fix11." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let storage = LocalJSONStorage(directory: root, defaults: defaults)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    var count = 0
    func check(_ condition: Bool, _ label: String) { precondition(condition, label); count += 1 }
    func rejects(_ label: String, _ body: () throws -> Void) {
      do { try body(); fatalError("unexpected success: \(label)") } catch { count += 1 }
    }
    let key = "fixture", target = root.appendingPathComponent("target.json")
    let raw = try JSONEncoder().encode([42])
    check(try storage.existing([Int].self, key: key) == nil, "missing file remains absent")
    try raw.write(to: target)
    try fm.createSymbolicLink(at: storage.url(key), withDestinationURL: target)
    rejects("symlink to valid file") { _ = try storage.existing([Int].self, key: key, maximumBytes: 1024) }
    rejects("unbounded symlink read") { _ = try storage.existing([Int].self, key: key) }
    check(try Data(contentsOf: target) == raw, "symlink target unchanged")
    try storage.removeFile(key: key)
    try fm.createSymbolicLink(at: storage.url(key), withDestinationURL: root.appendingPathComponent("absent"))
    defaults.set(raw, forKey: key)
    rejects("dangling link must not permit migration") { _ = try storage.load([Int].self, key: key, empty: [], maximumBytes: 1024) }
    check(defaults.data(forKey: key) == raw, "legacy bytes retained")
    check(try fm.attributesOfItem(atPath: storage.url(key).path)[.type] as? FileAttributeType == .typeSymbolicLink, "dangling link retained")
    try storage.removeFile(key: key)
    try fm.createDirectory(at: storage.url(key), withIntermediateDirectories: false)
    rejects("directory") { _ = try storage.existing([Int].self, key: key, maximumBytes: 1024) }
    try storage.removeFile(key: key)
    check(mkfifo(storage.url(key).path, 0o600) == 0, "real FIFO fixture")
    rejects("FIFO must not block or be read") { _ = try storage.existing([Int].self, key: key, maximumBytes: 1024) }
    try storage.removeFile(key: key)
    try raw.write(to: storage.url(key))
    check(try storage.existing([Int].self, key: key, maximumBytes: raw.count) == [42], "exact size limit")
    check(try storage.existing([Int].self, key: key) == [42], "ordinary unlimited read")
    rejects("one byte over limit") { _ = try storage.existing([Int].self, key: key, maximumBytes: raw.count - 1) }
    rejects("negative limit") { _ = try storage.existing([Int].self, key: key, maximumBytes: -1) }
    try Data().write(to: storage.url(key))
    rejects("empty file is not absence") { _ = try storage.load([Int].self, key: key, empty: [], maximumBytes: 1024) }
    check(defaults.data(forKey: key) == raw, "invalid JSON does not migrate")
    try storage.removeFile(key: key)
    check(try storage.load([Int].self, key: key, empty: [], maximumBytes: 1024) == [42], "genuine absence migrates")
    check(defaults.object(forKey: key) == nil, "successful migration clears legacy")
    let canonical = ConfigurationSnapshot.key
    try fm.createSymbolicLink(at: storage.url(canonical), withDestinationURL: target)
    rejects("configuration symlink") { _ = try ConfigurationSnapshot.load(from: storage) }
    try storage.removeFile(key: canonical)
    let old = try ConfigurationSnapshot.load(from: storage)
    check(old == .starter, "fresh configuration still works")
    print("PASS Fix11 \(count) assertions (real filesystem, no iOS runtime)")
  }
}
