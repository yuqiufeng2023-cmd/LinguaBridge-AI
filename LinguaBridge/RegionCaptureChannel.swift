import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// Scene capture evidence is app-scoped, not proof that no other app is
// recording. A missing or unknown state cannot authorize a new capture.
enum RegionSceneCaptureEvidence: CaseIterable { case inactive, active, unknown }
enum RegionSceneCapturePolicy {
  static func permitsIndependentCapture(_ states: [RegionSceneCaptureEvidence]) -> Bool {
    !states.isEmpty && states.allSatisfy { $0 == .inactive }
  }
}

// A foreground live subtitle has a short usefulness window, independent of
// the network transport timeout. The monotonic clock cannot jump with wall time.
// This token does not own or release a worker; actual exit remains the boundary.
struct RegionForegroundRequestDeadline: Equatable {
  static let budget: Duration = .seconds(15)
  let generation: UUID
  let worker: UUID
  let requestCue: UUID?
  let expires: ContinuousClock.Instant
  init(generation: UUID, worker: UUID, now: ContinuousClock.Instant, requestCue: UUID? = nil) {
    self.generation = generation; self.worker = worker; self.requestCue = requestCue
    self.expires = now.advanced(by: Self.budget)
  }
  func permits(generation: UUID, now: ContinuousClock.Instant) -> Bool {
    self.generation == generation && now < expires
  }
  func expired(generation: UUID, now: ContinuousClock.Instant) -> Bool {
    self.generation == generation && now >= expires
  }
  // Grace is for local worker drainage only, never for accepting a late reply.
  // Anchor it to the original cutoff so polling delays cannot extend it.
  static let drainBudget: Duration = .seconds(5)
  enum TimeoutAction: Equatable { case none, retire, waitForExit, stop }
  func timeoutAction(generation: UUID, now: ContinuousClock.Instant,
                     retiring: Bool, validatedLatestCue: UUID?) -> TimeoutAction {
    guard expired(generation: generation, now: now) else { return .none }
    guard now < expires.advanced(by: Self.drainBudget) else { return .stop }
    if retiring { return .waitForExit }
    return RegionForegroundPollPolicy.superseded(requestCue: requestCue,
      latestCue: validatedLatestCue) ? .retire : .stop
  }
}

// Keep only the latest mailbox observation; faster polling never queues OCR or
// bypasses two-frame confirmation. No timer is created per translation request.
enum RegionForegroundPollPolicy {
  static func intervalNanoseconds(enabled: Bool, awaitingConfirmation: Bool, workerActive: Bool) -> UInt64 {
    enabled && (awaitingConfirmation || workerActive) ? 150_000_000 : 300_000_000
  }
  // Called only after the caller validates fresh run, authorization and OCR text.
  static func superseded(requestCue: UUID?, latestCue: UUID?) -> Bool {
    guard let requestCue, let latestCue else { return false }
    return requestCue != latestCue
  }
}

// Distinct writing systems are intentional: the current overlay filter
// cannot safely distinguish arbitrary Latin-to-Latin translated captions.
struct RegionDynamicApplePair: Equatable {
  enum Source: String, CaseIterable {
    case italian = "it-IT", english = "en-US", french = "fr-FR", german = "de-DE", spanish = "es-ES", portuguese = "pt-PT"
    var label: String {
      switch self { case .italian: return "意大利语"; case .english: return "英语"; case .french: return "法语"; case .german: return "德语"; case .spanish: return "西班牙语"; case .portuguese: return "葡萄牙语" }
    }
  }
  enum Target: String, CaseIterable {
    case simplified = "zh-CN", traditional = "zh-TW"
    var label: String { self == .simplified ? "简体中文" : "繁體中文" }
    var appleID: String { self == .simplified ? "zh-Hans" : "zh-Hant" }
  }
  let source: Source
  let target: Target
  var label: String { source.label + " → " + target.label }
  static func resolve(source: String, target: String?) -> Self? {
    // Old 9W mailbox had no target field. No other implicit pair is allowed.
    if source == "it", target == nil { return .init(source: .italian, target: .simplified) }
    guard let source = Source(rawValue: source), let target, let target = Target(rawValue: target) else { return nil }
    return .init(source: source, target: target)
  }
}

// A pack check authorizes only this specific foreground attempt and pair.
struct RegionDynamicPackTicket: Equatable {
  let id = UUID()
  let pair: RegionDynamicApplePair
  func permits(current: Self?, selected: RegionDynamicApplePair?, foregroundReady: Bool) -> Bool {
    current == self && pair == selected && foregroundReady
  }
}

