import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// Use only the scanner's current supported language inventory. Preserve the
// existing Chinese script aliases and exact language choices; never silently
// fall back to automatic recognition for an unsupported pair.
enum CameraRecognitionLanguagePolicy {
  static func supported(_ wanted: [String], available: [String]) -> [String] {
    let inventory = Set(available)
    var seen = Set<String>()
    return wanted.compactMap { id in
      let code = id == "zh-CN" ? "zh-Hans" : (id == "zh-TW" ? "zh-Hant" : id)
      guard inventory.contains(code), seen.insert(code).inserted else { return nil }
      return code
    }
  }
}

// Two fixed worker lanes: one foreground job and at most one quarantined
// job during normal recovery. Never free native work merely because its caller
// timed out. If both lanes become quarantined, fail closed until one drains.
final class OCRWorkAdmission: @unchecked Sendable {
  static let capacity = 2
  private struct Entry {
    let lane: Int
    var abandoned = false
    var workFinished = false
    var nativeCancelRunning = false
  }
  private let lock = NSLock()
  private var tickets: [UUID: Entry] = [:]
  func reserve() -> UUID? {
    lock.lock(); defer { lock.unlock() }
    guard tickets.count < Self.capacity, !tickets.values.contains(where: { !$0.abandoned }),
          let lane = (0..<Self.capacity).first(where: { lane in !tickets.values.contains(where: { $0.lane == lane }) }) else { return nil }
    let ticket = UUID(); tickets[ticket] = Entry(lane: lane); return ticket
  }
  func lane(for ticket: UUID) -> Int? {
    lock.lock(); defer { lock.unlock() }; return tickets[ticket]?.lane
  }
  func abandon(_ ticket: UUID, nativeCancel: Bool = false) {
    lock.lock(); defer { lock.unlock() }
    guard var entry = tickets[ticket], !entry.workFinished else { return }
    entry.abandoned = true
    entry.nativeCancelRunning = entry.nativeCancelRunning || nativeCancel
    tickets[ticket] = entry
  }
  // Defensive ownership fence: claim the cancellation call exactly once,
  // without rearming a finished call even if another caller tries to abandon.
  func beginAbandon(_ ticket: UUID) -> Bool {
    lock.lock(); defer { lock.unlock() }
    guard var entry = tickets[ticket], !entry.workFinished, !entry.abandoned else { return false }
    entry.abandoned = true; entry.nativeCancelRunning = true
    tickets[ticket] = entry
    return true
  }
  // Called only by the actual work, never its caller.
  func release(_ ticket: UUID) {
    lock.lock(); defer { lock.unlock() }
    guard var entry = tickets[ticket] else { return }
    if entry.nativeCancelRunning { entry.workFinished = true; tickets[ticket] = entry }
    else { tickets.removeValue(forKey: ticket) }
  }
  // VNRequest.cancel() may itself block. Keep its lane until BOTH native
  // operations return, so repeated timeouts cannot spawn unbounded workers.
  func nativeCancelFinished(_ ticket: UUID) {
    lock.lock(); defer { lock.unlock() }
    guard var entry = tickets[ticket], entry.nativeCancelRunning else { return }
    if entry.workFinished { tickets.removeValue(forKey: ticket) }
    else { entry.nativeCancelRunning = false; tickets[ticket] = entry }
  }
}

// Outer provider wait is distinct from the borrowed-file importer. The
// importer retains its own lease until the file is actually drained. Limit
// outstanding provider calls even when the caller has already timed out.
// Each instance owns an independent bounded admission domain.
@MainActor final class NativeProviderWait {
  // Shared by both foreground playback entrances, separate from audio and imports.
  static let playbackMetadata = NativeProviderWait(
    busyMessage: "视频或音频文件仍在读取，请等待旧任务结束后重试",
    timeoutMessage: "媒体信息读取超时，请重试；系统文件任务可能仍在处理")

  private let admission = OCRWorkAdmission()
  private let busyMessage: String
  private let timeoutMessage: String
  init(busyMessage: String = "图片提供商仍在处理旧任务，请稍后重试",
       timeoutMessage: String = "图片导入超时，请重试；系统提供商可能仍在处理") {
    self.busyMessage = busyMessage; self.timeoutMessage = timeoutMessage
  }
  func run<T: Sendable>(timeout: Duration = .seconds(60),
                        operation: @escaping @MainActor @Sendable () async throws -> T) async throws -> T {
    try Task.checkCancellation()
    guard let ticket = admission.reserve() else {
      throw AppError(message: busyMessage)
    }
    let deadline = ContinuousClock().now.advanced(by: timeout)
    let reply = NativeDeadlineReply<T>()
    let lease = admission
    let worker = Task { @MainActor in
      let outcome: Result<T, Error>
      do {
        try Task.checkCancellation()
        guard ContinuousClock().now < deadline else { throw AppError(message: timeoutMessage) }
        let value = try await operation()
        try Task.checkCancellation()
        outcome = .success(value)
      } catch { outcome = .failure(error) }
      lease.release(ticket)
      reply.finish(outcome)
    }
    return try await reply.wait(until: deadline, message: timeoutMessage) {
      // Cancel off the caller executor: cancellation handlers may themselves
      // block. Keep the ticket until the task AND cancellation call return.
      guard lease.beginAbandon(ticket) else { return }
      Task.detached {
        worker.cancel()
        lease.nativeCancelFinished(ticket)
      }
    }
  }
}

// Independent image and media import domains; neither owns the audio gate.
typealias OCRProviderWait = NativeProviderWait

enum OCRRasterBudget {
  static let uprightLimit = 1800
  static let positionedLimit = 2048 // existing video decode is capped at 1920
  static func sourceAllowed(width: Double, height: Double) -> Bool {
    width.isFinite && height.isFinite && width >= 1 && height >= 1 &&
      width <= 16384 && height <= 16384 && width * height <= 64 * 1024 * 1024
  }
  static func positionedAllowed(width: Int, height: Int) -> Bool {
    (1...positionedLimit).contains(width) && (1...positionedLimit).contains(height)
  }
}

// Encoded image admission precedes raster decoding. The provider may still
// materialize a temporary file before our importer runs; we never request Data
// directly from PhotosPicker or allocate beyond this bounded reader.
enum OCRPhotoImport {
  static let photoLimit = 50 * 1024 * 1024
  static let screenshotLimit = 25 * 1024 * 1024
  enum Failure: LocalizedError {
    case invalid, oversized, changed
    var errorDescription: String? {
      switch self {
      case .invalid: return "无法读取有效的图片文件"
      case .oversized: return "图片文件超过导入容量限制"
      case .changed: return "图片文件在读取期间发生变化，请重新选择"
      }
    }
  }
  // Compare descriptor identity, size and nanosecond metadata, not size alone.
  // This detects ordinary in-place mutations; it is not a filesystem snapshot.
  private static func unchanged(_ before: stat, _ after: stat) -> Bool {
    guard before.st_dev == after.st_dev, before.st_ino == after.st_ino,
          before.st_mode == after.st_mode, before.st_size == after.st_size else { return false }
    #if canImport(Darwin)
    return before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec && before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec &&
      before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec && before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec
    #else
    return before.st_mtim.tv_sec == after.st_mtim.tv_sec && before.st_mtim.tv_nsec == after.st_mtim.tv_nsec &&
      before.st_ctim.tv_sec == after.st_ctim.tv_sec && before.st_ctim.tv_nsec == after.st_ctim.tv_nsec
    #endif
  }
  static func read(_ url: URL, limit: Int, check: () throws -> Void = {}) throws -> Data {
    try check()
    guard limit > 0, limit <= photoLimit, url.isFileURL else { throw Failure.invalid }
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
    let values = try url.resourceValues(forKeys: keys)
    guard values.isRegularFile == true, values.isSymbolicLink != true,
          let size = values.fileSize, size > 0 else { throw Failure.invalid }
    guard size <= limit else { throw Failure.oversized }
    let fd = url.withUnsafeFileSystemRepresentation { path -> Int32 in
      guard let path else { return -1 }
      return open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    }
    guard fd >= 0 else { throw Failure.invalid }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG), Int64(info.st_size) == Int64(size) else { throw Failure.changed }
    let initial = info
    var result = Data(); result.reserveCapacity(size)
    while result.count < size {
      try check()
      let amount = min(1024 * 1024, size - result.count)
      guard let chunk = try file.read(upToCount: amount), !chunk.isEmpty, chunk.count <= amount else { throw Failure.changed }
      result.append(chunk)
    }
    try check()
    guard (try file.read(upToCount: 1) ?? Data()).isEmpty else { throw Failure.changed }
    try check()
    guard fstat(fd, &info) == 0, unchanged(initial, info) else { throw Failure.changed }
    var pathInfo = stat()
    let status = url.withUnsafeFileSystemRepresentation { path -> Int32 in
      guard let path else { return -1 }; return lstat(path, &pathInfo)
    }
    guard status == 0, unchanged(initial, pathInfo) else { throw Failure.changed }
    return result
  }
}

