import Foundation

// Source category of a history record. Raw values are persisted; never rename.
enum HistoryKind: String, Codable, Equatable, Sendable, CaseIterable {
  case text, interpreter, live, photo, screenshot, audio, video, region
  var label: String {
    switch self {
    case .text: return "文字"
    case .interpreter: return "同声传译"
    case .live: return "实时对话"
    case .photo: return "拍照"
    case .screenshot: return "截图"
    case .audio: return "音频"
    case .video: return "视频"
    case .region: return "区域"
    }
  }
  // Conservative legacy inference from the persisted model string only.
  // Specific media/screen markers win over the generic live marker so that
  // e.g. "实时视频声音翻译" stays video. The realtime/live markers win
  // over the interpreter marker: the live conversation mode is titled
  // "实时同传" and its models are realtime ids (e.g.
  // "gpt-realtime-translate"), while the dual-screen interpreter mode is
  // "同声传译"; a bare "同传" without a realtime marker stays
  // interpreter. Unmatched records remain text.
  static func inferred(fromModel model: String) -> HistoryKind {
    let value = model.lowercased()
    if value.contains("区域") || value.contains("屏幕") || value.contains("region") { return .region }
    if value.contains("截图") || value.contains("screenshot") { return .screenshot }
    if value.contains("拍照") || value.contains("扫描") || value.contains("photo") { return .photo }
    if value.contains("音视频") || value.contains("音频") || value.contains("audio") { return .audio }
    if value.contains("视频") || value.contains("video") { return .video }
    if value.contains("realtime") || value.contains("实时") || value.contains("live") { return .live }
    if value.contains("同传") || value.contains("同声传译") || value.contains("interpreter") { return .interpreter }
    return .text
  }
}
// Lightweight persisted subtitle cue (millisecond timeline, matching MediaSubtitleCue).
struct HistoryCue: Codable, Equatable, Sendable {
  var startMS: Int
  var endMS: Int
  var original: String
  var translated: String
}
struct Entry: Codable, Identifiable, Equatable, Sendable {
  var id = UUID()
  var date = Date()
  let original: String
  let translated: String
  let from: String
  let to: String
  let model: String
  var starred: Bool? = nil
  var kind: HistoryKind
  var cues: [HistoryCue]? = nil
  // Media part-group identity (R2-07): parts of one long media job share
  // mediaGroupID (the job's base id) and carry their part index, so a
  // re-save can replace the whole group atomically. Nil on non-media and
  // legacy records; legacy parts are recognized by their derived ids.
  var mediaGroupID: UUID? = nil
  var mediaPartIndex: Int? = nil
  init(
    id: UUID = UUID(), date: Date = Date(), original: String, translated: String,
    from: String, to: String, model: String, starred: Bool? = nil,
    kind: HistoryKind? = nil, cues: [HistoryCue]? = nil,
    mediaGroupID: UUID? = nil, mediaPartIndex: Int? = nil
  ) {
    self.id = id
    self.date = date
    self.original = original
    self.translated = translated
    self.from = from
    self.to = to
    self.model = model
    self.starred = starred
    let resolvedKind = kind ?? HistoryKind.inferred(fromModel: model)
    self.kind = resolvedKind
    self.cues = cues
    // Media part-group metadata is meaningful only for audio/video
    // entries whose id is deterministically derived from
    // (groupID, partIndex) (R3 §6, R4 P2-1): anything else is
    // downgraded to a single entry here so forged or imported
    // metadata can never join whole-group operations.
    let sanitized = HistoryTools.sanitizedMediaMetadata(
      id: id, kind: resolvedKind, groupID: mediaGroupID, partIndex: mediaPartIndex)
    self.mediaGroupID = sanitized.groupID
    self.mediaPartIndex = sanitized.partIndex
  }
  private enum CodingKeys: String, CodingKey {
    case id, date, original, translated, from, to, model, starred, kind, cues, mediaGroupID, mediaPartIndex
  }
  // Legacy files have no kind/cues: infer kind from model, cues stay nil.
  // An unknown future kind raw value also degrades to inference, never throws.
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let model = try c.decode(String.self, forKey: .model)
    let rawKind = try c.decodeIfPresent(String.self, forKey: .kind)
    // Media metadata is decoded leniently (R3 §6): a groupID that is
    // not a well-formed UUID string, or a partIndex of the wrong
    // type, downgrades the entry to a single entry instead of
    // failing the whole batch. The memberwise init then applies the
    // kind/range sanitization.
    let rawGroupID = (try? c.decodeIfPresent(String.self, forKey: .mediaGroupID)) ?? nil
    let rawPartIndex = (try? c.decodeIfPresent(Int.self, forKey: .mediaPartIndex)) ?? nil
    self.init(
      id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
      date: try c.decodeIfPresent(Date.self, forKey: .date) ?? Date(timeIntervalSinceReferenceDate: 0),
      original: try c.decode(String.self, forKey: .original),
      translated: try c.decode(String.self, forKey: .translated),
      from: try c.decode(String.self, forKey: .from),
      to: try c.decode(String.self, forKey: .to),
      model: model,
      starred: try c.decodeIfPresent(Bool.self, forKey: .starred),
      kind: rawKind.flatMap { HistoryKind(rawValue: $0) } ?? HistoryKind.inferred(fromModel: model),
      cues: try c.decodeIfPresent([HistoryCue].self, forKey: .cues),
      mediaGroupID: rawGroupID.flatMap { UUID(uuidString: $0) },
      mediaPartIndex: rawPartIndex)
  }
}
struct HistoryValidationError: LocalizedError {
  let message: String
  var errorDescription: String? { message }
}
struct HistoryConflictError: LocalizedError {
  var errorDescription: String? { "历史文件已变化或无法读取，请重新读取后再操作。" }
}

// Durable live-pending state document (schema v2). See the pending
// outbox section inside HistoryTools and LivePendingCoordinator.
struct LivePendingEnvelope: Codable, Equatable, Sendable {
  var schemaVersion = 2
  var epoch: UInt64 = 0
  var nextSeq: UInt64 = 1
  var replayCursor: UInt64 = 0
  var attempts = 0
  var nextRetryAt: TimeInterval? = nil
  var entries: [Entry] = []
  var quarantine: [Entry] = []
  var tombstones: [UUID] = []
  var sequences: [String: UInt64] = [:]
  var attemptsByID: [String: Int] = [:]
  var checksum = ""
}
// SHA-256 (FIPS 180-4) written for the pending-envelope checksum so
// the digest is identical on Apple platforms and portable Linux
// runners, where CryptoKit is unavailable. NOTE: this module-local
// type shadows CryptoKit.SHA256 module-wide; CryptoKit call sites
// must write CryptoKit.SHA256 explicitly.
enum SHA256 {
  static func hexDigest(_ data: Data) -> String {
    digest(data).map { String(format: "%02x", $0) }.joined()
  }
  static func digest(_ data: Data) -> [UInt8] {
    let k: [UInt32] = [
      0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
      0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
      0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
      0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
      0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
      0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
      0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
      0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2]
    var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
    var message = [UInt8](data)
    let bitLength = UInt64(message.count) * 8
    message.append(0x80)
    while message.count % 64 != 56 { message.append(0) }
    for i in (0..<8).reversed() { message.append(UInt8((bitLength >> UInt64(i * 8)) & 0xFF)) }
    func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }
    for chunkStart in stride(from: 0, to: message.count, by: 64) {
      var w = [UInt32](repeating: 0, count: 64)
      for i in 0..<16 {
        let j = chunkStart + i * 4
        w[i] = UInt32(message[j]) << 24 | UInt32(message[j + 1]) << 16 | UInt32(message[j + 2]) << 8 | UInt32(message[j + 3])
      }
      for i in 16..<64 {
        let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
        let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
        w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
      }
      var (a, b, c, d, e, f, g, hh) = (h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7])
      for i in 0..<64 {
        let s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
        let ch = (e & f) ^ (~e & g)
        let t1 = hh &+ s1 &+ ch &+ k[i] &+ w[i]
        let s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
        let maj = (a & b) ^ (a & c) ^ (b & c)
        let t2 = s0 &+ maj
        hh = g; g = f; f = e; e = d &+ t1; d = c; c = b; b = a; a = t1 &+ t2
      }
      h = [h[0] &+ a, h[1] &+ b, h[2] &+ c, h[3] &+ d, h[4] &+ e, h[5] &+ f, h[6] &+ g, h[7] &+ hh]
    }
    return h.flatMap { [UInt8(($0 >> 24) & 0xFF), UInt8(($0 >> 16) & 0xFF), UInt8(($0 >> 8) & 0xFF), UInt8($0 & 0xFF)] }
  }
}
enum HistoryTools {
  static let maximumBytes = 16 * 1024 * 1024
  static let maximumStarred = 500
  static let maximumNewCount = 1000
  static let maximumLegacyCount = 5000
  static let maximumCuesPerEntry = 4000
  static let maximumCueTextBytes = 2_000_000
  static let maximumCueEndMS = 604_800_000 // 7 days; sanity bound only, cues may overlap (live replays).
  static func validCues(_ cues: [HistoryCue]?) -> Bool {
    guard let cues else { return true }
    guard cues.count <= maximumCuesPerEntry else { return false }
    var bytes = 0
    for cue in cues {
      guard cue.startMS >= 0, cue.endMS > cue.startMS, cue.endMS <= maximumCueEndMS else { return false }
      bytes += cue.original.utf8.count + cue.translated.utf8.count
      guard bytes <= maximumCueTextBytes else { return false }
    }
    return true
  }
  // Media part-group identity bounds (R3 §6, R4 P2-1): metadata is
  // valid only on audio/video entries, with a UUID-form groupID
  // (enforced by the UUID type and lenient decoding), a partIndex in
  // 0..<maximumMediaPartIndex, an id deterministically derived from
  // (groupID, partIndex) exactly as MediaHistoryAccumulator.partID
  // generates it (legacyPartIndex(id, base: groupID) == partIndex),
  // a unique partIndex within its group, and one kind per group (a
  // media job's isVideo is fixed, so a group is uniformly audio or
  // uniformly video). Compatibility rule for old or imported data:
  // an entry whose metadata has no such derivation — including any
  // pre-derivation non-derived id — downgrades to a single entry: it
  // is retained, but never counted as a group member and never
  // removed by whole-group replace/delete. Entries without metadata
  // whose ids are derived keep the legacy grouping behavior.
  static let maximumMediaPartIndex = 10_000
  static func sanitizedMediaMetadata(
    id: UUID, kind: HistoryKind, groupID: UUID?, partIndex: Int?
  ) -> (groupID: UUID?, partIndex: Int?) {
    guard kind == .audio || kind == .video, let groupID, let partIndex,
      (0..<maximumMediaPartIndex).contains(partIndex),
      legacyPartIndex(id, base: groupID) == partIndex
    else { return (nil, nil) }
    return (groupID, partIndex)
  }
  static func hasValidMediaMetadata(_ entry: Entry) -> Bool {
    let sanitized = sanitizedMediaMetadata(
      id: entry.id, kind: entry.kind, groupID: entry.mediaGroupID, partIndex: entry.mediaPartIndex)
    return sanitized.groupID != nil && sanitized.groupID == entry.mediaGroupID
      && sanitized.partIndex == entry.mediaPartIndex
  }
  // Collection-level sanitization: per-entry kind/range/derivation
  // rules, then group kind uniformity (the lowest-index derived
  // member anchors the group's kind — part 0 when present; members
  // of the other kind downgrade to single entries), then group
  // partIndex uniqueness (first occurrence in array order keeps the
  // index; later duplicates downgrade to single entries).
  static func sanitizingMediaMetadata(_ entries: [Entry]) -> [Entry] {
    let perEntry = entries.map { entry -> Entry in
      var next = entry
      let sanitized = sanitizedMediaMetadata(
        id: entry.id, kind: entry.kind, groupID: entry.mediaGroupID, partIndex: entry.mediaPartIndex)
      next.mediaGroupID = sanitized.groupID
      next.mediaPartIndex = sanitized.partIndex
      return next
    }
    var groupKind: [UUID: HistoryKind] = [:]
    var anchorIndex: [UUID: Int] = [:]
    for entry in perEntry {
      guard let groupID = entry.mediaGroupID, let partIndex = entry.mediaPartIndex else { continue }
      if anchorIndex[groupID] == nil || partIndex < anchorIndex[groupID]! {
        anchorIndex[groupID] = partIndex
        groupKind[groupID] = entry.kind
      }
    }
    var seenGroupIndexes = Set<String>()
    return perEntry.map { entry in
      var next = entry
      guard let groupID = entry.mediaGroupID, let partIndex = entry.mediaPartIndex else { return next }
      if groupKind[groupID] != entry.kind {
        next.mediaGroupID = nil
        next.mediaPartIndex = nil
        return next
      }
      let key = "\(groupID.uuidString)|\(partIndex)"
      if !seenGroupIndexes.insert(key).inserted {
        next.mediaGroupID = nil
        next.mediaPartIndex = nil
      }
      return next
    }
  }
  // Do not silently drop starred records, including legacy records over the new limit.
  static func validate(_ entries: [Entry]) throws {
    var seenGroupIndexes = Set<String>()
    var groupKind: [UUID: HistoryKind] = [:]
    for entry in entries {
      if let groupID = entry.mediaGroupID, let partIndex = entry.mediaPartIndex {
        // Backstop for the sanitizer's identity rules (R4 P2-1): a
        // mutated entry must not smuggle non-derived metadata or a
        // kind-mixed group past validation.
        guard legacyPartIndex(entry.id, base: groupID) == partIndex,
          groupKind[groupID] == nil || groupKind[groupID] == entry.kind,
          seenGroupIndexes.insert("\(groupID.uuidString)|\(partIndex)").inserted
        else {
          throw HistoryValidationError(message: "历史记录数量、标识或字段超过安全限制。")
        }
        groupKind[groupID] = entry.kind
      }
    }
    guard entries.count <= maximumLegacyCount, Set(entries.map(\.id)).count == entries.count,
      entries.allSatisfy({ $0.date.timeIntervalSinceReferenceDate.isFinite &&
        $0.original.utf8.count <= 2 * 1024 * 1024 && $0.translated.utf8.count <= 2 * 1024 * 1024 &&
        [$0.from, $0.to, $0.model].allSatisfy { $0.utf8.count <= 4096 } && validCues($0.cues) &&
        ($0.mediaGroupID == nil) == ($0.mediaPartIndex == nil) &&
        ($0.mediaGroupID == nil || $0.kind == .audio || $0.kind == .video) &&
        ($0.mediaPartIndex.map { (0..<maximumMediaPartIndex).contains($0) } ?? true) })
    else { throw HistoryValidationError(message: "历史记录数量、标识或字段超过安全限制。") }
  }
  // JSONEncoder encodes a whole value before returning Data. Bound history
  // growth before encoding the whole array; encode one validated entry at a
  // time and check the exact escaped size, including delimiters. Never truncate.
  static func encodeBounded(_ entries: [Entry], maximumBytes: Int = Self.maximumBytes) throws -> Data {
    try validate(entries)
    let error = HistoryValidationError(message: "历史文件超过大小限制，请先导出或清理；未删除已有记录。")
    guard (2...Self.maximumBytes).contains(maximumBytes) else { throw error }
    // Raw UTF-8 length is a lower bound for Foundation's JSON string encoding.
    // Reject clearly oversized batches without allocating their encoded forms.
    var remaining = maximumBytes - 2
    for entry in entries {
      for field in [entry.original, entry.translated, entry.from, entry.to, entry.model, entry.kind.rawValue] {
        let count = field.utf8.count
        guard count <= remaining else { throw error }
        remaining -= count
      }
      for cue in entry.cues ?? [] {
        for field in [cue.original, cue.translated] {
          let count = field.utf8.count
          guard count <= remaining else { throw error }
          remaining -= count
        }
      }
    }
    let encoder = JSONEncoder()
    var result = Data([0x5B]) // [
    for (index, entry) in entries.enumerated() {
      let encoded = try encoder.encode(entry)
      let delimiter = index == 0 ? 0 : 1
      guard encoded.count <= maximumBytes - result.count - delimiter - 1 else { throw error }
      if delimiter != 0 { result.append(0x2C) }
      result.append(encoded)
    }
    result.append(0x5D) // ]
    return result
  }
  static func validateChange(_ next: [Entry], previous: [Entry]) throws {
    try validate(next)
    let oldStars = previous.filter { $0.starred == true }.count
    let newStars = next.filter { $0.starred == true }.count
    guard newStars <= max(maximumStarred, oldStars), next.count <= max(maximumNewCount, previous.count) else {
      throw HistoryValidationError(message: "历史或收藏已达容量上限，请先导出或清理；未删除已有收藏。")
    }
  }
  static func load(existing: () throws -> [Entry]?, legacy: () -> Data?, save: ([Entry]) throws -> Void) throws -> [Entry] {
    if let entries = try existing() {
      let sanitized = sanitizingMediaMetadata(entries)
      try validate(sanitized); return sanitized
    }
    guard let old = legacy() else { return [] }
    guard old.count <= maximumBytes else { throw HistoryValidationError(message: "旧历史文件超过大小限制") }
    let entries = sanitizingMediaMetadata(try JSONDecoder().decode([Entry].self, from: old))
    try validate(entries)
    try save(entries)
    return entries
  }