// One atomic configuration and one latest-value mailbox. No frames, audio,
// credentials or transcript history cross the process boundary.
struct RegionCaptureConfig: Codable, Equatable {
  let id: UUID
  let armedAt: TimeInterval
  let x: Double, y: Double, width: Double, height: Double
  let landscape: Bool
  let language: String
  // Optional for compatibility with existing capture configuration.
  var diagnosticsOnly: Bool? = nil
  // Explicit opt-in: run real OCR but publish only completion status.
  var ocrDiagnostic: Bool? = nil
  // Fixed public test phrases only; no arbitrary OCR text leaves the extension.
  var fixtureDiagnostic: Bool? = nil
  // Dynamic PiP wire mode (legacy Apple field names). Cloud is an explicit
  // submode; no endpoint, provider or secret is published to the extension.
  var appleDynamicDiagnostic: Bool? = nil
  var appleDynamicTarget: String? = nil
  var cloudDynamicDiagnostic: Bool? = nil
  // Legacy sessions retain the original cadence. Only an explicit opt-in
  // enables content comparisons in normal and dynamic subtitle modes.
  var contentDeduplication: Bool? = nil
  var isCloudDynamicDiagnostic: Bool { isAppleDynamicDiagnostic && cloudDynamicDiagnostic == true }
  var appleDynamicPair: RegionDynamicApplePair? {
    guard isAppleDynamicDiagnostic else { return nil }
    return RegionDynamicApplePair.resolve(source: language, target: appleDynamicTarget)
  }
  var isAppleDynamicDiagnostic: Bool { isOCRDiagnostic && appleDynamicDiagnostic == true }
  var isFixtureDiagnostic: Bool { isOCRDiagnostic && fixtureDiagnostic == true }
  var isDiagnostic: Bool { diagnosticsOnly == true }
  var isOCRDiagnostic: Bool { isDiagnostic && ocrDiagnostic == true }
  var performsOCR: Bool { !isDiagnostic || isOCRDiagnostic }
  var valid: Bool {
    (cloudDynamicDiagnostic == nil || (isAppleDynamicDiagnostic && appleDynamicTarget != nil)) && (appleDynamicTarget == nil || isAppleDynamicDiagnostic) && (appleDynamicDiagnostic != true || (isOCRDiagnostic && fixtureDiagnostic != true && appleDynamicPair != nil)) && (ocrDiagnostic != true || isDiagnostic) && (fixtureDiagnostic != true || (isOCRDiagnostic && language == "it")) && [armedAt, x, y, width, height].allSatisfy(\.isFinite) && x >= 0 && y >= 0 &&
      width >= 0.05 && height >= 0.05 && x + width <= 1.000000001 && y + height <= 1.000000001 &&
      !language.isEmpty && language.utf8.count <= 32
  }
  func canStart(at now: TimeInterval) -> Bool {
    valid && now.isFinite && now >= armedAt && now - armedAt <= 120
  }
  func visionROI(pixelWidth: Int, pixelHeight: Int) -> CGRect? {
    guard valid, performsOCR, pixelWidth > 0, pixelHeight > 0, pixelWidth != pixelHeight,
      (pixelWidth > pixelHeight) == landscape else { return nil }
    let w = min(width, 1 - x), h = min(height, 1 - y)
    guard w > 0, h > 0 else { return nil }
    return CGRect(x: x, y: 1 - y - h, width: w, height: h)
  }
}
// Best effort only: if the marker is outside the crop or Vision misses it,
// there is no guarantee of identifying a PiP overlay. Never rely on this to
// authorize concurrent capture and preview.
enum RegionOverlayGuard {
  static let marker = "LBPIP6E"
  static func containsMarker(_ text: String) -> Bool {
    guard text.utf8.count <= 4096 else { return false }
    let compact = text.uppercased().unicodeScalars.filter { (65...90).contains($0.value) || (48...57).contains($0.value) }
    return String(String.UnicodeScalarView(compact)).contains(marker)
  }
}
// A closed vocabulary tests OCR -> IPC -> translated-looking PiP without
// exporting arbitrary screen text or claiming to run a translation engine.
enum RegionFixtureCue: String, Codable, CaseIterable {
  case greeting, thanks, arrival
  var source: String {
    switch self { case .greeting: return "Buongiorno"; case .thanks: return "Grazie mille"; case .arrival: return "Il treno è in arrivo" }
  }
  var caption: String {
    switch self { case .greeting: return "早上好"; case .thanks: return "非常感谢"; case .arrival: return "列车即将到站" }
  }
  static func match(_ raw: String) -> Self? {
    guard !RegionOverlayGuard.containsMarker(raw) else { return nil }
    let normalized = RegionFrameStability.normalized(raw)
    return allCases.first { $0.source == normalized }
  }
}
struct RegionFixtureGate {
  private var stability = RegionFrameStability()
  mutating func reset() { stability.reset() }
  mutating func observe(_ raw: String, time: TimeInterval, pts: TimeInterval) -> RegionFixtureCue? {
    guard let cue = RegionFixtureCue.match(raw) else { reset(); return nil }
    return stability.observe(text: cue.source, time: time, pts: pts) != nil ? cue : nil
  }
}
// Only the two conventional apostrophe glyphs inside Latin words are
// interchangeable here. Do not fold case, accents, numbers, quote boundaries,
// primes, other punctuation or visually similar letters. Keep the same key
// at the producer and displayed-feedback boundary; no fuzzy matching.
enum RegionOCRTypography {
  static func canonical(_ raw: String) -> String {
    guard raw.utf8.prefix(RegionCaptureSnapshot.maxTextBytes + 1).count <= RegionCaptureSnapshot.maxTextBytes,
      raw.contains("’") else { return raw }
    let characters = Array(raw)
    func latinLetter(_ character: Character) -> Bool {
      let scalars = String(character).precomposedStringWithCanonicalMapping.unicodeScalars
      guard scalars.count == 1, let scalar = scalars.first else { return false }
      let v = scalar.value
      return ((65...90).contains(v) || (97...122).contains(v) ||
        (0xC0...0x24F).contains(v) || (0x1E00...0x1EFF).contains(v)) &&
        CharacterSet.letters.contains(scalar)
    }
    var result = ""
    result.reserveCapacity(raw.utf8.count)
    for i in characters.indices {
      if characters[i] == "’", i > 0, i + 1 < characters.count,
        latinLetter(characters[i - 1]), latinLetter(characters[i + 1]) {
        result.append("'")
      } else { result.append(characters[i]) }
    }
    return result
  }
}
// Deliberately conservative Latin-source experiment: reject CJK and the
// renderer marker, including mixed OCR containing translated Chinese. This is
// NOT language detection or proof that a partial overlay was excluded.
enum RegionDynamicAppleText {
  static func hasCJK(_ value: String) -> Bool {
    value.unicodeScalars.contains { scalar in
      let v = scalar.value
      return (0x3400...0x9FFF).contains(v) || (0xF900...0xFAFF).contains(v) ||
        (0x20000...0x323AF).contains(v) || (0x3040...0x30FF).contains(v) ||
        (0xAC00...0xD7AF).contains(v)
    }
  }
  static func source(_ raw: String) -> String? {
    guard raw.utf8.count <= 512, !RegionOverlayGuard.containsMarker(raw), !hasCJK(raw) else { return nil }
    let value = RegionOCRTypography.canonical(RegionFrameStability.normalized(raw))
    guard !value.isEmpty, value.utf8.count <= 512, value.unicodeScalars.contains(where: {
      (65...90).contains($0.value) || (97...122).contains($0.value) || (0xC0...0x24F).contains($0.value)
    }) else { return nil }
    return value
  }
  static let maximumTargetCharacters = 240
  static let previewCharacters = 120
  // Keep the historic single-page safety bound independently of the longer
  // dynamic cue. The fallback must itself be safe to display and lease.
  static func preview(_ raw: String) -> String? {
    target(raw, limit: previewCharacters)
  }
  static func target(_ raw: String, limit: Int = maximumTargetCharacters) -> String? {
    guard limit == previewCharacters || limit == maximumTargetCharacters else { return nil }
    let value = RegionFrameStability.normalized(raw)
    guard value.utf8.count <= RegionPiPCaptionLayout.maxUTF8Bytes,
      hasCJK(value), !RegionOverlayGuard.containsMarker(value) else { return nil }
    let bounded = value.count > limit ? String(value.prefix(limit - 1)) + "…" : value
    guard hasCJK(bounded), !RegionOverlayGuard.containsMarker(bounded) else { return nil }
    // Long cues are only admitted if a conservative, Chinese-containing
    // abbreviated display is also available when layout or pagination fails.
    if limit > previewCharacters, bounded.count > previewCharacters,
      preview(bounded) == nil { return nil }
    return bounded
  }
}
struct RegionDynamicAppleCue: Equatable {
  let run: RegionCaptureRun
  let cueID: UUID
  let source: String
  static func current(_ snapshot: RegionCaptureSnapshot?, config: RegionCaptureConfig, now: TimeInterval) -> Self? {
    guard config.valid, config.isAppleDynamicDiagnostic, let snapshot,
      snapshot.current(for: config, now: now), snapshot.state == .running,
      snapshot.hasStableEvidence(armedAt: config.armedAt), let run = snapshot.run,
      let cueID = snapshot.cueID, let source = RegionDynamicAppleText.source(snapshot.text) else { return nil }
    return .init(run: run, cueID: cueID, source: source)
  }
}
struct RegionDynamicAppleCaption: Equatable {
  let cue: RegionDynamicAppleCue
  let text: String
}
// Latest-only, single worker. Cancellation never frees the in-flight slot;
// only the matching completion does. Cache admission is separate from cue identity.
struct RegionDynamicAppleGate {
  struct Work: Equatable { let id: UUID; let generation: UUID; let cue: RegionDynamicAppleCue }
  private(set) var selected: RegionDynamicAppleCue?
  private(set) var pending: Work?
  private(set) var caption: RegionDynamicAppleCaption?
  private var attempted = false
  private var generation = UUID()
  @discardableResult mutating func select(_ cue: RegionDynamicAppleCue?) -> Bool {
    guard selected != cue else { return false }
    selected = cue; caption = nil; attempted = false; generation = UUID()
    return true
  }
  var canBegin: Bool { pending == nil && !attempted && selected != nil }
  mutating func begin() -> Work? {
    guard canBegin, let selected else { return nil }
    let work = Work(id: UUID(), generation: generation, cue: selected)
    pending = work; attempted = true; return work
  }
  @discardableResult mutating func finish(_ work: Work, result: String?, current: RegionDynamicAppleCue?) -> Bool {
    guard pending == work else { return false }
    pending = nil
    guard generation == work.generation, selected == work.cue, current == work.cue, let result,
      let text = RegionDynamicAppleText.target(result) else { return false }
    caption = .init(cue: work.cue, text: text); return true
  }
  // A reused translation is always attached to the *new* cue identity, never
  // the old displayed caption. Keep the same authorization boundary as finish.
  @discardableResult mutating func reuse(_ result: String, current: RegionDynamicAppleCue?) -> Bool {
    guard pending == nil, !attempted, let selected, current == selected,
      let text = RegionDynamicAppleText.target(result) else { return false }
    attempted = true; caption = .init(cue: selected, text: text); return true
  }
  func authorizes(_ work: Work, current: RegionDynamicAppleCue?) -> Bool {
    pending == work && generation == work.generation && selected == work.cue && current == work.cue
  }
  func visible(current: RegionDynamicAppleCue?) -> RegionDynamicAppleCaption? {
    guard let caption, selected == current, caption.cue == current else { return nil }
    return caption
  }
}
// Owned by one host driver, whose engine/credentials/language pair are immutable.
// Never persisted or sent to the extension. A run change purges all entries.
// Exact normalized-source keys (no fuzzy matching); bounded LRU with absolute TTL.
struct RegionDynamicReusePolicy {
  static let capacity = 64
  // UTF-8 payload budget, not the allocator/RSS footprint.
  static let maxBytes = 64 * 1024
  static let lifetime: TimeInterval = 300
  static let cloudStartInterval: TimeInterval = 1
  private struct Entry {
    let source: String
    let text: String
    let created: TimeInterval
    let bytes: Int
  }
  private var entries: [Entry] = []
  private var run: RegionCaptureRun?
  private var lastTime: TimeInterval?
  private var lastCloudStart: TimeInterval?
  var count: Int { entries.count }
  private(set) var bytes = 0
  mutating func clearCache() { entries.removeAll(); bytes = 0; run = nil }
  private mutating func observe(_ now: TimeInterval) -> Bool {
    guard now.isFinite, now >= 0, lastTime.map({ now >= $0 }) ?? true else {
      clearCache(); return false
    }
    lastTime = now
    // Expiry does not necessarily follow LRU order (hits move entries).
    entries.removeAll { now - $0.created >= Self.lifetime }
    bytes = entries.reduce(0) { $0 + $1.bytes }
    return true
  }
  mutating func tick(now: TimeInterval, activeRun: RegionCaptureRun?) {
    guard observe(now) else { return }
    if let activeRun, run != activeRun { clearCache(); run = activeRun }
  }
  private mutating func prepare(_ cue: RegionDynamicAppleCue, now: TimeInterval) -> Bool {
    guard observe(now), RegionDynamicAppleText.source(cue.source) == cue.source else { return false }
    if run != cue.run { clearCache(); run = cue.run }
    return true
  }
  mutating func lookup(_ cue: RegionDynamicAppleCue, now: TimeInterval) -> String? {
    guard prepare(cue, now: now), let index = entries.firstIndex(where: { $0.source == cue.source }) else { return nil }
    let hit = entries.remove(at: index); entries.append(hit)
    return hit.text
  }
  mutating func remember(_ caption: RegionDynamicAppleCaption, now: TimeInterval) {
    guard prepare(caption.cue, now: now), RegionDynamicAppleText.target(caption.text) == caption.text else { return }
    let weight = caption.cue.source.utf8.count + caption.text.utf8.count
    guard weight <= Self.maxBytes else { return }
    if let index = entries.firstIndex(where: { $0.source == caption.cue.source }) {
      bytes -= entries.remove(at: index).bytes
    }
    while entries.count >= Self.capacity || bytes > Self.maxBytes - weight {
      bytes -= entries.removeFirst().bytes
    }
    entries.append(.init(source: caption.cue.source, text: caption.text, created: now, bytes: weight))
    bytes += weight
  }
  // Rate limit *admissions*, not completions, and do not reset on pauses or
  // cache eviction. This is not a provider quota or a monetary spending cap.
  mutating func admit(cloud: Bool, now: TimeInterval) -> Bool {
    guard observe(now) else { return false }
    guard cloud else { return true }
    if let lastCloudStart, now - lastCloudStart < Self.cloudStartInterval { return false }
    lastCloudStart = now; return true
  }
}
// Single immutable raster for one exact authorized dynamic caption, or the
// non-sensitive waiting placeholder. Pixel reuse never authorizes rendering.
// A different cue identity invalidates the raster even for identical text.
struct RegionDynamicRasterCache<Raster> {
  private(set) var caption: RegionDynamicAppleCaption?
  private var raster: Raster?
  private var rasterText: String?
  @discardableResult mutating func select(_ next: RegionDynamicAppleCaption?) -> Bool {
    guard caption != next else { return false }
    caption = next; invalidateImage(); return true
  }
  mutating func clear() { caption = nil; invalidateImage() }
  mutating func invalidateImage() { raster = nil; rasterText = nil }
  mutating func image(text: String? = nil, make: (String) -> Raster?) -> Raster? {
    let value = text ?? caption?.text ?? "等待有效字幕"
    if rasterText == value, let raster { return raster }
    raster = nil; rasterText = nil
    raster = make(value)
    if raster != nil { rasterText = value }
    return raster
  }
}
// A short-lived digest of the *displayed* foreground caption. No clear text
// crosses the channel here. Session salting is not encryption or secrecy:
// short predictable captions may still be guessed by a reader of the App Group.
struct RegionFeedbackLease: Codable, Equatable {
  static let lifetime: TimeInterval = 15
  let sessionID: UUID
  let rendererID: UUID
  let created: TimeInterval
  let digest: String
  static func key(_ raw: String) -> String {
    let normalized = RegionOCRTypography.canonical(RegionFrameStability.normalized(raw))
    let scalars = Array(normalized.unicodeScalars)
    func unspaced(_ scalar: Unicode.Scalar) -> Bool {
      let v = scalar.value
      return (0x3400...0x4DBF).contains(v) || (0x4E00...0x9FFF).contains(v) ||
        (0x20000...0x2EBEF).contains(v) || (0x30000...0x323AF).contains(v) ||
        (0x3041...0x3096).contains(v) || (0x30A1...0x30FA).contains(v)
    }
    var result = String.UnicodeScalarView()
    for i in scalars.indices {
      if scalars[i].value == 32, i > 0, i + 1 < scalars.count,
         unspaced(scalars[i - 1]), unspaced(scalars[i + 1]) { continue }
      result.append(scalars[i])
    }
    return String(result)
  }
  private static let hexDigits = Array("0123456789abcdef".utf8)
  static func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
    var output = [UInt8]()
    output.reserveCapacity(64)
    for byte in bytes {
      output.append(hexDigits[Int(byte >> 4)])
      output.append(hexDigits[Int(byte & 15)])
    }
    return String(decoding: output, as: UTF8.self)
  }
  static func nativeDigest(sessionID: UUID, text: String) -> String? {
    let canonical = key(text)
    guard !canonical.isEmpty else { return nil }
    #if canImport(CryptoKit)
    return hex(CryptoKit.SHA256.hash(data: Data((sessionID.uuidString + ":" + canonical).utf8)))
    #else
    return nil // No noncryptographic production fallback.
    #endif
  }
  var valid: Bool {
    created.isFinite && created >= 0 && digest.utf8.count == 64 &&
      digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
  }
  func fresh(session: UUID, uptime: TimeInterval) -> Bool {
    valid && sessionID == session && uptime.isFinite && uptime >= created && uptime - created < Self.lifetime
  }
}
// Keep the joined OCR result within the existing mailbox budget before
// copying or joining candidates. A rejected result is never a partial cue.
enum RegionOCRTextCollector {
  static let observationLimit = 40
  static func collect(count: Int, requireComplete: Bool,
                      candidate: (Int) -> String?) -> String? {
    guard count >= 0, !requireComplete || count <= observationLimit else { return nil }
    var lines: [String] = []
    var remaining = RegionCaptureSnapshot.maxTextBytes
    for index in 0..<min(count, observationLimit) {
      guard let line = candidate(index) else {
        if requireComplete { return nil }
        continue
      }
      let separator = lines.isEmpty ? 0 : 1
      guard remaining >= separator else { return nil }
      let available = remaining - separator
      // Inspect at most the remaining budget plus one byte, even if a
      // native candidate is unexpectedly large. No Unicode truncation.
      let bytes = line.utf8.prefix(available + 1).count
      guard bytes <= available else { return nil }
      remaining = available - bytes
      lines.append(line)
    }
    return lines.joined(separator: "\n")
  }
}
// Evidence of two genuinely distinct OCR frames, generated in the capture
// process (not by repeatedly polling the mailbox). No historical text retained.
struct RegionFrameStability {
  static let maxGap: TimeInterval = 2
  private var previousText = ""
  private var previousTime: TimeInterval?
  private var previousPTS: TimeInterval?
  private(set) var cueID: UUID?
  private(set) var awaitingConfirmation = false
  static func normalized(_ raw: String) -> String {
    guard raw.utf8.count <= RegionCaptureSnapshot.maxTextBytes else { return "" }
    let normalized = raw.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    // NFC can expand some Unicode scalars. Bound the final identity as well.
    return normalized.utf8.count <= RegionCaptureSnapshot.maxTextBytes ? normalized : ""
  }
  mutating func reset() { previousText = ""; previousTime = nil; previousPTS = nil; cueID = nil; awaitingConfirmation = false }
  mutating func observe(text: String, time: TimeInterval, pts: TimeInterval) -> TimeInterval? {
    let source = Self.normalized(text)
    guard !source.isEmpty, !RegionOverlayGuard.containsMarker(text), time.isFinite, pts.isFinite else { reset(); return nil }
    let match: TimeInterval?
    if let old = previousTime, let oldPTS = previousPTS {
      guard time > old, pts > oldPTS else { reset(); return nil }
      match = source == previousText && time - old <= Self.maxGap && pts - oldPTS <= Self.maxGap ? old : nil
    } else { match = nil }
    if match == nil || cueID == nil { cueID = UUID() }
    previousText = source; previousTime = time; previousPTS = pts
    awaitingConfirmation = match == nil
    return match
  }
}
// A session may span multiple pauses. Latest-only IPC can overwrite the pause
// before the host polls, so approval must be scoped to one uninterrupted run.
struct RegionCaptureRun: Equatable {
  let sessionID: UUID
  let segmentID: UUID
  func allows(_ snapshot: RegionCaptureSnapshot?, for config: RegionCaptureConfig, now: TimeInterval) -> Bool {
    guard !config.isDiagnostic, let snapshot else { return false }
    return snapshot.run == self && snapshot.state == .running && snapshot.current(for: config, now: now)
  }
}
struct RegionCaptureSnapshot: Codable, Equatable {
  enum State: String, Codable { case running, paused, wrongOrientation, unavailable, overlayDetected, stopped }
  let id: UUID
  let time: TimeInterval
  let state: State
  let text: String
  // Optional for compatibility with the earlier mailbox. Missing evidence
  // means the reader must observe two distinct snapshots itself.
  var previousMatchingTime: TimeInterval? = nil
  // True only for a diagnostic video callback, never a lifecycle event.
  var diagnosticFrame: Bool? = nil
  // Legacy mailboxes remain readable for diagnosis but cannot grant translation.
  var segmentID: UUID? = nil
  // Producer-owned identity for one uninterrupted sampled text cue.
  var cueID: UUID? = nil
  // True only after Vision actually completes in the status-only probe.
  var diagnosticOCRCompleted: Bool? = nil
  var fixtureCue: RegionFixtureCue? = nil
  var run: RegionCaptureRun? {
    segmentID.map { RegionCaptureRun(sessionID: id, segmentID: $0) }
  }
  static let maxTextBytes = 4096
  func hasStableEvidence(armedAt: TimeInterval) -> Bool {
    guard state == .running, !RegionFrameStability.normalized(text).isEmpty,
      let previousMatchingTime, previousMatchingTime.isFinite, time.isFinite,
      previousMatchingTime >= armedAt, time > previousMatchingTime,
      time - previousMatchingTime <= RegionFrameStability.maxGap else { return false }
    return !RegionOverlayGuard.containsMarker(text)
  }
  func current(for config: RegionCaptureConfig, now: TimeInterval) -> Bool {
    id == config.id && time.isFinite && now.isFinite && time >= config.armedAt &&
      now >= time && now - time <= 4 && text.utf8.count <= Self.maxTextBytes &&
      (state == .running || text.isEmpty) &&
      compatible(with: config) &&
      (previousMatchingTime == nil || hasStableEvidence(armedAt: config.armedAt))
  }
  func compatible(with config: RegionCaptureConfig) -> Bool {
    if config.isAppleDynamicDiagnostic {
      guard config.valid, fixtureCue == nil, diagnosticFrame != true || state == .running else { return false }
      if diagnosticFrame == true {
        guard diagnosticOCRCompleted == true, segmentID != nil else { return false }
        if text.isEmpty { return cueID == nil && previousMatchingTime == nil }
        return cueID != nil && previousMatchingTime != nil && RegionDynamicAppleText.source(text) == text
      }
      return text.isEmpty && previousMatchingTime == nil && cueID == nil && diagnosticOCRCompleted == nil
    }
    if config.isDiagnostic {
      guard text.isEmpty, previousMatchingTime == nil, cueID == nil,
        diagnosticFrame != true || state == .running else { return false }
      guard fixtureCue == nil || (config.isFixtureDiagnostic && diagnosticFrame == true && diagnosticOCRCompleted == true && segmentID != nil) else { return false }
      if config.isOCRDiagnostic {
        return diagnosticFrame == true ? diagnosticOCRCompleted == true : diagnosticOCRCompleted == nil
      }
      return diagnosticOCRCompleted == nil
    }
    return fixtureCue == nil && diagnosticFrame == nil && diagnosticOCRCompleted == nil && (cueID == nil || (state == .running && !RegionFrameStability.normalized(text).isEmpty))
  }
}
// Resolve once per broadcast. Use the spelling returned by Vision and never
// substitute a different language (or the other Chinese writing system).
enum RegionOCRLanguagePlan: Equatable {
  enum Level: Equatable { case fast, accurate }
  case automatic
  case fast(String)
  case accurate(String)
  case bilingual(Level, source: String, target: String)

