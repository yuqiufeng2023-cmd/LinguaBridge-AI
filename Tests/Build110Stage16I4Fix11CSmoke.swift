import Foundation

@main @MainActor struct Build110Stage16I4Fix11CSmoke {
  static var checks = 0
  static func check(_ condition: Bool, _ why: String) { precondition(condition, why); checks += 1 }
  @MainActor final class StalledProvider {
    var started = false
    var continuation: CheckedContinuation<Int, Never>?
    var copyURL: URL?
    var exited = false
    func wait() async -> Int {
      await withCheckedContinuation { reply in started = true; continuation = reply }
    }
    func complete(_ value: Int) { continuation?.resume(returning: value); continuation = nil }
  }
  static func until(_ condition: @MainActor () -> Bool, _ why: String) async throws {
    let deadline = ContinuousClock().now.advanced(by: .seconds(3))
    while !condition() && ContinuousClock().now < deadline { try await Task.sleep(for: .milliseconds(5)) }
    check(condition(), why)
  }
  static func rejected(_ task: Task<Int, Error>, expected: String? = nil) async {
    do { _ = try await task.value; fatalError("unexpected success") }
    catch {
      if let expected { check((error as? AppError)?.message == expected, "wrong error: \(error)") }
      else { check(error is CancellationError, "expected cancellation") }
    }
  }
  static func main() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("fix11c-" + UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let source = root.appendingPathComponent("source.m4a")
    let payload = Data(repeating: 42, count: 65536); try payload.write(to: source)
    // Reentrant admission while a real private copy is underway must fail
    // immediately rather than race the free-space reservation or deadlock.
    var attemptedNestedCopy = false
    let copied = try MediaImportLease.copy(from: source, root: root,
        availableBytes: { _ in
          if !attemptedNestedCopy {
            attemptedNestedCopy = true
            do { _ = try MediaImportLease.copy(from: source, root: root); fatalError("second physical copy admitted") }
            catch { check((error as? MediaCopyError) == .copyBusy, "physical copy fence") }
          }
          return 2 * 1024 * 1024 * 1024
        })
    check(attemptedNestedCopy, "nested copy attempted")
    check(try Data(contentsOf: copied.url) == payload, "first copy intact")
    do {
      _ = try MediaImportLease.copy(from: root.appendingPathComponent("missing.m4a"), root: root)
      fatalError("missing file accepted")
    } catch { checks += 1 }
    let afterError = try MediaImportLease.copy(from: source, root: root, availableBytes: { _ in 2 * 1024 * 1024 * 1024 })
    check(try Data(contentsOf: afterError.url) == payload, "copy fence released after failure")
    let importer = NativeProviderWait(busyMessage: "media busy", timeoutMessage: "media timeout")
    let photos = OCRProviderWait()
    let audio = MediaWorkerGate()
    let first = StalledProvider(), second = StalledProvider()
    let t1 = Task { @MainActor in
      try await importer.run(timeout: .seconds(30)) {
        let copy = try MediaImportLease.copy(from: source, root: root, availableBytes: { _ in 2 * 1024 * 1024 * 1024 })
        first.copyURL = copy.url
        let result = await first.wait()
        first.exited = true
        withExtendedLifetime(copy) {}
        return result
      }
    }
    try await until({ first.started }, "first started")
    check(first.copyURL.map { fm.fileExists(atPath: $0.path) } == true, "copy exists while provider is running")
    let owner = audio.acquire()
    check(owner != nil, "audio work independent of active import")
    do { _ = try await importer.run { 0 }; fatalError("two active imports") }
    catch { check((error as? AppError)?.message == "media busy", "active domain limited") }
    t1.cancel(); await rejected(t1)
    check(!first.exited && first.continuation != nil, "cancel does not force provider to return")
    check(first.copyURL.map { fm.fileExists(atPath: $0.path) } == true, "copy retained after cancel")
    let t2 = Task { @MainActor in
      try await importer.run(timeout: .milliseconds(200)) {
        let result = await second.wait(); second.exited = true; return result
      }
    }
    try await until({ second.started }, "second provider starts while abandoned first still holds copy")
    check(try await photos.run { 123 } == 123, "image domain independent of media imports")
    await rejected(t2, expected: "media timeout")
    check(second.continuation != nil, "timeout does not release native work")
    do { _ = try await importer.run { 0 }; fatalError("third abandoned job admitted") }
    catch { check((error as? AppError)?.message == "media busy", "two outstanding job limit") }
    check(audio.owns(owner!), "cancelled imports cannot release audio owner")
    audio.release(owner!)
    let other = audio.acquire(); check(other != nil, "audio can restart despite two stalled providers"); audio.release(other!)
    first.complete(91)
    try await until({ first.exited && first.copyURL.map { !fm.fileExists(atPath: $0.path) } == true }, "copy removed after actual native completion")
    // Admission release follows the worker's exit; yield until the lease has drained.
    let deadline = ContinuousClock().now.advanced(by: .seconds(3))
    var fresh: Int?
    while fresh == nil && ContinuousClock().now < deadline {
      do { fresh = try await importer.run { 42 } } catch { try await Task.sleep(for: .milliseconds(5)) }
    }
    check(fresh == 42, "new result unaffected by stale abandoned result")
    second.complete(92)
    try await until({ second.exited }, "second provider drained")
    check(try Data(contentsOf: source) == payload, "source file unchanged")
    print("PASS \(checks) assertions: independent media import admission, cancellation/timeout, real private copy lifetime, audio ownership, late result")
  }
}