// Two protected single-slot inboxes. Reading does not consume a screenshot;
// only the exact file generation can be acknowledged. No implicit overwrite.
final class ScreenshotInboxStorage: @unchecked Sendable {
  struct Identity: Equatable {
    let modified: Date
    let inode: UInt64
    let size: Int
  }
  struct Ticket {
    let identity: Identity
    let data: Data
  }
  private let lock = NSLock()
  private let file: URL
  private let marker: URL
  private let now: () -> Date
  init(file: URL, now: @escaping () -> Date = Date.init) {
    self.file = file; self.marker = file.appendingPathExtension("attempted"); self.now = now
  }
  private func locked<T>(_ work: () throws -> T) rethrows -> T {
    lock.lock(); defer { lock.unlock() }; return try work()
  }
  private func attributes(_ url: URL) throws -> [FileAttributeKey: Any]? {
    do { return try FileManager.default.attributesOfItem(atPath: url.path) }
    catch let error as NSError where error.domain == NSCocoaErrorDomain && (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError) { return nil }
  }
  private func removeIfPresent(_ url: URL) throws {
    if try attributes(url) != nil { try FileManager.default.removeItem(at: url) }
  }
  private func identity() throws -> Identity? {
    guard let a = try attributes(file) else { return nil }
    guard let date = a[.modificationDate] as? Date, let inode = a[.systemFileNumber] as? NSNumber,
          let size = a[.size] as? NSNumber, a[.type] as? FileAttributeType == .typeRegular else {
      throw AppError(message: "待处理截图不可读取，请检查文件状态")
    }
    let age = now().timeIntervalSince(date)
    if age > 600 { try FileManager.default.removeItem(at: file); try removeIfPresent(marker); return nil }
    guard age >= 0, size.intValue > 0, size.intValue <= OCRPhotoImport.screenshotLimit else {
      throw AppError(message: "待处理截图时间或大小异常，未覆盖原文件")
    }
    return .init(modified: date, inode: inode.uint64Value, size: size.intValue)
  }
  var hasImage: Bool { locked { (try? identity()) != nil } }
  func put(_ data: Data) throws {
    try locked {
      guard !data.isEmpty, data.count <= OCRPhotoImport.screenshotLimit else { throw OCRPhotoImport.Failure.oversized }
      guard try identity() == nil else { throw AppError(message: "还有待处理截图，请先翻译或放弃后再导入") }
      try removeIfPresent(marker)
      try data.write(to: file, options: [.atomic, .completeFileProtection])
    }
  }
  func peek() throws -> Ticket? {
    try locked {
      guard let first = try identity() else { return nil }
      let data = try OCRPhotoImport.read(file, limit: OCRPhotoImport.screenshotLimit)
      guard try identity() == first else { throw OCRPhotoImport.Failure.changed }
      return .init(identity: first, data: data)
    }
  }
  // Persist the attempt marker BEFORE starting an automatic OCR/translation.
  // A cancelled or failed attempt cannot silently restart on reopening the UI.
  func claimAutomaticAttempt(_ ticket: Ticket) -> Bool {
    locked {
      do {
        guard try identity() == ticket.identity, try attributes(marker) == nil else { return false }
        try Data([1]).write(to: marker, options: [.atomic, .completeFileProtection])
        return true
      } catch { return false }
    }
  }
  // Explicit confirmation also suppresses future automatic attempts if it is
  // cancelled before the actual translation admission point.
  func markConfirmedAttempt(_ ticket: Ticket) -> Bool {
    locked {
      do {
        guard try identity() == ticket.identity else { return false }
        if try attributes(marker) == nil { try Data([1]).write(to: marker, options: [.atomic, .completeFileProtection]) }
        return true
      } catch { return false }
    }
  }
  // Admission validates the exact pending generation without consuming it.
  func isCurrent(_ ticket: Ticket) -> Bool {
    locked { (try? identity()) == ticket.identity }
  }
  func matchesContents(_ ticket: Ticket) throws -> Bool {
    try locked {
      guard try identity() == ticket.identity else { return false }
      return try OCRPhotoImport.read(file, limit: OCRPhotoImport.screenshotLimit) == ticket.data && identity() == ticket.identity
    }
  }
  func acknowledge(_ ticket: Ticket) throws -> Bool {
    try locked {
      guard try identity() == ticket.identity else { return false }
      guard try OCRPhotoImport.read(file, limit: OCRPhotoImport.screenshotLimit) == ticket.data,
            try identity() == ticket.identity else { return false }
      try FileManager.default.removeItem(at: file)
      // A stale marker is harmless: put clears it before accepting a new slot.
      try? removeIfPresent(marker)
      return true
    }
  }
}

// Cancellation-aware candidate extraction. Keep the existing order and nil
// filtering, but never return a partially extracted result after cancellation.
enum OCRPostprocess {
  static func compactMap<S: Sequence, T>(_ elements: S, check: () throws -> Void,
                                         transform: (S.Element) throws -> T?) throws -> [T] {
    try check()
    var result: [T] = []
    for element in elements {
      try check()
      if let value = try transform(element) { result.append(value) }
    }
    try check()
    return result
  }
}

// Persisted preferences and native OCR geometry are untrusted numeric inputs.
// Clamp before passing them to a slider, renderer, or integer conversion.
enum SafeNumericPreference {
  static func bounded(_ value: Double, in range: ClosedRange<Double>, fallback: Double) -> Double {
    min(range.upperBound, max(range.lowerBound, value.isFinite ? value : fallback))
  }
  static func font(_ value: Double) -> Double { bounded(value, in: 16...40, fallback: 23) }
}