  static func resolve(for config: RegionCaptureConfig, supported: (Level) -> [String]?) -> Self? {
    guard config.valid, config.performsOCR else { return nil }
    if config.language == "auto" { return .automatic }
    // Missing capabilities are inconclusive. Keep the existing fast request
    // for the original language if either required probe fails.
    guard let fast = supported(.fast), !fast.isEmpty else { return .fast(config.language) }
    let fastSource = match(config.language, in: fast)
    // Dynamic PiP is the only mode that may see its own Chinese translation.
    // Ask Vision to recognize the original language first and the selected
    // Chinese script second, so the existing CJK rejection can see the overlay.
    // Probe once per level; do not perform a second OCR or change other modes.
    if let pair = config.appleDynamicPair {
      if let source = fastSource, let target = match(pair.target.rawValue, in: fast) {
        return .bilingual(.fast, source: source, target: target)
      }
      if let accurate = supported(.accurate), !accurate.isEmpty {
        if let source = match(config.language, in: accurate) {
          if let target = match(pair.target.rawValue, in: accurate) {
            return .bilingual(.accurate, source: source, target: target)
          }
          if fastSource == nil { return .accurate(source) }
        }
        return fastSource.map(Self.fast)
      }
      return .fast(fastSource ?? config.language)
    }
    if let code = fastSource { return .fast(code) }
    guard let accurate = supported(.accurate), !accurate.isEmpty else { return .fast(config.language) }
    if let code = match(config.language, in: accurate) { return .accurate(code) }
    return nil
  }

  private static func match(_ requested: String, in supported: [String]) -> String? {
    func tag(_ raw: String) -> String { raw.lowercased().replacingOccurrences(of: "_", with: "-") }
    let wanted = tag(requested)
    if let exact = supported.first(where: { tag($0) == wanted }) { return exact }
    guard let language = wanted.split(separator: "-", omittingEmptySubsequences: false).first,
          (2...3).contains(language.utf8.count),
          language.utf8.allSatisfy({ (97...122).contains($0) }) else { return nil }
    if language == "zh" {
      func script(_ code: String) -> String? {
        if code == "zh-cn" || code == "zh-hans" || code.hasPrefix("zh-hans-") { return "hans" }
        if code == "zh-tw" || code == "zh-hant" || code.hasPrefix("zh-hant-") { return "hant" }
        return nil
      }
      guard let wantedScript = script(wanted) else { return nil }
      return supported.first { script(tag($0)) == wantedScript }
    }
    // The app's other source IDs are language + region. Prefer a generic
    // code before another region, e.g. "pt" before "pt-BR" for "pt-PT".
    if let generic = supported.first(where: { tag($0) == language }) { return generic }
    return supported.first { tag($0).hasPrefix(language + "-") }
  }

  var minimumInterval: TimeInterval {
    // Accurate recognition can cost substantially more per frame. Keep
    // consecutive observations within the existing two-second stability gap.
    switch self {
    case .accurate, .bilingual(.accurate, source: _, target: _): return 1
    default: return RegionCaptureWorkGate.interval
    }
  }
}

// Serial ReplayKit callbacks: bound OCR work even when processing is slow.
// A cooldown after expensive work leaves headroom for the system capture pool.
struct RegionCaptureWorkGate {
  static let interval: TimeInterval = 0.5
  static let cooldown: TimeInterval = 0.25
  // Only a real, nonempty first observation can request this faster cadence.
  // Keep the existing cooldown; unknown/custom intervals are never shortened.
  static func effectiveInterval(_ minimumInterval: TimeInterval, confirmationPending: Bool) -> TimeInterval {
    guard minimumInterval.isFinite, minimumInterval >= 0 else { return .nan }
    if confirmationPending {
      if minimumInterval == interval { return 0.375 }
      if minimumInterval == 1 { return 0.75 }
    }
    return max(interval, minimumInterval)
  }
  private var lastStart: TimeInterval?
  private var lastFinish: TimeInterval?
  mutating func reset() { lastStart = nil; lastFinish = nil }
  func canBegin(at now: TimeInterval, minimumInterval: TimeInterval = Self.interval, confirmationPending: Bool = false) -> Bool {
    let spacing = Self.effectiveInterval(minimumInterval, confirmationPending: confirmationPending)
    return now.isFinite && now >= 0 && spacing.isFinite &&
      (lastStart.map { now >= $0 && now - $0 >= spacing } ?? true) &&
      (lastFinish.map { now >= $0 && now - $0 >= Self.cooldown } ?? true)
  }
  mutating func begin(at now: TimeInterval, minimumInterval: TimeInterval = Self.interval, confirmationPending: Bool = false) -> Bool {
    guard canBegin(at: now, minimumInterval: minimumInterval, confirmationPending: confirmationPending) else { return false }
    lastStart = now
    return true
  }
  mutating func finish(at now: TimeInterval) {
    guard let lastStart, now.isFinite, now >= lastStart else { return }
    lastFinish = max(lastFinish ?? now, now)
  }
}
// Duplicate timestamps are not OCR attempts. Keep liveness checks bounded
// independently, without consuming the next real frame's OCR slot.
struct RegionCaptureFrameGate {
  enum Admission: Equatable { case skip, validateOnly, unavailable, process }
  private var work = RegionCaptureWorkGate()
  private var lastPTS: TimeInterval?
  private var lastValidation: TimeInterval?
  mutating func reset() { work.reset(); lastPTS = nil; lastValidation = nil }
  mutating func admit(at now: TimeInterval, pts: TimeInterval, paused: Bool,
                      minimumInterval: TimeInterval = RegionCaptureWorkGate.interval, confirmationPending: Bool = false) -> Admission {
    let accelerate = confirmationPending && !paused && pts.isFinite && (lastPTS.map { pts > $0 } ?? false)
    guard work.canBegin(at: now, minimumInterval: minimumInterval, confirmationPending: accelerate),
      lastValidation.map({ now >= $0 }) ?? true else { return .skip }
    if !paused, pts.isFinite, pts == lastPTS {
      guard lastValidation.map({ now - $0 >= max(RegionCaptureWorkGate.interval, minimumInterval) }) ?? true else { return .skip }
      lastValidation = now
      return .validateOnly
    }
    guard work.begin(at: now, minimumInterval: minimumInterval, confirmationPending: accelerate) else { return .skip }
    lastValidation = now
    if paused { return .validateOnly }
    guard pts.isFinite else { return .unavailable }
    let backwards = lastPTS.map { pts < $0 } ?? false
    lastPTS = pts
    return backwards ? .unavailable : .process
  }
  mutating func finish(at now: TimeInterval) { work.finish(at: now) }
}

// P2-E: explicit bounded frame gate between frame producers and consumers.
// Region subtitles only ever need the newest frame: one frame may be in
// flight and one may wait behind it. Any deeper backlog would only make the
// displayed subtitle lag behind the picture, so the default capacity is 2
// and overflow drops the OLDEST queued frame (counted in droppedCount)
// instead of delaying fresh evidence. The queue stores frame metadata or
// immutable snapshot values only; it never retains a pixel buffer, so the
// ReplayKit buffer lifetime stays inside its original callback.
struct RegionFrameMeta: Equatable {
  let sequence: UInt64
  let timestamp: TimeInterval
  let pts: TimeInterval
  init(sequence: UInt64, timestamp: TimeInterval, pts: TimeInterval = .nan) {
    self.sequence = sequence; self.timestamp = timestamp; self.pts = pts
  }
}
struct RegionFrameGate<Frame: Equatable>: Equatable {
  enum OfferResult: Equatable {
    case accepted
    case acceptedDroppingOldest(Frame)
  }
  let capacity: Int
  private(set) var droppedCount = 0
  private var queue: [Frame] = []
  init(capacity: Int = 2) { self.capacity = max(1, capacity) }
  var count: Int { queue.count }
  var isEmpty: Bool { queue.isEmpty }
  var peek: Frame? { queue.first }
  mutating func offer(_ frame: Frame) -> OfferResult {
    queue.append(frame)
    guard queue.count > capacity else { return .accepted }
    let dropped = queue.removeFirst()
    droppedCount += 1
    return .acceptedDroppingOldest(dropped)
  }
  mutating func next() -> Frame? {
    queue.isEmpty ? nil : queue.removeFirst()
  }
  // Consumer-side drain for subtitle work: only the newest queued frame is
  // still useful, so superseded frames are discarded and counted as drops.
  mutating func nextNewest() -> Frame? {
    guard let newest = queue.last else { return nil }
    droppedCount += queue.count - 1
    queue.removeAll()
    return newest
  }
  // Stop/pause cleanup: queued frames are discarded but droppedCount stays
  // readable for diagnostics. reset() additionally zeroes the counter for a
  // brand-new session.
  mutating func clear() { queue.removeAll() }
  mutating func reset() { queue.removeAll(); droppedCount = 0 }
}

// P2-E: broadcast lifecycle state shared through the App Group mailbox.
// The extension writes running/paused/finished with a wall-clock timestamp
// from its ReplayKit callbacks; the host reads it on its next poll. iOS does
// not promise instant delivery to a backgrounded host, so consumers must
// treat this as "latest known state", never as a live push channel.
enum RegionBroadcastState: String, Codable, Equatable {
  case running, paused, finished
  var label: String {
    switch self {
    case .running: return "运行中"
    case .paused: return "已暂停"
    case .finished: return "已结束"
    }
  }
  static func from(snapshotState: RegionCaptureSnapshot.State) -> RegionBroadcastState {
    switch snapshotState {
    case .paused: return .paused
    case .stopped: return .finished
    case .running, .wrongOrientation, .unavailable, .overlayDetected: return .running
    }
  }
}
struct RegionBroadcastStatus: Codable, Equatable {
  let sessionID: UUID
  let state: RegionBroadcastState
  let time: TimeInterval
  var segmentID: UUID? = nil
  var valid: Bool { time.isFinite && time >= 0 }
}
enum RegionBroadcastTransition {
  // A finished broadcast can never resume in place: returning to running
  // requires a freshly armed session. Same-state republishes are legal
  // no-ops so heartbeat-style writes cannot wedge the channel.
  static func isLegal(from: RegionBroadcastState?, to: RegionBroadcastState) -> Bool {
    guard let from else { return to == .running || to == .finished }
    switch (from, to) {
    case (.running, .running), (.running, .paused), (.running, .finished),
         (.paused, .running), (.paused, .paused), (.paused, .finished),
         (.finished, .finished):
      return true
    case (.finished, .running), (.finished, .paused):
      return false
    }
  }
}
struct RegionBroadcastStateTracker: Equatable {
  enum Change: Equatable { case none, started, paused, resumed, finished, updated }
  private(set) var current: RegionBroadcastStatus?
  var state: RegionBroadcastState? { current?.state }
  mutating func reset() { current = nil }
  @discardableResult mutating func apply(_ next: RegionBroadcastStatus) -> Change {
    guard next.valid else { return .none }
    guard let current else {
      guard RegionBroadcastTransition.isLegal(from: nil, to: next.state) else { return .none }
      self.current = next
      return next.state == .finished ? .finished : .started
    }
    guard next.sessionID == current.sessionID, next.time >= current.time,
      RegionBroadcastTransition.isLegal(from: current.state, to: next.state) else { return .none }
    if next == current { return .none }
    let change: Change
    switch (current.state, next.state) {
    case (.running, .paused): change = .paused
    case (.paused, .running): change = .resumed
    case (_, .finished): change = .finished
    default: change = .updated
    }
    self.current = next
    return change
  }
}

