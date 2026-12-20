import Foundation

@main struct Build110Stage16F1Smoke {
  static var count = 0
  static func check(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
    guard try condition() else { fatalError(label) }; count += 1
  }
  static func expect(_ error: MediaCopyError, _ operation: () throws -> Void) {
    do { try operation(); fatalError("expected \(error)") }
    catch let actual as MediaCopyError { precondition(actual == error); count += 1 }
    catch { fatalError("unexpected error: \(error)") }
  }
  static func main() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let max = MediaCopyPolicy.maximumBytes, reserve = MediaCopyPolicy.reserveBytes
    let abundant: (URL) throws -> Int64? = { _ in max + reserve }
    for size in [Int64(1), 1024, max-1, max] { try MediaCopyPolicy.validateSize(size); count += 1 }
    for size in [max+1, Int64.max] { expect(.tooLarge) { try MediaCopyPolicy.validateSize(size) } }
    for size in [Int64(0), -1, Int64.min] {
      do { try MediaCopyPolicy.validateSize(size); fatalError("bad size accepted") } catch is CocoaError { count += 1 }
    }
    for remaining in [Int64(0), 1, 1024, max] {
      try MediaCopyPolicy.checkSpace(remaining: remaining, available: reserve+remaining); count += 1
      expect(.insufficientSpace) { try MediaCopyPolicy.checkSpace(remaining: remaining, available: reserve+remaining-1) }
      expect(.spaceUnavailable) { try MediaCopyPolicy.checkSpace(remaining: remaining, available: nil) }
      expect(.spaceUnavailable) { try MediaCopyPolicy.checkSpace(remaining: remaining, available: -1) }
    }
    expect(.insufficientSpace) { try MediaCopyPolicy.checkSpace(remaining: Int64.max, available: Int64.max) }
    let source = root.appendingPathComponent("影片 中文 test.mp4")
    let bytes = Data((0..<(3*MediaCopyPolicy.chunkBytes+17)).map { UInt8($0 % 251) })
    try bytes.write(to: source)
    func copies() throws -> [String] { try fm.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("LinguaBridge-media-") } }
    do {
      let lease = try MediaImportLease.copy(from: source, root: root, availableBytes: abundant)
      try check(Data(contentsOf: lease.url) == bytes, "multi-chunk copy exact")
      try check(lease.url.lastPathComponent == source.lastPathComponent, "preserve name")
      try check(copies().count == 1, "one copy")
      withExtendedLifetime(lease) {}
    }
    try check(copies().isEmpty, "release deletes copy")
    expect(.insufficientSpace) { _ = try MediaImportLease.copy(from: source, root: root, availableBytes: { _ in reserve }) }
    try check(copies().isEmpty, "no copy on rejected preflight")
    var freeCalls = 0
    expect(.insufficientSpace) {
      _ = try MediaImportLease.copy(from: source, root: root, availableBytes: { _ in freeCalls += 1; return freeCalls == 1 ? max+reserve : reserve-1 })
    }
    try check(freeCalls == 2, "final disk reserve check")
    try check(copies().isEmpty, "low-space after copy removes incomplete lease")
    // Sparse source, actual streamed writes, simulated exhaustion at the 64 MiB checkpoint.
    let large = root.appendingPathComponent("large.mov")
    try Data([0]).write(to: large)
    let largeWriter = try FileHandle(forWritingTo: large)
    try largeWriter.truncate(atOffset: UInt64(MediaCopyPolicy.capacityCheckInterval + 1))
    try largeWriter.close()
    var periodicCalls = 0
    expect(.insufficientSpace) {
      _ = try MediaImportLease.copy(from: large, root: root, availableBytes: { _ in
        periodicCalls += 1; return periodicCalls == 1 ? max+reserve : reserve
      })
    }
    try check(periodicCalls == 2, "periodic capacity check aborts before completion")
    try check(copies().isEmpty, "periodic low-space cleanup")
    try check((try fm.attributesOfItem(atPath: large.path)[.size] as? NSNumber)?.int64Value == MediaCopyPolicy.capacityCheckInterval + 1, "large source unchanged")
    // Replace a selected source with a symlink between preflight and open.
    let substituted = root.appendingPathComponent("substituted.mov")
    try bytes.write(to: substituted)
    do {
      _ = try MediaImportLease.copy(from: substituted, root: root, availableBytes: { _ in
        try fm.removeItem(at: substituted)
        try fm.createSymbolicLink(at: substituted, withDestinationURL: source)
        return max+reserve
      })
      fatalError("substituted symlink accepted")
    } catch is CocoaError { count += 1 }
    try check(copies().isEmpty, "substituted symlink cleanup")
    // Cancel at every checkpoint, including after several successful writes.
    var checkpoints = 0
    do { let lease = try MediaImportLease.copy(from: source, root: root, availableBytes: abundant, checkpoint: { checkpoints += 1 }); withExtendedLifetime(lease) {} }
    try check(checkpoints >= 10, "checkpoints cover chunks")
    for stop in 1...checkpoints {
      var calls = 0
      let token = MediaCopyCancellation()
      do {
        _ = try MediaImportLease.copy(from: source, root: root, availableBytes: abundant, checkpoint: { calls += 1; if calls == stop { token.cancel() }; try token.check() })
        fatalError("cancel ignored")
      } catch is CancellationError { count += 1 }
      try check(copies().isEmpty, "cancel cleanup")
      try check(Data(contentsOf: source) == bytes, "cancel preserves source")
    }
    // Change the source during a copy; this is deliberately a separate fixture.
    let mutable = root.appendingPathComponent("changing.mov")
    try bytes.write(to: mutable)
    var mutateCalls = 0
    expect(.sourceChanged) {
      _ = try MediaImportLease.copy(from: mutable, root: root, availableBytes: abundant, checkpoint: {
        mutateCalls += 1
        if mutateCalls == 5 {
          let h = try FileHandle(forWritingTo: mutable); defer { try? h.close() }
          try h.truncate(atOffset: 1)
        }
      })
    }
    try check(copies().isEmpty, "source truncation cleans copy")
    try check((try fm.attributesOfItem(atPath: mutable.path)[.size] as? NSNumber)?.intValue == 1, "copy doesn't rewrite source")
    // Simulate file growth; bytes beyond initial expected size must never be copied.
    try bytes.write(to: mutable); mutateCalls = 0
    expect(.sourceChanged) {
      _ = try MediaImportLease.copy(from: mutable, root: root, availableBytes: abundant, checkpoint: {
        mutateCalls += 1
        if mutateCalls == 5 {
          let h = try FileHandle(forWritingTo: mutable); defer { try? h.close() }
          _ = try h.seekToEnd(); try h.write(contentsOf: Data([42]))
        }
      })
    }
    try check(copies().isEmpty, "source growth cleans copy")
    try check(Data(contentsOf: source) == bytes, "original preserved")
    print("PASS Stage16F1 \(count) assertions (real temporary-file I/O; injected capacity and cancellation)")
  }
}
