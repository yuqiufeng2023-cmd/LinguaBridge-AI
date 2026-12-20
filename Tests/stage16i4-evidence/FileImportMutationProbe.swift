import Foundation
@main struct FileImportMutationProbe {
  static func main() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let url = dir.appendingPathComponent("test.json")
    let limit = ConfigurationBackup.maximumBytes
    let original = Data(repeating: 65, count: 1_500_000)
    let replacement = Data(repeating: 66, count: original.count)
    try original.write(to: url)
    let stable = try OCRPhotoImport.read(url, limit: limit)
    precondition(stable == original); print("PASS stable file")
    func mutateDuringRead(_ mutation: (FileHandle) throws -> Void) throws -> Data {
      var calls = 0
      return try OCRPhotoImport.read(url, limit: limit) {
        calls += 1
        if calls == 3 {
          let writer = try FileHandle(forWritingTo: url)
          defer { try? writer.close() }
          try mutation(writer)
          try writer.synchronize()
        }
      }
    }
    do { _ = try mutateDuringRead { try $0.truncate(atOffset: 1_100_000) }; fatalError("shrink accepted") }
    catch OCRPhotoImport.Failure.changed { print("PASS truncation detected") }
    try original.write(to: url)
    do { _ = try mutateDuringRead { try $0.seekToEnd(); try $0.write(contentsOf: Data([67])) }; fatalError("growth accepted") }
    catch OCRPhotoImport.Failure.changed { print("PASS growth detected") }
    try original.write(to: url)
    let mixed = try mutateDuringRead { try $0.seek(toOffset: 0); try $0.write(contentsOf: replacement) }
    let expected = Data(original.prefix(1_048_576)) + Data(replacement.dropFirst(1_048_576))
    precondition(mixed == expected && mixed != original && mixed != replacement)
    print("REPRODUCED R03: same-length in-place rewrite between read chunks accepted as mixed snapshot")
  }
}