// P2-E: formal four-state product status for cross-app PiP subtitles.
// 未启动 (nothing armed), 运行中 (frames/subtitles flowing), 已暂停
// (broadcast or PiP playback paused), 已结束 (broadcast or PiP ended and
// the session must be started again).
enum RegionCrossAppCaptionState: Equatable {
  case notStarted, running, paused, ended
  var label: String {
    switch self {
    case .notStarted: return "未启动"
    case .running: return "运行中"
    case .paused: return "已暂停"
    case .ended: return "已结束"
    }
  }
  static func derive(active: Bool, playing: Bool, sessionExists: Bool,
                     ended: Bool, broadcast: RegionBroadcastState?) -> RegionCrossAppCaptionState {
    if ended || broadcast == .finished { return .ended }
    if broadcast == .paused { return .paused }
    if active { return playing ? .running : .paused }
    // Host inactive (app backgrounded) but the broadcast session is live:
    // a paused PiP must still read paused, not running.
    if sessionExists && broadcast == .running { return playing ? .running : .paused }
    return .notStarted
  }
}

// P2-E: normalized crop presets for the region calibration UI. Rects use
// top-left normalized coordinates in 0...1, matching RegionCaptureConfig.
// bottomSubtitle mirrors the screenshot calibration default
// (width 0.90, height 0.16, horizontal 0.5, vertical 0.82).
enum RegionCropPreset: String, CaseIterable, Equatable {
  case fullScreen, topHalf, bottomHalf, bottomSubtitle
  var label: String {
    switch self {
    case .fullScreen: return "全屏"
    case .topHalf: return "上半屏"
    case .bottomHalf: return "下半屏"
    case .bottomSubtitle: return "底部字幕"
    }
  }
  var rect: CGRect { Self.presetRect(self) }
  static func presetRect(_ preset: RegionCropPreset) -> CGRect {
    let raw: CGRect
    switch preset {
    case .fullScreen: raw = CGRect(x: 0, y: 0, width: 1, height: 1)
    case .topHalf: raw = CGRect(x: 0, y: 0, width: 1, height: 0.5)
    case .bottomHalf: raw = CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
    case .bottomSubtitle: raw = CGRect(x: 0.05, y: 0.6888, width: 0.90, height: 0.16)
    }
    return clamped(raw)
  }
  static func clamped(_ rect: CGRect) -> CGRect {
    func unit(_ value: CGFloat, fallback: CGFloat) -> CGFloat {
      value.isFinite ? min(1, max(0, value)) : fallback
    }
    let x = unit(rect.minX, fallback: 0), y = unit(rect.minY, fallback: 0)
    // A nonfinite origin must not inflate a finite size to the full screen.
    let width = rect.width.isFinite ? min(max(rect.width, 0), 1 - x) : 1 - x
    let height = rect.height.isFinite ? min(max(rect.height, 0), 1 - y) : 1 - y
    return CGRect(x: x, y: y, width: width, height: height)
  }
}
// A raw buffer uses top-left coordinates. The incoming crop is in the
// oriented Core Image (bottom-left) space. Include every intersecting pixel.
struct RegionPixelWindow: Equatable {
  let width, height: Int
  let orientation: UInt32
  let x, y: Range<Int>
  static let byteLimit = 4 * 1024 * 1024

  init?(width: Int, height: Int, orientation: UInt32, extent: CGRect, crop: CGRect) {
    guard (2...8192).contains(width), (2...8192).contains(height),
      (1...8).contains(orientation) else { return nil }
    let w = orientation <= 4 ? width : height
    let h = orientation <= 4 ? height : width
    guard extent == CGRect(x: 0, y: 0, width: w, height: h),
      [crop.minX, crop.minY, crop.maxX, crop.maxY].allSatisfy(\.isFinite),
      crop.width >= 2, crop.height >= 2, extent.contains(crop) else { return nil }
    let u = Int(floor(crop.minX))..<Int(ceil(crop.maxX))
    let v = (h - Int(ceil(crop.maxY)))..<(h - Int(floor(crop.minY)))
    let flipU = (w - u.upperBound)..<(w - u.lowerBound)
    let flipV = (h - v.upperBound)..<(h - v.lowerBound)
    switch orientation {
    case 1: (x, y) = (u, v)
    case 2: (x, y) = (flipU, v)
    case 3: (x, y) = (flipU, flipV)
    case 4: (x, y) = (u, flipV)
    case 5: (x, y) = (v, u)
    case 6: (x, y) = (v, flipU)
    case 7: (x, y) = (flipV, flipU)
    case 8: (x, y) = (flipV, u)
    default: return nil
    }
    self.width = width; self.height = height; self.orientation = orientation
  }

  struct Plane {
    let width, height, bytesPerPixel: Int
    let x, y: Range<Int>
    var byteCount: Int { x.count * y.count * bytesPerPixel }

    // Stride padding never participates. The caller owns a read lock covering
    // this whole synchronous operation. No row or base address escapes.
    func visit(base: UnsafeRawPointer?, stride: Int, width: Int, height: Int,
               update: (UnsafeRawBufferPointer) -> Void) -> Bool {
      guard let base, width == self.width, height == self.height,
        (1...8192).contains(width), (1...8192).contains(height),
        [1, 2, 4].contains(bytesPerPixel),
        x.lowerBound >= 0, x.upperBound <= width, !x.isEmpty,
        y.lowerBound >= 0, y.upperBound <= height, !y.isEmpty,
        stride >= width * bytesPerPixel, stride <= 65536,
        byteCount <= RegionPixelWindow.byteLimit else { return false }
      // No padding or horizontal margins: the selected rows are contiguous.
      if x.lowerBound == 0 && x.upperBound == width && stride == width * bytesPerPixel {
        update(UnsafeRawBufferPointer(start: base.advanced(by: y.lowerBound * stride), count: byteCount))
        return true
      }
      for row in y {
        let start = base.advanced(by: row * stride + x.lowerBound * bytesPerPixel)
        update(UnsafeRawBufferPointer(start: start, count: x.count * bytesPerPixel))
      }
      return true
    }
  }

  var bgra: Plane { Plane(width: width, height: height, bytesPerPixel: 4, x: x, y: y) }
  var luma: Plane { Plane(width: width, height: height, bytesPerPixel: 1, x: x, y: y) }
  var chroma: Plane {
    // Interleaved CbCr: include both bytes of each touched 2x2 block.
    func half(_ r: Range<Int>) -> Range<Int> { (r.lowerBound / 2)..<((r.upperBound + 1) / 2) }
    return Plane(width: (width + 1) / 2, height: (height + 1) / 2,
                 bytesPerPixel: 2, x: half(x), y: half(y))
  }
}

// Never retain a frame, manufacture stability evidence or chain two skips.
// Admitted callbacks remain rate-limited by RegionCaptureFrameGate.
struct RegionContentGate {
  struct Signature: Equatable {
    let window: RegionPixelWindow
    let format: UInt32
    let digest: Data
  }
  struct Sample {
    let run: RegionCaptureRun
    let time, uptime, pts: TimeInterval
    var valid: Bool { time.isFinite && uptime.isFinite && uptime >= 0 && pts.isFinite }
    func follows(_ prior: Sample) -> Bool {
      func near(_ delta: TimeInterval) -> Bool { delta > 0 && delta <= 0.75 }
      return run == prior.run && near(time - prior.time) &&
        near(uptime - prior.uptime) && near(pts - prior.pts)
    }
  }
  private struct Anchor {
    let sample: Sample
    let signature: Signature
    let feedbackDigest: String
  }
  private var anchor: Anchor?
  var hasAnchor: Bool { anchor != nil }
  static func enabled(_ config: RegionCaptureConfig, plan: RegionOCRLanguagePlan) -> Bool {
    config.contentDeduplication == true && config.valid &&
      (!config.isDiagnostic || config.isAppleDynamicDiagnostic) &&
      plan.minimumInterval == RegionCaptureWorkGate.interval
  }
  // Only back off the optional comparison work. OCR admission and the
  // producer's two-frame evidence remain entirely independent of this timer.
  private var misses = 0
  private var resumeAt: TimeInterval?
  private var previous: Sample?

  mutating func reset() {
    anchor = nil
    misses = 0
    resumeAt = nil
    previous = nil
  }

  mutating func record(_ sample: Sample, signature: @autoclosure () -> Signature?,
                       matchingTime: TimeInterval?, feedbackDigest: String?) {
    anchor = nil
    guard sample.valid, let matchingTime, matchingTime.isFinite, matchingTime < sample.time,
      sample.time - matchingTime <= RegionFrameStability.maxGap,
      let feedbackDigest, feedbackDigest.utf8.count == 64 else { reset(); return }
    // A missed comparison can be followed by a successful OCR of the same
    // words. Don't immediately re-seed on that callback while backing off.
    if let resumeAt, sample.uptime < resumeAt { return }
    guard let current = signature(), current.digest.count == 32 else { reset(); return }
    resumeAt = nil
    anchor = Anchor(sample: sample, signature: current, feedbackDigest: feedbackDigest)
  }

  // Consult time and ownership BEFORE touching pixel memory. Every real
  // callback consumes the old anchor, even when no comparison is possible.
  mutating func consume(_ sample: Sample, signature: @autoclosure () -> Signature?) -> String? {
    guard sample.valid else { reset(); return nil }
    if let prior = anchor?.sample ?? previous, !sample.follows(prior) {
      reset()
      return nil
    }
    if misses > 0 { previous = sample }
    guard let old = anchor else { return nil }
    anchor = nil
    guard let current = signature(), current.digest.count == 32,
      current.window == old.signature.window, current.format == old.signature.format else {
      reset()
      return nil
    }
    if current.digest == old.signature.digest {
      reset()
      return old.feedbackDigest // Caller must still check the latest feedback lease.
    }
    previous = sample
    misses = min(misses + 1, 4)
    if misses >= 2 {
      // One extra fast interval per miss, capped at 2 s. A longer hold
      // defers too many opportunities to skip Vision when motion stops.
      resumeAt = sample.uptime + Double(misses) * RegionCaptureWorkGate.interval
    }
    return nil
  }
}

// Reject extreme source buffers before constructing CIImage. This bounds
// admitted geometry, not the memory footprint of Apple's private OCR engine.
enum RegionBroadcastRasterBudget {
  // NSNumber.uint32Value can truncate fractional or wrap oversized metadata.
  static func orientationCode(_ raw: Double) -> UInt32? {
    guard let code = UInt32(exactly: raw), (1...8).contains(code) else { return nil }
    return code
  }
  static let maxPixels = 16 * 1024 * 1024
  static let maxBytes = 96 * 1024 * 1024
  static func allows(width: Int, height: Int, dataSize: Int) -> Bool {
    guard (2...8192).contains(width), (2...8192).contains(height),
      dataSize >= 0, dataSize <= maxBytes else { return false }
    // Non-contiguous pixel buffers can report zero; geometry still applies.
    return width * height <= maxPixels
  }
}
// Validate the full oriented image geometry before any integer conversion or
// Core Image crop. Bound the largest accepted source dimension and OCR output.
enum RegionCaptureGeometry {
  static func crop(config: RegionCaptureConfig, extent: CGRect) -> CGRect? {
    guard [extent.minX, extent.minY, extent.maxX, extent.maxY, extent.width, extent.height].allSatisfy(\.isFinite),
      extent.width >= 2, extent.height >= 2, extent.width <= 8192, extent.height <= 8192,
      abs(extent.minX) <= 8192, abs(extent.minY) <= 8192,
      let roi = config.visionROI(pixelWidth: Int(extent.width), pixelHeight: Int(extent.height)) else { return nil }
    let rect = CGRect(x: extent.minX + roi.minX * extent.width, y: extent.minY + roi.minY * extent.height,
                      width: roi.width * extent.width, height: roi.height * extent.height).intersection(extent)
    guard !rect.isNull, rect.width >= 2, rect.height >= 2 else { return nil }
    return rect
  }
}
// Duplicate lifecycle notifications must not restart the frame clock or
// erase stability evidence. Only a real state transition may reset it.
struct RegionBroadcastPauseState {
  private(set) var paused = false
  private(set) var segmentID = UUID()
  mutating func transition(to next: Bool) -> Bool {
    guard paused != next else { return false }
    if next { segmentID = UUID() }
    paused = next; return true
  }
}