// Keep Vision's advertised identifiers and priority order. Never guess a
// supported language when capability discovery fails, or cross Chinese scripts.
enum ImageOCRLanguagePolicy {
  private static func tag(_ raw: String) -> String {
    raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "_", with: "-")
  }
  private static func script(_ raw: String) -> String? {
    let code = tag(raw)
    if code == "zh-cn" || code == "zh-sg" || code == "zh-hans" || code.hasPrefix("zh-hans-") { return "hans" }
    if code == "zh-tw" || code == "zh-hk" || code == "zh-mo" || code == "zh-hant" || code.hasPrefix("zh-hant-") { return "hant" }
    return nil
  }
  static func match(_ requested: String, supported: [String]) -> String? {
    let wanted = tag(requested)
    guard let language = wanted.split(separator: "-", omittingEmptySubsequences: false).first,
          (2...3).contains(language.utf8.count), language.utf8.allSatisfy({ (97...122).contains($0) }) else { return nil }
    if let exact = supported.first(where: { tag($0) == wanted }) { return exact }
    if language == "zh" {
      guard let wantedScript = script(wanted) else { return nil }
      return supported.first { script($0) == wantedScript }
    }
    return supported.first { tag($0) == language } ?? supported.first { tag($0).hasPrefix(language + "-") }
  }
  // Vision codes for every app language Vision can recognize, keyed by app
  // language id (keep in sync with Language.all). Languages Vision cannot
  // recognize (Urdu) are absent so they are skipped, never sent as invalid
  // codes; select() still intersects with the runtime supported list.
  static let allLanguageIDs = [
    "zh-CN", "it-IT", "en-US", "zh-TW", "fr-FR", "de-DE", "es-ES", "pt-PT",
    "ja-JP", "ko-KR", "ar-SA", "ur-PK", "ru-RU",
  ]
  static let visionCodeByLanguageID: [String: String] = [
    "zh-CN": "zh-Hans", "zh-TW": "zh-Hant", "en-US": "en-US", "it-IT": "it-IT",
    "es-ES": "es-ES", "fr-FR": "fr-FR", "de-DE": "de-DE", "ja-JP": "ja-JP",
    "ko-KR": "ko-KR", "pt-PT": "pt-BR", "ru-RU": "ru-RU", "ar-SA": "ar-SA",
  ]
  // Map app language ids to Vision recognition codes, preserving order and
  // dropping unmapped ids. An explicitly chosen source language is moved to
  // the front so Vision ranks it first.
  static func visionLanguages(forIDs ids: [String], preferredID: String? = nil) -> [String] {
    var seen = Set<String>()
    var codes = ids.compactMap { visionCodeByLanguageID[$0] }.filter { seen.insert($0).inserted }
    if let preferredID, let code = visionCodeByLanguageID[preferredID] {
      codes.removeAll { $0 == code }
      codes.insert(code, at: 0)
    }
    return codes
  }
  static func select(_ requested: [String], supported: [String]) -> [String] {
    // Keep the existing multilingual assistance for Chinese/Italian/English.
    // If Traditional is explicitly requested without Simplified, don't add
    // Simplified merely as a default candidate.
    let scripts = Set(requested.compactMap(script))
    let defaults = scripts == ["hant"] ? ["it-IT", "en-US"] : ["zh-Hans", "it-IT", "en-US"]
    // Widened multilingual candidates: every app language Vision supports,
    // after the requested languages and defaults. A single explicitly
    // requested Chinese script still excludes the other script so an
    // explicit Simplified/Traditional choice is not diluted.
    var widened = visionLanguages(forIDs: allLanguageIDs)
    if scripts == ["hant"] { widened.removeAll { $0 == "zh-Hans" } }
    if scripts == ["hans"] { widened.removeAll { $0 == "zh-Hant" } }
    var seen = Set<String>()
    return (requested + defaults + widened).compactMap { match($0, supported: supported) }
      .filter { seen.insert(tag($0)).inserted }
  }
}

// Photo page language resolution. An explicit picker choice wins over the
// legacy local/remote pair; "auto" (or the legacy auto-direction toggle with
// no stored choice) defers to text detection via the current `up` value.
// Empty stored ids mean "not chosen yet" and keep the legacy pair behavior.
enum PhotoLanguageResolver {
  static let autoID = "auto"
  static func resolve(sourceID: String, targetID: String, localID: String, remoteID: String,
                      up: Bool, autoDirection: Bool, allIDs: [String]) -> (fromID: String, toID: String, auto: Bool) {
    let explicit = allIDs.contains(sourceID) ? sourceID : nil
    let auto = explicit == nil && (sourceID == autoID || autoDirection)
    let fromID = explicit ?? (up ? localID : remoteID)
    let fallbackTarget = fromID == localID ? remoteID : localID
    let toID = allIDs.contains(targetID) ? targetID : fallbackTarget
    return (fromID, toID, auto)
  }
}

// In-app photo imports translate automatically once OCR produced text.
// Shortcut/inbox imports never auto-translate here; they keep their existing
// in-app authorization flow. Equal source/target languages never translate.
enum PhotoAutoTranslatePolicy {
  static func shouldAutoTranslate(inAppImport: Bool, sourceEmpty: Bool, busy: Bool, sameLanguage: Bool) -> Bool {
    inAppImport && !sourceEmpty && !busy && !sameLanguage
  }
}

// Vision coordinates are normalized, bottom-left origin. Reject invalid
// observations before sorting; clip small edge overshoot to the image.
struct OCRNormalizedBox: Equatable, Sendable {
  let x: Double
  let y: Double // top-left origin
  let width: Double
  let height: Double
  init?(x: Double, bottom: Double, width: Double, height: Double) {
    guard x.isFinite, bottom.isFinite, width.isFinite, height.isFinite,
          (-1...1).contains(x), (-1...1).contains(bottom),
          width > 0, width <= 2, height > 0, height <= 2 else { return nil }
    let left = max(0, x), right = min(1, x + width)
    let lower = max(0, bottom), upper = min(1, bottom + height)
    guard right > left, upper > lower else { return nil }
    self.x = left; self.y = 1 - upper; self.width = right - left; self.height = upper - lower
  }
  var row: Int { Int(((1 - y - height / 2) * 100).rounded()) }
}

// Portable validation: never paint a translation over the wrong source line.
// A failed, empty or cancelled OCR attempt must not erase the last
// usable original. Call only after the caller validates its operation token.
struct RetainedOCROriginal: Equatable {
  private(set) var text = ""
  @discardableResult
  mutating func record(_ candidate: String) -> Bool {
    guard !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
    text = candidate
    return true
  }
  mutating func clear() { text = "" }
}

