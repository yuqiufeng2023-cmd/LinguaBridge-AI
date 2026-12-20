import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

@main struct Build110Stage16I3Smoke {
  static func main() async throws {
    var checks = 0
    func check(_ condition: Bool, line: UInt = #line) { precondition(condition, line: line); checks += 1 }
    func rejects(_ work: () throws -> Void, line: UInt = #line) {
      do { try work(); preconditionFailure("expected rejection", line: line) } catch { checks += 1 }
    }
    // Exercise the same gate used by BackupView for import, decrypt and export.
    var gate = BackupOperationGate()
    check(!gate.busy)
    gate.invalidate()
    let first = gate.begin()!
    check(gate.busy && gate.accepts(first))
    check(gate.begin() == nil)
    let unrelated = UUID()
    check(!gate.accepts(unrelated) && !gate.finish(unrelated) && gate.busy)
    gate.invalidate()
    gate.invalidate()
    check(gate.busy && !gate.accepts(first) && gate.begin() == nil)
    check(gate.finish(first) && !gate.busy)
    check(!gate.finish(first) && !gate.accepts(first))
    let second = gate.begin()!
    check(second != first && gate.accepts(second))
    check(!gate.accepts(first) && !gate.finish(first) && gate.busy)
    check(gate.finish(second) && !gate.busy)
    for _ in 0..<3 {
      let id = gate.begin()!
      check(gate.accepts(id) && gate.finish(id) && !gate.busy)
    }
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let suite = "LinguaBridge.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let provider = Provider(name: "Example", base: "https://example.com/v1", model: "model", mode: .chat)
    let backup = ConfigurationBackup(providers: [provider], favorites: [:], phrases: [], preferences: .init(theme: "经典蓝", fontSize: 23, speechRate: 0.5, speechPitch: 1, autoTextDirection: true, flipRemote: true))
    let file = root.appendingPathComponent("backup.json")
    func readBackup(_ url: URL) throws -> ConfigurationBackup {
      try ConfigurationBackup.decode(OCRPhotoImport.read(url, limit: ConfigurationBackup.maximumBytes))
    }
    var ocr = RetainedOCROriginal(), region = RetainedOCROriginal()
    check(!ocr.record("  \n"))
    check(ocr.record("原文一") && ocr.text == "原文一")
    check(!ocr.record("") && ocr.text == "原文一")
    check(region.record("区域原文") && ocr.text == "原文一")
    check(ocr.record("原文二") && region.text == "区域原文")
    ocr.clear(); check(ocr.text.isEmpty && region.text == "区域原文")
    let terms = "ciao => 你好\nquestura => 警察局"
    let termsFile = root.appendingPathComponent("glossary.txt")
    func readTerms(_ url: URL, check: () throws -> Void = {}) throws -> String {
      try TranslationPreferences.importedGlossary(OCRPhotoImport.read(url, limit: 64 * 1024, check: check))
    }
    try Data(terms.utf8).write(to: termsFile)
    check(try readTerms(termsFile) == terms)
    var checksBeforeCancel = 0
    rejects {
      _ = try readTerms(termsFile) {
        checksBeforeCancel += 1
        if checksBeforeCancel == 2 { throw CancellationError() }
      }
    }
    check(checksBeforeCancel == 2)
    let termsLink = root.appendingPathComponent("glossary-link.txt")
    try fm.createSymbolicLink(at: termsLink, withDestinationURL: termsFile)
    rejects { _ = try readTerms(termsLink) }
    for bad in [Data(), Data([0xff]), Data("invalid line".utf8),
                Data(repeating: 0x20, count: 64 * 1024 + 1)] {
      try bad.write(to: termsFile)
      rejects { _ = try readTerms(termsFile) }
      check(try Data(contentsOf: termsFile) == bad)
    }

    var withGlossary = backup; withGlossary.glossary = terms
    check(try ConfigurationBackup.decode(withGlossary.encoded()).glossary == terms)
    check(try backup.glossaryForRestore(selected: true, expected: "a", current: "b") == nil)
    check(try withGlossary.glossaryForRestore(selected: false, expected: "a", current: "b") == nil)
    check(try withGlossary.glossaryForRestore(selected: true, expected: "a", current: "a") == terms)
    rejects { _ = try withGlossary.glossaryForRestore(selected: true, expected: "a", current: "b") }
    withGlossary.glossary = ""
    check(try ConfigurationBackup.decode(withGlossary.encoded()).glossary == "")
    check(try withGlossary.glossaryForRestore(selected: true, expected: "a", current: "a") == "")
    for bad in ["bad line", " ", String(repeating: "a", count: 4001),
      (0..<41).map { "k\($0) => v\($0)" }.joined(separator: "\n")] {
      withGlossary.glossary = bad
      rejects { _ = try withGlossary.encoded() }
    }
    let privateKey = "fixture-secret-residual-123456"
    withGlossary.glossary = "ciao => " + privateKey
    rejects { _ = try withGlossary.encoded(knownKeys: [privateKey]) }
    let plainWithSecret = try withGlossary.encoded()
    rejects { _ = try ConfigurationBackup.decode(plainWithSecret, knownKeys: [privateKey]) }
    withGlossary.glossary = "ciao => %66ixture-secret-residual-123456"
    rejects { _ = try withGlossary.encoded(knownKeys: [privateKey]) }
    withGlossary.glossary = "ciao => sk-12345678901234567890"
    rejects { _ = try withGlossary.encoded() }
    // C28: production scanner shared by the standalone glossary and backup.
    for secret in [privateKey, "%66ixture-secret-residual-123456",
                   "%oops %66ixture-secret-residual-123456",
                   "%FF %66ixture-secret-residual-123456",
                   "sk-12345678901234567890", "%73k-12345678901234567890",
                   "100% %73k-12345678901234567890"] {
      let raw = "ciao => " + secret
      let validated = try TranslationPreferences.importedGlossary(Data(raw.utf8))
      rejects { _ = try ConfigurationSecretScanner.checkGlossary(validated, knownKeys: [privateKey]) }
      withGlossary.glossary = raw
      rejects { _ = try withGlossary.encoded(knownKeys: [privateKey]) }
    }
    for normal in [terms, "sconto => 20% di sconto", "ciao => %E4%BD%A0%E5%A5%BD", "ciao => %FF %zz"] {
      let validated = try TranslationPreferences.importedGlossary(Data(normal.utf8))
      check(try ConfigurationSecretScanner.checkGlossary(validated, knownKeys: ["", privateKey]) == validated)
      withGlossary.glossary = normal
      check(try ConfigurationBackup.decode(withGlossary.encoded(knownKeys: [privateKey])).glossary == normal)
    }
    let bytes = try backup.encoded()
    check(try ConfigurationBackup.decode(bytes).glossary == nil)
    try bytes.write(to: file)
    check(try readBackup(file).providers == [provider])
    check(try Data(contentsOf: file) == bytes)
    let link = root.appendingPathComponent("link.json")
    try fm.createSymbolicLink(at: link, withDestinationURL: file)
    rejects { _ = try readBackup(link) }
    rejects { _ = try readBackup(root) }
    rejects { _ = try readBackup(root.appendingPathComponent("missing")) }
    let fifo = root.appendingPathComponent("fifo")
    let madeFIFO = fifo.withUnsafeFileSystemRepresentation { path in mkfifo(path!, 0o600) }
    check(madeFIFO == 0)
    rejects { _ = try readBackup(fifo) }
    for size in [0, 1, ConfigurationBackup.maximumBytes, ConfigurationBackup.maximumBytes + 1] {
      try Data(repeating: 0x20, count: size).write(to: file)
      rejects { _ = try readBackup(file) }
      check(try Data(contentsOf: file).count == size)
    }
    try bytes.write(to: file)
    check(try readBackup(file).providers == [provider])
    // Real JSON bridging, not just hand-constructed Swift values.
    func receipt(_ json: String) throws -> UsageReceipt {
      let object = try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
      return UsageReceipt.parse(provider: provider, json: object)
    }
    for invalid in ["true", "false", "null", "-1", "1.5", "1000000000001", "\"123\"", "{}", "[]"] {
      let r = try receipt("{\"usage\":{\"input_tokens\":\(invalid),\"output_tokens\":\(invalid)}}")
      check(r.input == nil && r.output == nil)
      check(r.estimate(inputRate: 1, outputRate: 1) == nil)
      let t = try receipt("{\"usageMetadata\":{\"promptTokenCount\":3,\"candidatesTokenCount\":4,\"thoughtsTokenCount\":\(invalid)}}")
      check(t.input == 3 && t.output == nil)
    }
    for valid in [0, 1, 123, 1_000_000_000_000] {
      let r = try receipt("{\"usage\":{\"input_tokens\":\(valid),\"output_tokens\":\(valid)}}")
      check(r.input == valid && r.output == valid)
      check(r.estimate(inputRate: 1, outputRate: 1) != nil)
    }
    check(try receipt("{\"usage\":{\"input_tokens\":true,\"prompt_tokens\":123,\"output_tokens\":false,\"completion_tokens\":456}}").input == nil)
    check(try receipt("{\"usage\":{\"input_tokens\":true,\"prompt_tokens\":123,\"output_tokens\":false,\"completion_tokens\":456}}").output == nil)
    check(try receipt("{\"usage\":{\"prompt_tokens\":3,\"completion_tokens\":4}}").output == 4)
    check(try receipt("{\"usageMetadata\":{\"promptTokenCount\":3,\"candidatesTokenCount\":4}}").output == 4)
    check(try receipt("{\"usageMetadata\":{\"promptTokenCount\":3,\"candidatesTokenCount\":4,\"thoughtsTokenCount\":5}}").output == 9)
    check(try receipt("{\"usageMetadata\":{\"candidatesTokenCount\":1000000000000,\"thoughtsTokenCount\":1}}").output == nil)
    let bad = UsageReceipt(providerID: provider.id, provider: provider.name, model: provider.model, input: -1, output: 1)
    check(bad.estimate(inputRate: 1, outputRate: 1) == nil)
    let storage = LocalJSONStorage(directory: root, defaults: defaults)
    let key = "translationUsageV04"
    let ledgerURL = storage.url(key)
    let handle = try FileHandle(forWritingTo: file)
    try handle.truncate(atOffset: UInt64(UsageLedger.maximumBytes + 1)); try handle.close()
    try fm.moveItem(at: file, to: ledgerURL)
    let ledger = UsageLedger(storage: storage)
    let initial = await ledger.snapshot()
    check(initial.hasError && initial.items.isEmpty)
    let good = try receipt("{\"usage\":{\"input_tokens\":3,\"output_tokens\":4}}")
    await ledger.record(good)
    check((await ledger.snapshot()).hasError)
    check(try fm.attributesOfItem(atPath: ledgerURL.path)[.size] as? Int == UsageLedger.maximumBytes + 1)
    check(await ledger.clear())
    let cleared = await ledger.snapshot(); check(!cleared.hasError && cleared.items.isEmpty)
    await ledger.record(good); let saved = await ledger.snapshot(); check(saved.items.count == 1 && !saved.hasError)
    let huge = UsageReceipt(providerID: provider.id, provider: provider.name, model: provider.model, input: Int.max, output: 1)
    check(!bad.hasValidCounts && !huge.hasValidCounts && good.hasValidCounts)
    check(huge.estimate(inputRate: 1, outputRate: 1) == nil)
    await ledger.record(huge)
    let rejected = await ledger.snapshot(); check(rejected.items.count == 1 && rejected.hasError)
    let invalidDisk = try JSONEncoder().encode([huge, huge])
    try invalidDisk.write(to: ledgerURL, options: .atomic)
    let invalidLedger = UsageLedger(storage: storage)
    let invalidSnapshot = await invalidLedger.snapshot(); check(invalidSnapshot.items.isEmpty && invalidSnapshot.hasError)
    await invalidLedger.record(good)
    check(try Data(contentsOf: ledgerURL) == invalidDisk)
    print("PASS \(checks) independent backup import and usage metadata/ledger assertions")
  }
}