// Native PiP startup is asynchronous. A delayed delegate callback must not
// resurrect an expired request, even if the polling task was suspended.
enum RegionPiPStartPolicy {
  static let timeout: TimeInterval = 8
  static func canRequest(prepared: Bool, starting: Bool, active: Bool,
                         foreground: Bool, captureAllowed: Bool, possible: Bool,
                         uptime: TimeInterval) -> Bool {
    prepared && !starting && !active && foreground && captureAllowed && possible &&
      uptime.isFinite && uptime >= 0
  }
  static func canComplete(prepared: Bool, starting: Bool, foreground: Bool,
                          captureAllowed: Bool, uptime: TimeInterval,
                          deadline: TimeInterval?) -> Bool {
    guard prepared, starting, foreground, captureAllowed, let deadline,
      uptime.isFinite, deadline.isFinite, uptime >= 0 else { return false }
    return uptime >= deadline - timeout && uptime < deadline
  }
  static func closeInBackground(realCaption: Bool, systemConfirmedActive: Bool) -> Bool {
    realCaption || !systemConfirmedActive
  }
}
// Stop is asynchronous. A start request may still succeed after UI dismissal.
// A timeout or isPictureInPictureActive == false alone is not a terminal callback.
enum RegionPiPRetirementPolicy {
  static func requiresAcknowledgement(starting: Bool, active: Bool, systemActive: Bool,
                                      terminalCallback: Bool) -> Bool {
    !terminalCallback && (starting || active || systemActive)
  }
}
// A failed-start callback is terminal only if the matching start is pending
// and the native controller is neither active nor suspended.
extension RegionPiPRetirementPolicy {
  static func canReleaseFailedStart(pending: Bool, active: Bool, suspended: Bool) -> Bool {
    pending && !active && !suspended
  }
}
// SwiftUI may dismantle a view before its deferred attachment is delivered.
struct RegionPiPSurfaceLifetime {
  private(set) var valid = true
  mutating func invalidate() { valid = false }
}
// Retain the reset identity for the full audio ownership lifetime, including
// retirement after the SwiftUI view has gone away.
struct RegionPiPAudioResetFence {
  private var owner: UUID?
  mutating func bind(_ token: UUID) { owner = token }
  func accepts(_ token: UUID) -> Bool { owner == token }
  mutating func clear() { owner = nil }
}
// A finite recovery window, independent of SwiftUI lifetime. Native terminal
// acknowledgement is still the ONLY release authority for a pending start/stop.
struct RegionPiPRetirementRecovery {
  enum Action: Equatable { case wait, retryStop, needsAttention }
  static let budget: TimeInterval = 15
  private let began: TimeInterval
  private var lastRetry: TimeInterval?
  private var retries = 0
  private var exhausted = false
  init(now: TimeInterval) { began = now }
  mutating func poll(now: TimeInterval, active: Bool, suspended: Bool) -> Action {
    if exhausted { return .needsAttention }
    guard began.isFinite, began >= 0, now.isFinite, now >= began,
          lastRetry.map({ now >= $0 }) ?? true, now - began < Self.budget else {
      exhausted = true; return .needsAttention
    }
    guard active, !suspended, retries < 2 else { return .wait }
    let elapsed = now - began
    guard elapsed >= (retries == 0 ? 3 : 8),
          lastRetry.map({ now - $0 >= 3 }) ?? true else { return .wait }
    retries += 1; lastRetry = now
    return .retryStop
  }
}
// Portable, fail-closed synthetic PiP/broadcast coexistence policy.
// A lifecycle heartbeat is NOT proof that a video frame was delivered.
enum RegionPiPProbe {
  static func allows(expected: RegionCaptureConfig, actual: RegionCaptureConfig?) -> Bool {
    expected.valid && expected.isDiagnostic && actual == expected
  }
  static func label(expected: RegionCaptureConfig, actual: RegionCaptureConfig?, snapshot: RegionCaptureSnapshot?, now: TimeInterval) -> String? {
    guard allows(expected: expected, actual: actual), now.isFinite, now >= expected.armedAt else { return nil }
    guard let snapshot, snapshot.current(for: expected, now: now) else { return "等待广播帧 / 暂无新鲜帧" }
    switch snapshot.state {
    case .running:
      if expected.isAppleDynamicDiagnostic {
        return RegionDynamicAppleCue.current(snapshot, config: expected, now: now) != nil ? (expected.isCloudDynamicDiagnostic ? "已获得稳定原文（云端翻译）" : "已获得稳定原文（Apple 离线翻译）") : "等待稳定原文"
      }
      if expected.isFixtureDiagnostic {
        guard snapshot.diagnosticOCRCompleted == true else { return "等待测试句识别" }
        return snapshot.fixtureCue.map { "固定测试译文：\($0.caption)" } ?? "未匹配稳定测试句"
      }
      if expected.isOCRDiagnostic {
        return snapshot.diagnosticOCRCompleted == true ? "区域 OCR 已完成（无文字共享）" : "广播已启动，等待 OCR"
      }
      return snapshot.diagnosticFrame == true ? "已收到广播视频帧" : "广播已启动，等待视频帧"
    case .paused: return "系统广播已暂停"
    case .stopped: return "系统广播已结束"
    default: return "广播帧暂不可用"
    }
  }
}
// Diagnostic-only watchdog. A fresh video callback, not a mailbox poll or
// lifecycle heartbeat, renews the lease. Once revoked, a probe cannot restart.
struct RegionPiPProbeLifecycle {
  static let frameTimeout: TimeInterval = 12
  private var expected: RegionCaptureConfig?
  private var lastWall: TimeInterval?
  private var lastUptime: TimeInterval?
  private var lastSnapshot: RegionCaptureSnapshot?
  private var deadline: TimeInterval?
  private var receivedFrame = false
  private(set) var ended = false

  mutating func label(expected config: RegionCaptureConfig, actual: RegionCaptureConfig?,
                      snapshot: RegionCaptureSnapshot?, now: TimeInterval, uptime: TimeInterval) -> String? {
    guard !ended else { return nil }
    guard RegionPiPProbe.allows(expected: config, actual: actual), now.isFinite,
      uptime.isFinite, uptime >= 0, now >= config.armedAt,
      lastWall.map({ now >= $0 }) ?? true, lastUptime.map({ uptime >= $0 }) ?? true,
      expected.map({ $0 == config }) ?? true else { ended = true; return nil }
    if expected == nil {
      guard config.canStart(at: now) else { ended = true; return nil }
      expected = config
      deadline = uptime + max(0, 120 - (now - config.armedAt))
    }
    lastWall = now; lastUptime = uptime
    // Expired runs are terminal, even if a new frame appears after suspension.
    guard let deadline, uptime <= deadline else { ended = true; return nil }
    if let snapshot, snapshot.current(for: config, now: now) {
      if snapshot.state == .stopped { ended = true; return nil }
      if let old = lastSnapshot {
        guard snapshot.time >= old.time,
          snapshot.time != old.time || snapshot == old else { ended = true; return nil }
      }
      if lastSnapshot != snapshot {
        lastSnapshot = snapshot
        if snapshot.state == .running, snapshot.diagnosticFrame == true {
          receivedFrame = true
          self.deadline = uptime + Self.frameTimeout - (now - snapshot.time)
        }
      }
      return RegionPiPProbe.label(expected: config, actual: actual, snapshot: snapshot, now: now)
    }
    return receivedFrame ? "暂无新鲜视频帧；等待恢复" : "等待广播帧 / 暂无新鲜帧"
  }
}
// Host-side watchdog: distinct extension callbacks renew a bounded lease.
// A pause is not permission to keep translating stale text. A terminal lease
// cannot be renewed, even by a late callback after app suspension.
struct RegionCaptureLifecycle {
  static let callbackTimeout: TimeInterval = 12
  enum Outcome: Equatable { case waiting, live, paused, stale, ended }
  private var expected: RegionCaptureConfig?
  private var lastWall: TimeInterval?
  private var lastUptime: TimeInterval?
  private var lastSnapshot: RegionCaptureSnapshot?
  private var deadline: TimeInterval?
  private(set) var ended = false
  private var suspended = false

  mutating func suspend() { if !ended { suspended = true } }

  mutating func observe(expected config: RegionCaptureConfig, actual: RegionCaptureConfig?,
                        snapshot: RegionCaptureSnapshot?, now: TimeInterval, uptime: TimeInterval) -> Outcome {
    guard !ended else { return .ended }
    guard config.valid, !config.isDiagnostic, actual == config, now.isFinite,
      now >= config.armedAt, uptime.isFinite, uptime >= 0,
      lastWall.map({ now >= $0 }) ?? true, lastUptime.map({ uptime >= $0 }) ?? true,
      expected.map({ $0 == config }) ?? true else { ended = true; return .ended }
    if expected == nil {
      guard config.canStart(at: now) else { ended = true; return .ended }
      expected = config
      deadline = uptime + 120 - (now - config.armedAt)
    }
    lastWall = now; lastUptime = uptime
    guard let deadline, deadline.isFinite else { ended = true; return .ended }
    let fresh = snapshot.flatMap { $0.current(for: config, now: now) ? $0 : nil }
    // While the host is suspended, it cannot observe intermediate callbacks.
    // A distinct fresh callback on return may resume monitoring, not cloud
    // approval or translation. It must still be newer than the last observation.
    let resumeEvidence = suspended && fresh.map { value in
      value.state == .running && (lastSnapshot.map { value.time > $0.time } ?? true)
    } == true
    suspended = false
    guard uptime <= deadline || resumeEvidence else { ended = true; return .ended }
    guard let snapshot = fresh else { return lastSnapshot == nil ? .waiting : .stale }
    if let old = lastSnapshot {
      guard snapshot.time >= old.time, snapshot.time != old.time || snapshot == old else {
        ended = true; return .ended
      }
    }
    if snapshot.state == .stopped { ended = true; return .ended }
    if snapshot != lastSnapshot {
      lastSnapshot = snapshot
      self.deadline = uptime + Self.callbackTimeout - (now - snapshot.time)
    }
    return snapshot.state == .running ? .live : .paused
  }
}
// Extension-side authorization lease. Continuous video callbacks renew it;
// a paused/suspended producer cannot resurrect a long-idle authorization.
// This is an inactivity bound, never a fixed total viewing duration.
struct RegionBroadcastAuthorizationLease {
  static let idleLimit: TimeInterval = 120
  private var lastVideoUptime: TimeInterval
  private var lastWall: TimeInterval
  private var lastUptime: TimeInterval
  private(set) var ended = false
  init?(config: RegionCaptureConfig, wall: TimeInterval, uptime: TimeInterval) {
    guard config.canStart(at: wall), uptime.isFinite, uptime >= 0 else { return nil }
    lastVideoUptime = uptime; lastWall = wall; lastUptime = uptime
  }
  mutating func validate(wall: TimeInterval, uptime: TimeInterval, video: Bool = false) -> Bool {
    guard !ended, wall.isFinite, uptime.isFinite, wall >= lastWall,
      uptime >= lastUptime, uptime - lastVideoUptime <= Self.idleLimit else {
      ended = true; return false
    }
    lastWall = wall; lastUptime = uptime
    if video { lastVideoUptime = uptime }
    return true
  }
}
// Own mutable capture state on one serial executor. Only admission flags are
// protected by the short mutex; Vision and mailbox I/O never hold that mutex.
// A pending lifecycle callback invalidates an in-flight frame and prevents
// additional frames from queuing. Synchronous execution keeps buffers borrowed
// from ReplayKit within their original callback lifetime.
final class RegionBroadcastCallbackGate: @unchecked Sendable {
  private let executor = DispatchQueue(label: "LinguaBridge.RegionBroadcast.state")
  private let admission = NSCondition()
  private var lifecycleOrder: [UUID] = []
  private var reserved = false
  private var epoch = UUID()
  // Accessed only on executor.
  private var frameEpoch: UUID?
  func lifecycle<T>(_ body: () -> T) -> T {
    let ticket = UUID()
    admission.lock()
    lifecycleOrder.append(ticket); epoch = UUID()
    // Register and grant turns under the same condition. Waiting releases
    // the admission lock, so the active frame can check its invalidation.
    while lifecycleOrder.first != ticket { admission.wait() }
    admission.unlock()
    return executor.sync {
      defer {
        admission.lock()
        lifecycleOrder.removeFirst()
        admission.broadcast()
        admission.unlock()
      }
      return body()
    }
  }
  var pendingLifecycleCount: Int {
    admission.lock(); defer { admission.unlock() }; return lifecycleOrder.count
  }
  func frame<T>(_ body: () -> T) -> T? {
    admission.lock()
    guard lifecycleOrder.isEmpty, !reserved else { admission.unlock(); return nil }
    reserved = true; let captured = epoch; admission.unlock()
    return executor.sync {
      defer { frameEpoch = nil; admission.lock(); reserved = false; admission.unlock() }
      frameEpoch = captured
      guard frameIsCurrent else { return nil }
      return body()
    }
  }
  // Call only from the serial executor, including lifecycle bodies (which
  // have no frame token). Never call a public callback recursively on it.
  var frameIsCurrent: Bool {
    guard let frameEpoch else { return true }
    admission.lock(); defer { admission.unlock() }
    return lifecycleOrder.isEmpty && epoch == frameEpoch
  }
}

// Lock contention is not mailbox corruption. Only a genuine would-block
// timeout is retryable; failed descriptor/inode validation stays fatal.
enum RegionMailboxLockError: Error { case timedOut }
enum RegionMailboxClaimResult: Equatable { case claimed, alreadyClaimed, invalid, timedOut, failed }

struct RegionPausedPublicationRetry {
  private var nextAttempt: TimeInterval?
  var pending: Bool { nextAttempt != nil }
  mutating func clear() { nextAttempt = nil }
  mutating func deferRetry(at uptime: TimeInterval) { nextAttempt = uptime + 0.5 }
  func isDue(at uptime: TimeInterval) -> Bool {
    guard let nextAttempt else { return false }
    return uptime.isFinite && uptime >= nextAttempt
  }
}