  // Durable pending outbox for live-interpretation history entries
  // whose confirmed save has not landed yet (R2-01). LivePendingCoordinator
  // (below) is the single owner of this state document
  // {schemaVersion, epoch, nextSeq, replayCursor, attempts,
  // nextRetryAt, entries, quarantine, tombstones}: mutations build a
  // copy and atomically replace the file, enqueue is acknowledged only
  // after that write succeeds, replay commits bounded same-epoch
  // batches and confirms only committed IDs, and an unreadable file
  // is never overwritten (a checksum-sealed .bak mirror is the only
  // recovery source). Formal history remains its own CAS-guarded
  // document; cross-document atomicity is at-least-once commit plus
  // ID-idempotent replay, so a lost confirm replays harmlessly.
  static let livePendingKey = "liveHistoryPending"
  static let livePendingBackupKey = "liveHistoryPending.bak"
  static let livePendingMaximumEntries = 2_000
  // R3-04: one capacity vocabulary for startup sanitization and
  // runtime moves alike. entries and quarantine each cap at 2_000
  // and share the total + byte budgets below; a move between the
  // two sets never changes the total, so it is gated on counts
  // only and verified by the exact envelope encoding on save.
  static let livePendingMaximumQuarantineEntries = 2_000
  static let livePendingMaximumTotalEntries = livePendingMaximumEntries + livePendingMaximumQuarantineEntries
  static let livePendingByteBudget = maximumBytes - 512 * 1024
  static let livePendingMaximumVolatileEntries = 500
  static let livePendingMaximumTombstones = 4_000
  // Bound on stamped-but-unaccepted submissions the coordinator
  // tracks for fence re-stamping (R3-01); beyond it the epoch gate
  // still fails closed, only retention re-stamping is unavailable.
  static let livePendingMaximumIssuedSubmissions = 4_096
  static let livePendingReplayBatchMaximum = 50
  static let livePendingQuarantineAttempts = 3
  // Merge by ID (newer copy wins), oldest first. Never truncates:
  // capacity is enforced by the coordinator with explicit backpressure.
  static func mergingLivePending(existing: [Entry], new: [Entry]) -> [Entry] {
    var byID: [UUID: Entry] = [:]
    for entry in existing { byID[entry.id] = entry }
    for entry in new { byID[entry.id] = entry }
    return byID.values.sorted { $0.date < $1.date }
  }
  static func removingLivePending(_ entries: [Entry], confirmedIDs: Set<UUID>) -> [Entry] {
    entries.filter { !confirmedIDs.contains($0.id) }
  }
  static func loadLivePending(in storage: LocalJSONStorage) throws -> [Entry] {
    try loadLivePendingEnvelope(in: storage).envelope.entries
  }
  // Compatibility writer: replaces the entry list while preserving
  // epoch/tombstones/quarantine. A corrupt file throws before any
  // write, so it can never be silently overwritten.
  static func saveLivePending(_ entries: [Entry], in storage: LocalJSONStorage) throws {
    try storage.withTransaction {
      var envelope = try loadLivePendingEnvelope(in: storage).envelope
      let tombstoned = Set(envelope.tombstones)
      envelope.entries = entries.filter { !tombstoned.contains($0.id) }
      guard envelope.entries.count <= livePendingMaximumEntries,
        envelope.entries.count + envelope.quarantine.count <= livePendingMaximumTotalEntries else {
        throw HistoryValidationError(message: "待写历史超过条数上限，未保存；请先清理历史。")
      }
      assignMissingSequences(&envelope)
      prunePendingMetadata(&envelope)
      try saveLivePendingEnvelope(envelope, in: storage)
    }
  }
  // MARK: Pending envelope (schema v2, checksum-sealed)
  static func encodeLivePendingEnvelope(_ envelope: LivePendingEnvelope) throws -> Data {
    // entries+quarantine share the 16 MiB document budget; reserve
    // room for metadata (tombstones/sequences/attempts/checksum).
    let reserved = 512 * 1024
    _ = try encodeBounded(envelope.entries + envelope.quarantine, maximumBytes: maximumBytes - reserved)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    var payload = envelope
    payload.checksum = ""
    var sealed = envelope
    sealed.checksum = SHA256.hexDigest(try encoder.encode(payload))
    let data = try encoder.encode(sealed)
    guard data.count <= maximumBytes else {
      throw HistoryValidationError(message: "待写历史文件超过大小限制，未覆盖原有待写记录。")
    }
    return data
  }
  static func verifyLivePendingChecksum(_ envelope: LivePendingEnvelope) throws {
    guard envelope.schemaVersion == 2 else {
      throw HistoryValidationError(message: "待写历史文件版本不受支持，原文件未覆盖。")
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    var payload = envelope
    payload.checksum = ""
    guard SHA256.hexDigest(try encoder.encode(payload)) == envelope.checksum else {
      throw HistoryValidationError(message: "待写历史文件校验失败，原文件未覆盖。")
    }
  }
  static func saveLivePendingEnvelope(_ envelope: LivePendingEnvelope, in storage: LocalJSONStorage) throws {
    let data = try encodeLivePendingEnvelope(envelope)
    try storage.saveEncoded(data, key: livePendingKey, maximumBytes: maximumBytes)
    // .bak rotation mirrors the just-committed bytes as the recovery
    // source. The main write above is authoritative; a mirror failure
    // only leaves the previous mirror in place.
    try? storage.saveEncoded(data, key: livePendingBackupKey, maximumBytes: maximumBytes)
  }
  struct LivePendingLoadResult: Sendable {
    var envelope: LivePendingEnvelope
    var recoveredFromBackup: Bool
    var droppedInvalidCount: Int
    // R3-04 loss accounting, kept distinct from invalid entries:
    // entries dropped by the unified startup caps, and entries
    // fenced because this document predates the epoch watermark
    // (downgrade backup). Both surface as explicit user notices.
    var droppedOverflowCount: Int = 0
    var watermarkFencedCount: Int = 0
  }
  // Absent file (and absent legacy defaults) yields a fresh envelope
  // at the watermark epoch. A present but unreadable main file falls
  // back to the .bak mirror; if both fail, this throws and no caller
  // may overwrite either file. epochWatermark is the durable fence
  // watermark (clear/dispose bumps persisted outside the envelope):
  // state older than the watermark is fenced off, never resurrected.
  static func loadLivePendingEnvelope(
    in storage: LocalJSONStorage, epochWatermark: UInt64 = 0
  ) throws -> LivePendingLoadResult {
    func sanitized(_ raw: LivePendingEnvelope, recovered: Bool) -> LivePendingLoadResult {
      var envelope = raw
      var dropped = 0
      var droppedOverflow = 0
      var watermarkFenced = 0
      if envelope.epoch < epochWatermark {
        // Downgrade backup: this document predates a fence/dispose
        // whose tombstones it does not carry, so retained entries
        // cannot be distinguished from deleted ones. Fail closed
        // (clear all) and count the loss for an explicit notice.
        let fenced = (envelope.entries + envelope.quarantine).map(\.id)
        watermarkFenced = fenced.count
        envelope.tombstones = boundedTombstones(envelope.tombstones + fenced)
        envelope.entries = []
        envelope.quarantine = []
        envelope.epoch = epochWatermark
      }
      let tombstoned = Set(envelope.tombstones)
      var seen = Set<UUID>()
      func partition(_ list: [Entry]) -> [Entry] {
        list.filter { entry in
          guard !tombstoned.contains(entry.id), seen.insert(entry.id).inserted else { return false }
          do { try validate([entry]); return true } catch { dropped += 1; return false }
        }
      }
      envelope.entries = partition(envelope.entries)
      envelope.quarantine = partition(envelope.quarantine)
      // Unified caps (R3-04): the same limits the runtime enforces.
      // Excess entries move to quarantine; anything beyond the
      // quarantine/total caps is counted as overflow loss, never
      // silently dropped or mislabeled as invalid.
      if envelope.entries.count > livePendingMaximumEntries {
        let excess = Array(envelope.entries.dropFirst(livePendingMaximumEntries))
        envelope.entries = Array(envelope.entries.prefix(livePendingMaximumEntries))
        envelope.quarantine += excess
      }
      if envelope.quarantine.count > livePendingMaximumQuarantineEntries {
        droppedOverflow += envelope.quarantine.count - livePendingMaximumQuarantineEntries
        envelope.quarantine = Array(envelope.quarantine.prefix(livePendingMaximumQuarantineEntries))
      }
      envelope.tombstones = boundedTombstones(envelope.tombstones)
      assignMissingSequences(&envelope)
      prunePendingMetadata(&envelope)
      return LivePendingLoadResult(envelope: envelope, recoveredFromBackup: recovered,
        droppedInvalidCount: dropped, droppedOverflowCount: droppedOverflow,
        watermarkFencedCount: watermarkFenced)
    }
    func migrated(_ legacy: [Entry]) -> LivePendingLoadResult {
      var envelope = LivePendingEnvelope()
      envelope.entries = legacy
      return sanitized(envelope, recovered: false)
    }
    if try storage.filePresent(key: livePendingKey) {
      if let envelope = try? storage.existing(LivePendingEnvelope.self, key: livePendingKey, maximumBytes: maximumBytes),
        (try? verifyLivePendingChecksum(envelope)) != nil {
        return sanitized(envelope, recovered: false)
      }
      if let legacy = try? storage.existing([Entry].self, key: livePendingKey, maximumBytes: maximumBytes) {
        return migrated(legacy)
      }
      if let backup = try? storage.existing(LivePendingEnvelope.self, key: livePendingBackupKey, maximumBytes: maximumBytes),
        (try? verifyLivePendingChecksum(backup)) != nil {
        return sanitized(backup, recovered: true)
      }
      throw HistoryValidationError(message: "待写历史文件损坏，原文件未覆盖；请在历史页隔离损坏文件后重试。")
    }
    // Main file absent (e.g. removed externally): the .bak mirror
    // is still the recovery source before legacy defaults.
    if try storage.filePresent(key: livePendingBackupKey) {
      guard let backup = try? storage.existing(LivePendingEnvelope.self, key: livePendingBackupKey, maximumBytes: maximumBytes),
        (try? verifyLivePendingChecksum(backup)) != nil else {
        throw HistoryValidationError(message: "待写历史备份文件损坏，原文件未覆盖；请在历史页隔离损坏文件后重试。")
      }
      return sanitized(backup, recovered: true)
    }
    // No file: a legacy UserDefaults copy (pre-file format) migrates;
    // a corrupt legacy copy throws here and is never overwritten.
    let legacy = try storage.readWithoutMigration([Entry].self, key: livePendingKey, empty: [], maximumBytes: maximumBytes)
    return migrated(legacy)
  }
  static func boundedTombstones(_ tombstones: [UUID]) -> [UUID] {
    var seen = Set<UUID>()
    let unique = tombstones.filter { seen.insert($0).inserted }
    return Array(unique.suffix(livePendingMaximumTombstones))
  }
  static func assignMissingSequences(_ envelope: inout LivePendingEnvelope) {
    for entry in envelope.entries + envelope.quarantine where envelope.sequences[entry.id.uuidString] == nil {
      envelope.sequences[entry.id.uuidString] = envelope.nextSeq
      envelope.nextSeq += 1
    }
  }
  static func prunePendingMetadata(_ envelope: inout LivePendingEnvelope) {
    let present = Set((envelope.entries + envelope.quarantine).map { $0.id.uuidString })
    envelope.sequences = envelope.sequences.filter { present.contains($0.key) }
    envelope.attemptsByID = envelope.attemptsByID.filter { present.contains($0.key) }
  }
  // Pending order: oldest first by (date, sequence).
  static func sortedLivePending(_ envelope: LivePendingEnvelope) -> [Entry] {
    envelope.entries.sorted {
      if $0.date != $1.date { return $0.date < $1.date }
      return (envelope.sequences[$0.id.uuidString] ?? 0) < (envelope.sequences[$1.id.uuidString] ?? 0)
    }
  }
  // Largest committable prefix of candidates (oldest first, at most
  // maximumBatch) against the current formal history: every addition
  // must survive mergingNew's retention and the merged document must
  // encode within 16 MiB. Byte accounting is exact (per-entry encoded
  // sizes plus delimiters, minus evicted oldest ordinary entries),
  // then verified once with the production merge. blocked is the
  // first candidate when even it alone cannot land.
  static func pendingChunk(
    candidates: [Entry], history: [Entry], maximumBatch: Int = livePendingReplayBatchMaximum
  ) -> (chunk: [Entry], blocked: Entry?) {
    guard let first = candidates.first else { return ([], nil) }
    let encoder = JSONEncoder()
    func entryBytes(_ entry: Entry) -> Int? { try? encoder.encode(entry).count }
    let historySizes = history.map { entryBytes($0) ?? Int.max }
    guard !historySizes.contains(Int.max) else { return ([], first) }
    let historyStars = history.filter { $0.starred == true }.count
    let historyOrdinarySizes = zip(history, historySizes).filter { $0.0.starred != true }.map { $0.1 }
    let capacity = min(maximumLegacyCount, max(maximumNewCount, history.count))
    var chunk: [Entry] = []
    var chunkBytes = 0, chunkStars = 0, chunkOrdinary = 0
    for candidate in candidates.prefix(max(1, maximumBatch)) {
      guard let size = entryBytes(candidate) else { break }
      let stars = historyStars + chunkStars + (candidate.starred == true ? 1 : 0)
      let ordinary = chunkOrdinary + (candidate.starred == true ? 0 : 1)
      let ordinaryLimit = min(500, max(0, capacity - stars))
      guard stars <= max(maximumStarred, historyStars), ordinary <= ordinaryLimit else { break }
      let totalOrdinary = historyOrdinarySizes.count + ordinary
      let keptOrdinary = min(ordinaryLimit, totalOrdinary)
      guard stars + keptOrdinary <= max(maximumNewCount, history.count) else { break }
      let evictedBytes = historyOrdinarySizes.suffix(totalOrdinary - keptOrdinary).reduce(0, +)
      let keptCount = stars + keptOrdinary
      let mergedBytes = 2 + (historySizes.reduce(0, +) + chunkBytes + size - evictedBytes) + max(0, keptCount - 1)
      guard mergedBytes <= maximumBytes else { break }
      chunk.append(candidate)
      chunkBytes += size
      if candidate.starred == true { chunkStars += 1 } else { chunkOrdinary += 1 }
    }
    var verified = chunk
    while !verified.isEmpty {
      do {
        _ = try encodeBounded(try mergingNew(verified, into: history))
        return (verified, nil)
      } catch { verified.removeLast() }
    }
    return ([], first)
  }
  // The generic store distinguishes absent legacy data from a malformed value.
  static func load(in storage: LocalJSONStorage) throws -> [Entry] {
    let entries = try storage.load(
      [Entry].self, key: "history", empty: [], maximumBytes: maximumBytes,
      validate: { try validate(sanitizingMediaMetadata($0)) })
    return sanitizingMediaMetadata(entries)
  }
  // Compare before committing under the shared in-process storage lock. A stale
  // UI snapshot must not overwrite newer records or newly unreadable bytes.
  static func commit(_ next: [Entry], previous: [Entry], in storage: LocalJSONStorage) throws -> [Entry] {
    try storage.withTransaction {
      do {
        let disk = sanitizingMediaMetadata(try storage.readWithoutMigration([Entry].self, key: "history", empty: [], maximumBytes: maximumBytes))
        try validate(disk)
        guard disk == previous else { throw HistoryConflictError() }
      } catch { throw HistoryConflictError() }
      try validateChange(next, previous: previous)
      return try persisted(next) {
        let data = try encodeBounded($0)
        try storage.saveEncoded(data, key: "history", maximumBytes: maximumBytes)
      }
    }
  }

  // Restore commits skip validateChange's growth caps (a backup may legitimately
  // hold more starred records than this device) but keep the compare-and-swap
  // guard, full validation and the 16 MiB encoded bound. Callers must pass a
  // set produced by mergedHistory/restoredHistory.
  static func commitRestored(_ next: [Entry], previous: [Entry], in storage: LocalJSONStorage) throws -> [Entry] {
    try storage.withTransaction {
      do {
        let disk = sanitizingMediaMetadata(try storage.readWithoutMigration([Entry].self, key: "history", empty: [], maximumBytes: maximumBytes))
        try validate(disk)
        guard disk == previous else { throw HistoryConflictError() }
      } catch { throw HistoryConflictError() }
      try validate(next)
      return try persisted(next) {
        let data = try encodeBounded($0)
        try storage.saveEncoded(data, key: "history", maximumBytes: maximumBytes)
      }
    }
  }

  // Only an explicit user-confirmed reset may replace a confirmed invalid
  // canonical history. Never use this for permission/I/O failures or missing files.
  static func archiveInvalidCanonical(in storage: LocalJSONStorage) throws -> URL {
    try storage.archiveAndReplaceInvalid([Entry](), key: "history", maximumBytes: maximumBytes) { bytes in
      do { try validate(JSONDecoder().decode([Entry].self, from: bytes)); return false }
      catch { return error is DecodingError || error is HistoryValidationError }
    }
  }
  static func persisted(_ next: [Entry], write: ([Entry]) throws -> Void) throws -> [Entry] {
    try write(next)
    return next
  }
  static func filtered(_ entries: [Entry], query: String, starred: Bool) -> [Entry] {
    filtered(entries, query: query, starred: starred, kinds: [])
  }
  // Empty kinds means every kind. Search also matches the Chinese kind label.
  static func filtered(_ entries: [Entry], query: String, starred: Bool, kinds: Set<HistoryKind>) -> [Entry] {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return entries.filter { e in
      (!starred || e.starred == true)
        && (kinds.isEmpty || kinds.contains(e.kind))
        && (term.isEmpty
          || [e.original, e.translated, e.model, e.from, e.to, e.kind.label].contains {
            $0.localizedCaseInsensitiveContains(term)
          })
    }
  }
  // Display-only duplicate folding; stored records are never modified.
  // Duplicates share exact original+translated+from+to. The kept record is the
  // newest starred one when any duplicate is starred, otherwise the newest;
  // date ties keep the earlier list position. Output keeps list order.
  static func deduplicatedForDisplay(_ entries: [Entry]) -> [Entry] {
    struct Key: Hashable { let original: String; let translated: String; let from: String; let to: String }
    var winner: [Key: Int] = [:]
    for (index, entry) in entries.enumerated() {
      let key = Key(original: entry.original, translated: entry.translated, from: entry.from, to: entry.to)
      guard let current = winner[key] else { winner[key] = index; continue }
      let kept = entries[current]
      let entryStarred = entry.starred == true, keptStarred = kept.starred == true
      if entryStarred != keptStarred {
        if entryStarred { winner[key] = index }
      } else if entry.date > kept.date {
        winner[key] = index
      }
    }
    let keptIndices = Set(winner.values)
    return entries.enumerated().filter { keptIndices.contains($0.offset) }.map(\.element)
  }
  enum ClearScope: Sendable { case all, ordinaryOnly }
  // Returns the retained set for a clear action; the caller commits it.
  static func cleared(_ entries: [Entry], scope: ClearScope) -> [Entry] {
    switch scope {
    case .all: return []
    case .ordinaryOnly: return entries.filter { $0.starred == true }
    }
  }
  // MARK: Entry factories (media/region call sites share these conventions)
  static func makeEntry(
    id: UUID = UUID(), date: Date = Date(), original: String, translated: String,
    from: String, to: String, model: String, kind: HistoryKind,
    cues: [HistoryCue]? = nil, starred: Bool? = nil
  ) -> Entry {
    Entry(id: id, date: date, original: original, translated: translated, from: from, to: to,
      model: model, starred: starred, kind: kind, cues: cues)
  }
  static func mediaEntry(
    id: UUID, original: String, translated: String, from: String, to: String,
    model: String, isVideo: Bool, cues: [HistoryCue],
    groupID: UUID? = nil, partIndex: Int? = nil
  ) -> Entry {
    Entry(id: id, original: original, translated: translated, from: from, to: to,
      model: model, kind: isVideo ? .video : .audio, cues: cues.isEmpty ? nil : cues,
      mediaGroupID: groupID, mediaPartIndex: partIndex)
  }
  // Accumulates a long media timeline segment by segment and splits it
  // across as many history entries as the per-entry bounds require, so
  // history keeps every cue instead of silently keeping only the leading
  // part. Part 0 keeps the job's base id (single-part saves behave exactly
  // as before); later parts derive deterministic ids from the base id so
  // re-saving after an edit replaces the same parts.
  struct MediaHistoryAccumulator {
    let baseID: UUID
    let from: String
    let to: String
    let model: String
    let isVideo: Bool
    let skippedCount: Int
    private(set) var totalCueCount = 0
    private var parts: [[HistoryCue]] = []
    private var current: [HistoryCue] = []
    private var currentCueBytes = 0
    private var currentOriginalBytes = 0
    private var currentTranslatedBytes = 0
    // Entry text fields are capped at 2 MiB; reserve room for the part
    // note and line joins so a part that passes packing always validates.
    static let textLimit = 2 * 1024 * 1024 - 512
    init(baseID: UUID, from: String, to: String, model: String, isVideo: Bool, skippedCount: Int) {
      self.baseID = baseID; self.from = from; self.to = to; self.model = model
      self.isVideo = isVideo; self.skippedCount = skippedCount
    }
    mutating func add(cues: [HistoryCue]) throws {
      for cue in cues { try add(cue) }
    }
    mutating func add(_ cue: HistoryCue) throws {
      let original = cue.original.utf8.count, translated = cue.translated.utf8.count
      // Media validation bounds cue text per segment, so a single cue fits
      // an empty part; anything larger is corrupt input and fails loudly
      // instead of being truncated away.
      guard original + 1 <= Self.textLimit, translated + 1 <= Self.textLimit,
            original + translated <= maximumCueTextBytes else {
        throw HistoryValidationError(message: "单条字幕超过历史记录安全上限，未保存历史；请导出字幕文件。")
      }
      if current.count >= maximumCuesPerEntry
        || currentCueBytes + original + translated > maximumCueTextBytes
        || currentOriginalBytes + original + 1 > Self.textLimit
        || currentTranslatedBytes + translated + 1 > Self.textLimit {
        parts.append(current)
        current = []; currentCueBytes = 0; currentOriginalBytes = 0; currentTranslatedBytes = 0
      }
      current.append(cue)
      currentCueBytes += original + translated
      currentOriginalBytes += original + 1
      currentTranslatedBytes += translated + 1
      totalCueCount += 1
    }
    func finish() throws -> [Entry] {
      var allParts = parts
      if !current.isEmpty { allParts.append(current) }
      guard !allParts.isEmpty else { return [] }
      return try allParts.enumerated().map { index, cues in
        var note = ""
        if skippedCount > 0 { note += "[手动跳过 \(skippedCount) 段，字幕可能不完整]\n" }
        if allParts.count > 1 { note += "[长字幕第 \(index + 1)/\(allParts.count) 部分，共 \(totalCueCount) 条字幕]\n" }
        let entry = mediaEntry(
          id: partID(index),
          original: note + cues.map(\.original).joined(separator: "\n"),
          translated: note + cues.map(\.translated).joined(separator: "\n"),
          from: from, to: to, model: model, isVideo: isVideo, cues: cues,
          groupID: baseID, partIndex: index)
        try validate([entry])
        return entry
      }
    }
    private func partID(_ index: Int) -> UUID {
      guard index > 0 else { return baseID }
      var bytes = baseID.uuid
      bytes.13 ^= 0xA5
      bytes.14 = UInt8(truncatingIfNeeded: index >> 8)
      bytes.15 = UInt8(truncatingIfNeeded: index)
      return UUID(uuid: bytes)
    }
  }
  // Part index encoded in a legacy derived part id (see
  // MediaHistoryAccumulator.partID): bytes 0-12 match the base id, byte
  // 13 is flipped, bytes 14-15 hold the index. The base id itself is
  // part 0. Returns nil when `id` is not a legacy part of `base`.
  static func legacyPartIndex(_ id: UUID, base: UUID) -> Int? {
    if id == base { return 0 }
    let a = id.uuid, b = base.uuid
    guard a.0 == b.0, a.1 == b.1, a.2 == b.2, a.3 == b.3, a.4 == b.4, a.5 == b.5, a.6 == b.6,
          a.7 == b.7, a.8 == b.8, a.9 == b.9, a.10 == b.10, a.11 == b.11, a.12 == b.12,
          a.13 == b.13 ^ 0xA5 else { return nil }
    return Int(a.14) << 8 | Int(a.15)
  }
  private static func mediaPartIndex(of entry: Entry, base: UUID) -> Int? {
    if entry.mediaGroupID == base, let index = entry.mediaPartIndex,
      (0..<maximumMediaPartIndex).contains(index),
      legacyPartIndex(entry.id, base: base) == index
    { return index }
    return legacyPartIndex(entry.id, base: base)
  }
  // Group membership (R3 §6, R4 P2-1): the entry must be of the
  // group's kind (one job, one isVideo) and either carry explicit
  // metadata whose (id, groupID, partIndex) triple is the
  // deterministic derivation, or — legacy entries without metadata —
  // carry a derived id for this base. A non-media entry, a squatter
  // with an unrelated id, or a cross-kind entry is never a member,
  // so whole-group replace can never remove it.
  private static func isMediaGroupMember(_ entry: Entry, base: UUID, kind: HistoryKind) -> Bool {
    guard entry.kind == kind else { return false }
    if entry.mediaGroupID == base, let index = entry.mediaPartIndex,
      (0..<maximumMediaPartIndex).contains(index),
      legacyPartIndex(entry.id, base: base) == index
    { return true }
    return entry.mediaGroupID == nil && legacyPartIndex(entry.id, base: base) != nil
  }
  // Atomically replace one media part group (R2-07): every old part of
  // the group is removed and the new parts take the first old part's
  // position, so shrinking a job never leaves stale parts behind.
  // Star migration policy, in order: (1) the new part with the same part
  // index; (2) the new part containing a cue matching a starred old
  // part's cue by time+text (cue-match); (3) part 0 as the group-level
  // fallback — a star is never silently dropped. Dates follow the same
  // index rule, falling back to the group's earliest date.
  private static func replacingMediaGroup(base: UUID, parts: [Entry], into existing: [Entry]) -> [Entry] {
    // Parts of one group share one kind (enforced by grouping in
    // replacingOrMergingMediaEntries); membership is judged against
    // that kind so cross-kind entries are never swept into a replace.
    guard let groupKind = parts.first?.kind else { return existing }
    let oldMembers = existing.filter { isMediaGroupMember($0, base: base, kind: groupKind) }
    guard let firstOldIndex = existing.firstIndex(where: { isMediaGroupMember($0, base: base, kind: groupKind) }) else {
      return existing
    }
    let sortedParts = parts.sorted {
      (mediaPartIndex(of: $0, base: base) ?? Int.max, $0.id.uuidString)
        < (mediaPartIndex(of: $1, base: base) ?? Int.max, $1.id.uuidString)
    }
    let groupDate = oldMembers.map(\.date).min()
    var migrated = sortedParts.map { part -> Entry in
      var next = part
      next.mediaGroupID = base
      next.mediaPartIndex = mediaPartIndex(of: part, base: base)
      if let index = next.mediaPartIndex,
         let old = oldMembers.first(where: { mediaPartIndex(of: $0, base: base) == index }) {
        next.date = old.date
      } else if let groupDate { next.date = groupDate }
      return next
    }
    for old in oldMembers where old.starred == true {
      let oldIndex = mediaPartIndex(of: old, base: base)
      var target = migrated.firstIndex { $0.mediaPartIndex != nil && $0.mediaPartIndex == oldIndex }
      if target == nil, let oldCues = old.cues, !oldCues.isEmpty {
        let keys = Set(oldCues.map { "\($0.startMS)|\($0.endMS)|\($0.original)|\($0.translated)" })
        target = migrated.firstIndex { part in
          (part.cues ?? []).contains { keys.contains("\($0.startMS)|\($0.endMS)|\($0.original)|\($0.translated)") }
        }
      }
      migrated[target ?? 0].starred = true
    }
    var result = existing.filter { !isMediaGroupMember($0, base: base, kind: groupKind) }
    result.insert(contentsOf: migrated, at: min(firstOldIndex, result.count))
    return result
  }
  // Capacity enforcement mirroring mergingNew, with the capacity basis
  // taken from the pre-replacement history so a same-size group replace
  // in a full history still fits (removal frees the room). Starred
  // records are never pruned; a new part that cannot be retained
  // rejects the whole batch.
  private static func enforceMediaCapacity(_ candidate: [Entry], newPartIDs: Set<UUID>,
                                           previous: [Entry]) throws -> [Entry] {
    let stars = candidate.filter { $0.starred == true }.count
    let capacity = min(maximumLegacyCount, max(maximumNewCount, previous.count))
    let ordinaryLimit = min(500, max(0, capacity - stars))
    let next = retaining(candidate, limit: ordinaryLimit)
    let retained = Set(next.map(\.id))
    guard newPartIDs.allSatisfy({ retained.contains($0) }) else {
      throw HistoryValidationError(message: "历史容量不足，本批未保存；请先导出或清理，已有收藏未删除。")
    }
    try validateChange(next, previous: previous)
    return next
  }
  // Re-save media entries atomically (R2-07). Entries carrying part-group
  // metadata (or legacy derived ids) replace their whole group; other
  // entries keep the legacy same-id replace + capacity-checked merge.
  // One call is one atomic queue transform: any throw commits nothing.
  static func replacingOrMergingMediaEntries(_ entries: [Entry], into existing: [Entry]) throws -> [Entry] {
    guard Set(entries.map(\.id)).count == entries.count else {
      throw HistoryValidationError(message: "历史记录标识重复，本批未保存。")
    }
    // Sanitize both sides first (R3 §6): forged or duplicate media
    // metadata downgrades to single entries before any group logic,
    // so it can neither trigger nor suffer whole-group replacement.
    let entries = sanitizingMediaMetadata(entries)
    let existing = sanitizingMediaMetadata(existing)
    // Only audio/video entries take part in group operations.
    // Non-media entries merge as singles (same-id replace or append)
    // regardless of any metadata they arrived with.
    let mediaEntries = entries.filter { $0.kind == .audio || $0.kind == .video }
    let singles = entries.filter { $0.kind != .audio && $0.kind != .video }
    // Group bases come from explicit metadata; a legacy entry without
    // metadata joins a metadata group when its derived id matches, and
    // otherwise forms a singleton group keyed by its own id (part 0
    // keeps the base id, so a lone legacy part 0 still replaces its
    // whole stored group).
    let metadataBases = Set(mediaEntries.compactMap(\.mediaGroupID))
    func groupBase(of entry: Entry) -> UUID {
      if let groupID = entry.mediaGroupID { return groupID }
      if let base = metadataBases.first(where: { legacyPartIndex(entry.id, base: $0) != nil }) { return base }
      return entry.id
    }
    // Groups are keyed by (base, kind): a media job's isVideo is
    // fixed, so same-base entries of the other kind form their own
    // group and can neither trigger nor suffer this kind's replace.
    struct GroupKey: Hashable { let base: UUID; let kind: HistoryKind }
    var groups: [GroupKey: [Entry]] = [:]
    for entry in mediaEntries { groups[GroupKey(base: groupBase(of: entry), kind: entry.kind), default: []].append(entry) }
    var result = existing
    var additions: [Entry] = []
    var replacedPartIDs = Set<UUID>()
    for (key, parts) in groups {
      let base = key.base
      if existing.contains(where: { isMediaGroupMember($0, base: base, kind: key.kind) }) {
        result = replacingMediaGroup(base: base, parts: parts, into: result)
        replacedPartIDs.formUnion(parts.map(\.id))
      } else { additions += parts }
    }
    if !replacedPartIDs.isEmpty {
      result = try enforceMediaCapacity(result, newPartIDs: replacedPartIDs, previous: existing)
    }
    for entry in singles {
      if let index = result.firstIndex(where: { $0.id == entry.id }) {
        var replacement = entry
        replacement.date = result[index].date
        replacement.starred = result[index].starred
        result[index] = replacement
      } else { additions.append(entry) }
    }
    return additions.isEmpty ? result : try mergingNew(additions, into: result)
  }
  // Region records use a stable model prefix so legacy inference also yields .region.
  static func regionModel(engine: String) -> String {
    let name = engine.trimmingCharacters(in: .whitespacesAndNewlines)
    return name.isEmpty ? "区域翻译" : "区域翻译 · \(name)"
  }
  static func regionEntry(original: String, translated: String, from: String, to: String, engine: String) -> Entry {
    makeEntry(original: original, translated: translated, from: from, to: to,
      model: regionModel(engine: engine), kind: .region)
  }
  // MARK: Backup restore (data layer; Store commits the returned set)
  // Merge rule: same id keeps the entry with the later date; a date tie keeps
  // the backup entry. Starred is sticky: if either side is starred the result
  // is starred. Result is newest-first, ordinary records beyond the normal
  // 500 cap are dropped oldest-first, starred records are never dropped.
  // Throws without producing a partial set when validation or the 16 MiB
  // encoded bound would fail.
  static func mergedHistory(backup: [Entry], into existing: [Entry]) throws -> [Entry] {
    // Imported metadata is sanitized before merging (R3 §6): forged
    // non-media group metadata downgrades to single entries.
    let backup = sanitizingMediaMetadata(backup)
    let existing = sanitizingMediaMetadata(existing)
    try validate(backup)
    try validate(existing)
    var byID: [UUID: Entry] = [:]
    for entry in existing { byID[entry.id] = entry }
    for entry in backup {
      guard let current = byID[entry.id] else { byID[entry.id] = entry; continue }
      var winner = entry.date >= current.date ? entry : current
      if entry.starred == true || current.starred == true { winner.starred = true }
      byID[entry.id] = winner
    }
    let ordered = byID.values.sorted { $0.date > $1.date }
    let stars = ordered.filter { $0.starred == true }.count
    let ordinaryLimit = min(500, max(0, maximumLegacyCount - stars))
    let next = retaining(ordered, limit: ordinaryLimit)
    try validate(next)
    _ = try encodeBounded(next)
    return next
  }
  // Queue-time restore transform. Store enqueues this so the merge runs
  // against the history state at execution, never a call-time snapshot:
  // records, star toggles and clears queued before the restore are merged
  // with the backup instead of being overwritten by it. Rebuild mode is
  // the explicit exception — it replaces history wholesale and must be
  // confirmed as such by the caller.
  static func restoreTransform(backup: [Entry], recovering: Bool) -> ([Entry]) throws -> [Entry] {
    { current in
      recovering ? try restoredHistory(backup: backup) : try mergedHistory(backup: backup, into: current)
    }
  }
  // Rebuild restore replaces history wholesale with the backup set.
  static func restoredHistory(backup: [Entry]) throws -> [Entry] {
    let backup = sanitizingMediaMetadata(backup)
    try validate(backup)
    let ordered = backup.sorted { $0.date > $1.date }
    try validate(ordered)
    _ = try encodeBounded(ordered)
    return ordered
  }
  static func retaining(_ entries: [Entry], limit: Int = 500) -> [Entry] {
    var remaining = max(0, limit)
    return entries.filter { e in
      if e.starred == true { return true }
      guard remaining > 0 else { return false }
      remaining -= 1
      return true
    }
  }
  // Reserve room for every new entry before reporting a successful batch.
  // Legacy favorites are never pruned, even when they exceed today's cap.
  static func mergingNew(_ entries: [Entry], into existing: [Entry]) throws -> [Entry] {
    let entries = sanitizingMediaMetadata(entries)
    let existing = sanitizingMediaMetadata(existing)
    var seen = Set(existing.map(\.id))
    let additions = entries.filter { seen.insert($0.id).inserted }
    guard !additions.isEmpty else { return existing }
    let ordered = Array(additions.reversed()) + existing
    let stars = ordered.filter { $0.starred == true }.count
    let capacity = min(maximumLegacyCount, max(maximumNewCount, existing.count))
    let ordinaryLimit = min(500, max(0, capacity - stars))
    let next = retaining(ordered, limit: ordinaryLimit)
    let retained = Set(next.map(\.id))
    guard additions.allSatisfy({ retained.contains($0.id) }) else {
      throw HistoryValidationError(message: "历史容量不足，本批未保存；请先导出或清理，已有收藏未删除。")
    }
    try validateChange(next, previous: existing)
    return next
  }
  static func deleting(_ entries: [Entry], ids: Set<UUID>) -> [Entry] {
    entries.filter { !ids.contains($0.id) }
  }
}

// Keep disk reads, JSON validation and atomic write off the main actor.
// Store serializes the logical mutations and publishes only committed snapshots.
final class HistoryIO: @unchecked Sendable {
  static let shared = HistoryIO(storage: .shared)
  private let storage: LocalJSONStorage
  private let queue = DispatchQueue(label: "LinguaBridge.HistoryIO", qos: .utility)
  init(storage: LocalJSONStorage) { self.storage = storage }
  func commit(_ next: [Entry], previous: [Entry]) async throws -> [Entry] {
    try await withCheckedThrowingContinuation { continuation in
      queue.async { continuation.resume(with: Result { try HistoryTools.commit(next, previous: previous, in: self.storage) }) }
    }
  }
  func commitRestored(_ next: [Entry], previous: [Entry]) async throws -> [Entry] {
    try await withCheckedThrowingContinuation { continuation in
      queue.async { continuation.resume(with: Result { try HistoryTools.commitRestored(next, previous: previous, in: self.storage) }) }
    }
  }
  // Live-pending state is owned by LivePendingCoordinator below.
}

// MARK: Live pending outbox coordinator (R2-01)
//
// Single owner of the durable pending state document plus the
// in-memory volatile overflow (entries accepted while the disk
// refused writes or the durable budget was full). Durable and
// volatile entries are always distinguished in snapshots: only
// durable entries survive process death, and volatile entries are
// retried into the durable set before every commit round. All state
// mutations run on one serial queue and persist copy-then-replace;
// a failed write leaves the previous durable state untouched and is
// reported to the caller, never swallowed.
struct LivePendingSnapshot: Equatable, Sendable {
  var epoch: UInt64 = 0
  // Monotonic per-coordinator snapshot sequence (R3-01): lets the
  // Store reject an older async snapshot that arrives after a
  // newer one instead of overwriting epoch/mirror with stale data.
  var sequence: UInt64 = 0
  var durableEntries: [Entry] = []
  var volatileEntries: [Entry] = []
  var quarantine: [Entry] = []
  var attempts: Int = 0
  var nextRetryAt: TimeInterval? = nil
  var droppedInvalidCount: Int = 0
  var droppedOverflowCount: Int = 0
  var watermarkFencedCount: Int = 0
  var recoveredFromBackup: Bool = false
  var pendingCount: Int { durableEntries.count + volatileEntries.count }
}
// R3-01 creation-generation token: an Entry plus the epoch that
// was current when the entry was finalized. The coordinator (the
// single owner, reached through the Store) stamps submissions
// synchronously at finalization time; every retry — manual save,
// exit handoff, lifetime release, overflow replay — carries the
// original token, so a fence/dispose that lands in between makes
// the token permanently stale instead of letting the retry borrow
// the new epoch. Tokens the coordinator has not accepted yet are
// registered at stamp time, so the fence also covers View-local
// overflow the coordinator never received: fenced tokens are
// tombstoned, retained tokens (starred under ordinary-only clear,
// unrelated under single delete) are re-stamped to the new epoch.
struct LivePendingSubmission: Equatable, Sendable, Identifiable {
  let entry: Entry
  let epoch: UInt64
  var id: UUID { entry.id }
}
// R3-01 queued-commit gate, evaluated inside the serialized
// history tail at the moment the commit would start. R4 P1-A:
// the gate compares the captured epoch against the effective
// epoch — max(mirror epoch, persisted watermark) — and requires
// the mirror itself to have caught up to that epoch with disposal
// confirmed. Turning history off advances the watermark (and
// fences the mirror) synchronously, so a commit captured before
// the off transition is rejected even if the async dispose write
// has not landed or was refused, and even after saving is turned
// back on. Started-commit semantics: once the gate allows a
// chunk and its disk write begins, that commit is irreversible
// and completes (a deletion queued behind it in the tail still
// wipes it, since the formal clear runs after it). A chunk that
// has not started when history is turned off or a fence bumps
// the epoch is rejected here and writes nothing.
struct LivePendingCommitGate: Equatable, Sendable {
  let capturedEpoch: UInt64
  func allowedCandidates(
    _ candidates: [Entry], savingEnabled: Bool, effectiveEpoch: UInt64,
    mirrorEpoch: UInt64, mirrorIDs: Set<UUID>, disposalConfirmed: Bool
  ) -> [Entry] {
    guard savingEnabled, disposalConfirmed,
      capturedEpoch == effectiveEpoch, mirrorEpoch == effectiveEpoch else { return [] }
    return candidates.filter { mirrorIDs.contains($0.id) }
  }
}
// R3-01 monotonic Store mirror: snapshot write-back is accepted
// only in (epoch, sequence) order, so a slow async snapshot can
// never overwrite a newer epoch, mirror ID set, or notice counter
// (the pre-fix unconditional write-back could resurrect fenced
// mirror IDs when fence and off/on overlapped).
struct LivePendingMirrorState: Equatable, Sendable {
  private(set) var epoch: UInt64 = 0
  private(set) var mirrorIDs: Set<UUID> = []
  private(set) var lastSequence: UInt64 = 0
  private(set) var droppedInvalidSeen = 0
  private(set) var droppedOverflowSeen = 0
  private(set) var watermarkFencedSeen = 0
  @discardableResult mutating func apply(_ snapshot: LivePendingSnapshot) -> Bool {
    guard snapshot.epoch >= epoch, snapshot.sequence > lastSequence else { return false }
    epoch = snapshot.epoch
    mirrorIDs = Set(snapshot.durableEntries.map(\.id))
    lastSequence = snapshot.sequence
    droppedInvalidSeen = max(droppedInvalidSeen, snapshot.droppedInvalidCount)
    droppedOverflowSeen = max(droppedOverflowSeen, snapshot.droppedOverflowCount)
    watermarkFencedSeen = max(watermarkFencedSeen, snapshot.watermarkFencedCount)
    return true
  }
  // R4 P1-A: a watermark advance fences the mirror synchronously.
  // Every mirrored ID predates the watermark, so the ID set is
  // invalidated immediately instead of surviving until the async
  // dispose snapshot lands; a later snapshot at the fenced epoch
  // (sequence still monotonic) repopulates it.
  mutating func fence(toWatermark watermark: UInt64) {
    guard watermark > epoch else { return }
    epoch = watermark
    mirrorIDs = []
  }
  static func advancedWatermark(current: UInt64, proposed: UInt64) -> UInt64 {
    max(current, proposed)
  }
}
struct LivePendingEnqueueOutcome: Sendable {
  var durableIDs: [UUID] = []
  var volatileIDs: [UUID] = []
  var rejectedIDs: [UUID] = []
  // R3-01: subset of rejectedIDs that are permanently dead
  // (fenced epoch / tombstoned). Callers drop these tokens
  // instead of holding them for retries that can never succeed;
  // capacity rejections stay retryable and are not listed here.
  var staleIDs: [UUID] = []
  var error: String? = nil
}
enum LivePendingChunkResult: Sendable {
  case committed([UUID])
  case blocked(UUID)
  case failed(String)
}
enum LivePendingFlushOutcome: Equatable, Sendable {
  case drained, exhausted, blocked, superseded
}
// Bounded automatic retry for pending flushes (mirrors
// LiveHistoryRetryPolicy in LiveProtocol.swift; the two are asserted
// equal by the R2-01 smoke because some portable runners compile
// only one of the two files).
enum LivePendingRetryPolicy {
  static let maxAutomaticAttempts = 5
  static func delayNanoseconds(afterFailure attempt: Int) -> UInt64? {
    switch attempt {
    case 1: return 1_000_000_000
    case 2: return 3_000_000_000
    case 3: return 8_000_000_000
    case 4: return 20_000_000_000
    default: return nil
    }
  }
}
final class LivePendingCoordinator: @unchecked Sendable {
  private let storage: LocalJSONStorage
  private let queue = DispatchQueue(label: "LinguaBridge.LivePending", qos: .utility)
  private var envelope: LivePendingEnvelope?
  private var volatileEntries: [Entry] = []
  // Creation epoch per volatile entry (R3-01): a volatile entry
  // whose epoch no longer matches the envelope (fence/dispose/
  // watermark moved on while it was memory-held) is dropped at
  // persist time instead of being written into the new epoch.
  private var volatileEpochs: [UUID: UInt64] = [:]
  private var droppedInvalidCount = 0
  private var droppedOverflowCount = 0
  private var watermarkFencedCount = 0
  private var recoveredFromBackup = false
  private var epochWatermark: UInt64 = 0
  private var flushGeneration = 0
  private var snapshotSequence: UInt64 = 0
  // R3-01 issued-submission registry, guarded by issuedLock so
  // stamping is synchronous at finalization time (before any
  // submission Task can be suspended). Holds only tokens the
  // coordinator has not accepted yet (View-local overflow);
  // accepted tokens are owned by the envelope/volatile set and
  // leave the registry. Fenced token IDs are remembered so a
  // late retry is rejected even before the envelope loads.
  private let issuedLock = NSLock()
  private var issuedByID: [UUID: (epoch: UInt64, starred: Bool)] = [:]
  private var fencedIssuedIDs: [UUID] = []
  private var epochMirror: UInt64 = 0
  // R4 P1-A: the watermark of the latest history-off transition
  // whose disposal has not been superseded. Dispose fences issued
  // tokens older than the new epoch except tokens stamped at this
  // watermark after saving was turned back on (the new
  // generation), which survive disposal and re-stamp.
  private var disposalWatermark: UInt64 = 0
  init(storage: LocalJSONStorage) { self.storage = storage }