struct PositionedLine: Codable, Identifiable, Equatable {
  let id: Int
  let text: String
  let x: Double
  let y: Double  // normalized top-left origin
  let width: Double
  let height: Double
}
struct LineTranslation: Codable, Equatable {
  let id: Int
  let translation: String
}
enum PositionedTranslation {
  static let maxLines = 40
  static func payload(_ lines: [PositionedLine]) throws -> String {
    guard !lines.isEmpty, lines.count <= maxLines, Set(lines.map(\.id)).count == lines.count else {
      throw AppError(message: "位置翻译一次最多支持 40 行，且必须有有效文字")
    }
    struct Item: Encodable {
      let id: Int
      let text: String
    }
    return String(
      decoding: try JSONEncoder().encode(lines.map { Item(id: $0.id, text: $0.text) }),
      as: UTF8.self)
  }
  static func parse(_ raw: String, lines: [PositionedLine]) throws -> [Int: String] {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.hasPrefix("```"), text.hasSuffix("```"), let newline = text.firstIndex(of: "\n") {
      text = String(text[text.index(after: newline)...].dropLast(3)).trimmingCharacters(
        in: .whitespacesAndNewlines)
    }
    guard let decoded = try? JSONDecoder().decode([LineTranslation].self, from: Data(text.utf8)),
      decoded.count == lines.count, Set(decoded.map(\.id)) == Set(lines.map(\.id)),
      Set(decoded.map(\.id)).count == decoded.count,
      decoded.allSatisfy({ !$0.translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
      )
    else { throw AppError(message: "模型未返回完整的逐行译文，未生成覆盖图。请更换模型或使用普通翻译。") }
    return Dictionary(uniqueKeysWithValues: decoded.map { ($0.id, $0.translation) })
  }
}

// Normalized top-left region independent of device orientation and display scale.
struct ScreenCropRegion: Equatable {
  let x: Double
  let y: Double
  let width: Double
  let height: Double
  init(width: Double, height: Double, horizontal: Double, vertical: Double) {
    func unit(_ value: Double, fallback: Double) -> Double { value.isFinite ? min(1, max(0, value)) : fallback }
    self.width = max(0.05, unit(width, fallback: 0.90))
    self.height = max(0.05, unit(height, fallback: 0.16))
    x = (1 - self.width) * unit(horizontal, fallback: 0.5)
    y = (1 - self.height) * unit(vertical, fallback: 0.82)
  }
  func pixelBounds(width pixelsWide: Int, height pixelsHigh: Int) -> CGRect? {
    guard pixelsWide > 0, pixelsHigh > 0, pixelsWide <= 100_000, pixelsHigh <= 100_000 else { return nil }
    let left = min(pixelsWide - 1, max(0, Int((x * Double(pixelsWide)).rounded(.down))))
    let top = min(pixelsHigh - 1, max(0, Int((y * Double(pixelsHigh)).rounded(.down))))
    let right = min(pixelsWide, max(left + 1, Int(((x + width) * Double(pixelsWide)).rounded(.up))))
    let bottom = min(pixelsHigh, max(top + 1, Int(((y + height) * Double(pixelsHigh)).rounded(.up))))
    return CGRect(x: left, y: top, width: right - left, height: bottom - top)
  }
}

// Photo page region selection: a user-drawn normalized (top-left origin)
// rectangle, independent of display size. All geometry is clamped to the
// unit square with a minimum size so cropping can never leave the image.
enum PhotoCropGeometry {
  static let minimumNormalizedSize = 0.01
  static func clampedNormalized(_ rect: CGRect) -> CGRect {
    let r = rect.standardized
    guard r.minX.isFinite, r.minY.isFinite, r.width.isFinite, r.height.isFinite else {
      return CGRect(x: 0, y: 0, width: 1, height: 1)
    }
    let width = min(max(r.width, minimumNormalizedSize), 1)
    let height = min(max(r.height, minimumNormalizedSize), 1)
    let x = min(max(r.minX, 0), 1 - width)
    let y = min(max(r.minY, 0), 1 - height)
    return CGRect(x: x, y: y, width: width, height: height)
  }
  // Rectangle spanned by two normalized points, in any drag direction.
  static func rect(from start: CGPoint, to end: CGPoint) -> CGRect {
    clampedNormalized(CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y))
  }
  // Move a normalized rectangle by a normalized delta, clamped to the image.
  static func moved(_ rect: CGRect, dx: Double, dy: Double) -> CGRect {
    let r = clampedNormalized(rect)
    guard dx.isFinite, dy.isFinite else { return r }
    return clampedNormalized(CGRect(x: r.minX + dx, y: r.minY + dy, width: r.width, height: r.height))
  }
  // Pixel bounds for cropping, mirroring ScreenCropRegion.pixelBounds:
  // floor the origin, ceil the far edge, always at least one pixel inside.
  static func pixelRect(normalized: CGRect, imageSize: CGSize) -> CGRect {
    guard imageSize.width.isFinite, imageSize.height.isFinite,
          imageSize.width >= 1, imageSize.height >= 1 else { return .zero }
    let r = clampedNormalized(normalized)
    let w = Double(imageSize.width), h = Double(imageSize.height)
    let left = min(Int(w) - 1, max(0, Int((r.minX * w).rounded(.down))))
    let top = min(Int(h) - 1, max(0, Int((r.minY * h).rounded(.down))))
    let right = min(Int(w), max(left + 1, Int((r.maxX * w).rounded(.up))))
    let bottom = min(Int(h), max(top + 1, Int((r.maxY * h).rounded(.up))))
    return CGRect(x: left, y: top, width: right - left, height: bottom - top)
  }
  // Lines recognized inside a crop are reported in crop space; remap them to
  // full-image normalized space so overlays stay on the original photo.
  static func remap(_ line: PositionedLine, in normalized: CGRect) -> PositionedLine {
    let r = clampedNormalized(normalized)
    return PositionedLine(id: line.id, text: line.text,
      x: r.minX + line.x * r.width, y: r.minY + line.y * r.height,
      width: line.width * r.width, height: line.height * r.height)
  }
  static func remap(_ lines: [PositionedLine], in normalized: CGRect) -> [PositionedLine] {
    lines.map { remap($0, in: normalized) }
  }
}

// Session-local, bounded OCR subtitle scheduling. No image or audio is retained.
// A stable normalized source is translated at most once while cached. At most
// one request can be outstanding, and late responses cannot repaint new text.
struct RegionSubtitleGate {
  struct Request: Equatable { let id: UUID; let source: String }
  private(set) var source = ""
  private(set) var translation = ""
  private(set) var outstanding: Request?
  private var observations = 0
  private let strictRevision: Bool
  private var revision = UUID()
  private var requestRevision: UUID?
  private var lastVideoCloudStart: TimeInterval?
  static let videoCloudInterval: TimeInterval = 1
  init(strictRevision: Bool = false) { self.strictRevision = strictRevision }
  func isCurrent(_ request: Request) -> Bool {
    outstanding == request && source == request.source && (!strictRevision || requestRevision == revision)
  }
  var needsCancellation: Bool { outstanding.map { !isCurrent($0) } ?? false }
  private var cache: [String: String] = [:]
  private var order: [String] = []
  static let capacity = 128
  static let byteLimit = 4096
  var cacheCount: Int { cache.count }
  // Expose confirmation state without weakening the two-frame admission rule.
  var awaitingConfirmation: Bool { !source.isEmpty && observations == 1 }

  static func normalized(_ raw: String) -> String {
    guard raw.utf8.count <= byteLimit else { return "" }
    let normalized = raw.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    // NFC can expand some Unicode scalars. Bound the final identity as well.
    return normalized.utf8.count <= byteLimit ? normalized : ""
  }
  mutating func observe(_ raw: String) {
    let next = Self.normalized(raw)
    if next != source { revision = UUID(); source = next; translation = ""; observations = 1 }
    else { observations = min(2, observations + 1) }
    if observations >= 2, !source.isEmpty, let cached = cache[source] {
      translation = cached; touch(source)
    }
  }
  // Presentation is read-only and uses the same confirmed cue as request admission.
  func videoCaption(authorized: Bool, showOriginal: Bool, showTranslation: Bool) -> RegionVideoCaption {
    guard authorized, observations >= 2, !source.isEmpty else { return .empty }
    return RegionVideoCaption(original: showOriginal ? source : "", translated: showTranslation ? translation : "")
  }
  mutating func nextRequest() -> Request? {
    guard observations >= 2, !source.isEmpty, translation.isEmpty, outstanding == nil else { return nil }
    let request = Request(id: UUID(), source: source); outstanding = request; requestRevision = revision; return request
  }
  // Video only: rate-limit actual admissions, not OCR, cached captions or
  // local translation. No queue of obsolete cues, and seek/blank frames do
  // not replenish the budget. A rejected admission leaves no outstanding work.
  mutating func nextVideoRequest(cloud: Bool, uptime: TimeInterval) -> Request? {
    if cloud {
      guard uptime.isFinite, uptime >= 0,
            lastVideoCloudStart.map({ uptime - $0 >= Self.videoCloudInterval }) ?? true else { return nil }
    }
    guard let request = nextRequest() else { return nil }
    if cloud { lastVideoCloudStart = uptime }
    return request
  }
  @discardableResult mutating func finish(_ request: Request, output: String) -> Bool {
    guard outstanding == request else { return false }
    let current = isCurrent(request)
    outstanding = nil; requestRevision = nil
    if strictRevision && !current { return false }
    let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.utf8.count <= Self.byteLimit else { return false }
    cache[request.source] = trimmed; touch(request.source)
    if order.count > Self.capacity { cache.removeValue(forKey: order.removeFirst()) }
    if source == request.source, observations >= 2 { translation = trimmed; return true }
    return false
  }
  mutating func fail(_ request: Request) { if outstanding == request { outstanding = nil; requestRevision = nil } }
  // Seek/stop discards pending work and screen state. Preserve only same-session
  // cache if explicitly requested; engine/language changes create a new gate.
  mutating func reset(keepCache: Bool = false) {
    source = ""; translation = ""; observations = 0; outstanding = nil; revision = UUID(); requestRevision = nil
    if !keepCache { cache.removeAll(); order.removeAll(); lastVideoCloudStart = nil }
  }
  private mutating func touch(_ key: String) {
    // Avoid scanning and mutating the LRU array for a no-op hit.
    guard order.last != key else { return }
    order.removeAll { $0 == key }; order.append(key)
  }
}

