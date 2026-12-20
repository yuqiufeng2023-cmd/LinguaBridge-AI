import Foundation

@main @MainActor struct Build110Stage16I4Fix10Smoke {
  enum Failure: Error { case expected }
  static var checks = 0
  static func check(_ ok: Bool, _ why: String) { precondition(ok, why); checks += 1 }
  static func reject(_ why: String, _ action: () throws -> Void) {
    do { try action(); fatalError("unexpected success: \(why)") } catch { checks += 1 }
  }
  @MainActor final class Gate {
    var started = false
    var continuation: CheckedContinuation<Int, Never>?
    func run() async -> Int {
      await withCheckedContinuation { c in started = true; continuation = c }
    }
    func open(_ n: Int) { continuation?.resume(returning: n); continuation = nil }
  }
  static func waitStarted(_ gate: Gate) async throws {
    let end = ContinuousClock().now.advanced(by: .seconds(2))
    while !gate.started && ContinuousClock().now < end { try await Task.sleep(for: .milliseconds(5)) }
    check(gate.started, "worker entered gate")
  }
  static func main() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "LinguaBridge.fix10." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let store = LocalJSONStorage(directory: root, defaults: defaults)
    let p = ConfigurationCredentialIntent.storageKey, m = ConfigurationCredentialIntent.mirrorKey
    let limit = ConfigurationCredentialIntent.maximumBytes
    let old = ConfigurationSnapshot.starter
    var next = old; next.providers[0].name += " updated"
    let provider = next.providers[0]
    let edit = ConfigurationCredentialEdit(provider: provider, value: "fixture-key-fix10-not-real")
    let bad = Data("invalid journal".utf8)
    var marker: UUID? = nil
    var reads = 0
    func applied(_ i: ConfigurationCredentialIntent) throws -> Bool { reads += 1; return marker == i.id }
    func reset() throws {
      try store.removeFile(key: p); try store.removeFile(key: m)
      try store.deleteRecoveryArchives(key: p); try store.deleteRecoveryArchives(key: m)
      _ = try old.persisted(in: store); marker = nil; reads = 0
    }
    func record() -> ConfigurationCredentialIntent {
      .init(id: UUID(), providerID: provider.id, clears: false, previous: old, next: next)
    }
    func save(_ i: ConfigurationCredentialIntent, _ key: String) throws { try store.save(i, key: key, maximumBytes: limit) }
    func current() throws -> ConfigurationSnapshot? { try store.existing(ConfigurationSnapshot.self, key: ConfigurationSnapshot.key) }
    func noPending() throws { check(try !store.hasPendingCredentialIntent(), "both journals removed") }
    try reset()
    let ok = try ConfigurationCredentialTransaction.commit(previous: old, next: next, edit: edit, in: store, mutate: { _, id in
      check(try store.hasPendingCredentialIntent(), "pending before mutation")
      let a = try store.existing(ConfigurationCredentialIntent.self, key: p, maximumBytes: limit)
      let b = try store.existing(ConfigurationCredentialIntent.self, key: m, maximumBytes: limit)
      check(a == b && a?.id == id, "identical journals before mutation")
      for key in [p,m] { check(!String(decoding: try Data(contentsOf: store.url(key)), as: UTF8.self).contains(edit.value), "new key absent from journal") }
      marker = id
    }, applied: applied)
    check(ok, "committed"); check(try current() == next, "commit next"); try noPending()
    for damaged in [p,m] {
      for didApply in [false,true] {
        try reset(); let i = record(); try save(i,p); try save(i,m)
        try bad.write(to: store.url(damaged)); if didApply { marker = i.id }
        check(try ConfigurationCredentialTransaction.recover(in: store, applied: applied) == (didApply ? next : old), "single damaged journal recovered")
        let archives = store.recoveryArchives(key: damaged)
        check(archives.count == 1, "one preserved damaged original")
        check(try Data(contentsOf: archives[0]) == bad, "exact original preserved")
        check(try current() == (didApply ? next : old), "confirmed snapshot")
        try noPending()
      }
    }
    try reset(); let mirrorOnly = record(); try save(mirrorOnly,m)
    check(try store.hasPendingCredentialIntent(), "mirror-only still blocks credential use")
    reject("checkpoint while pending") { try ConfigurationRecovery.checkpoint(old,in: store) }
    reject("second edit while pending") { _ = try ConfigurationCredentialTransaction.commit(previous: old,next: next,edit:edit,in:store,mutate:{ _,_ in fatalError("mutation forbidden") },applied:applied) }
    check(try ConfigurationCredentialTransaction.recover(in:store,applied:applied) == old,"interrupted prepare")
    try noPending()
    try reset(); let cleanup = record(); try save(cleanup,m); marker = cleanup.id; _ = try next.persisted(in:store)
    check(try ConfigurationCredentialTransaction.recover(in:store,applied:applied) == next,"interrupted cleanup"); try noPending()
    try reset(); let legacy = record(); try save(legacy,p); marker = legacy.id
    check(try ConfigurationCredentialTransaction.recover(in:store,applied:applied) == next,"legacy single valid journal"); try noPending()
    try reset(); try save(record(),p); try save(record(),m)
    reject("different valid journals") { _ = try ConfigurationCredentialTransaction.recover(in:store,applied:applied) }
    check(try store.hasPendingCredentialIntent() && reads == 0,"conflict no vault read")
    try reset(); try bad.write(to: store.url(p)); try bad.write(to: store.url(m))
    reject("both invalid") { _ = try ConfigurationCredentialTransaction.recover(in:store,applied:applied) }
    check(reads == 0,"both invalid no guess"); check(try Data(contentsOf: store.url(p)) == bad,"both invalid preserved")
    try reset(); try save(record(),m); try bad.write(to: store.url(p))
    reject("locked vault") { _ = try ConfigurationCredentialTransaction.recover(in:store,applied:{ _ in throw Failure.expected }) }
    check(try Data(contentsOf: store.url(p)) == bad,"locked unchanged"); check(store.recoveryArchives(key:p).isEmpty,"no premature archive")
    try reset(); try save(record(),m); try fm.createDirectory(at: store.url(p), withIntermediateDirectories:false)
    reject("nonregular primary") { _ = try ConfigurationCredentialTransaction.recover(in:store,applied:applied) }
    check(reads == 0,"nonregular no vault read")
    try reset(); try save(record(),p); try fm.createSymbolicLink(at:store.url(m),withDestinationURL:store.url(p))
    reject("symlink journal") { _ = try ConfigurationCredentialTransaction.recover(in:store,applied:applied) }
    check(reads == 0,"symlink rejected")
    try reset(); let semantic = record(); var invalid = next; invalid.providers[0].name = ""
    try save(.init(id:semantic.id,providerID:provider.id,clears:false,previous:old,next:invalid),p); try save(semantic,m); marker = semantic.id
    check(try ConfigurationCredentialTransaction.recover(in:store,applied:applied) == next,"semantic damage recovered"); try noPending()
    try reset(); let i = record(); try save(i,m); try bad.write(to:store.url(p)); marker = i.id
    var unrelated = old; unrelated.providers[1].name += " unrelated"; _ = try unrelated.persisted(in:store)
    reject("canonical divergence") { _ = try ConfigurationCredentialTransaction.recover(in:store,applied:applied) }
    check(try current() == unrelated,"divergent file preserved"); check(try Data(contentsOf:store.url(p)) == bad,"divergent journal preserved")
    // Explicit recovery for pre-mirror damage: no original identity is reused.
    try reset(); var withFavorites = old
    withFavorites.favorites[old.providers[0].id.uuidString] = ["fixture-model"]
    _ = try withFavorites.persisted(in:store)
    try ConfigurationRecovery.checkpoint(withFavorites,in:store)
    let originalCanonical = try Data(contentsOf:store.url(ConfigurationSnapshot.key))
    let originalCheckpoint = try Data(contentsOf:store.url(ConfigurationSnapshot.recoveryKey))
    try bad.write(to:store.url(p))
    check(try ConfigurationCredentialTransaction.unrecoverableCandidate(in:store) == withFavorites,"legacy corrupt journal preview")
    reject("stale confirmation") { _ = try ConfigurationCredentialTransaction.resetUnrecoverable(old,in:store) }
    let rebound = try ConfigurationCredentialTransaction.resetUnrecoverable(withFavorites,in:store)
    check(try current() == rebound,"replacement persisted")
    check(Set(rebound.providers.map(\.id)).isDisjoint(with: withFavorites.providers.map(\.id)),"all credential identities are new")
    check(rebound.providers.map(\.name) == withFavorites.providers.map(\.name),"provider names preserved")
    check(rebound.providers.map(\.base) == withFavorites.providers.map(\.base),"provider addresses preserved")
    check(rebound.favorites[rebound.providers[0].id.uuidString] == ["fixture-model"],"favorites remapped")
    check(rebound.phrases == withFavorites.phrases,"phrases retained")
    check(try store.existing(ConfigurationSnapshot.self,key:ConfigurationSnapshot.recoveryKey) == rebound,"old IDs not restored by checkpoint")
    check(try Data(contentsOf:store.recoveryArchives(key:p).first!) == bad,"legacy damaged journal retained")
    check(try Data(contentsOf:store.recoveryArchives(key:ConfigurationSnapshot.key).first!) == originalCanonical,"canonical archived exactly")
    check(try Data(contentsOf:store.recoveryArchives(key:ConfigurationSnapshot.recoveryKey).first!) == originalCheckpoint,"checkpoint archived exactly")
    try noPending()
    reject("no journal must not reset") { _ = try ConfigurationCredentialTransaction.unrecoverableCandidate(in:store) }
    try reset(); let recoverable = record(); try save(recoverable,m); try bad.write(to:store.url(p))
    reject("recoverable mirror must not reset") { _ = try ConfigurationCredentialTransaction.resetUnrecoverable(old,in:store) }
    check(try current() == old,"valid mirror protects current identities")
    try reset(); try bad.write(to:store.url(p)); try bad.write(to:store.url(m))
    check(try ConfigurationCredentialTransaction.unrecoverableCandidate(in:store) == old,"two damaged copies require explicit reset")
    let bothReset = try ConfigurationCredentialTransaction.resetUnrecoverable(old,in:store)
    check(try current() == bothReset,"both corrupt recovered with new identities")
    check(store.recoveryArchives(key:p).count == 1 && store.recoveryArchives(key:m).count == 1,"both damaged copies archived")
    try noPending()
    try reset(); try bad.write(to:store.url(p)); try bad.write(to:store.url(ConfigurationSnapshot.key))
    reject("damaged canonical cannot be guessed") { _ = try ConfigurationCredentialTransaction.unrecoverableCandidate(in:store) }
    check(try store.hasPendingCredentialIntent(),"journal retained when canonical damaged")
    try reset(); try bad.write(to:store.url(p)); try store.removeFile(key:ConfigurationSnapshot.recoveryKey)
    try fm.createDirectory(at:store.url(ConfigurationSnapshot.recoveryKey),withIntermediateDirectories:false)
    reject("checkpoint cannot be archived") { _ = try ConfigurationCredentialTransaction.resetUnrecoverable(old,in:store) }
    check(try current() == old,"checkpoint failure before canonical replacement")
    check(try store.hasPendingCredentialIntent(),"checkpoint failure retains pending journal")
    try store.removeFile(key:ConfigurationSnapshot.recoveryKey)
    // One-shot abandonment cannot rearm a finished cancellation callback.
    let admission = OCRWorkAdmission(); let token = admission.reserve()!
    check(admission.beginAbandon(token),"first cancel claimed")
    check(!admission.beginAbandon(token),"duplicate cancel ignored")
    admission.nativeCancelFinished(token)
    check(!admission.beginAbandon(token),"finished cancel not rearmed")
    admission.release(token)
    check(admission.lane(for:token) == nil,"ticket drains")
    // Real asynchronous task that ignores cancellation, as a provider may do.
    let runner = OCRProviderWait()
    let first = Gate(), second = Gate()
    let t1 = Task { @MainActor in try await runner.run(timeout:.milliseconds(150)) { await first.run() } }
    try await waitStarted(first)
    do { _ = try await runner.run(timeout:.seconds(1)) { 999 }; fatalError("normal active job admitted") } catch { checks += 1 }
    do { _ = try await t1.value; fatalError("stalled caller did not timeout") } catch { checks += 1 }
    check(first.continuation != nil,"underlying operation retained after timeout")
    let t2 = Task { @MainActor in try await runner.run(timeout:.milliseconds(150)) { await second.run() } }
    try await waitStarted(second)
    do { _ = try await t2.value; fatalError("second caller did not timeout") } catch { checks += 1 }
    do { _ = try await runner.run(timeout:.seconds(1)) { 999 }; fatalError("third hung call admitted") } catch { checks += 1 }
    first.open(1); try await Task.sleep(for:.milliseconds(40))
    check(try await runner.run(timeout:.seconds(1)) { 42 } == 42,"released lane usable while second remains hung")
    second.open(2); try await Task.sleep(for:.milliseconds(40))
    let cancelGate = Gate(); let tc = Task { @MainActor in try await runner.run(timeout:.seconds(10)) { await cancelGate.run() } }
    try await waitStarted(cancelGate); tc.cancel()
    do { _ = try await tc.value; fatalError("cancelled caller returned result") } catch { checks += 1 }
    check(cancelGate.continuation != nil,"cancel does not force free native resource")
    check(try await runner.run(timeout:.seconds(1)) { 7 } == 7,"new request independent of cancelled operation")
    cancelGate.open(9); try await Task.sleep(for:.milliseconds(40))
    check(try await runner.run(timeout:.seconds(1)) { 8 } == 8,"late result not returned to new call")
    print("PASS \(checks) assertions: real file journal recovery + bounded async provider fixture")
  }
}