  private func withIssuedLock<T>(_ work: () -> T) -> T {
    issuedLock.lock()
    defer { issuedLock.unlock() }
    return work()
  }
  private func syncEpochMirror(_ epoch: UInt64) {
    withIssuedLock { epochMirror = max(epochMirror, epoch) }
  }
  private func recordFencedIssuedLocked(_ ids: [UUID]) {
    for id in ids where !fencedIssuedIDs.contains(id) { fencedIssuedIDs.append(id) }
    if fencedIssuedIDs.count > HistoryTools.livePendingMaximumTombstones {
      fencedIssuedIDs = Array(fencedIssuedIDs.suffix(HistoryTools.livePendingMaximumTombstones))
    }
  }
  // Synchronous creation-generation stamp (R3-01). Raises the
  // mirror from durable state first so a token stamped before the
  // Store's bootstrap finishes still carries the true epoch.
  // R4 P1-A: a token stamped while saving is off belongs to the
  // off generation and is fenced at stamp time, so a retry after
  // saving is turned back on can never save it; a token stamped
  // after re-enable (epoch == disposal watermark) is the new
  // generation and survives the outstanding disposal.
  func stampSubmission(_ entry: Entry, epochFloor: UInt64 = 0, savingEnabled: Bool = true) -> LivePendingSubmission {
    queue.sync {
      if self.envelope == nil { _ = try? self.ensureLoadedLocked() }
      if let envelope = self.envelope { self.syncEpochMirror(envelope.epoch) }
    }
    return withIssuedLock {
      epochMirror = max(epochMirror, epochFloor)
      let epoch = epochMirror
      if issuedByID.count < HistoryTools.livePendingMaximumIssuedSubmissions || issuedByID[entry.id] != nil {
        issuedByID[entry.id] = (epoch: epoch, starred: entry.starred == true)
      }
      if !savingEnabled {
        issuedByID[entry.id] = nil
        recordFencedIssuedLocked([entry.id])
      }
      return LivePendingSubmission(entry: entry, epoch: epoch)
    }
  }
  // Synchronous watermark note (history turned off): stamped
  // tokens from before the watermark go stale immediately, even
  // while the durable dispose write is still in flight or the
  // envelope is unreadable.
  func noteEpochWatermark(_ epoch: UInt64) {
    withIssuedLock {
      epochMirror = max(epochMirror, epoch)
      disposalWatermark = max(disposalWatermark, epoch)
      let stale = issuedByID.filter { $0.value.epoch < epochMirror }.map(\.key)
      for id in stale { issuedByID[id] = nil }
      recordFencedIssuedLocked(stale)
    }
    queue.async {
      self.epochWatermark = max(self.epochWatermark, epoch)
      self.volatileEntries.removeAll { (self.volatileEpochs[$0.id] ?? 0) < epoch }
      self.volatileEpochs = self.volatileEpochs.filter { $0.value >= epoch }
      self.flushGeneration += 1
    }
  }
  private func releaseIssued(_ ids: [UUID]) {
    withIssuedLock { for id in ids { issuedByID[id] = nil } }
  }
  // Gate for one submission against the loaded envelope: current
  // epoch, or a registry entry re-stamped to the current epoch by
  // a retaining fence. Tombstoned/fenced/stale tokens never pass.
  private func submissionPassesGate(_ submission: LivePendingSubmission, current: LivePendingEnvelope) -> Bool {
    if current.tombstones.contains(submission.id) { return false }
    return withIssuedLock {
      if fencedIssuedIDs.contains(submission.id) { return false }
      if submission.epoch == current.epoch { return true }
      return issuedByID[submission.id]?.epoch == current.epoch
    }
  }
  private func submissionPassesMirrorGate(_ submission: LivePendingSubmission) -> Bool {
    withIssuedLock {
      if fencedIssuedIDs.contains(submission.id) { return false }
      if submission.epoch == epochMirror { return true }
      return issuedByID[submission.id]?.epoch == epochMirror
    }
  }
  // After a successful fence/dispose write: fenced tokens are
  // tombstoned in the registry, retained tokens re-stamp to the
  // new epoch so their later retries remain legitimate.
  private func restampIssuedAfterFence(newEpoch: UInt64, fencedIDs: Set<UUID>) {
    withIssuedLock {
      epochMirror = max(epochMirror, newEpoch)
      recordFencedIssuedLocked(Array(fencedIDs))
      for id in Array(issuedByID.keys) {
        if fencedIDs.contains(id) { issuedByID[id] = nil }
        else { issuedByID[id] = (epoch: newEpoch, starred: issuedByID[id]?.starred ?? false) }
      }
    }
  }

