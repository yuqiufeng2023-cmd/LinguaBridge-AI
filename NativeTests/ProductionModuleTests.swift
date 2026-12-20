import XCTest
import Foundation
import UIKit
import Security
@testable import LinguaBridge

// Hosted iOS tests: exercise the compiled app module, not extracted or mocked Swift.
// These tests use no user data, network, microphone, or live provider credentials.
final class ProductionModuleTests: XCTestCase {
  // Actual hosted app must connect a UIWindowScene; a plist-only check is
  // insufficient for SwiftUI's scene-based lifecycle on iOS 27.
  @MainActor func testHostConnectsWindowScene() async throws {
    for _ in 0..<50 {
      if UIApplication.shared.connectedScenes.contains(where: { $0 is UIWindowScene }) { return }
      try await Task.sleep(nanoseconds: 100_000_000)
    }
    XCTFail("Hosted app did not connect a UIWindowScene")
  }

  // Verify the actual hosted process can access Security.framework with its
  // simulator signing entitlements. A random, separate service never touches
  // production keys. Missing entitlement is a hard failure, never a skip.
  private func requireKeychainAccess() throws {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "LinguaBridge.NativeTest.Preflight",
      kSecAttrAccount as String: UUID().uuidString,
    ]
    let data = Data("fixture-only".utf8)
    var item = query
    item[kSecValueData as String] = data
    item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    func check(_ status: OSStatus, _ operation: String) throws {
      guard status == errSecSuccess else {
        throw NSError(domain: "LinguaBridge.NativeTest.Keychain." + operation, code: Int(status))
      }
    }
    try check(SecItemAdd(item as CFDictionary, nil), "add")
    var deleted = false
    defer { if !deleted { XCTAssertEqual(SecItemDelete(query as CFDictionary), errSecSuccess, "Keychain preflight cleanup") } }
    var read = query
    read[kSecReturnData as String] = true
    read[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    try check(SecItemCopyMatching(read as CFDictionary, &result), "read")
    XCTAssertEqual(result as? Data, data)
    try check(SecItemDelete(query as CFDictionary), "delete")
    deleted = true
  }

  // Test-only isolated account; never reads or alters a user's provider ID.
  func testCredentialTransactionMarkerInKeychain() throws {
    try requireKeychainAccess()
    let p = Provider(name: "Fixture", base: "https://example.com/v1", model: "fixture", mode: .responses)
    let marker = UUID()
    defer { XCTAssertNoThrow(try KeyStore.set("", p)) }
    XCTAssertTrue(try KeyStore.transactionApplied(providerID: p.id, transactionID: marker, clears: true))
    try KeyStore.set("fixture-only-key-16i4fix3", p, transactionID: marker)
    XCTAssertTrue(try KeyStore.transactionApplied(providerID: p.id, transactionID: marker, clears: false))
    XCTAssertFalse(try KeyStore.transactionApplied(providerID: p.id, transactionID: UUID(), clears: false))
    XCTAssertFalse(try KeyStore.transactionApplied(providerID: p.id, transactionID: marker, clears: true))
    try KeyStore.set("", p, transactionID: UUID())
    XCTAssertTrue(try KeyStore.transactionApplied(providerID: p.id, transactionID: marker, clears: true))
    XCTAssertFalse(try KeyStore.transactionApplied(providerID: p.id, transactionID: marker, clears: false))
  }