struct RegionMailboxContentionBudget {
  private var firstTimeout: TimeInterval?
  private var lastTimeout: TimeInterval?
  private var count = 0
  mutating func reset() { firstTimeout = nil; lastTimeout = nil; count = 0 }
  mutating func shouldStop(at uptime: TimeInterval) -> Bool {
    guard uptime.isFinite, uptime >= 0, lastTimeout.map({ uptime >= $0 }) ?? true else { return true }
    // A gap of more than two seconds is not continuous contention. Keep
    // both original limits for a sustained burst, even when frames are sparse.
    if let lastTimeout, uptime - lastTimeout > 2 { reset() }
    if firstTimeout == nil { firstTimeout = uptime }
    lastTimeout = uptime
    if count < 8 { count += 1 }
    // A transient frame drop is harmless, but a stuck peer cannot keep the
    // extension alive indefinitely while it cannot publish any fresh evidence.
    return count >= 8 || uptime - (firstTimeout ?? uptime) >= 2
  }
}

struct RegionCaptureChannel {
  static let defaultGroup = "group.com.linguabridge.ai.interpreter"
  let directory: URL
  // Both binaries resolve the same configured group; reject an unresolved
  // build variable or invalid identifier rather than selecting another group.
  static func sharedContainer(configured: String?, lookup: (String) -> URL?) -> URL? {
    let group = configured ?? defaultGroup
    guard group.hasPrefix("group."), group.count > 6, group.utf8.count <= 255,
      group.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }),
      let url = lookup(group), url.isFileURL else { return nil }
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
    return url
  }
  // One stable inode shared by every cooperating host/extension writer. It
  // contains no payload and MUST NOT be unlinked during session cleanup.
  static let lockFilename = ".region-mailbox.lock"
  private func withMutationLock<T>(wait: Bool = true, timeout: TimeInterval = 0.1, _ body: () throws -> T) throws -> T {
    let path = directory.appendingPathComponent(Self.lockFilename).path
    let fd = path.withCString { open($0, O_CREAT | O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600) }
    guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
    defer { _ = close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG), info.st_nlink == 1 else {
      throw CocoaError(.fileWriteUnknown)
    }
    // Never indefinitely block a foreground caller on a suspended peer.
    let deadline = ProcessInfo.processInfo.systemUptime + timeout
    while flock(fd, LOCK_EX | LOCK_NB) != 0 {
      let reason = errno
      guard reason == EWOULDBLOCK || reason == EAGAIN || reason == EINTR else {
        throw CocoaError(.fileWriteUnknown)
      }
      guard wait, ProcessInfo.processInfo.systemUptime < deadline else { throw RegionMailboxLockError.timedOut }
      Thread.sleep(forTimeInterval: 0.001)
    }
    defer { _ = flock(fd, LOCK_UN) }
    var current = stat()
    guard path.withCString({ lstat($0, &current) }) == 0, current.st_dev == info.st_dev,
      current.st_ino == info.st_ino, current.st_nlink == 1 else { throw CocoaError(.fileWriteUnknown) }
    return try body()
  }
  // Version the filename, not just the payload: older extensions ignore unknown
  // JSON fields and must not be able to start a new isolated-mailbox session.
  private var configurationURL: URL { directory.appendingPathComponent("region-config-v2.json") }
  private var legacyConfigurationURL: URL { directory.appendingPathComponent("region-config.json") }
  private var legacySnapshotURL: URL { directory.appendingPathComponent("region-latest.json") }
  private static let sessionPrefix = "region-session-"
  func sessionDirectory(for id: UUID) -> URL {
    directory.appendingPathComponent(Self.sessionPrefix + id.uuidString, isDirectory: true)
  }
  private func snapshotURL(for id: UUID) -> URL {
    sessionDirectory(for: id).appendingPathComponent("latest.json")
  }
  // Only the host creates session directories. An extension racing stop/arm
  // cannot recreate a removed directory or overwrite a different UUID's mailbox.
  private func removeSessionArtifacts() throws {
    let fm = FileManager.default
    for url in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
      let name = url.lastPathComponent
      if name == legacySnapshotURL.lastPathComponent ||
        (name.hasPrefix(Self.sessionPrefix) && UUID(uuidString: String(name.dropFirst(Self.sessionPrefix.count))) != nil) {
        try fm.removeItem(at: url)
      }
    }
  }
  // A single atomic mkdir claims this generation. Never release the claim
  // inside the extension: a crash or restart requires explicit rearming.
  func claim(_ expected: RegionCaptureConfig, now: TimeInterval, lockWait: TimeInterval = 0.1) -> Bool {
    claimResult(expected, now: now, lockWait: lockWait) == .claimed
  }
  func claimResult(_ expected: RegionCaptureConfig, now: TimeInterval, lockWait: TimeInterval = 0.1) -> RegionMailboxClaimResult {
    do {
      return try withMutationLock(timeout: lockWait) {
        guard expected.canStart(at: now), config() == expected else { return .invalid }
        let claim = sessionDirectory(for: expected.id).appendingPathComponent("claimed", isDirectory: true)
        let result = claim.path.withCString { path -> Int32 in
          if mkdir(path, 0o700) == 0 { return 0 }
          return errno
        }
        if result == 0 { return .claimed }
        guard result == EEXIST else { return .failed }
        // A claim must be a real directory, not a file or symlink.
        var info = stat()
        guard claim.path.withCString({ lstat($0, &info) }) == 0,
          (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else { return .failed }
        return .alreadyClaimed
      }
    } catch RegionMailboxLockError.timedOut { return .timedOut }
    catch { return .failed }
  }
  // Read only a bounded regular file from an opened descriptor. In particular,
  // a damaged mailbox must not block a foreground poll on a FIFO or follow
  // a symbolic link. Atomic renames by the peer leave this descriptor valid.
  private static let maxMailboxBytes = 32768
  private func read<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
    let fd = url.path.withCString { open($0, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC) }
    guard fd >= 0 else { return nil }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? handle.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
      info.st_size > 0, info.st_size <= Self.maxMailboxBytes else { return nil }
    var data = Data()
    do {
      while data.count <= Self.maxMailboxBytes {
        let chunk = try handle.read(upToCount: Self.maxMailboxBytes + 1 - data.count) ?? Data()
        if chunk.isEmpty { break }
        data.append(chunk)
      }
    } catch { return nil }
    guard !data.isEmpty, data.count <= Self.maxMailboxBytes, data.count == Int(info.st_size) else { return nil }
    return try? JSONDecoder().decode(type, from: data)
  }
  func config() -> RegionCaptureConfig? {
    guard isAbsent(legacyConfigurationURL), let config = read(RegionCaptureConfig.self, configurationURL), config.valid else { return nil }
    return config
  }
  // An unreadable or malformed configuration is not proof of revocation.
  // PiP preparation must fail closed in that case.
  private var configurationIsAbsentUnlocked: Bool { isAbsent(configurationURL) && isAbsent(legacyConfigurationURL) }
  var configurationIsAbsent: Bool { (try? withMutationLock(wait: false) { configurationIsAbsentUnlocked }) == true }
  private func isAbsent(_ url: URL) -> Bool {
    do { _ = try FileManager.default.attributesOfItem(atPath: url.path); return false }
    catch let error as NSError {
      return error.domain == NSCocoaErrorDomain && (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError)
    }
  }
  // All shared payloads are atomic and unavailable when the device is locked.
  // The Linux portable test uses ordinary atomic writes, not iOS protection.
  private func writeMailbox<T: Encodable>(_ value: T, to url: URL) throws {
    #if os(iOS)
    try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtection])
    #else
    try JSONEncoder().encode(value).write(to: url, options: .atomic)
    #endif
  }
  func arm(_ config: RegionCaptureConfig, requireAbsent: Bool = false) throws {
    try withMutationLock { try armUnlocked(config, requireAbsent: requireAbsent) }
  }
  private func armUnlocked(_ config: RegionCaptureConfig, requireAbsent: Bool) throws {
    guard !requireAbsent || configurationIsAbsentUnlocked else { throw CocoaError(.fileWriteFileExists) }
    guard config.valid else { throw CocoaError(.fileWriteInvalidFileName) }
    // A generation may not be armed twice. Host callers use fresh UUIDs.
    guard self.config()?.id != config.id else { throw CocoaError(.fileWriteFileExists) }
    try stopUnlocked()
    let folder = sessionDirectory(for: config.id)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    do {
      #if os(iOS)
      var transientFolder = folder
      var resources = URLResourceValues()
      resources.isExcludedFromBackup = true
      try transientFolder.setResourceValues(resources)
      #endif
      // Stage the configuration in the already excluded session directory,
      // then publish the same file inode under the legacy root filename.
      // No OCR text is written here; the existing payload protection remains.
      let staged = folder.appendingPathComponent("configuration.pending")
      try writeMailbox(config, to: staged)
      #if os(iOS)
      var protectedStage = staged
      try protectedStage.setResourceValues(resources)
      guard try URL(fileURLWithPath: staged.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true else {
        throw CocoaError(.fileWriteUnknown)
      }
      #endif
      guard isAbsent(configurationURL) else { throw CocoaError(.fileWriteFileExists) }
      let published = staged.path.withCString { source in
        configurationURL.path.withCString { target in rename(source, target) }
      }
      guard published == 0 else { throw CocoaError(.fileWriteUnknown) }
      #if os(iOS)
      // Verify the exclusion at the final path as well, before reporting arm success.
      do {
        var rootConfig = configurationURL
        try rootConfig.setResourceValues(resources)
        guard try URL(fileURLWithPath: configurationURL.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true else {
          throw CocoaError(.fileWriteUnknown)
        }
      } catch {
        // Only this generation was published while holding the mutation
        // lock. Revoke it if its metadata cannot be confirmed.
        try? FileManager.default.removeItem(at: configurationURL)
        throw error
      }
      #endif
    }
    catch { try? FileManager.default.removeItem(at: folder); throw error }
  }
  func stop() throws { try withMutationLock { try stopUnlocked() } }
  private func stopUnlocked() throws {
    // Revoke first; no subsequent host read can accept a stale mailbox.
    // Remove both generations; a legacy config must never be treated as
    // permission to start PiP or a current capture.
    if !isAbsent(configurationURL) { try FileManager.default.removeItem(at: configurationURL) }
    if !isAbsent(legacyConfigurationURL) { try FileManager.default.removeItem(at: legacyConfigurationURL) }
    try removeSessionArtifacts()
  }
  // The host is the sole configuration writer. Never revoke a different run.
  func stop(ifMatching expected: RegionCaptureConfig) throws {
    try withMutationLock {
      guard config() == expected else { return }
      try stopUnlocked()
    }
  }
  // Explicit orphan cleanup must not revoke a newly armed valid session.
  func stopIfUnowned() throws {
    try withMutationLock {
      guard config() == nil else { throw CocoaError(.fileWriteFileExists) }
      try stopUnlocked()
    }
  }
  // Compatibility entry point: legacy callers intentionally ignore stale
  // generations. The extension requires a positive publication receipt.
  func publish(_ snapshot: RegionCaptureSnapshot, lockWait: TimeInterval = 0.1) throws {
    _ = try publishResult(snapshot, lockWait: lockWait)
  }
  func publishResult(_ snapshot: RegionCaptureSnapshot, lockWait: TimeInterval = 0.1) throws -> Bool {
    try withMutationLock(timeout: lockWait) { try publishUnlocked(snapshot) }
  }
  // A terminal transition may occur in the same clock tick as the last frame.
  // Use the last accepted timestamp when the wall clock moved backwards;
  // never turn that timestamp into new running evidence.
  func publishTerminal(for expected: RegionCaptureConfig, time: TimeInterval, segmentID: UUID?, lockWait: TimeInterval = 0.1) throws {
    try withMutationLock(timeout: lockWait) {
      guard config() == expected else { return }
      let previous = read(RegionCaptureSnapshot.self, snapshotURL(for: expected.id))
      if previous?.id == expected.id, previous?.state == .stopped { return }
      let tick = max(expected.armedAt, time.isFinite ? time : expected.armedAt,
        previous.flatMap { $0.time.isFinite ? $0.time : nil } ?? expected.armedAt)
      guard try publishUnlocked(.init(id: expected.id, time: tick, state: .stopped, text: "", segmentID: segmentID), terminalTransition: true) else {
        throw CocoaError(.fileWriteUnknown)
      }
    }
  }
  private func publishUnlocked(_ snapshot: RegionCaptureSnapshot, terminalTransition: Bool = false) throws -> Bool {
    // Stale generations can never be accepted by the host, even if a stop/arm
    // races the atomic rename. There is only one writer (broadcast extension).
    guard let config = config(), config.id == snapshot.id, snapshot.time.isFinite, snapshot.time >= config.armedAt,
      snapshot.text.utf8.count <= RegionCaptureSnapshot.maxTextBytes,
      snapshot.state == .running || snapshot.text.isEmpty, snapshot.compatible(with: config),
      snapshot.previousMatchingTime == nil || snapshot.hasStableEvidence(armedAt: config.armedAt) else { return false }
    let safe = snapshot.state == .running && RegionOverlayGuard.containsMarker(snapshot.text)
      ? RegionCaptureSnapshot(id: snapshot.id, time: snapshot.time, state: .overlayDetected, text: "", segmentID: snapshot.segmentID) : snapshot
    let url = snapshotURL(for: snapshot.id)
    // ReplayKit supplies one serial writer. Never overwrite a newer or
    // terminal publication, even if the host has not polled it yet. Treat
    // corrupted existing state or clock rollback as an error so the native
    // writer ends rather than continuing with an ambiguous timeline.
    if !isAbsent(url) {
      guard let previous = read(RegionCaptureSnapshot.self, url),
        previous.id == config.id, previous.time.isFinite, previous.time >= config.armedAt,
        previous.text.utf8.count <= RegionCaptureSnapshot.maxTextBytes,
        previous.state == .running || previous.text.isEmpty, previous.compatible(with: config),
        previous.previousMatchingTime == nil || previous.hasStableEvidence(armedAt: config.armedAt) else {
        throw CocoaError(.fileReadCorruptFile)
      }
      if previous == safe { return true }
      guard previous.state != .stopped, safe.time > previous.time || (terminalTransition && safe.state == .stopped && safe.time == previous.time) else {
        throw CocoaError(.fileWriteUnknown)
      }
    }
    guard self.config() == config else { return false }
    try writeMailbox(safe, to: url)
    return true
  }
  private func feedbackURL(for id: UUID) -> URL {
    sessionDirectory(for: id).appendingPathComponent("foreground-feedback.json")
  }
  // Sole host writer. Refresh only while the same owner actually displays text.
  // Existing atomic session cleanup removes the lease along with its mailbox.
  func publishFeedback(_ lease: RegionFeedbackLease, for expected: RegionCaptureConfig) throws {
    try withMutationLock { try publishFeedbackUnlocked(lease, for: expected) }
  }
  private func publishFeedbackUnlocked(_ lease: RegionFeedbackLease, for expected: RegionCaptureConfig) throws {
    guard config() == expected, (!expected.isDiagnostic || expected.isAppleDynamicDiagnostic), lease.sessionID == expected.id, lease.valid else {
      throw CocoaError(.fileWriteUnknown)
    }
    let url = feedbackURL(for: expected.id)
    if let old = read(RegionFeedbackLease.self, url), old.valid,
       old.sessionID == lease.sessionID, old.rendererID == lease.rendererID {
      guard lease.created >= old.created else { throw CocoaError(.fileWriteUnknown) }
      if old.digest == lease.digest, lease.created - old.created < 5 { return }
    }
    guard config() == expected else { throw CocoaError(.fileWriteUnknown) }
    try writeMailbox(lease, to: url)
  }
  func revokeFeedback(for expected: RegionCaptureConfig, rendererID: UUID) throws {
    try withMutationLock { try revokeFeedbackUnlocked(for: expected, rendererID: rendererID) }
  }
  private func revokeFeedbackUnlocked(for expected: RegionCaptureConfig, rendererID: UUID) throws {
    guard config() == expected else { return }
    let url = feedbackURL(for: expected.id)
    guard !isAbsent(url) else { return }
    guard let old = read(RegionFeedbackLease.self, url), old.valid else { throw CocoaError(.fileReadCorruptFile) }
    guard old.sessionID == expected.id, old.rendererID == rendererID else { return }
    try FileManager.default.removeItem(at: url)
  }
  func feedbackMatches(digest: String, for expected: RegionCaptureConfig, uptime: TimeInterval) -> Bool {
    guard (!expected.isDiagnostic || expected.isAppleDynamicDiagnostic), config() == expected,
      let lease = read(RegionFeedbackLease.self, feedbackURL(for: expected.id)),
      lease.fresh(session: expected.id, uptime: uptime), config() == expected else { return false }
    return lease.digest == digest
  }
  // Rendering needs stricter evidence than extension-side echo rejection.
  // Read the lease and the current frame between config checks. Neither a
  // replaced owner nor a newer, different source may authorize an old image.
  func permitsLiveDisplay(digest: String, rendererID: UUID, for expected: RegionCaptureConfig,
                          run: RegionCaptureRun, source: String, frameTime: TimeInterval, now: TimeInterval,
                          uptime: TimeInterval, cueID: UUID? = nil) -> Bool {
    guard !expected.isDiagnostic, config() == expected,
      let lease = read(RegionFeedbackLease.self, feedbackURL(for: expected.id)),
      lease.rendererID == rendererID, lease.digest == digest,
      lease.fresh(session: expected.id, uptime: uptime),
      let value = read(RegionCaptureSnapshot.self, snapshotURL(for: expected.id)),
      run.allows(value, for: expected, now: now),
      cueID == nil || value.cueID == cueID,
      frameTime >= expected.armedAt, value.time >= frameTime, now - frameTime <= 4,
      !source.isEmpty, !RegionOverlayGuard.containsMarker(value.text),
      RegionFrameStability.normalized(value.text) == source else { return false }
    return config() == expected
  }
  func latest(for config: RegionCaptureConfig, now: TimeInterval) -> RegionCaptureSnapshot? {
    guard self.config() == config, let value = read(RegionCaptureSnapshot.self, snapshotURL(for: config.id)),
      value.current(for: config, now: now), self.config() == config else { return nil }
    if value.state == .running && RegionOverlayGuard.containsMarker(value.text) {
      return RegionCaptureSnapshot(id: value.id, time: value.time, state: .overlayDetected, text: "", segmentID: value.segmentID)
    }
    return value
  }
  // P2-E: broadcast lifecycle mailbox. The extension is the sole writer;
  // writes must match the armed session, move time forward, and follow
  // RegionBroadcastTransition, so a stale or resurrected state can never
  // overwrite a terminal one. The host polls this alongside latest().
  private func broadcastStatusURL(for id: UUID) -> URL {
    sessionDirectory(for: id).appendingPathComponent("broadcast-status.json")
  }
  func publishBroadcastStatus(_ status: RegionBroadcastStatus, for expected: RegionCaptureConfig, lockWait: TimeInterval = 0.1) throws -> Bool {
    try withMutationLock(timeout: lockWait) {
      guard config() == expected, status.sessionID == expected.id, status.valid,
        status.time >= expected.armedAt else { return false }
      let url = broadcastStatusURL(for: expected.id)
      if !isAbsent(url) {
        guard let previous = read(RegionBroadcastStatus.self, url),
          previous.sessionID == expected.id, previous.valid,
          status.time >= previous.time,
          RegionBroadcastTransition.isLegal(from: previous.state, to: status.state) else { return false }
        if previous == status { return true }
      } else {
        guard RegionBroadcastTransition.isLegal(from: nil, to: status.state) else { return false }
      }
      guard config() == expected else { return false }
      try writeMailbox(status, to: url)
      return true
    }
  }
  func broadcastStatus(for expected: RegionCaptureConfig) -> RegionBroadcastStatus? {
    guard config() == expected,
      let value = read(RegionBroadcastStatus.self, broadcastStatusURL(for: expected.id)),
      value.sessionID == expected.id, value.valid, value.time >= expected.armedAt,
      config() == expected else { return nil }
    return value
  }
}

// Main-actor caller supplies an immutable raster. A changed or revoked caption
// discards it immediately, even when AVKit has paused or stopped accepting data.
// A rendered cue is not identified by its translated string. Keep the
// stable identity separate from reusable raster pixels and sample timestamps.
struct RegionLiveRenderCue: Equatable {
  let run: RegionCaptureRun
  let generation: UUID
  let rendererID: UUID
  let cueID: UUID
  let text: String
}
struct RegionLiveRenderGate {
  private(set) var selected: RegionLiveRenderCue?
  @discardableResult mutating func select(_ next: RegionLiveRenderCue?) -> Bool {
    guard selected != next else { return false }
    selected = next
    return true
  }
  // Read again at the actual enqueue boundary. A changed identity must
  // never authorize the raster built for the previous selection.
  func permits(_ candidate: RegionLiveRenderCue?, current: RegionLiveRenderCue?, allowed: Bool) -> Bool {
    allowed && selected == candidate && candidate == current
  }
}

struct RegionLiveRasterCache<Raster> {
  private var text: String?
  private var raster: Raster?

  mutating func select(_ next: String?) -> Bool {
    guard text != next else { return false }
    text = next
    raster = nil
    return true
  }
  mutating func clear() { text = nil; raster = nil }
  mutating func invalidateImage() { raster = nil } // retain selected text
  mutating func image(make: (String) -> Raster?) -> Raster? {
    if let raster { return raster }
    raster = make(text ?? "") // marker-only image while no caption is authorized
    return raster
  }
}

// A bounded sliding window for actual raster/sample/renderer failures. A full
// queue is normal backpressure, not a fault. Successful enqueue is not proof
// of successful decoding, so it must not reset the window.
struct RegionPiPRenderRecovery {
  static let window: TimeInterval = 10
  static let limit = 3
  private var faults: [TimeInterval] = []
  private var last: TimeInterval?
  private(set) var exhausted = false

  mutating func recordFailure(at uptime: TimeInterval) -> Bool {
    guard !exhausted else { return true }
    guard uptime.isFinite, uptime >= 0, last.map({ uptime >= $0 }) ?? true else {
      exhausted = true; faults.removeAll(); return true
    }
    last = uptime
    faults.removeAll { uptime - $0 >= Self.window }
    faults.append(uptime)
    exhausted = faults.count >= Self.limit
    return exhausted
  }
}

// One explicit Apple-only handoff. During the transition from background
// to inactive the single mailbox can be overwritten by the host UI. Keep
// at most one eligible snapshot in memory until the first active poll.
struct RegionOfflineReturn {
  private enum State {
    case waiting
    case away(TimeInterval)
    case returned(TimeInterval, TimeInterval, TimeInterval)
    case claimed(TimeInterval, TimeInterval)
    case invalid
  }
  let id = UUID()
  let run: RegionCaptureRun
  let source: String
  let target: String
  private let approvedAt: TimeInterval
  private var state: State = .waiting
  private var transitionFrame: RegionCaptureSnapshot?
  static let reviewLifetime: TimeInterval = 30

  init?(config: RegionCaptureConfig, frame: RegionCaptureSnapshot, now: TimeInterval,
        source: String, target: String, appleSelected: Bool) {
    guard config.valid, !config.isDiagnostic, config.language == source,
      appleSelected, source != "auto", target != "auto", !source.isEmpty,
      !target.isEmpty, source != target, let run = frame.run,
      frame.current(for: config, now: now), frame.state != .paused, frame.state != .stopped else { return nil }
    self.run = run; self.source = source; self.target = target; approvedAt = now
  }
  var away: Bool { if case .away = state { return true }; return false }
  var waiting: Bool { if case .waiting = state { return true }; return false }
  var ready: Bool { if case .returned = state { return true }; return false }
  var claimed: Bool { if case .claimed = state { return true }; return false }
  mutating func depart(at now: TimeInterval) {
    transitionFrame = nil
    guard waiting, now.isFinite, now >= approvedAt else { state = .invalid; return }
    state = .away(now)
  }
  mutating func reenter(at now: TimeInterval, uptime: TimeInterval,
                        config: RegionCaptureConfig? = nil, frame: RegionCaptureSnapshot? = nil) {
    transitionFrame = nil
    guard case .away(let start) = state, now.isFinite, now > start, uptime.isFinite,
      uptime >= 0 else { state = .invalid; return }
    state = .returned(start, now, uptime)
    if let config, let frame, config.valid, config.language == source,
      run.allows(frame, for: config, now: now), frame.time < now,
      frame.hasStableEvidence(armedAt: config.armedAt),
      let previous = frame.previousMatchingTime, previous > start {
      transitionFrame = frame
    }
  }
  mutating func discardTransitionFrame() { transitionFrame = nil }

  // Never substitute a pinned frame for missing, corrupt, paused or older
  // live evidence. A newer pre-return frame takes precedence even on a miss.
  func recoveryFrame(config: RegionCaptureConfig, latest: RegionCaptureSnapshot?,
                     now: TimeInterval, uptime: TimeInterval) -> RegionCaptureSnapshot? {
    guard case .returned(_, let end, let tick) = state,
      let pinned = transitionFrame, let latest, latest.time >= end,
      latest.run == run, latest.current(for: config, now: now),
      latest.state != .paused, latest.state != .stopped,
      run.allows(pinned, for: config, now: now), now >= end, uptime.isFinite,
      uptime >= tick, uptime - tick <= 4 - (end - pinned.time) else { return nil }
    return pinned
  }
  func valid(config: RegionCaptureConfig, frame: RegionCaptureSnapshot?, now: TimeInterval,
             uptime: TimeInterval, source: String, target: String, appleSelected: Bool) -> Bool {
    guard now >= approvedAt, appleSelected, source == self.source, target == self.target,
      config.language == source, config.valid, !config.isDiagnostic,
      let frame, frame.run == run, frame.current(for: config, now: now),
      frame.state != .paused, frame.state != .stopped, uptime.isFinite, uptime >= 0 else { return false }
    switch state {
    case .waiting: return true
    case .returned(_, let wall, let tick), .claimed(let wall, let tick):
      return now >= wall && now - wall < Self.reviewLifetime &&
        uptime >= tick && uptime - tick < Self.reviewLifetime
    case .away, .invalid: return false
    }
  }
  // Consume on the first attempt, including a miss. Never replace a missing
  // pre-return frame with a later frame that might contain the host's UI.
  mutating func take(config: RegionCaptureConfig, frame: RegionCaptureSnapshot?, now: TimeInterval,
                     uptime: TimeInterval, source: String, target: String,
                     appleSelected: Bool, foreground: Bool) -> String? {
    guard case .returned(let start, let end, let tick) = state else { return nil }
    defer { transitionFrame = nil }
    guard foreground, valid(config: config, frame: frame, now: now, uptime: uptime,
      source: source, target: target, appleSelected: appleSelected), let frame else {
      state = .invalid; return nil
    }
    if let pinned = transitionFrame,
       frame.time < pinned.time || (frame.time == pinned.time && frame != pinned) {
      state = .invalid; return nil
    }
    let candidate = recoveryFrame(config: config, latest: frame, now: now, uptime: uptime) ?? frame
    guard candidate.state == .running, candidate.time < end,
      uptime - tick <= 4 - (end - candidate.time),
      candidate.hasStableEvidence(armedAt: config.armedAt),
      let previous = candidate.previousMatchingTime, previous > start else {
      state = .invalid; return nil
    }
    state = .claimed(end, tick)
    return RegionFrameStability.normalized(candidate.text)
  }
}

// Stage 11K: bounded, platform-independent choice of a readable subtitle size.
// UIKit supplies actual measured geometry; this policy does not estimate glyphs.
enum RegionPiPCaptionLayout {
  static let minimum = 20
  static let standardMaximum = 44
  static let compactMaximum = 56
  static let maxUTF8Bytes = 4096
  static let overflowNotice = "字幕过长，请返回应用查看"
  enum Wrapping: CaseIterable { case words, characters }
  struct Choice: Equatable { let size: Int; let wrapping: Wrapping }
  // Render size is only a readability hint, not a new video buffer size.
  static func preferredMaximum(width: Int, height: Int) -> Int? {
    guard (1...16384).contains(width), (1...16384).contains(height) else { return nil }
    return width <= 320 || height <= 180 ? compactMaximum : standardMaximum
  }
  static func choose(text: String, preferred: Int, fits: (Choice) -> Bool) -> Choice? {
    guard text.utf8.count <= maxUTF8Bytes else { return nil }
    let maximum = min(compactMaximum, max(minimum, preferred))
    // Prefer complete word-wrapped text. Only fall back to character wrapping
    // if no readable word-wrapped size fits, e.g. an unbroken token.
    for wrapping in Wrapping.allCases {
      for size in stride(from: maximum, through: minimum, by: -2) {
        let choice = Choice(size: size, wrapping: wrapping)
        if fits(choice) { return choice }
      }
      if (maximum - minimum) % 2 != 0 {
        let choice = Choice(size: minimum, wrapping: wrapping)
        if fits(choice) { return choice }
      }
    }
    return nil
  }
}

// Stage 11L: host-local visual preferences. No caption, identifier, or API
// authorization is stored. Raw values are validated before use by the renderer.
struct RegionPiPCaptionStyle: Equatable {
  static let sizeKey = "regionPiP.captionSize.v1"
  static let themeKey = "regionPiP.captionTheme.v1"
  enum Size: String, CaseIterable {
    case automatic, small, medium, large, extraLarge
    var label: String {
      switch self {
      case .automatic: return "自动"
      case .small: return "小（28）"
      case .medium: return "中（36）"
      case .large: return "大（48）"
      case .extraLarge: return "特大（56）"
      }
    }
    func maximum(renderHint: Int) -> Int {
      switch self {
      case .automatic: return min(56, max(20, renderHint))
      case .small: return 28
      case .medium: return 36
      case .large: return 48
      case .extraLarge: return 56
      }
    }
  }
  enum Theme: String, CaseIterable {
    case whiteOnBlack, yellowOnBlack, blackOnWhite, whiteOnNavy
    var label: String {
      switch self {
      case .whiteOnBlack: return "黑底白字"
      case .yellowOnBlack: return "黑底黄字"
      case .blackOnWhite: return "白底黑字"
      case .whiteOnNavy: return "深蓝底白字"
      }
    }
    var foreground: UInt32 {
      switch self {
      case .yellowOnBlack: return 0xFFE45C
      case .blackOnWhite: return 0x111111
      default: return 0xFFFFFF
      }
    }
    var background: UInt32 {
      switch self {
      case .blackOnWhite: return 0xFFFFFF
      case .whiteOnNavy: return 0x122440
      default: return 0x000000
      }
    }
  }
  let size: Size
  let theme: Theme
  static let standard = Self(size: .automatic, theme: .whiteOnBlack)
  init(size: Size, theme: Theme) { self.size = size; self.theme = theme }
  init(sizeRaw: String?, themeRaw: String?) {
    size = sizeRaw.flatMap(Size.init(rawValue:)) ?? .automatic
    theme = themeRaw.flatMap(Theme.init(rawValue:)) ?? .whiteOnBlack
  }
  static func load(from defaults: UserDefaults = .standard) -> Self {
    Self(sizeRaw: defaults.object(forKey: sizeKey) as? String,
         themeRaw: defaults.object(forKey: themeKey) as? String)
  }
  func maximum(renderHint: Int) -> Int { size.maximum(renderHint: renderHint) }
  // Persist the semantic preference even when it produces identical pixels
  // at this render size (e.g. automatic 36 vs manual medium).
  @discardableResult mutating func replace(with next: Self, renderHint: Int) -> Bool {
    let changed = !samePixels(as: next, renderHint: renderHint, otherHint: renderHint)
    self = next
    return changed
  }
  // Manual size ignores render-size hints; changes to unused hints must not
  // invalidate otherwise identical cached pixels.
  func samePixels(as other: Self, renderHint: Int, otherHint: Int) -> Bool {
    theme == other.theme && maximum(renderHint: renderHint) == other.maximum(renderHint: otherHint)
  }
}

// Stage 11M: one-shot foreground preview only. Preserve every grapheme and
// prefer sentence punctuation, then whitespace, before a hard grapheme break.
// A failed plan falls back to the existing complete-text/overflow renderer.
struct RegionPiPPreviewPages {
  static let maximumPages = 4
  static let maxCharacters = 120
  static let minimumDwell: TimeInterval = 2.5
  static let maximumDwell: TimeInterval = 6
  private(set) var pages: [String] = []
  private var source: String?
  private var font: Int?
  private(set) var index = 0
  private var shownSince: TimeInterval?

  static func split(_ text: String, totalLimit: Int = maxCharacters, fits: (String) -> Bool) -> [String]? {
    guard (1...RegionDynamicAppleText.maximumTargetCharacters).contains(totalLimit),
      !text.isEmpty, text.utf8.count <= RegionPiPCaptionLayout.maxUTF8Bytes,
      text.count <= totalLimit else { return nil }
    if fits(text) { return [text] }
    let chars = Array(text)
    var result: [String] = []
    var start = 0
    while start < chars.count {
      guard result.count < maximumPages else { return nil }
      let rest = String(chars[start...])
      // The initial whole-text measurement already failed for start == 0.
      if start != 0, fits(rest) { result.append(rest); break }
      var low = 1, high = chars.count - start - 1, best = 0
      // Within this page, the renderer's fit predicate is deterministic.
      // Reuse measured prefixes during punctuation preference selection; never
      // retain geometry or measurements across pages, cues or style changes.
      var measured: [Int: Bool] = [:]
      func prefixFits(_ n: Int) -> Bool {
        if let prior = measured[n] { return prior }
        let fit = fits(String(chars[start..<(start + n)]))
        measured[n] = fit
        return fit
      }
      // Bound the number of UIKit measurements; each chosen page is checked.
      while low <= high {
        let n = low + (high - low) / 2
        if prefixFits(n) { best = n; low = n + 1 }
        else { high = n - 1 }
      }
      guard best > 0 else { return nil }
      let floor = max(1, best * 3 / 5)
      let sentence: Set<Character> = ["。", "！", "？", "；", ".", "!", "?", ";", "\n"]
      let phrase: Set<Character> = ["，", "、", "：", ",", ":"]
      let candidates = Array(stride(from: best, through: floor, by: -1))
      // Do not prefer a punctuation break inside a decimal/number token.
      func safePunctuation(_ n: Int, _ set: Set<Character>) -> Bool {
        let at = start + n - 1
        guard set.contains(chars[at]) else { return false }
        if at > 0, at + 1 < chars.count, chars[at - 1].isNumber, chars[at + 1].isNumber { return false }
        return true
      }
      let choices = candidates.filter { safePunctuation($0, sentence) } +
        candidates.filter { safePunctuation($0, phrase) } +
        candidates.filter { chars[start + $0 - 1].isWhitespace } + [best]
      guard let n = choices.first(where: { prefixFits($0) }) else { return nil }
      result.append(String(chars[start..<(start + n)])); start += n
    }
    guard result.joined() == text, result.allSatisfy({ !$0.isEmpty && !$0.allSatisfy(\.isWhitespace) }) else { return nil }
    return result
  }
  mutating func select(_ text: String, font: Int, totalLimit: Int = maxCharacters,
                       fallback: String? = nil, accept: ([String]) -> Bool = { _ in true }, fits: (String) -> Bool) {
    guard source != text || self.font != font else { return }
    source = text; self.font = font; index = 0; shownSince = nil
    if let proposed = Self.split(text, totalLimit: totalLimit, fits: fits), accept(proposed) { pages = proposed }
    else { pages = [fallback ?? text] }
  }
  static func dwell(_ text: String) -> TimeInterval {
    min(maximumDwell, max(minimumDwell, Double(text.count) / 8))
  }
  func proposedIndex(at now: TimeInterval) -> Int {
    guard now.isFinite, now >= 0, let shownSince, now >= shownSince,
      index + 1 < pages.count, now - shownSince >= Self.dwell(pages[index]) else { return index }
    return index + 1
  }
  // Only successful enqueue can begin a page's dwell. No looping/catch-up.
  mutating func didEnqueue(_ proposed: Int, at now: TimeInterval, enqueuedAt: TimeInterval) {
    guard now.isFinite, now >= 0, enqueuedAt.isFinite, enqueuedAt >= now, pages.indices.contains(proposed),
      proposed == proposedIndex(at: now) else { return }
    if proposed != index || shownSince.map({ now < $0 }) != false {
      index = proposed; shownSince = enqueuedAt
    }
  }
  mutating func suspend() { shownSince = nil }
  mutating func clear() { self = Self() }
}

// Dynamic paging never changes full cue authorization. Every candidate page
// must independently pass the existing CJK/marker gate; no Latin-only page
// may become a new source if the OCR crop misses the overlay marker.
struct RegionDynamicPageState {
  private(set) var caption: RegionDynamicAppleCaption?
  private var plan = RegionPiPPreviewPages()
  private var plannedFont: Int?
  static func safePages(_ pages: [String]) -> Bool {
    !pages.isEmpty && pages.count <= RegionPiPPreviewPages.maximumPages && pages.allSatisfy {
      $0.count <= RegionPiPPreviewPages.maxCharacters && $0.utf8.count <= RegionPiPCaptionLayout.maxUTF8Bytes
        && RegionDynamicAppleText.hasCJK($0) && !RegionOverlayGuard.containsMarker($0)
        && !RegionFeedbackLease.key($0).isEmpty
    }
  }
  mutating func select(_ next: RegionDynamicAppleCaption?, font: Int, fits: (String) -> Bool) {
    guard caption != next || plannedFont != font else { return }
    if caption != next { plan.clear(); caption = next }
    plannedFont = font
    guard let next, RegionDynamicAppleText.target(next.text) == next.text,
      let fallback = RegionDynamicAppleText.preview(next.text) else { plan.clear(); return }
    plan.select(next.text, font: font, totalLimit: RegionDynamicAppleText.maximumTargetCharacters,
      fallback: fallback, accept: Self.safePages) { page in
      page.count <= RegionPiPPreviewPages.maxCharacters && fits(page)
    }
  }
  func proposed(at now: TimeInterval) -> (Int, String)? {
    let index = plan.proposedIndex(at: now)
    guard now.isFinite, now >= 0, caption != nil, plan.pages.indices.contains(index) else { return nil }
    return (index, plan.pages[index])
  }
  func permits(_ selected: RegionDynamicAppleCaption, index: Int, text: String, at now: TimeInterval) -> Bool {
    guard caption == selected, let next = proposed(at: now), next.0 == index, next.1 == text else { return false }
    return Self.safePages([text])
  }
  mutating func didEnqueue(_ index: Int, at now: TimeInterval, enqueuedAt: TimeInterval) {
    plan.didEnqueue(index, at: now, enqueuedAt: enqueuedAt)
  }
  mutating func suspend() { plan.suspend() }
  mutating func clear() { caption = nil; plannedFont = nil; plan.clear() }
}

// Marker and exact displayed digest precede language eligibility. Never use
// substring/fuzzy matching: a genuine Latin source may share overlay words.
enum RegionDynamicOCRClassification: Equatable {
  case overlay, unavailable, source(String)
  static func classify(_ raw: String, matchesDisplayed: (String) -> Bool) -> Self {
    guard raw.utf8.count <= RegionCaptureSnapshot.maxTextBytes else { return .unavailable }
    if RegionOverlayGuard.containsMarker(raw) { return .overlay }
    if !RegionFeedbackLease.key(raw).isEmpty, matchesDisplayed(raw) { return .overlay }
    guard let source = RegionDynamicAppleText.source(raw) else { return .unavailable }
    return .source(source)
  }
}