// Single snapshot for inline video overlay and full text panel.
struct RegionVideoCaption: Equatable {
  let original: String
  let translated: String
  static let empty = Self(original: "", translated: "")
  var isEmpty: Bool { original.isEmpty && translated.isEmpty }
}

// Presentation controls are independent of OCR and request admission.
struct RegionVideoCaptionStyle: Equatable {
  static let fontRange: ClosedRange<Double> = 14...34
  static let opacityRange: ClosedRange<Double> = 0...1
  static let defaultFont = 18.0
  static let defaultOpacity = 0.78
  let fontSize: Double
  let opacity: Double
  init(fontSize: Double, opacity: Double) {
    self.fontSize = fontSize.isFinite ? min(Self.fontRange.upperBound, max(Self.fontRange.lowerBound, fontSize)) : Self.defaultFont
    self.opacity = opacity.isFinite ? min(Self.opacityRange.upperBound, max(Self.opacityRange.lowerBound, opacity)) : Self.defaultOpacity
  }
  var originalFontSize: Double { max(12, fontSize * 0.80) }
}

// Dedicated preference keys: video-region OCR styling is independent of audio,
// screen capture, PiP and provider configuration. Never store subtitle text here.
enum RegionVideoPresentationKeys {
  static let language = "regionVideo.presentation.v1.language"
  static let visible = "regionVideo.presentation.v1.visible"
  static let top = "regionVideo.presentation.v1.top"
  static let font = "regionVideo.presentation.v1.font"
  static let opacity = "regionVideo.presentation.v1.opacity"
  static let defaultVisible = true
  static let defaultTop = false
  static let all = [language, visible, top, font, opacity]
}

// KVO may deliver playback transitions away from the main actor. Only this
// small token is shared with the observer; no view state is accessed there.
// A pause/buffer/resume cycle invalidates all pre-interruption evidence, even
// when the sampling loop never saw the intermediate state.
final class RegionVideoPlaybackEpoch: @unchecked Sendable {
  private let lock = NSLock()
  private var current: UUID?
  func update(playing: Bool) {
    lock.lock(); defer { lock.unlock() }
    if playing { if current == nil { current = UUID() } }
    else { current = nil }
  }
  // Seek notifications can arrive without a pause/resume transition. Rotate
  // the ticket under the same lock, but never turn paused playback into playing.
  func discontinuity() {
    lock.lock(); defer { lock.unlock() }
    if current != nil { current = UUID() }
  }
  func ticket() -> UUID? {
    lock.lock(); defer { lock.unlock() }
    return current
  }
  func permits(_ ticket: UUID?) -> Bool {
    lock.lock(); defer { lock.unlock() }
    return ticket != nil && current == ticket
  }
}

// Only distinct, forward-moving decoded video frames can confirm a cue.
// This is an evidence lease, not a playback or translation duration limit.
struct RegionVideoFrameEvidence {
  enum Decision: Equatable { case newFrame, newSequence, duplicate, invalid }
  static let maximumGap: TimeInterval = 2
  private(set) var pts: TimeInterval?
  private var sampledAt: TimeInterval?

  func classify(pts next: TimeInterval, uptime: TimeInterval) -> Decision {
    guard next.isFinite, next >= 0, uptime.isFinite, uptime >= 0 else { return .invalid }
    guard let pts, let sampledAt else { return .newFrame }
    guard next >= pts, uptime >= sampledAt else { return .invalid }
    if next == pts { return uptime - sampledAt <= Self.maximumGap ? .duplicate : .invalid }
    guard uptime > sampledAt else { return .invalid }
    return uptime - sampledAt > Self.maximumGap || next - pts > Self.maximumGap ? .newSequence : .newFrame
  }
  // Called only after OCR and playback freshness checks have succeeded.
  @discardableResult mutating func record(pts next: TimeInterval, uptime: TimeInterval) -> Decision {
    let decision = classify(pts: next, uptime: uptime)
    if decision == .newFrame || decision == .newSequence { pts = next; sampledAt = uptime }
    else if decision == .invalid { reset() }
    return decision
  }
  func permits(playbackTime: TimeInterval, uptime: TimeInterval, playing: Bool) -> Bool {
    guard playing, let pts, let sampledAt, playbackTime.isFinite, playbackTime >= 0,
          uptime.isFinite, uptime >= sampledAt else { return false }
    return uptime - sampledAt <= Self.maximumGap && abs(playbackTime - pts) <= 1.5
  }
  mutating func reset() { pts = nil; sampledAt = nil }
}

// Opt-in OCR throttling, not a second source of subtitle evidence. A full-size
// rendered crop must match byte for byte; one skip consumes the anchor. Only a
// successful real OCR can create another anchor. No text or API result is cached here.
struct RegionVideoOCRPixels: Equatable {
  static let byteLimit = 4 * 1024 * 1024
  let width: Int
  let height: Int
  let bytes: Data
  static func byteCount(width: Int, height: Int) -> Int? {
    guard width > 0, height > 0, width <= 1920, height <= 1920,
          width * height <= byteLimit / 4 else { return nil }
    return width * height * 4
  }
  init?(width: Int, height: Int, bytes: Data) {
    guard Self.byteCount(width: width, height: height) == bytes.count else { return nil }
    self.width = width; self.height = height; self.bytes = bytes
  }
}
struct RegionVideoOCRReuse {
  private struct Anchor {
    let pixels: RegionVideoOCRPixels
    let epoch: UUID
    let pts: TimeInterval
    let uptime: TimeInterval
  }
  private var anchor: Anchor?
  static let maximumAge: TimeInterval = 1.25
  mutating func reset() { anchor = nil }
  mutating func record(_ pixels: RegionVideoOCRPixels?, epoch: UUID?, pts: TimeInterval, uptime: TimeInterval) {
    anchor = nil
    guard let pixels, let epoch, pts.isFinite, pts >= 0, uptime.isFinite, uptime >= 0 else { return }
    anchor = Anchor(pixels: pixels, epoch: epoch, pts: pts, uptime: uptime)
  }
  mutating func shouldSkip(_ pixels: RegionVideoOCRPixels?, epoch: UUID?, previousPTS: TimeInterval?,
                           pts: TimeInterval, uptime: TimeInterval, stableAndFresh: Bool) -> Bool {
    defer { anchor = nil } // consume on either outcome; next new frame needs real OCR
    guard stableAndFresh, let anchor, let pixels, let epoch, anchor.epoch == epoch,
          previousPTS == anchor.pts, pts.isFinite, pts > anchor.pts, pts - anchor.pts <= 1,
          uptime.isFinite, uptime >= anchor.uptime, uptime - anchor.uptime <= Self.maximumAge else { return false }
    return pixels == anchor.pixels
  }
}

// A conservative per-scan circuit breaker for the experimental player output.
// A missing buffer is not another subtitle observation. Never switch back and
// forth between decoder clocks during a single scan.
struct RegionVideoFrameRoute {
  enum Result { case fresh, missing, invalid }
  private(set) var direct: Bool
  private(set) var misses = 0
  static let missLimit = 3
  static let maxDimension = 1920
  init(direct: Bool) { self.direct = direct }
  static func eligible(width: Double, height: Double, identityTransform: Bool, plainGeometry: Bool) -> Bool {
    identityTransform && plainGeometry && width.isFinite && height.isFinite &&
      width >= 1 && height >= 1 && width <= Double(maxDimension) && height <= Double(maxDimension) &&
      width.rounded() == width && height.rounded() == height
  }
  static func validTime(requested: Double, presented: Double) -> Bool {
    requested.isFinite && presented.isFinite && requested >= 0 && presented >= 0 && abs(requested - presented) <= 1
  }
  mutating func newEpoch() { misses = 0 }
  // True only at the irreversible transition to the compatibility decoder.
  @discardableResult mutating func observe(_ result: Result) -> Bool {
    guard direct else { return false }
    switch result {
    case .fresh: misses = 0
    case .missing: misses += 1
    case .invalid: misses = Self.missLimit
    }
    guard misses >= Self.missLimit else { return false }
    direct = false; return true
  }
}