  // A malformed fixture must be treated as an unknown vault outcome, not a
  // confirmed failed update. The account is random and cleaned up separately.
  func testMalformedCredentialTransactionFailsClosed() throws {
    try requireKeychainAccess()
    let id = UUID()
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "LinguaBridge.API",
      kSecAttrAccount as String: id.uuidString,
    ]
    var item = query
    item[kSecValueData as String] = Data("not a credential".utf8)
    item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    let status = SecItemAdd(item as CFDictionary, nil)
    guard status == errSecSuccess else { return XCTFail("Unable to create isolated malformed fixture: \(status)") }
    defer { XCTAssertEqual(SecItemDelete(query as CFDictionary), errSecSuccess) }
    XCTAssertThrowsError(try KeyStore.transactionApplied(providerID: id, transactionID: UUID(), clears: false))
    XCTAssertFalse(try KeyStore.transactionApplied(providerID: id, transactionID: UUID(), clears: true))
  }

  func testQueuePreservesUnfinishedDirection() {
    var queue = SegmentQueue(maxCount: 2)
    let first = SegmentQueue.Segment(text: "你好", up: true)
    let next = SegmentQueue.Segment(text: "Buongiorno", up: false)
    XCTAssertTrue(queue.enqueue(first))
    XCTAssertTrue(queue.enqueue(next))
    XCTAssertEqual(queue.beginNext(), first)
    XCTAssertNil(queue.beginNext())
    XCTAssertEqual(queue.unfinished, [first, next])
    queue.completeCurrent()
    XCTAssertEqual(queue.beginNext(), next)
    queue.removeAll()
    XCTAssertTrue(queue.unfinished.isEmpty)
  }

  func testHeartbeatRejectsLateAndDuplicatePong() throws {
    var heartbeat = LiveHeartbeatPolicy(now: 0)
    XCTAssertEqual(heartbeat.tick(now: 14), .wait)
    guard case .ping(let token) = heartbeat.tick(now: 15) else { return XCTFail("Expected ping") }
    XCTAssertFalse(heartbeat.acceptPong(UUID(), now: 16))
    XCTAssertTrue(heartbeat.acceptPong(token, now: 17))
    XCTAssertFalse(heartbeat.acceptPong(token, now: 18))
    guard case .ping(let next) = heartbeat.tick(now: 30) else { return XCTFail("Expected next ping") }
    XCTAssertEqual(heartbeat.tick(now: 38), .timeout)
    XCTAssertFalse(heartbeat.acceptPong(next, now: 38))
  }

  func testStreamRejectsSplitFixtureCredential() throws {
    var stream = TranslationStreamAccumulator(mode: .chat, key: "fixture-only-secret")
    func delta(_ text: String) throws -> String {
      let data = try JSONSerialization.data(withJSONObject: ["choices": [["index": 0, "delta": ["content": text]]]])
      return String(decoding: data, as: UTF8.self)
    }
    try stream.accept(delta("fixture-only-"))
    XCTAssertThrowsError(try stream.accept(delta("secret")))
    XCTAssertFalse(stream.text.contains("fixture-only-secret"))
    XCTAssertFalse(stream.finished)
  }

  func testOfflineSpeechPolicyCannotDowngrade() {
    for preference in [false, true] {
      XCTAssertTrue(InterpreterOfflinePolicy.requiresOnDevice(appleOffline: true, setting: preference))
      XCTAssertEqual(InterpreterOfflinePolicy.requiresOnDevice(appleOffline: false, setting: preference), preference)
    }
    XCTAssertFalse(InterpreterOfflinePolicy.permits(capturedOffline: true, currentOffline: false, active: true))
    XCTAssertFalse(InterpreterOfflinePolicy.permits(capturedOffline: true, currentOffline: true, active: false))
  }

  func testProtectedJSONRejectedSavePreservesExistingValue() throws {
    let id = "LinguaBridge.NativeTest." + UUID().uuidString
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
    let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
    defer { defaults.removePersistentDomain(forName: id); try? FileManager.default.removeItem(at: directory) }
    let storage = LocalJSONStorage(directory: directory, defaults: defaults)
    try storage.save(["original"], key: "fixture", maximumBytes: 128)
    XCTAssertThrowsError(try storage.save([String(repeating: "x", count: 256)], key: "fixture", maximumBytes: 128))
    XCTAssertEqual(try storage.existing([String].self, key: "fixture", maximumBytes: 128), ["original"])
    XCTAssertThrowsError(try storage.existing([String].self, key: "fixture", maximumBytes: 1))
  }
  func testEncryptedBackupAuthenticatesPasswordAndPayload() throws {
    XCTAssertTrue(BackupEncryption.available, "Native backup crypto must be available")
    let plaintext = Data("fixture configuration only".utf8)
    let password = "fixture-password-long-123"
    let first = try BackupEncryption.seal(plaintext, password: password)
    let second = try BackupEncryption.seal(plaintext, password: password)
    XCTAssertNotEqual(first, second)
    XCTAssertTrue(try BackupEncryption.isEncrypted(first))
    XCTAssertEqual(try BackupEncryption.open(first, password: password), plaintext)
    XCTAssertThrowsError(try BackupEncryption.open(first, password: "wrong-password-long-123"))
    let envelope = try JSONDecoder().decode(BackupEncryption.Envelope.self, from: first)
    var changed = envelope.sealed
    changed[changed.startIndex] ^= 1
    let tampered = BackupEncryption.Envelope(format: envelope.format, salt: envelope.salt, sealed: changed)
    XCTAssertThrowsError(try BackupEncryption.open(JSONEncoder().encode(tampered), password: password))
  }

  func testCredentialDurabilityBarrierOnNativeFilesystem() throws {
    let id = "LinguaBridge.NativeBarrier." + UUID().uuidString
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
    let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
    defer { defaults.removePersistentDomain(forName: id); try? FileManager.default.removeItem(at: directory) }
    let storage = LocalJSONStorage(directory: directory, defaults: defaults)
    try storage.save(["fixture"], key: "journal")
    try storage.synchronizeFiles(["journal"])
    XCTAssertThrowsError(try storage.synchronizeFiles(["missing"]))
    XCTAssertEqual(try storage.existing([String].self, key: "journal"), ["fixture"])
    try storage.removeFile(key: "journal")
    try storage.synchronizeFiles([])
  }

  func testOrphanInventoryProtectsExistingCredentials() throws {
    try requireKeychainAccess()
    // Capture and protect every pre-existing account. Only these two random
    // test-owned accounts may be removed; a changed inventory aborts cleanup.
    let existing = try KeyStore.orphanIDs(protecting: [])
    let kept = Provider(name: "Fixture kept", base: "https://example.com/v1", model: "fixture", mode: .responses)
    let removed = Provider(name: "Fixture orphan", base: "https://example.com/v1", model: "fixture", mode: .responses)
    defer { XCTAssertNoThrow(try KeyStore.set("", kept)); XCTAssertNoThrow(try KeyStore.set("", removed)) }
    try KeyStore.set("fixture-kept-only-123", kept)
    try KeyStore.set("fixture-orphan-only-456", removed)
    let protected = existing.union([kept.id])
    let candidates = try KeyStore.orphanIDs(protecting: protected)
    XCTAssertEqual(candidates, Set([removed.id]))
    XCTAssertThrowsError(try KeyStore.deleteOrphans([kept.id], protecting: protected))
    XCTAssertTrue(KeyStore.matches("fixture-kept-only-123", provider: kept))
    XCTAssertEqual(try KeyStore.deleteOrphans([removed.id], protecting: protected), 1)
    XCTAssertTrue(KeyStore.matches("fixture-kept-only-123", provider: kept))
    XCTAssertEqual(KeyStore.availableKey(removed), "")
  }

  // Phase 1 history kinds: legacy records without kind/cues must keep
  // decoding, with kind inferred conservatively from the model string.
  func testHistoryKindInferenceAndLegacyDecode() throws {
    XCTAssertEqual(HistoryKind.inferred(fromModel: "区域翻译 · Apple"), .region)
    XCTAssertEqual(HistoryKind.inferred(fromModel: "实时视频声音翻译"), .video)
    XCTAssertEqual(HistoryKind.inferred(fromModel: "gpt-realtime-translate"), .live)
    XCTAssertEqual(HistoryKind.inferred(fromModel: "fixture-model"), .text)
    let legacy: [String: Any] = [
      "id": UUID().uuidString, "date": 0, "original": "ciao", "translated": "你好",
      "from": "意大利语", "to": "简体中文", "model": "实时同传 fixture",
    ]
    let data = try JSONSerialization.data(withJSONObject: [legacy])
    let decoded = try JSONDecoder().decode([Entry].self, from: data)
    XCTAssertEqual(decoded.count, 1)
    XCTAssertEqual(decoded[0].kind, .live)
    XCTAssertNil(decoded[0].cues)
    let withCues = Entry(date: Date(timeIntervalSince1970: 300), original: "a", translated: "甲", from: "英语", to: "简体中文",
      model: "fixture", kind: .audio,
      cues: [HistoryCue(startMS: 0, endMS: 1200, original: "a", translated: "甲")])
    let roundTripped = try JSONDecoder().decode([Entry].self, from: JSONEncoder().encode([withCues]))
    XCTAssertEqual(roundTripped, [withCues])
  }

  // Phase 1 history maintenance: clearing ordinary records keeps favorites,
  // and display deduplication prefers the newest starred copy.
  func testHistoryClearScopesAndDisplayDedup() throws {
    let old = Entry(date: Date(timeIntervalSince1970: 100), original: "grazie", translated: "谢谢",
      from: "意大利语", to: "简体中文", model: "fixture", kind: .text)
    var starredOld = old; starredOld.starred = true
    let newer = Entry(date: Date(timeIntervalSince1970: 200), original: "grazie", translated: "谢谢",
      from: "意大利语", to: "简体中文", model: "fixture", kind: .text)
    let entries = [newer, starredOld]
    XCTAssertEqual(HistoryTools.cleared(entries, scope: .all), [])
    XCTAssertEqual(HistoryTools.cleared(entries, scope: .ordinaryOnly), [starredOld])
    XCTAssertEqual(HistoryTools.deduplicatedForDisplay(entries), [starredOld])
    XCTAssertEqual(HistoryTools.filtered(entries, query: "", starred: false, kinds: [.audio]), [])
    XCTAssertEqual(HistoryTools.filtered(entries, query: "", starred: false, kinds: [.text]).count, 2)
  }

}
