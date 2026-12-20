import Foundation

@main struct Build110Stage3Smoke {
  static func main() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let source = root.appendingPathComponent("测试 movie.mov")
    let bytes = Data((0..<65536).map { UInt8($0 % 251) })
    try bytes.write(to: source)
    var lease: MediaImportLease? = try MediaImportLease.copy(from: source, root: root)
    let copied = lease!.url
    let folder = copied.deletingLastPathComponent()
    precondition(copied != source && copied.lastPathComponent == source.lastPathComponent)
    let actual = try Data(contentsOf: copied)
    precondition(actual == bytes)
    var retained = lease
    lease = nil
    withExtendedLifetime(retained) { precondition(fm.fileExists(atPath: copied.path)) }
    retained = nil
    precondition(!fm.fileExists(atPath: folder.path) && fm.fileExists(atPath: source.path))
    let empty = root.appendingPathComponent("empty.mov")
    try Data().write(to: empty)
    let missing = root.appendingPathComponent("missing.mov")
    let link = root.appendingPathComponent("link.mov")
    try fm.createSymbolicLink(at: link, withDestinationURL: source)
    for invalid in [empty, missing, link, root] {
      do { _ = try MediaImportLease.copy(from: invalid, root: root); fatalError("accepted invalid source") }
      catch { }
    }
    var leases = try (0..<32).map { _ in try MediaImportLease.copy(from: source, root: root) }
    let paths = leases.map { $0.url }
    precondition(Set(paths).count == 32)
    leases.removeAll()
    precondition(paths.allSatisfy { !fm.fileExists(atPath: $0.deletingLastPathComponent().path) })
    let contents = try fm.contentsOfDirectory(atPath: root.path)
    precondition(Set(contents) == Set([source.lastPathComponent, empty.lastPathComponent, link.lastPathComponent]))
    precondition((try? Data(contentsOf: source)) == bytes)
    print("PASS: private copy, byte equality, retained lifetime, cleanup, invalid input, 32 unique copies, original preservation")
  }
}
