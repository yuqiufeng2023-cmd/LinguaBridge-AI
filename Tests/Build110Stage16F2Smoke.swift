import Foundation
@main struct Build110Stage16F2Smoke {
  static func main() throws {
    var count = 0
    func check(_ value: Bool, line: UInt = #line) { precondition(value, line: line); count += 1 }
    func rejects(_ work: () throws -> Void, line: UInt = #line) {
      do { try work(); preconditionFailure("expected rejection", line: line) } catch { count += 1 }
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("photo")
    let link = root.appendingPathComponent("symlink")
    check(OCRPhotoImport.photoLimit == 50 * 1024 * 1024)
    check(OCRPhotoImport.screenshotLimit == 25 * 1024 * 1024)
    for size in [1, 2, 1023, 1024, 1025, 1_048_575, 1_048_576, 1_048_577, 3_145_729] {
      let bytes = Data((0..<size).map { UInt8(truncatingIfNeeded: $0) })
      try bytes.write(to: file)
      check(try OCRPhotoImport.read(file, limit: size) == bytes)
      check(try OCRPhotoImport.read(file, limit: OCRPhotoImport.photoLimit) == bytes)
      rejects { _ = try OCRPhotoImport.read(file, limit: size - 1) }
      var calls = 0
      rejects { _ = try OCRPhotoImport.read(file, limit: size) { calls += 1; if calls == 2 { throw CancellationError() } } }
      check(calls == 2)
    }
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
    rejects { _ = try OCRPhotoImport.read(link, limit: OCRPhotoImport.photoLimit) }
    rejects { _ = try OCRPhotoImport.read(root, limit: OCRPhotoImport.photoLimit) }
    rejects { _ = try OCRPhotoImport.read(root.appendingPathComponent("missing"), limit: OCRPhotoImport.photoLimit) }
    rejects { _ = try OCRPhotoImport.read(file, limit: Int.max) }
    rejects { _ = try OCRPhotoImport.read(file, limit: 0) }
    try Data().write(to: file)
    rejects { _ = try OCRPhotoImport.read(file, limit: OCRPhotoImport.photoLimit) }
    let h = try FileHandle(forWritingTo: file)
    try h.truncate(atOffset: UInt64(OCRPhotoImport.screenshotLimit + 1)); try h.close()
    var called = 0
    rejects { _ = try OCRPhotoImport.read(file, limit: OCRPhotoImport.screenshotLimit) { called += 1 } }
    check(called == 1) // rejected before allocating or opening content
    try Data(repeating: 3, count: 2 * 1024 * 1024).write(to: file)
    for grow in [true, false] {
      try Data(repeating: 3, count: 2 * 1024 * 1024).write(to: file)
      var checkpoints = 0
      rejects { _ = try OCRPhotoImport.read(file, limit: OCRPhotoImport.photoLimit) {
        checkpoints += 1
        if checkpoints == 3 {
          let writer = try FileHandle(forWritingTo: file)
          try writer.truncate(atOffset: grow ? 3 * 1024 * 1024 : 1)
          try writer.close()
        }
      } }
      check(checkpoints >= 3)
    }
    for w in [0.0, 1, 1800, 8192, 16384, 16385, Double.infinity, Double.nan] {
      for h in [0.0, 1, 1800, 4096, 8192, 16385, Double.infinity, Double.nan] {
        check(OCRRasterBudget.sourceAllowed(width: w, height: h) == (w.isFinite && h.isFinite && w >= 1 && h >= 1 && w <= 16384 && h <= 16384 && w*h <= 67108864))
      }
    }
    print("PASS \(count) Stage16F2 bounded photo file and raster assertions")
  }
}
