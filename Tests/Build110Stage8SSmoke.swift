import Foundation
@main struct Stage8SSmoke {
  static func main() throws {
    let fm = FileManager.default
    let parent = fm.temporaryDirectory.appendingPathComponent("Stage8S-test-" + UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: parent, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: parent) }
    let original = parent.appendingPathComponent("original.m4a")
    try Data([1, 2, 3]).write(to: original)
    let oldRoot = parent.appendingPathComponent("LinguaBridge-recognition-v110", isDirectory: true)
    try fm.createDirectory(at: oldRoot, withIntermediateDirectories: false)
    let stale = oldRoot.appendingPathComponent("stale.m4a")
    try Data([4]).write(to: stale)
    let root = try MediaRecognitionScratch.prepareRoot(in: parent)
    precondition(!fm.fileExists(atPath: stale.path))
    var a: MediaRecognitionScratch? = try MediaRecognitionScratch.make(in: root)
    var b: MediaRecognitionScratch? = try MediaRecognitionScratch.make(in: root)
    let x = a!.url, y = b!.url
    precondition(x != y)
    try Data([1]).write(to: x); try Data([2]).write(to: y)
    a = nil
    precondition(!fm.fileExists(atPath: x.deletingLastPathComponent().path))
    precondition(fm.fileExists(atPath: y.path))
    b = nil
    precondition(!fm.fileExists(atPath: y.deletingLastPathComponent().path))
    let data = try Data(contentsOf: original); precondition(data == Data([1, 2, 3]))
    for _ in 0..<500 { let scratch = try MediaRecognitionScratch.make(in: root); try Data([1]).write(to: scratch.url) }
    let remaining = try fm.contentsOfDirectory(atPath: root.path); precondition(remaining.isEmpty)
    try fm.removeItem(at: root)
    try fm.createSymbolicLink(at: root, withDestinationURL: parent)
    do { _ = try MediaRecognitionScratch.prepareRoot(in: parent); fatalError("symlink accepted") } catch is CocoaError {}
    precondition(fm.fileExists(atPath: original.path))
    print("PASS Stage 8S: recognition scratch ownership, 500 create/cleanup cycles, stale root cleanup, sibling isolation and symlink rejection")
  }
}