// Prefer quicker confirmation of newly recognized text; keep the usual idle
// and stable-cue cadence. No catch-up bursts after a slow native operation.
struct RegionVideoScanCadence {
  static let standard: UInt64 = 450_000_000
  static let minimumRest: UInt64 = 150_000_000
  static func delay(started: TimeInterval, finished: TimeInterval,
                    awaitingConfirmation: Bool, playing: Bool, recovering: Bool) -> UInt64 {
    guard awaitingConfirmation, playing, !recovering,
          started.isFinite, finished.isFinite, started >= 0, finished >= started else { return standard }
    let elapsed = finished - started
    guard elapsed < 0.45 else { return minimumRest }
    let spent = UInt64((elapsed * 1_000_000_000).rounded(.down))
    return max(minimumRest, standard - min(spent, standard))
  }
}

// A file picker result is not permission to reopen a dismissed video view.
// Inactive may be caused by the system picker itself; only background, memory
// pressure and dismissal revoke an outstanding selection. MainActor owns this.
struct RegionVideoLifecycle {
  private(set) var visible = false
  private(set) var pendingSelection = false
  mutating func appear() { visible = true }
  mutating func disappear() { visible = false; revokeSelection() }
  mutating func requestSelection(active: Bool) -> Bool {
    guard visible, active, !pendingSelection else { return false }
    pendingSelection = true; return true
  }
  mutating func consumeSelection(active: Bool) -> Bool {
    let permitted = visible && pendingSelection && active
    pendingSelection = false
    return permitted
  }
  mutating func revokeSelection() { pendingSelection = false }
  func permitsWork(active: Bool) -> Bool { visible && active }
}

// A local native call may ignore cancellation. Deadline revokes acceptance,
// never grants a replacement worker or releases the native resource owner.
struct RegionVideoOperationWatch {
  enum Kind: String { case frame, ocr }
  struct Ticket: Equatable { let id: UUID; let kind: Kind; let started: TimeInterval }
  static let timeout: TimeInterval = 10
  private(set) var current: Ticket?
  mutating func begin(_ kind: Kind, uptime: TimeInterval) -> Ticket? {
    guard current == nil, uptime.isFinite, uptime >= 0 else { return nil }
    let ticket = Ticket(id: UUID(), kind: kind, started: uptime)
    current = ticket; return ticket
  }
  func permits(_ ticket: Ticket, uptime: TimeInterval) -> Bool {
    current == ticket && uptime.isFinite && uptime >= ticket.started && uptime - ticket.started < Self.timeout
  }
  func expired(uptime: TimeInterval) -> Bool {
    guard let current else { return false }
    return !permits(current, uptime: uptime)
  }
  mutating func finish(_ ticket: Ticket) { if current == ticket { current = nil } }
  mutating func reset() { current = nil }
}

// Bounded local frame/OCR recovery. Callers whitelist native error codes;
// never pass provider errors or cancellation into this budget. Only distinct,
// fresh successful OCR observations can replenish it (not pause or duplicate).
struct RegionVideoRecovery {
  static let retryDelays: [UInt64] = [450_000_000, 900_000_000, 1_800_000_000]
  private(set) var failures = 0
  private var healthyFrames = 0
  var recovering: Bool { failures > 0 }

  mutating func retryDelay(recoverable: Bool) -> UInt64? {
    healthyFrames = 0
    guard recoverable, failures < Self.retryDelays.count else { return nil }
    let delay = Self.retryDelays[failures]
    failures += 1
    return delay
  }
  // Returns true only when an ongoing recovery has been confirmed.
  @discardableResult mutating func acceptedFrame() -> Bool {
    guard recovering else { return false }
    healthyFrames += 1
    guard healthyFrames >= 2 else { return false }
    failures = 0; healthyFrames = 0
    return true
  }
  mutating func interruptEvidence() { healthyFrames = 0 }
}

// Polling the same mailbox frame repeatedly cannot prove subtitle stability.
// The caller validates session ID, freshness and capture state before feeding it.
struct RegionCaptureConsumer {
  private(set) var gate = RegionSubtitleGate()
  private var lastTime: TimeInterval?
  private let requireCueID: Bool
  private(set) var currentCueID: UUID?
  private var revision = UUID()
  private var requestRevision: UUID?
  init(requireCueID: Bool = false) { self.requireCueID = requireCueID }
  private mutating func breakCue() {
    currentCueID = nil; revision = UUID(); gate.observe("")
  }
  func matchesCue(_ cueID: UUID?) -> Bool {
    guard let cueID else { return false }
    return currentCueID == cueID
  }
  func permits(_ request: RegionSubtitleGate.Request, cueID: UUID?) -> Bool {
    gate.outstanding == request && (!requireCueID || (matchesCue(cueID) && requestRevision == revision))
  }
  var needsCancellation: Bool {
    guard let request = gate.outstanding else { return false }
    return !permits(request, cueID: currentCueID) || gate.source != request.source
  }
  mutating func observe(text: String?, time: TimeInterval?, previousMatchingTime: TimeInterval? = nil, cueID: UUID? = nil) {
    guard let text, let time, time.isFinite else { breakCue(); return }
    if let lastTime, time <= lastTime { return }
    if requireCueID && (cueID == nil || RegionSubtitleGate.normalized(text).isEmpty) {
      lastTime = time; breakCue(); return
    }
    if let lastTime, time - lastTime > 2 { breakCue() }
    if requireCueID && cueID != currentCueID { breakCue(); currentCueID = cueID }
    // Only trust explicit evidence supplied by the validated capture mailbox.
    // Do not count a prior frame already seen by this consumer twice.
    if let prior = previousMatchingTime, prior.isFinite, prior < time,
       time - prior <= 2, lastTime.map({ prior > $0 }) ?? true {
      gate.observe(text)
    }
    lastTime = time
    gate.observe(text)
  }
  mutating func nextRequest() -> RegionSubtitleGate.Request? {
    guard let request = gate.nextRequest() else { return nil }
    requestRevision = revision; return request
  }
  @discardableResult mutating func finish(_ request: RegionSubtitleGate.Request, output: String) -> Bool {
    guard gate.outstanding == request else { return false }
    if requireCueID && (!permits(request, cueID: currentCueID) || gate.source != request.source) {
      fail(request); return false // Revoked replies must not enter the cache.
    }
    requestRevision = nil
    return gate.finish(request, output: output)
  }
  mutating func fail(_ request: RegionSubtitleGate.Request) {
    guard gate.outstanding == request else { return }
    gate.fail(request); requestRevision = nil
  }
  mutating func reset() { gate.reset(); lastTime = nil; currentCueID = nil; revision = UUID(); requestRevision = nil }
}

// A one-shot, in-memory handoff to the native PiP experiment. It is not a
// stream or authorization to continue capture/translation in the background.
struct RegionPiPCaption: Equatable {
  let id: UUID
  let sessionID: UUID
  let text: String
  let createdAt: TimeInterval
  static let lifetime: TimeInterval = 20
  static let characterLimit = 120