  private func perform<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
      queue.async { continuation.resume(returning: work()) }
    }
  }
  private func performThrowing<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
      queue.async { continuation.resume(with: Result { try work() }) }
    }
  }
  private func snapshotLocked() -> LivePendingSnapshot {
    snapshotSequence += 1
    guard let envelope else {
      return LivePendingSnapshot(epoch: epochWatermark, sequence: snapshotSequence,
        volatileEntries: volatileEntries,
        droppedInvalidCount: droppedInvalidCount, droppedOverflowCount: droppedOverflowCount,
        watermarkFencedCount: watermarkFencedCount, recoveredFromBackup: recoveredFromBackup)
    }
    return LivePendingSnapshot(epoch: envelope.epoch, sequence: snapshotSequence,
      durableEntries: HistoryTools.sortedLivePending(envelope),
      volatileEntries: volatileEntries, quarantine: envelope.quarantine,
      attempts: envelope.attempts, nextRetryAt: envelope.nextRetryAt,
      droppedInvalidCount: droppedInvalidCount, droppedOverflowCount: droppedOverflowCount,
      watermarkFencedCount: watermarkFencedCount, recoveredFromBackup: recoveredFromBackup)
  }
  // Loads (or reloads) the durable state. Throws when the file is
  // unreadable and no valid backup exists; the files are left as-is.
  func load(epochWatermark: UInt64) async throws -> LivePendingSnapshot {
    try await performThrowing {
      self.epochWatermark = epochWatermark
      self.withIssuedLock { self.disposalWatermark = max(self.disposalWatermark, epochWatermark) }
      let result = try HistoryTools.loadLivePendingEnvelope(in: self.storage, epochWatermark: epochWatermark)
      self.envelope = result.envelope
      self.droppedInvalidCount += result.droppedInvalidCount
      self.droppedOverflowCount += result.droppedOverflowCount
      self.watermarkFencedCount += result.watermarkFencedCount
      self.recoveredFromBackup = result.recoveredFromBackup
      self.syncEpochMirror(max(epochWatermark, result.envelope.epoch))
      if result.recoveredFromBackup {
        // Rewrite the corrupt main file from the recovered mirror.
        try? HistoryTools.saveLivePendingEnvelope(result.envelope, in: self.storage)
      }
      return self.snapshotLocked()
    }
  }
  func snapshot() async -> LivePendingSnapshot { await perform { self.snapshotLocked() } }
  private func ensureLoadedLocked() throws -> LivePendingEnvelope {
    if let envelope { return envelope }
    let result = try HistoryTools.loadLivePendingEnvelope(in: storage, epochWatermark: epochWatermark)
    envelope = result.envelope
    droppedInvalidCount += result.droppedInvalidCount
    droppedOverflowCount += result.droppedOverflowCount
    watermarkFencedCount += result.watermarkFencedCount
    recoveredFromBackup = result.recoveredFromBackup
    syncEpochMirror(max(epochWatermark, result.envelope.epoch))
    return result.envelope
  }
  private func saveLocked(_ candidate: LivePendingEnvelope) throws {
    try HistoryTools.saveLivePendingEnvelope(candidate, in: storage)
    envelope = candidate
    syncEpochMirror(candidate.epoch)
  }
  // Persist-first enqueue of creation-stamped submissions
  // (R3-01): each token must pass the generation gate (current
  // epoch, or re-stamped by a retaining fence) before any capacity
  // logic runs; stale tokens are rejected permanently and never
  // borrow the new epoch. Accepted entries are merged into a copy
  // of the durable state and acknowledged as durable only after
  // the atomic write succeeds. Entries that do not fit the
  // durable count/total/byte budgets, or whose write the disk
  // refused, are held volatile (bounded) and retried before every
  // commit round; entries beyond the volatile bound are rejected
  // explicitly (their tokens stay registered for fence coverage),
  // never silently dropped.
  func enqueue(_ submissions: [LivePendingSubmission]) async -> LivePendingEnqueueOutcome {
    await perform {
      var outcome = LivePendingEnqueueOutcome()
      guard !submissions.isEmpty else { return outcome }
      let current: LivePendingEnvelope
      do { current = try self.ensureLoadedLocked() } catch {
        outcome.error = "待写历史文件无法读取，新记录暂未落盘，已保留在内存中重试。"
        var live: [Entry] = []
        for submission in submissions {
          if self.submissionPassesMirrorGate(submission) { live.append(submission.entry) }
          else { outcome.rejectedIDs.append(submission.id); outcome.staleIDs.append(submission.id) }
        }
        if !outcome.rejectedIDs.isEmpty, live.isEmpty {
          outcome.error = "旧待写记录已被删除操作取代，未保存。"
        }
        let held = self.holdVolatileLocked(live, epoch: self.withIssuedLock { self.epochMirror }, outcome: &outcome)
        self.releaseIssued(held.volatileIDs)
        return held
      }
      var candidate = current
      let tombstoned = Set(current.tombstones)
      let encoder = JSONEncoder()
      func entryBytes(_ entry: Entry) -> Int { (try? encoder.encode(entry).count) ?? Int.max }
      var usedBytes = (candidate.entries + candidate.quarantine).reduce(0) { $0 + entryBytes($1) + 1 }
      let byteBudget = HistoryTools.livePendingByteBudget
      var accepted: [Entry] = []
      var overflow: [Entry] = []
      for submission in submissions.sorted(by: { $0.entry.date < $1.entry.date }) {
        let entry = submission.entry
        if tombstoned.contains(entry.id) || !self.submissionPassesGate(submission, current: current) {
          outcome.rejectedIDs.append(entry.id)
          outcome.staleIDs.append(entry.id)
          if outcome.error == nil { outcome.error = "旧待写记录已被删除操作取代，未保存。" }
          continue
        }
        if candidate.entries.contains(where: { $0.id == entry.id }) || candidate.quarantine.contains(where: { $0.id == entry.id }) {
          outcome.durableIDs.append(entry.id); continue
        }
        if self.volatileEntries.contains(where: { $0.id == entry.id }) { outcome.volatileIDs.append(entry.id); continue }
        do { try HistoryTools.validate([entry]) } catch {
          outcome.rejectedIDs.append(entry.id)
          outcome.error = "一条同传记录超过历史安全限制，未保存。"
          continue
        }
        let size = entryBytes(entry)
        if candidate.entries.count < HistoryTools.livePendingMaximumEntries,
          candidate.entries.count + candidate.quarantine.count < HistoryTools.livePendingMaximumTotalEntries,
          size != Int.max, usedBytes + size + 1 <= byteBudget {
          candidate.entries.append(entry)
          candidate.sequences[entry.id.uuidString] = candidate.nextSeq
          candidate.nextSeq += 1
          usedBytes += size + 1
          accepted.append(entry)
        } else { overflow.append(entry) }
      }
      if !accepted.isEmpty {
        do {
          try self.saveLocked(candidate)
          outcome.durableIDs += accepted.map(\.id)
        } catch {
          outcome.error = "待写历史落盘失败，新记录已保留在内存中重试；请检查储存空间。"
          overflow = accepted + overflow
        }
      }
      if !overflow.isEmpty {
        if outcome.error == nil {
          outcome.error = "待写历史已达上限，新记录暂未落盘，已保留在内存中等待空间释放。"
        }
        let held = self.holdVolatileLocked(overflow, epoch: current.epoch, outcome: &outcome)
        self.releaseIssued(held.durableIDs + held.volatileIDs)
        return held
      }
      self.releaseIssued(outcome.durableIDs + outcome.volatileIDs)
      return outcome
    }
  }
  // Compatibility entry for portable tests: wraps bare entries in
  // tokens of the given epoch. The generation gate is strict —
  // only the current epoch (or a registry re-stamp) passes — so
  // this path cannot resurrect fenced entries either. Production
  // submissions always arrive via stampSubmission tokens.
  func enqueue(_ entries: [Entry], epoch: UInt64) async -> LivePendingEnqueueOutcome {
    await enqueue(entries.map { LivePendingSubmission(entry: $0, epoch: epoch) })
  }
  private func holdVolatileLocked(_ entries: [Entry], epoch: UInt64, outcome: inout LivePendingEnqueueOutcome) -> LivePendingEnqueueOutcome {
    let encoder = JSONEncoder()
    var usedBytes = volatileEntries.reduce(0) { $0 + ((try? encoder.encode($1).count) ?? 0) + 1 }
    for entry in entries {
      if volatileEntries.contains(where: { $0.id == entry.id }) { outcome.volatileIDs.append(entry.id); continue }
      do { try HistoryTools.validate([entry]) } catch {
        outcome.rejectedIDs.append(entry.id)
        outcome.error = "一条同传记录超过历史安全限制，未保存。"
        continue
      }
      let size = (try? encoder.encode(entry).count) ?? Int.max
      if volatileEntries.count < HistoryTools.livePendingMaximumVolatileEntries,
        size != Int.max, usedBytes + size + 1 <= HistoryTools.maximumBytes {
        volatileEntries.append(entry)
        volatileEpochs[entry.id] = epoch
        usedBytes += size + 1
        outcome.volatileIDs.append(entry.id)
      } else { outcome.rejectedIDs.append(entry.id) }
    }
    if !outcome.rejectedIDs.isEmpty, outcome.error == nil {
      outcome.error = "待写历史已满，新记录未保存；请先导出或清理历史后手动保存。"
    }
    return outcome
  }
  // Moves volatile entries into the durable set as budget allows.
  // Returns false when the disk still refuses writes.
  private func persistVolatileLocked() -> Bool {
    guard !volatileEntries.isEmpty else { return true }
    guard let current = try? ensureLoadedLocked() else { return false }
    var candidate = current
    let tombstoned = Set(current.tombstones)
    let encoder = JSONEncoder()
    func entryBytes(_ entry: Entry) -> Int { (try? encoder.encode(entry).count) ?? Int.max }
    var usedBytes = (candidate.entries + candidate.quarantine).reduce(0) { $0 + entryBytes($1) + 1 }
    let byteBudget = HistoryTools.livePendingByteBudget
    var remaining: [Entry] = []
    var changed = false
    for entry in volatileEntries {
      if (try? HistoryTools.validate([entry])) == nil { droppedInvalidCount += 1; changed = true; continue }
      if tombstoned.contains(entry.id) { changed = true; continue }
      // R3-01: a volatile entry from a fenced epoch never enters
      // the new epoch's durable set.
      if (volatileEpochs[entry.id] ?? current.epoch) != current.epoch { changed = true; continue }
      if candidate.entries.contains(where: { $0.id == entry.id }) { changed = true; continue }
      let size = entryBytes(entry)
      if candidate.entries.count < HistoryTools.livePendingMaximumEntries,
        candidate.entries.count + candidate.quarantine.count < HistoryTools.livePendingMaximumTotalEntries,
        size != Int.max, usedBytes + size + 1 <= byteBudget {
        candidate.entries.append(entry)
        candidate.sequences[entry.id.uuidString] = candidate.nextSeq
        candidate.nextSeq += 1
        usedBytes += size + 1
        changed = true
      } else { remaining.append(entry) }
    }
    guard changed else { return true }
    do {
      try saveLocked(candidate)
      volatileEntries = remaining
      let kept = Set(remaining.map(\.id))
      volatileEpochs = volatileEpochs.filter { kept.contains($0.key) }
      return true
    } catch { return false }
  }
  private func confirmLocked(ids: Set<UUID>) throws {
    var candidate = try ensureLoadedLocked()
    let confirmedSeqs = candidate.entries.filter { ids.contains($0.id) }
      .compactMap { candidate.sequences[$0.id.uuidString] }
    candidate.entries.removeAll { ids.contains($0.id) }
    if let maxSeq = confirmedSeqs.max() { candidate.replayCursor = max(candidate.replayCursor, maxSeq) }
    candidate.attempts = 0
    candidate.nextRetryAt = nil
    HistoryTools.prunePendingMetadata(&candidate)
    try saveLocked(candidate)
  }
  private func noteFailureLocked() -> Int {
    guard var candidate = try? ensureLoadedLocked() else { return LivePendingRetryPolicy.maxAutomaticAttempts }
    candidate.attempts += 1
    if let delay = LivePendingRetryPolicy.delayNanoseconds(afterFailure: candidate.attempts) {
      candidate.nextRetryAt = Date().timeIntervalSince1970 + Double(delay) / 1_000_000_000
    }
    // Retry bookkeeping applies in memory first (it must bound this
    // process's loop even while the disk refuses writes); persisting
    // it is best-effort and lands with the next successful write.
    envelope = candidate
    _ = try? HistoryTools.saveLivePendingEnvelope(candidate, in: storage)
    return candidate.attempts
  }
  private enum BlockedOutcome { case quarantined, retry, persistFailed }
  private func noteBlockedLocked(id: UUID) -> BlockedOutcome {
    guard var candidate = try? ensureLoadedLocked() else { return .persistFailed }
    let key = id.uuidString
    candidate.attemptsByID[key] = (candidate.attemptsByID[key] ?? 0) + 1
    if candidate.attemptsByID[key]! >= HistoryTools.livePendingQuarantineAttempts,
      let index = candidate.entries.firstIndex(where: { $0.id == id }) {
      // Unified cap (R3-04): at the quarantine limit the entry
      // stays pending and visible instead of moving past the cap
      // startup sanitization would later truncate.
      guard candidate.quarantine.count < HistoryTools.livePendingMaximumQuarantineEntries else {
        envelope = candidate
        _ = try? HistoryTools.saveLivePendingEnvelope(candidate, in: storage)
        return .retry
      }
      // Durable-confirmed move (R3-04): the in-memory envelope
      // adopts the quarantine move only after its write lands;
      // on failure the snapshot keeps showing the entry as
      // pending (attempt bookkeeping still applies in memory).
      var moved = candidate
      moved.quarantine.append(moved.entries.remove(at: index))
      moved.attemptsByID[key] = nil
      do {
        try HistoryTools.saveLivePendingEnvelope(moved, in: storage)
        envelope = moved
        return .quarantined
      } catch {
        envelope = candidate
        return .persistFailed
      }
    }
    envelope = candidate
    _ = try? HistoryTools.saveLivePendingEnvelope(candidate, in: storage)
    return .retry
  }
  // Drain loop: persist volatile overflow, commit one bounded batch
  // through the caller's fenced history commit, confirm only the
  // committed IDs, repeat. A poison entry that cannot land even
  // alone is quarantined after bounded attempts instead of blocking
  // every later entry. Fence/dispose bumps the generation and
  // supersedes any in-flight loop.
  func flush(
    force: Bool,
    commitChunk: @escaping @Sendable ([Entry]) async -> LivePendingChunkResult,
    sleeper: @escaping @Sendable (UInt64) async -> Void
  ) async -> LivePendingFlushOutcome {
    let generation = await perform { self.flushGeneration }
    if force {
      await perform {
        if var e = try? self.ensureLoadedLocked() {
          e.attempts = 0; e.nextRetryAt = nil
          self.envelope = e
          _ = try? HistoryTools.saveLivePendingEnvelope(e, in: self.storage)
        }
      }
    }
    var iterations = 0
    while true {
      iterations += 1
      if iterations > 5_000 { return .exhausted }
      if await perform({ self.flushGeneration }) != generation { return .superseded }
      let persisted = await perform { self.persistVolatileLocked() }
      let snap = await snapshot()
      if snap.durableEntries.isEmpty {
        if snap.volatileEntries.isEmpty { return .drained }
        // Only volatile entries remain and the disk still refuses:
        // count a bounded failure attempt instead of spinning.
        let attempts = await perform { self.noteFailureLocked() }
        guard let delay = LivePendingRetryPolicy.delayNanoseconds(afterFailure: attempts) else { return .exhausted }
        await sleeper(delay)
        continue
      }
      _ = persisted
      switch await commitChunk(snap.durableEntries) {
      case .committed(let ids):
        let confirmed = Set(ids).intersection(Set(snap.durableEntries.map(\.id)))
        if confirmed.isEmpty {
          let attempts = await perform { self.noteFailureLocked() }
          guard let delay = LivePendingRetryPolicy.delayNanoseconds(afterFailure: attempts) else { return .exhausted }
          await sleeper(delay)
          continue
        }
        do { try await performThrowing { try self.confirmLocked(ids: confirmed) } } catch {
          // Confirm write refused: entries stay pending and the next
          // round re-commits idempotently before confirming again.
          let attempts = await perform { self.noteFailureLocked() }
          guard let delay = LivePendingRetryPolicy.delayNanoseconds(afterFailure: attempts) else { return .exhausted }
          await sleeper(delay)
        }
      case .blocked(let id):
        switch await perform({ self.noteBlockedLocked(id: id) }) {
        case .quarantined: continue
        case .retry, .persistFailed:
          let attempts = await perform { self.noteFailureLocked() }
          guard let delay = LivePendingRetryPolicy.delayNanoseconds(afterFailure: attempts) else { return .blocked }
          await sleeper(delay)
        }
      case .failed:
        let attempts = await perform { self.noteFailureLocked() }
        guard let delay = LivePendingRetryPolicy.delayNanoseconds(afterFailure: attempts) else { return .exhausted }
        await sleeper(delay)
      }
    }
  }
  // Fence (R2-02): one durable write bumps the epoch, tombstones the
  // in-scope pending IDs and drops them, so no snapshot taken before
  // the fence can ever reinsert them. Throws without changing state
  // when the write is refused.
  func fence(scope: HistoryTools.ClearScope) async throws -> LivePendingSnapshot {
    try await performThrowing {
      var candidate = try self.ensureLoadedLocked()
      candidate.epoch += 1
      func inScope(_ entry: Entry) -> Bool { scope == .all || entry.starred != true }
      let fenced = (candidate.entries + candidate.quarantine + self.volatileEntries).filter(inScope).map(\.id)
      candidate.tombstones = HistoryTools.boundedTombstones(candidate.tombstones + fenced)
      candidate.entries.removeAll(where: inScope)
      candidate.quarantine.removeAll(where: inScope)
      candidate.attempts = 0
      candidate.nextRetryAt = nil
      HistoryTools.prunePendingMetadata(&candidate)
      try self.saveLocked(candidate)
      self.volatileEntries.removeAll(where: inScope)
      for entry in self.volatileEntries { self.volatileEpochs[entry.id] = candidate.epoch }
      self.volatileEpochs = self.volatileEpochs.filter { Set(self.volatileEntries.map(\.id)).contains($0.key) }
      self.flushGeneration += 1
      // R3-01: the fence also covers stamped tokens the
      // coordinator never accepted (View overflow). In-scope
      // tokens are tombstoned; retained (starred) tokens
      // re-stamp to the new epoch.
      let fencedIssued = self.withIssuedLock {
        Set(self.issuedByID.filter { scope == .all || !$0.value.starred }.map(\.key))
      }
      self.restampIssuedAfterFence(newEpoch: candidate.epoch, fencedIDs: Set(fenced).union(fencedIssued))
      return self.snapshotLocked()
    }
  }
  func fence(ids: Set<UUID>) async throws -> LivePendingSnapshot {
    try await performThrowing {
      var candidate = try self.ensureLoadedLocked()
      candidate.epoch += 1
      candidate.tombstones = HistoryTools.boundedTombstones(candidate.tombstones + Array(ids))
      candidate.entries.removeAll { ids.contains($0.id) }
      candidate.quarantine.removeAll { ids.contains($0.id) }
      candidate.attempts = 0
      candidate.nextRetryAt = nil
      HistoryTools.prunePendingMetadata(&candidate)
      try self.saveLocked(candidate)
      self.volatileEntries.removeAll { ids.contains($0.id) }
      for entry in self.volatileEntries { self.volatileEpochs[entry.id] = candidate.epoch }
      self.volatileEpochs = self.volatileEpochs.filter { Set(self.volatileEntries.map(\.id)).contains($0.key) }
      self.flushGeneration += 1
      // R3-01: only the deleted IDs' tokens die; unrelated
      // stamped tokens re-stamp and remain submittable.
      self.restampIssuedAfterFence(newEpoch: candidate.epoch, fencedIDs: ids)
      return self.snapshotLocked()
    }
  }
  // History saving turned off: dispose every unsaved entry under a
  // new epoch so turning saving back on can never resurrect them.
  // R4 P1-A: the disposal lands at or beyond the off watermark,
  // and issued tokens stamped at that watermark after re-enable
  // (the new generation) survive and re-stamp; every older token
  // is fenced. A refused write throws before any state changes,
  // so the caller can retry disposal while gates fail closed.
  func dispose() async throws -> LivePendingSnapshot {
    try await performThrowing {
      var candidate = try self.ensureLoadedLocked()
      let disposalWatermark = self.withIssuedLock { self.disposalWatermark }
      candidate.epoch = max(candidate.epoch + 1, disposalWatermark)
      let fenced = (candidate.entries + candidate.quarantine + self.volatileEntries).map(\.id)
      candidate.tombstones = HistoryTools.boundedTombstones(candidate.tombstones + fenced)
      candidate.entries = []
      candidate.quarantine = []
      candidate.attempts = 0
      candidate.nextRetryAt = nil
      HistoryTools.prunePendingMetadata(&candidate)
      try self.saveLocked(candidate)
      self.volatileEntries = []
      self.volatileEpochs = [:]
      self.flushGeneration += 1
      let fencedIssued = self.withIssuedLock {
        Set(self.issuedByID.filter {
          $0.value.epoch < candidate.epoch
            && !(disposalWatermark > 0 && $0.value.epoch == disposalWatermark)
        }.map(\.key))
      }
      self.restampIssuedAfterFence(newEpoch: candidate.epoch, fencedIDs: Set(fenced).union(fencedIssued))
      return self.snapshotLocked()
    }
  }
  // Manual retry: quarantined entries return to the pending set
  // with their attempt counters reset. R3-04: a move between
  // quarantine and entries changes neither the total count nor
  // the total encoded bytes, so it is gated on the entries count
  // cap only; the exact whole-document byte bound is verified by
  // the envelope encoding inside saveLocked, which persists
  // nothing when it throws.
  func retryQuarantine() async throws -> LivePendingSnapshot {
    try await performThrowing {
      var candidate = try self.ensureLoadedLocked()
      guard !candidate.quarantine.isEmpty else { return self.snapshotLocked() }
      guard candidate.entries.count + candidate.quarantine.count
        <= HistoryTools.livePendingMaximumTotalEntries else {
        throw HistoryValidationError(message: "待写历史总量超过上限，隔离记录未能恢复；请先清理历史。")
      }
      var remaining: [Entry] = []
      for entry in candidate.quarantine {
        if candidate.entries.count < HistoryTools.livePendingMaximumEntries {
          candidate.entries.append(entry)
          candidate.attemptsByID[entry.id.uuidString] = nil
        } else { remaining.append(entry) }
      }
      guard remaining.count < candidate.quarantine.count else {
        throw HistoryValidationError(message: "待写条数已达上限，隔离记录未能恢复；请先清理历史。")
      }
      candidate.quarantine = remaining
      candidate.attempts = 0
      candidate.nextRetryAt = nil
      try self.saveLocked(candidate)
      return self.snapshotLocked()
    }
  }
  // Explicit recovery for a pending file whose main and backup bytes
  // are both unreadable: archive the original bytes first, then
  // start from a fresh envelope at the watermark epoch.
  func archiveCorrupt() async throws -> LivePendingSnapshot {
    try await performThrowing {
      _ = try self.storage.archiveCheckedFile(key: HistoryTools.livePendingKey,
        maximumBytes: HistoryTools.maximumBytes) { _ in true }
      if (try? self.storage.filePresent(key: HistoryTools.livePendingBackupKey)) == true {
        _ = try? self.storage.archiveCheckedFile(key: HistoryTools.livePendingBackupKey,
          maximumBytes: HistoryTools.maximumBytes) { _ in true }
      }
      try self.storage.removeFile(key: HistoryTools.livePendingKey)
      try? self.storage.removeFile(key: HistoryTools.livePendingBackupKey)
      var fresh = LivePendingEnvelope()
      // Never restart below a watermark noted while the file was
      // unreadable (e.g. history turned off during corruption):
      // tokens stamped before it stay fenced in the fresh state.
      fresh.epoch = max(self.epochWatermark, self.withIssuedLock { self.epochMirror })
      try self.saveLocked(fresh)
      self.noteEpochWatermark(fresh.epoch)
      // Entries accepted volatile while the file was corrupt are
      // not collateral damage: move them into the fresh envelope.
      _ = self.persistVolatileLocked()
      self.flushGeneration += 1
      return self.snapshotLocked()
    }
  }
}