  static func make(sessionID: UUID, expectedSource: String, currentSource: String,
                   translation: String, frameAge: TimeInterval, uptime: TimeInterval) -> Self? {
    let source = RegionSubtitleGate.normalized(expectedSource)
    let current = RegionSubtitleGate.normalized(currentSource)
    let output = RegionSubtitleGate.normalized(translation)
    guard uptime.isFinite, uptime >= 0, frameAge.isFinite, frameAge >= 0, frameAge <= 4,
          !source.isEmpty, source == current, !output.isEmpty else { return nil }
    let display = displayText(output)
    return Self(id: UUID(), sessionID: sessionID, text: display, createdAt: uptime)
  }
  static func displayText(_ text: String) -> String {
    text.count <= characterLimit ? text : String(text.prefix(characterLimit - 1)) + "…"
  }
  func visible(at uptime: TimeInterval, foreground: Bool, captureStopped: Bool) -> String? {
    guard foreground, captureStopped, uptime.isFinite, uptime >= createdAt,
          uptime - createdAt < Self.lifetime else { return nil }
    return text
  }
}

// Stage 8I: independently revocable, one-shot native renderer authorization.
// A pending handoff may wait for capture to stop, but cannot render. An explicit
// prepare action grants only the remaining original foreground lifetime.
struct RegionNativeCaptionAuthorization {
  private enum State { case pending, authorized, revoked }
  private var state: State = .pending
  private var caption: RegionPiPCaption?
  private var lastUptime: TimeInterval?
  var revoked: Bool { state == .revoked }
  init(caption: RegionPiPCaption) { self.caption = caption }

  mutating func revoke() { state = .revoked; caption = nil; lastUptime = nil }

  @discardableResult mutating func validate(at uptime: TimeInterval, foreground: Bool,
                                            captureStopped: Bool) -> Bool {
    guard state != .revoked, let caption,
      lastUptime.map({ uptime >= $0 }) ?? true,
      caption.visible(at: uptime, foreground: foreground, captureStopped: true) != nil,
      state != .authorized || captureStopped else { revoke(); return false }
    lastUptime = uptime
    return true
  }
  mutating func authorize(at uptime: TimeInterval, foreground: Bool, captureStopped: Bool) -> Bool {
    guard validate(at: uptime, foreground: foreground, captureStopped: captureStopped),
      state == .pending, captureStopped else { return false }
    state = .authorized
    return true
  }
  mutating func text(at uptime: TimeInterval, foreground: Bool, captureStopped: Bool) -> String? {
    guard validate(at: uptime, foreground: foreground, captureStopped: captureStopped),
      state == .authorized else { return nil }
    return caption?.text
  }
}

// A collision-free, in-memory comparison key, not a persisted hash. OCR
// may insert a space or line break between Chinese/Japanese glyphs when the
// caption wraps. Preserve Latin/Korean word boundaries and all punctuation.
// This is an exact whole-caption match, not a fuzzy substring filter.
enum RegionOverlayFingerprint {
  static func key(_ raw: String) -> String {
    let normalized = RegionSubtitleGate.normalized(raw)
    guard !normalized.isEmpty else { return "" }
    let scalars = Array(normalized.unicodeScalars)
    var result = String.UnicodeScalarView()
    for i in scalars.indices {
      let scalar = scalars[i]
      if scalar.value == 32, i > 0, i + 1 < scalars.count,
         isUnspacedScript(scalars[i - 1]), isUnspacedScript(scalars[i + 1]) { continue }
      result.append(scalar)
    }
    return String(result)
  }
  private static func isUnspacedScript(_ s: Unicode.Scalar) -> Bool {
    let v = s.value
    return (0x3400...0x4DBF).contains(v) || (0x4E00...0x9FFF).contains(v) ||
      (0x20000...0x2EBEF).contains(v) || (0x30000...0x323AF).contains(v) ||
      (0x3041...0x3096).contains(v) || (0x30A1...0x30FA).contains(v)
  }
  static func variants(for output: String) -> Set<String> {
    let normalized = RegionSubtitleGate.normalized(output)
    guard !normalized.isEmpty else { return [] }
    let display = RegionPiPCaption.displayText(normalized)
    var keys: Set<String> = [key(normalized)]
    if display != normalized {
      let prefix = String(display.dropLast())
      for variant in [display, prefix, prefix + "..."] {
        let k = key(variant)
        if !k.isEmpty { keys.insert(k) }
      }
    }
    return keys
  }
}

// Host-only latest-caption relay. The renderer never receives a translation
// from another capture run or engine generation. Keep no disk transcript.
struct RegionCaptionRelay {
  struct Caption: Equatable {
    let sessionID: UUID
    let generation: UUID
    let source: String
    let text: String
    let frameTime: TimeInterval
    let receivedUptime: TimeInterval
    let expiresUptime: TimeInterval
  }
  private(set) var caption: Caption?
  // Recent accepted outputs are scoped to this run. Keep comparison keys
  // precomputed; each entry has at most four bounded strings. Expire by
  // monotonic time so an old caption cannot block legitimate input forever.
  static let feedbackCapacity = 8
  static let feedbackLifetime: TimeInterval = 15
  private struct Feedback {
    let output: String
    let keys: Set<String>
    let acceptedAt: TimeInterval
  }
  private var recentOutputs: [Feedback] = []
  var feedbackCount: Int { recentOutputs.count }
  private var lastAccepted: Caption?
  static let freshness: TimeInterval = 4
  static func sourceMatchesOutput(_ source: String, output: String) -> Bool {
    let a = RegionOverlayFingerprint.key(source), b = RegionOverlayFingerprint.key(output)
    return !a.isEmpty && !b.isEmpty && a == b
  }
  func rejectsFeedback(_ text: String, uptime: TimeInterval) -> Bool {
    let candidate = RegionOverlayFingerprint.key(text)
    guard !candidate.isEmpty else { return false }
    return recentOutputs.contains { entry in
      // A malformed or backwards clock must not bypass existing protection.
      let retained = !uptime.isFinite || uptime < entry.acceptedAt ||
        uptime - entry.acceptedAt <= Self.feedbackLifetime
      return retained && entry.keys.contains(candidate)
    }
  }
  mutating func clear() { caption = nil }
  mutating func reset() { caption = nil; recentOutputs.removeAll(); lastAccepted = nil }
  mutating func update(sessionID: UUID, generation: UUID, expectedSource: String,
                       currentSource: String, translation: String, frameTime: TimeInterval,
                       now: TimeInterval, uptime: TimeInterval, foreground: Bool) {
    // Only the owner may reset the relay for a replacement run. A delayed
    // update from another identity must not erase the current caption or cache.
    if let old = lastAccepted, old.sessionID != sessionID || old.generation != generation { return }
    let source = RegionSubtitleGate.normalized(currentSource)
    let expected = RegionSubtitleGate.normalized(expectedSource)
    let output = RegionSubtitleGate.normalized(translation)
    guard foreground, now.isFinite, frameTime.isFinite, uptime.isFinite, uptime >= 0,
      now >= frameTime, now - frameTime <= Self.freshness,
      !source.isEmpty, source == expected, !output.isEmpty, !rejectsFeedback(source, uptime: uptime) else { clear(); return }
    if let old = lastAccepted, old.sessionID == sessionID, old.generation == generation {
      guard frameTime >= old.frameTime, uptime >= old.receivedUptime else { clear(); return }
      if frameTime == old.frameTime {
        // A cleared or expired frame cannot acquire a new lease. Even a
        // different translation for the same frame must not resurrect it.
        guard old.source == source, old.text == output,
          uptime <= old.expiresUptime else { clear(); return }
        return
      }
    }
    let remaining = Self.freshness - (now - frameTime)
    let expiry = uptime + remaining
    guard expiry.isFinite else { clear(); return }
    let accepted = Caption(sessionID: sessionID, generation: generation, source: source,
      text: output, frameTime: frameTime, receivedUptime: uptime, expiresUptime: expiry)
    caption = accepted
    lastAccepted = accepted
    // Unique, most-recent-first retention, bounded even under long-running OCR.
    recentOutputs.removeAll { $0.output == output || uptime - $0.acceptedAt > Self.feedbackLifetime }
    recentOutputs.insert(Feedback(output: output, keys: RegionOverlayFingerprint.variants(for: output), acceptedAt: uptime), at: 0)
    if recentOutputs.count > Self.feedbackCapacity { recentOutputs.removeLast() }
  }
  func visible(sessionID: UUID, generation: UUID, now: TimeInterval, uptime: TimeInterval,
               foreground: Bool) -> Caption? {
    guard foreground, let caption, caption.sessionID == sessionID, caption.generation == generation,
      now.isFinite, uptime.isFinite, now >= caption.frameTime, now - caption.frameTime <= Self.freshness,
      uptime >= caption.receivedUptime, uptime <= caption.expiresUptime else { return nil }
    return caption
  }
}

// Stage 8F: portable, host-memory-only consumer contract. NOT connected to
// the native PiP renderer or broadcast extension. Explicit foreground review
// authorization is required; this must not be used as background permission.
// A new consumer is required for every session/generation or revoked lease.
struct RegionPiPCaptionConsumer {
  let sessionID: UUID
  let generation: UUID
  static let maxInputBytes = 2048
  private var lastWall: TimeInterval?
  private var lastUptime: TimeInterval?
  private var lastFrame: TimeInterval?
  private var display: Display?
  private(set) var ended = false

  private struct Display {
    let text: String
    let received: TimeInterval
    let originalExpiry: TimeInterval
    let deadline: TimeInterval
  }

  init(sessionID: UUID, generation: UUID) {
    self.sessionID = sessionID
    self.generation = generation
  }

  // Clearing removes the display without forgetting the high-water mark.
  mutating func clear() { display = nil }
  mutating func end() { clear(); ended = true }

  // Call with the current relay on every poll, including when it has cleared.
  // No queue, disk persistence, source text, API calls or background fallback.
  mutating func poll(relay: RegionCaptionRelay, sessionID: UUID, generation: UUID,
                     now: TimeInterval, uptime: TimeInterval, foreground: Bool,
                     reviewAuthorized: Bool) -> String? {
    guard !ended else { return nil }
    guard foreground, reviewAuthorized, sessionID == self.sessionID,
          generation == self.generation, now.isFinite, uptime.isFinite, uptime >= 0,
          lastWall.map({ now >= $0 }) ?? true,
          lastUptime.map({ uptime >= $0 }) ?? true else { end(); return nil }
    lastWall = now; lastUptime = uptime
    // Expiry is irreversible for this frame, including after a long poll gap.
    if let current = display, uptime >= current.deadline { clear() }
    guard let candidate = relay.visible(sessionID: sessionID, generation: generation,
                                       now: now, uptime: uptime, foreground: foreground) else {
      clear(); return nil
    }
    let remaining = RegionCaptionRelay.freshness - (now - candidate.frameTime)
    let deadline = min(candidate.expiresUptime, uptime + remaining)
    // Reject malformed or excessive payloads before constructing display text.
    guard candidate.frameTime.isFinite, candidate.receivedUptime.isFinite,
          candidate.expiresUptime.isFinite, candidate.receivedUptime >= 0,
          uptime >= candidate.receivedUptime,
          candidate.expiresUptime - candidate.receivedUptime <= RegionCaptionRelay.freshness,
          deadline.isFinite, deadline > uptime,
          candidate.text.utf8.count <= Self.maxInputBytes, !candidate.text.isEmpty else {
      // Even a rejected newer candidate cannot later be resurrected with
      // changed payload or timing under the same frame identity.
      if candidate.frameTime.isFinite,
         lastFrame.map({ candidate.frameTime > $0 }) ?? true { lastFrame = candidate.frameTime }
      clear(); return nil
    }
    let text = RegionPiPCaption.displayText(candidate.text)
    if let lastFrame, candidate.frameTime <= lastFrame {
      guard candidate.frameTime == lastFrame, let current = display,
            current.text == text, current.received == candidate.receivedUptime,
            current.originalExpiry == candidate.expiresUptime else { clear(); return nil }
      // A repeated poll may shorten, but can never extend, the original lease.
      let shortened = min(current.deadline, deadline)
      guard uptime < shortened else { clear(); return nil }
      display = Display(text: current.text, received: current.received,
                        originalExpiry: current.originalExpiry, deadline: shortened)
      return current.text
    }
    lastFrame = candidate.frameTime
    display = Display(text: text, received: candidate.receivedUptime,
                      originalExpiry: candidate.expiresUptime, deadline: deadline)
    return text
  }
}

// Stage 8G: owned foreground renderer adapter. No native PiP or background
// capability. Only the current owner can mutate or clear the displayed text.
struct RegionForegroundCaptionRenderer {
  private var consumer: RegionPiPCaptionConsumer?
  private(set) var owner: UUID?
  private(set) var text: String?

  mutating func begin(sessionID: UUID, generation: UUID, foreground: Bool,
                      authorized: Bool) -> UUID? {
    // Replacing an owner always invalidates its old display and callbacks.
    invalidate()
    guard foreground, authorized else { return nil }
    let token = UUID()
    owner = token
    consumer = RegionPiPCaptionConsumer(sessionID: sessionID, generation: generation)
    return token
  }
  mutating func invalidate() {
    consumer?.end(); consumer = nil; owner = nil; text = nil
  }
  mutating func close(owner token: UUID) {
    guard owner == token else { return }
    invalidate()
  }
  // A retryable feedback write must hide unprotected text, not discard the
  // current owner or translation authorization. The next poll revalidates it.
  mutating func suppressDisplay(owner token: UUID) {
    guard owner == token else { return }
    text = nil
  }
  mutating func update(owner token: UUID, relay: RegionCaptionRelay, sessionID: UUID,
                       generation: UUID, now: TimeInterval, uptime: TimeInterval,
                       foreground: Bool, authorized: Bool) {
    guard owner == token, var current = consumer else { return }
    let next = current.poll(relay: relay, sessionID: sessionID, generation: generation,
                            now: now, uptime: uptime, foreground: foreground,
                            reviewAuthorized: authorized)
    if current.ended { invalidate(); return }
    consumer = current
    text = next
  }
}

// A native live renderer may only reuse a currently visible, already
// fingerprint-published foreground caption. It must not extend the relay lease.
enum RegionLivePiPPolicy {
  static func display(caption: RegionCaptionRelay.Caption?, published: String?,
                      sessionID: UUID, generation: UUID, now: TimeInterval,
                      uptime: TimeInterval, authorized: Bool) -> String? {
    guard authorized, let caption, let published, caption.sessionID == sessionID,
          caption.generation == generation, now.isFinite, uptime.isFinite,
          now >= caption.frameTime, now - caption.frameTime <= RegionCaptionRelay.freshness,
          uptime >= caption.receivedUptime, uptime < caption.expiresUptime,
          !published.isEmpty, published == RegionPiPCaption.displayText(caption.text) else { return nil }
    return published
  }
}

// The expected engine is a complete immutable selection, not merely its ID.
// No silent fallback when a configured provider is edited or removed.
enum RegionTranslationAuthorization {
  static func ticketMatches(expected: UUID?, presented: UUID) -> Bool { expected == presented }
  static func matches(expected: FeatureTranslationEngine, current: FeatureTranslationEngine?,
                      live: Bool, foreground: Bool) -> Bool {
    live && foreground && current == expected
  }
}

// Completed screen results belong to the exact route, not the current picker labels.
struct ScreenResultRoute: Equatable {
  let mode: String
  let sourceID: String
  let targetID: String
  let selection: String
  let engine: FeatureTranslationEngine?
  let positioned: Bool
  let crop: ScreenCropRegion?
  let custom: String
  var cloudSettings: CloudTextSettings? = nil
  var configurationAvailable: Bool = true
  func permits(current: Self, available: Bool) -> Bool {
    available && configurationAvailable && engine != nil && sourceID != targetID && self == current
  }
}