// MARK: Live-pending save orchestration (R4 P1-A)
//
// Serial async tail shared by every formal-history mutation and
// live-pending commit: work runs one item at a time in enqueue
// order, so a commit that has started finishes before a deletion
// queued behind it, and a queued commit evaluates its gate only
// when the tail reaches it.
final class LivePendingSerialTail: @unchecked Sendable {
  private let lock = NSLock()
  private var chain: Task<Void, Never>?
  private var pending = 0
  var onPendingCountChange: (@Sendable (Int) -> Void)?
  var pendingCount: Int {
    lock.lock(); defer { lock.unlock() }
    return pending
  }
  func enqueue<T: Sendable>(_ work: @escaping @Sendable () async -> T) -> Task<T, Never> {
    lock.lock()
    let previous = chain
    pending += 1
    let count = pending
    let task = Task<T, Never> { [self] in
      _ = await previous?.value
      let result = await work()
      finishOne()
      return result
    }
    chain = Task { _ = await task.value }
    lock.unlock()
    onPendingCountChange?(count)
    return task
  }
  private func finishOne() {
    lock.lock()
    pending -= 1
    let count = pending
    lock.unlock()
    onPendingCountChange?(count)
  }
}
// Formal-history surface the orchestrator commits through. The
// Store supplies MainActor-backed closures (its published history
// and CAS commit); portable tests supply HistoryTools load/commit
// over real files. commitHistory returns nil on success or the
// user-visible failure message.
struct LivePendingCommitContext: Sendable {
  var savingEnabled: @Sendable () async -> Bool
  var loadHistory: @Sendable () async -> [Entry]
  // Check authorization synchronously at the adapter's write handoff,
  // after any actor hop. Once accepted, an atomic disk write may finish.
  var commitHistory: @Sendable ([Entry], [Entry], @Sendable () -> Bool) async -> String?
}
// R4 P1-A production orchestration layer: the Store delegates
// every live-pending sequence here — keepHistory off/on
// transitions, watermark advance, disposal state machine, flush
// gating, submission stamping/enqueue, fences, and the queued
// commit gate — so portable tests execute the same code the
// SwiftUI Store runs. The effective epoch (max of mirror epoch
// and persisted watermark) and the disposal confirmation state
// are gate inputs: turning saving off fences the mirror and
// marks disposal unconfirmed synchronously; no flush or queued
// commit may write while disposal is unconfirmed, and re-enable
// completes disposal before any new flush. Only new-generation
// records (stamped at or after the off watermark with saving on)
// can save after re-enable; old durable entries are disposed and
// never write back.
final class LivePendingSaveOrchestrator: @unchecked Sendable {
  let coordinator: LivePendingCoordinator
  let tail = LivePendingSerialTail()
  private let watermarkSave: @Sendable (UInt64) -> Void
  private let lock = NSLock()
  private var mirror = LivePendingMirrorState()
  private var watermark: UInt64
  private var disposalConfirmed = false
  private var disposalError: String?
  private var disposalTask: Task<Bool, Never>?
  private var lastAppliedSnapshot: LivePendingSnapshot?
  private var unreportedInvalidDelta = 0
  private var unreportedOverflowDelta = 0
  private var unreportedWatermarkFencedDelta = 0
  init(coordinator: LivePendingCoordinator,
    watermarkLoad: @Sendable () -> UInt64,
    watermarkSave: @escaping @Sendable (UInt64) -> Void) {
    self.coordinator = coordinator
    self.watermark = watermarkLoad()
    self.watermarkSave = watermarkSave
  }
  convenience init(storage: LocalJSONStorage, watermarkKey: String) {
    self.init(coordinator: LivePendingCoordinator(storage: storage),
      watermarkLoad: { UInt64(max(0, UserDefaults.standard.integer(forKey: watermarkKey))) },
      watermarkSave: { UserDefaults.standard.set(Int(clamping: $0), forKey: watermarkKey) })
  }
  private func withLock<T>(_ work: () -> T) -> T {
    lock.lock(); defer { lock.unlock() }
    return work()
  }
  var effectiveEpoch: UInt64 { withLock { max(mirror.epoch, watermark) } }
  var currentWatermark: UInt64 { withLock { watermark } }
  var mirrorState: LivePendingMirrorState { withLock { mirror } }
  var isDisposalConfirmed: Bool { withLock { disposalConfirmed } }
  var lastDisposalError: String? { withLock { disposalError } }
  var appliedSnapshot: LivePendingSnapshot? { withLock { lastAppliedSnapshot } }
  // Advance the persisted watermark monotonically, fence the
  // mirror synchronously, and notify the coordinator so stamped
  // tokens go stale before any async dispose write lands.
  func persistWatermark(_ epoch: UInt64) {
    let next = withLock { () -> UInt64 in
      watermark = LivePendingMirrorState.advancedWatermark(current: watermark, proposed: epoch)
      mirror.fence(toWatermark: watermark)
      return watermark
    }
    watermarkSave(next)
    coordinator.noteEpochWatermark(next)
  }
  // Monotonic snapshot write-back. A clear-all fence is
  // disposal-equivalent (every pending entry dropped and fenced),
  // so applying its snapshot confirms disposal; retaining fences
  // leave an outstanding disposal unconfirmed.
  @discardableResult func applySnapshot(
    _ snapshot: LivePendingSnapshot, fenceScope: HistoryTools.ClearScope? = nil
  ) -> Bool {
    withLock {
      let invalidBefore = mirror.droppedInvalidSeen
      let overflowBefore = mirror.droppedOverflowSeen
      let fencedBefore = mirror.watermarkFencedSeen
      guard mirror.apply(snapshot) else { return false }
      lastAppliedSnapshot = snapshot
      unreportedInvalidDelta += max(0, snapshot.droppedInvalidCount - invalidBefore)
      unreportedOverflowDelta += max(0, snapshot.droppedOverflowCount - overflowBefore)
      unreportedWatermarkFencedDelta += max(0, snapshot.watermarkFencedCount - fencedBefore)
      if fenceScope == .all {
        disposalConfirmed = true
        disposalError = nil
      }
      return true
    }
  }
  func consumeNotices() -> (invalid: Int, overflow: Int, watermarkFenced: Int) {
    withLock {
      defer {
        unreportedInvalidDelta = 0
        unreportedOverflowDelta = 0
        unreportedWatermarkFencedDelta = 0
      }
      return (unreportedInvalidDelta, unreportedOverflowDelta, unreportedWatermarkFencedDelta)
    }
  }
  func snapshot() async -> LivePendingSnapshot { await coordinator.snapshot() }
  func refreshMirror() async { applySnapshot(await coordinator.snapshot()) }
  // Load durable state under the persisted watermark. Load-time
  // fencing drops pre-watermark entries, so disposal is confirmed
  // unless saving is off with current-generation entries still
  // pending (the caller then completes disposal explicitly).
  func bootstrap(savingEnabled: Bool) async throws -> LivePendingSnapshot {
    let snapshot = try await coordinator.load(epochWatermark: currentWatermark)
    persistWatermark(snapshot.epoch)
    applySnapshot(snapshot)
    withLock {
      disposalConfirmed = savingEnabled
        || snapshot.pendingCount + snapshot.quarantine.count == 0
      if disposalConfirmed { disposalError = nil }
    }
    return snapshot
  }
  func stamp(_ entry: Entry, savingEnabled: Bool) -> LivePendingSubmission {
    coordinator.stampSubmission(entry, epochFloor: currentWatermark, savingEnabled: savingEnabled)
  }
  // History saving turned off: disposal becomes unconfirmed and
  // the watermark advances past the effective epoch immediately,
  // fencing the mirror and every pre-off token synchronously.
  // The durable dispose write itself is driven by
  // ensureDisposalConfirmed (coalesced, retryable).
  func noteSavingTurnedOff() {
    withLock { disposalConfirmed = false }
    persistWatermark(effectiveEpoch + 1)
  }
  func disposeNow() async -> (success: Bool, snapshot: LivePendingSnapshot?, hadPending: Bool) {
    let before = await coordinator.snapshot()
    let hadPending = before.pendingCount + before.quarantine.count > 0
    do {
      let snapshot = try await coordinator.dispose()
      persistWatermark(snapshot.epoch)
      withLock {
        disposalConfirmed = true
        disposalError = nil
      }
      return (true, snapshot, hadPending)
    } catch {
      withLock {
        disposalConfirmed = false
        disposalError = "历史保存已关闭，但未保存记录未能同步丢弃；重新开启保存前会再次处理，请检查储存空间。"
      }
      return (false, nil, hadPending)
    }
  }
  // Complete any outstanding disposal, coalescing concurrent
  // callers onto one attempt. A refused write leaves disposal
  // unconfirmed with a visible error; the next call retries.
  func ensureDisposalConfirmed() async -> Bool {
    if isDisposalConfirmed { return true }
    let task = withLock { () -> Task<Bool, Never> in
      if let disposalTask { return disposalTask }
      let task = Task<Bool, Never> { [self] in
        let result = await disposeNow()
        withLock { disposalTask = nil }
        return result.success
      }
      disposalTask = task
      return task
    }
    return await task.value
  }
  // Persist-first enqueue. While disposal is unconfirmed the
  // submission first drives disposal to completion; if disposal
  // still fails the token is rejected retryably (never marked
  // stale), so the caller's bounded overflow retains it and only
  // new-generation tokens can land after recovery.
  func enqueue(_ submission: LivePendingSubmission, savingEnabled: Bool) async -> LivePendingEnqueueOutcome {
    guard savingEnabled else {
      return LivePendingEnqueueOutcome(rejectedIDs: [submission.id], error: "历史保存已关闭，未保存。")
    }
    if !isDisposalConfirmed, !(await ensureDisposalConfirmed()) {
      return LivePendingEnqueueOutcome(rejectedIDs: [submission.id],
        error: lastDisposalError ?? "历史保存关闭处理尚未完成，未保存记录已保留待重试。")
    }
    let outcome = await coordinator.enqueue([submission])
    await refreshMirror()
    return outcome
  }
  // Capture the gate against the effective epoch after refreshing
  // the mirror from the coordinator, then evaluate it inside the
  // serial tail when the queued commit would start.
  func captureCommitGate() async -> LivePendingCommitGate {
    await refreshMirror()
    return LivePendingCommitGate(capturedEpoch: effectiveEpoch)
  }
  func enqueueCapturedCommit(
    _ gate: LivePendingCommitGate, candidates: [Entry], context: LivePendingCommitContext
  ) -> Task<LivePendingChunkResult, Never> {
    tail.enqueue { [self] in await evaluateAndCommit(gate, candidates: candidates, context: context) }
  }
  func runCapturedCommit(
    _ gate: LivePendingCommitGate, candidates: [Entry], context: LivePendingCommitContext
  ) async -> LivePendingChunkResult {
    await enqueueCapturedCommit(gate, candidates: candidates, context: context).value
  }
  func commitChunk(_ candidates: [Entry], context: LivePendingCommitContext) async -> LivePendingChunkResult {
    await runCapturedCommit(await captureCommitGate(), candidates: candidates, context: context)
  }
  private func evaluateAndCommit(
    _ gate: LivePendingCommitGate, candidates: [Entry], context: LivePendingCommitContext
  ) async -> LivePendingChunkResult {
    let saving = await context.savingEnabled()
    let allowed = withLock {
      gate.allowedCandidates(candidates, savingEnabled: saving,
        effectiveEpoch: max(mirror.epoch, watermark), mirrorEpoch: mirror.epoch,
        mirrorIDs: mirror.mirrorIDs, disposalConfirmed: disposalConfirmed)
    }
    guard !allowed.isEmpty else { return .failed("待写状态已变化，请重试") }
    let history = await context.loadHistory()
    // Loading history can suspend while saving is disabled or a fence lands.
    let stillSaving = await context.savingEnabled()
    let stillAuthorized: @Sendable () -> Bool = { [self] in
      withLock {
        gate.allowedCandidates(allowed, savingEnabled: true,
          effectiveEpoch: max(mirror.epoch, watermark), mirrorEpoch: mirror.epoch,
          mirrorIDs: mirror.mirrorIDs, disposalConfirmed: disposalConfirmed).count == allowed.count
      }
    }
    guard stillSaving, stillAuthorized() else { return .failed("待写状态已变化，请重试") }
    let historyIDs = Set(history.map(\.id))
    let present = allowed.filter { historyIDs.contains($0.id) }
    let fresh = allowed.filter { !historyIDs.contains($0.id) }
    let (chunk, blocked) = HistoryTools.pendingChunk(candidates: fresh, history: history)
    if chunk.isEmpty {
      if !present.isEmpty { return .committed(present.map(\.id)) }
      if let blocked { return .blocked(blocked.id) }
      return .committed([])
    }
    do {
      let next = try HistoryTools.mergingNew(chunk, into: history)
      if let error = await context.commitHistory(next, history, stillAuthorized) { return .failed(error) }
      return .committed(present.map(\.id) + chunk.map(\.id))
    } catch {
      return .failed(error.localizedDescription)
    }
  }
  // Flush entry gate: an unconfirmed disposal supersedes the
  // flush without touching the coordinator drain loop.
  func flush(
    context: LivePendingCommitContext, force: Bool,
    sleeper: @escaping @Sendable (UInt64) async -> Void
  ) async -> LivePendingFlushOutcome {
    guard isDisposalConfirmed else { return .superseded }
    return await coordinator.flush(force: force,
      commitChunk: { await self.commitChunk($0, context: context) }, sleeper: sleeper)
  }
  func fence(scope: HistoryTools.ClearScope) async throws -> LivePendingSnapshot {
    let snapshot = try await coordinator.fence(scope: scope)
    persistWatermark(snapshot.epoch)
    return snapshot
  }
  func fence(ids: Set<UUID>) async throws -> LivePendingSnapshot {
    let snapshot = try await coordinator.fence(ids: ids)
    persistWatermark(snapshot.epoch)
    return snapshot
  }
  func retryQuarantine() async throws -> LivePendingSnapshot {
    try await coordinator.retryQuarantine()
  }
  func archiveCorrupt() async throws -> LivePendingSnapshot {
    let snapshot = try await coordinator.archiveCorrupt()
    persistWatermark(snapshot.epoch)
    withLock {
      disposalConfirmed = snapshot.epoch >= watermark
      if disposalConfirmed { disposalError = nil }
    }
    return snapshot
  }
}
