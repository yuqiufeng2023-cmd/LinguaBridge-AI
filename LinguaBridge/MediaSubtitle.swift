import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// Portable model: all timestamps are integer milliseconds on the source media timeline.
struct MediaSubtitleCue: Codable, Equatable, Identifiable, Sendable {
  var id = UUID()
  var startMS: Int
  var endMS: Int
  var original: String
  var translated: String
}
enum MediaSubtitleError: LocalizedError {
  case invalidTimeline, emptyText, tooManyCues, incompleteTranslation
  var errorDescription: String? {
    switch self {
    case .invalidTimeline: return "字幕时间轴无效、重叠或超出原文件长度"
    case .emptyText: return "字幕内容不能为空"
    case .tooManyCues: return "字幕数量或文字总量超过安全上限"
    case .incompleteTranslation: return "仍有未完成的字幕，请先继续翻译"
    }
  }
}
enum MediaSubtitleFormat: String, CaseIterable, Identifiable {
  case srt, vtt, ass, txt
  var id: String { rawValue }
  var label: String { rawValue.uppercased() }
}
enum MediaSubtitleLanguage: String, CaseIterable, Identifiable {
  case original, translation, bilingual
  var id: String { rawValue }
  var label: String {
    switch self { case .original: return "原文"; case .translation: return "译文"; case .bilingual: return "双语（原文在上）" }
  }
}
// Unknown values from older/newer preference versions degrade to translated text.
// This does not select or change any translation engine.
extension MediaSubtitleLanguage {
  static func regionVideoPreference(_ raw: String) -> Self {
    Self(rawValue: raw) ?? .translation
  }
}
// Display timestamps must come from a ready native item, not the last UI
// checkpoint. A missing/invalid clock clears the caption without advancing it.
enum MediaPlaybackClock {
  // SwiftUI or other callers may deliver nonfinite or out-of-range values.
  static func seekPosition(milliseconds: Double, durationMS: Int) -> Int? {
    guard durationMS > 0, milliseconds.isFinite else { return nil }
    if milliseconds <= 0 { return 0 }
    if milliseconds >= Double(durationMS) { return durationMS }
    return Int(exactly: milliseconds.rounded(.towardZero))
  }
  // A failed/unready item or invalid clock cannot certify newly played cues.
  // Unlike displayMS this permits the exact terminal checkpoint.
  static func confirmedPosition(seconds: Double, ready: Bool, durationMS: Int) -> Int? {
    guard ready, durationMS > 0, seconds.isFinite, seconds >= 0 else { return nil }
    let milliseconds = seconds * 1000
    guard milliseconds.isFinite else { return nil }
    if milliseconds >= Double(durationMS) { return durationMS }
    guard milliseconds < Double(Int.max) else { return nil }
    return Int(milliseconds.rounded(.down))
  }
  static func displayMS(seconds: Double, ready: Bool, durationMS: Int) -> Int? {
    guard ready, durationMS > 0, seconds.isFinite, seconds >= 0 else { return nil }
    let milliseconds = seconds * 1000
    guard milliseconds.isFinite, milliseconds < Double(durationMS), milliseconds < Double(Int.max) else { return nil }
    return Int(milliseconds.rounded(.down))
  }
}
// Pure seek/drain state machine mirroring MediaLiveJob.seek/stop/
// handleInterruptionEnded (LiveVideoAudio.swift). Dragging during playback
// cancels the in-flight window and restarts at the target; a seek issued
// while a retired worker is still draining is queued (latest drag wins)
// and consumed exactly once when the drain completes. Every accepted seek
// clears the caption so the ticker resyncs it at the new position.
struct MediaSeekState: Equatable {
  enum Action: Equatable {
    case ignored, none, positionSet(Int), restart(Int), queued(Int)
  }
  private(set) var running = false
  private(set) var opening = false
  private(set) var draining = false
  private(set) var pendingSeekMS: Int?
  private(set) var requestedPosition: Int?
  private(set) var positionMS = 0
  // True while the visible caption is cleared and awaits ticker resync.
  private(set) var captionCleared = false
  // Whether stop() will find a worker task to retire (job.work != nil).
  private var workerActive = false
  mutating func startRunning() {
    running = true; workerActive = true; captionCleared = false
  }
  mutating func setOpening(_ value: Bool) { opening = value }
  mutating func setWorkerRetiring(_ value: Bool) { workerActive = value }
  mutating func seek(toMS ms: Int, durationMS: Int) -> Action {
    guard durationMS > 0, !opening else { return .ignored }
    let target = min(max(0, ms), durationMS)
    captionCleared = true
    if draining {
      pendingSeekMS = target; requestedPosition = target; positionMS = target
      return .queued(target)
    }
    guard running else {
      requestedPosition = target; positionMS = target
      return .positionSet(target)
    }
    pendingSeekMS = target
    stop()
    if !draining {
      pendingSeekMS = nil; requestedPosition = target; positionMS = target
      running = true; workerActive = true
      return .restart(target)
    }
    return .queued(target)
  }
  mutating func stop() {
    running = false; captionCleared = true
    if workerActive { draining = true; workerActive = false }
  }
  // The retired worker finished: consume a queued seek exactly once.
  mutating func drainCompleted() -> Action {
    guard draining else { return .none }
    draining = false
    guard let target = pendingSeekMS else { return .none }
    pendingSeekMS = nil; requestedPosition = target; positionMS = target
    captionCleared = true; running = true; workerActive = true
    return .restart(target)
  }
  // Interruption resume must not clobber a seek target queued during the
  // drain: the queued drag wins over the pre-interruption position.
  mutating func resumeAfterInterruption(currentPositionMS: Int) -> Action {
    let target = pendingSeekMS ?? currentPositionMS
    pendingSeekMS = target
    if draining { return .queued(target) }
    pendingSeekMS = nil; requestedPosition = target; positionMS = target
    running = true; workerActive = true
    return .restart(target)
  }
  mutating func setPosition(_ ms: Int) {
    requestedPosition = ms; positionMS = ms
  }
  mutating func close() {
    pendingSeekMS = nil; running = false; draining = false; workerActive = false
  }
}
enum MediaSubtitle {
  // Total duration is bounded only by a 7-day sanity limit; long files are
  // processed in sequential segments of at most segmentDurationMS each, so
  // there is no 2-hour total rejection and no silent truncation.
  static let maximumDurationMS = 604_800_000 // 7 days; sanity bound only.
  static let segmentDurationMS = 7_200_000 // 2 hours per processing segment.
  static let maximumCues = 4000 // per segment, not per file.
  static let maximumTextBytes = 2_000_000 // per segment, not per file.
  // Split a timeline into consecutive segment ranges of at most segmentMS.
  // Invalid inputs yield no segments rather than a partial plan.
  static func segmentRanges(durationMS: Int, segmentMS: Int = segmentDurationMS) -> [Range<Int>] {
    guard durationMS > 0, segmentMS > 0 else { return [] }
    var ranges: [Range<Int>] = []
    var start = 0
    while start < durationMS {
      let end = start + min(segmentMS, durationMS - start)
      ranges.append(start..<end)
      start = end
    }
    return ranges
  }
  // Validate a whole timeline segment by segment: ordering and non-overlap
  // are global, while cue-count and text-byte budgets apply per segment so
  // a multi-segment file is never rejected for its total length alone.
  static func validate(_ cues: [MediaSubtitleCue], durationMS: Int, requireTranslation: Bool = false) throws {
    guard (1...maximumDurationMS).contains(durationMS) else { throw MediaSubtitleError.invalidTimeline }
    guard Set(cues.map(\.id)).count == cues.count else { throw MediaSubtitleError.tooManyCues }
    let segments = segmentRanges(durationMS: durationMS)
    var previousEnd = 0
    var segmentIndex = 0, segmentCues = 0, segmentBytes = 0
    for cue in cues {
      guard cue.startMS >= previousEnd, cue.endMS > cue.startMS, cue.endMS <= durationMS else { throw MediaSubtitleError.invalidTimeline }
      guard !clean(cue.original).isEmpty else { throw MediaSubtitleError.emptyText }
      if requireTranslation && clean(cue.translated).isEmpty { throw MediaSubtitleError.incompleteTranslation }
      while segmentIndex < segments.count - 1, cue.startMS >= segments[segmentIndex].upperBound {
        segmentIndex += 1; segmentCues = 0; segmentBytes = 0
      }
      // The cue timeline must be legal relative to its segment offset.
      let segment = segments[segmentIndex]
      guard cue.startMS - segment.lowerBound >= 0, cue.endMS - segment.lowerBound > cue.startMS - segment.lowerBound else {
        throw MediaSubtitleError.invalidTimeline
      }
      segmentCues += 1
      segmentBytes += cue.original.utf8.count + cue.translated.utf8.count
      guard segmentCues <= maximumCues, segmentBytes <= maximumTextBytes else { throw MediaSubtitleError.tooManyCues }
      previousEnd = cue.endMS
    }
  }
  // Prevent an input string from introducing a new cue or ASS formatting override.
  static func clean(_ value: String) -> String {
    value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
      .components(separatedBy: .newlines).map { line in
        String(line.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) || $0 == "\t" })
          .trimmingCharacters(in: .whitespacesAndNewlines)
      }.filter { !$0.isEmpty }.joined(separator: "\n")
  }
  // Binary search on a validated, sorted timeline. Half-open intervals avoid duplicate captions.
  static func cueAt(in cues: [MediaSubtitleCue], atMS ms: Int) -> MediaSubtitleCue? {
    guard ms >= 0 else { return nil }
    var lower = 0, upper = cues.count
    while lower < upper {
      let mid = lower + (upper - lower) / 2
      if cues[mid].startMS <= ms { lower = mid + 1 } else { upper = mid }
    }
    guard lower > 0 else { return nil }
    let cue = cues[lower - 1]
    return ms < cue.endMS ? cue : nil
  }
  static func activeCue(in cues: [MediaSubtitleCue], atMS ms: Int) -> MediaSubtitleCue? {
    cueAt(in: cues, atMS: ms)
  }
  static func playbackText(_ cue: MediaSubtitleCue, language: MediaSubtitleLanguage) -> String {
    switch language {
    case .original: return clean(cue.original)
    case .translation: return clean(cue.translated)
    case .bilingual: return [clean(cue.original), clean(cue.translated)].filter { !$0.isEmpty }.joined(separator: "\n")
    }
  }
  static func clock(_ ms: Int, separator: String = ",") -> String {
    let t = max(0, min(ms, maximumDurationMS))
    return String(format: "%02d:%02d:%02d%@%03d", t / 3_600_000, (t / 60_000) % 60, (t / 1000) % 60, separator, t % 1000)
  }
  static func assClock(_ cs: Int) -> String {
    String(format: "%d:%02d:%02d.%02d", cs / 360_000, (cs / 6000) % 60, (cs / 100) % 60, cs % 100)
  }
  fileprivate static func markupEscape(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
  }
  private static func assEscape(_ s: String) -> String {
    s.replacingOccurrences(of: "\\", with: "＼").replacingOccurrences(of: "{", with: "｛").replacingOccurrences(of: "}", with: "｝").replacingOccurrences(of: "\n", with: "\\N")
  }
  // Shared export building blocks: the batch exporter and the streaming
  // exporter format every cue through these so their bytes cannot drift.
  static func exportContent(_ cue: MediaSubtitleCue, language: MediaSubtitleLanguage) -> String {
    switch language { case .original: return clean(cue.original); case .translation: return clean(cue.translated); case .bilingual: return clean(cue.original) + "\n" + clean(cue.translated) }
  }
  static func exportHeader(format: MediaSubtitleFormat) -> String {
    switch format {
    case .txt, .srt: return ""
    case .vtt: return "WEBVTT\n\n"
    case .ass:
      return """
      [Script Info]
      ScriptType: v4.00+
      PlayResX: 1920
      PlayResY: 1080
      WrapStyle: 0
      ScaledBorderAndShadow: yes

      [V4+ Styles]
      Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
      Style: Default,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,1,2,40,40,48,1

      [Events]
      Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
      """ + "\n"
    }
  }
  static func exportSeparator(format: MediaSubtitleFormat) -> String {
    format == .ass ? "\n" : "\n\n"
  }
  static func exportTrailer(format: MediaSubtitleFormat) -> String {
    switch format { case .txt, .ass: return "\n"; case .srt, .vtt: return "\n\n" }
  }
  static func exportBlock(_ cue: MediaSubtitleCue, index: Int, format: MediaSubtitleFormat, language: MediaSubtitleLanguage) throws -> String {
    let content = exportContent(cue, language: language)
    switch format {
    case .txt:
      // Same timestamped layout as the live transcript TXT: range line, then text.
      return "\(clock(cue.startMS, separator: ".")) – \(clock(cue.endMS, separator: "."))\n\(content)"
    case .srt, .vtt:
      let separator = format == .srt ? "," : "."
      return "\(index + 1)\n\(clock(cue.startMS, separator: separator)) --> \(clock(cue.endMS, separator: separator))\n\(markupEscape(content))"
    case .ass:
      // ASS timing is centisecond-resolution. Reject sub-centisecond cues rather than silently collapsing them.
      let start = cue.startMS / 10, end = cue.endMS / 10
      guard end > start else { throw MediaSubtitleError.invalidTimeline }
      return "Dialogue: 0,\(assClock(start)),\(assClock(end)),Default,,0,0,0,,\(assEscape(content))"
    }
  }
  static func export(_ cues: [MediaSubtitleCue], durationMS: Int, format: MediaSubtitleFormat, language: MediaSubtitleLanguage) throws -> String {
    guard !cues.isEmpty else { throw MediaSubtitleError.emptyText }
    try validate(cues, durationMS: durationMS, requireTranslation: language != .original)
    let blocks = try cues.enumerated().map { index, cue in
      try exportBlock(cue, index: index, format: format, language: language)
    }
    return exportHeader(format: format) + blocks.joined(separator: exportSeparator(format: format)) + exportTrailer(format: format)
  }
}

// Incremental equivalent of MediaSubtitle.validate for timelines that must
// not be materialized whole (e.g. cues streamed from MediaCueStore). The
// accept/reject rules are identical: global ordering and non-overlap,
// per-segment cue-count and text-byte budgets, duplicate cue IDs. Memory
// is O(1) besides the seen-ID set, which duplicate detection requires.
struct MediaSubtitleStreamingValidator {
  let durationMS: Int
  let requireTranslation: Bool
  private(set) var cueCount = 0
  private var previousEnd = 0
  private var segmentIndex = 0
  private var segmentCues = 0
  private var segmentBytes = 0
  private var seenIDs: Set<UUID> = []
  init(durationMS: Int, requireTranslation: Bool = false) throws {
    guard (1...MediaSubtitle.maximumDurationMS).contains(durationMS) else { throw MediaSubtitleError.invalidTimeline }
    self.durationMS = durationMS; self.requireTranslation = requireTranslation
  }
  mutating func consume(_ cue: MediaSubtitleCue) throws {
    guard seenIDs.insert(cue.id).inserted else { throw MediaSubtitleError.tooManyCues }
    guard cue.startMS >= previousEnd, cue.endMS > cue.startMS, cue.endMS <= durationMS else { throw MediaSubtitleError.invalidTimeline }
    guard !MediaSubtitle.clean(cue.original).isEmpty else { throw MediaSubtitleError.emptyText }
    if requireTranslation && MediaSubtitle.clean(cue.translated).isEmpty { throw MediaSubtitleError.incompleteTranslation }
    // Segments are consecutive segmentDurationMS ranges from zero, so the
    // owning segment is arithmetic; budgets reset when it advances.
    let owner = cue.startMS / MediaSubtitle.segmentDurationMS
    if owner != segmentIndex { segmentIndex = owner; segmentCues = 0; segmentBytes = 0 }
    segmentCues += 1
    segmentBytes += cue.original.utf8.count + cue.translated.utf8.count
    guard segmentCues <= MediaSubtitle.maximumCues, segmentBytes <= MediaSubtitle.maximumTextBytes else { throw MediaSubtitleError.tooManyCues }
    previousEnd = cue.endMS
    cueCount += 1
  }
}

// Streaming subtitle exporter: emits the header, then one chunk per cue,
// then the trailer, byte-identical to MediaSubtitle.export for the same
// timeline. Validation is incremental (MediaSubtitleStreamingValidator);
// when write/finish throws, chunks already emitted are partial output and
// the caller must discard them. After finish() the exporter is sealed.
struct MediaSubtitleStreamingExporter {
  let format: MediaSubtitleFormat
  let language: MediaSubtitleLanguage
  private var validator: MediaSubtitleStreamingValidator
  private var finished = false
  var header: String { MediaSubtitle.exportHeader(format: format) }
  var cueCount: Int { validator.cueCount }
  init(format: MediaSubtitleFormat, language: MediaSubtitleLanguage, durationMS: Int) throws {
    self.format = format; self.language = language
    validator = try MediaSubtitleStreamingValidator(durationMS: durationMS, requireTranslation: language != .original)
  }
  mutating func write(_ cue: MediaSubtitleCue) throws -> String {
    guard !finished else { throw MediaSubtitleError.invalidTimeline }
    try validator.consume(cue)
    let block = try MediaSubtitle.exportBlock(cue, index: validator.cueCount - 1, format: format, language: language)
    return (validator.cueCount == 1 ? "" : MediaSubtitle.exportSeparator(format: format)) + block
  }
  mutating func finish() throws -> String {
    guard !finished else { throw MediaSubtitleError.invalidTimeline }
    finished = true
    guard validator.cueCount > 0 else { throw MediaSubtitleError.emptyText }
    return MediaSubtitle.exportTrailer(format: format)
  }
}

// A generous private-copy limit; direct streaming playback does not use this policy.
enum MediaCopyError: LocalizedError, Equatable {
  case tooLarge, insufficientSpace, spaceUnavailable, sourceChanged, copyBusy
  var errorDescription: String? {
    switch self {
    case .tooLarge: return "批量导入文件超过64 GiB上限；可尝试实时播放翻译，或分割文件"
    case .insufficientSpace: return "设备剩余空间不足，无法安全复制文件（需额外保留至少512 MiB）；请释放空间或尝试实时播放"
    case .spaceUnavailable: return "无法确认设备可用空间，请重试"
    case .sourceChanged: return "复制期间原文件大小或内容状态发生变化，请重新选择文件"
    case .copyBusy: return "旧音视频文件仍在复制或清理，请稍后重新导入"
    }
  }
}
enum MediaCopyPolicy {
  static let maximumBytes: Int64 = 64 * 1024 * 1024 * 1024
  static let reserveBytes: Int64 = 512 * 1024 * 1024
  static let chunkBytes = 1024 * 1024
  static let capacityCheckInterval: Int64 = 64 * 1024 * 1024
  static func validateSize(_ size: Int64) throws {
    guard size > 0 else { throw CocoaError(.fileReadCorruptFile) }
    guard size <= maximumBytes else { throw MediaCopyError.tooLarge }
  }
  static func checkSpace(remaining: Int64, available: Int64?) throws {
    guard let available, available >= 0 else { throw MediaCopyError.spaceUnavailable }
    guard remaining >= 0, available >= reserveBytes, remaining <= available - reserveBytes else { throw MediaCopyError.insufficientSpace }
  }
  static func availableBytes(at root: URL) throws -> Int64? {
    // Disk space is used only for the local import admission decision, never transmitted.
    let attrs = try FileManager.default.attributesOfFileSystem(forPath: root.path)
    return (attrs[.systemFreeSize] as? NSNumber)?.int64Value
  }
}

// A coordinator/accessor can execute outside the Swift task context. Carry an
// explicit cancellation signal across that boundary in addition to Task.cancel().
final class MediaCopyCancellation: @unchecked Sendable {
  private let lock = NSLock()
  private var cancelled = false
  func cancel() { lock.lock(); cancelled = true; lock.unlock() }
  func check() throws {
    try Task.checkCancellation()
    lock.lock(); let stopped = cancelled; lock.unlock()
    if stopped { throw CancellationError() }
  }
}

// Own only an app-created private copy. Keeping this lease alive also keeps the
// file alive during cancelled-but-not-yet-returned recognition and playback.
final class MediaImportLease: @unchecked Sendable {
  // Two provider tickets may exist during recovery, but never start two large
  // private copies concurrently. A hung copy retains the physical-copy slot.
  private static let copyLock = NSLock()
  let url: URL
  private let directory: URL
  private init(url: URL, directory: URL) { self.url = url; self.directory = directory }
  static func copy(from source: URL, root: URL = FileManager.default.temporaryDirectory,
                   availableBytes: (URL) throws -> Int64? = MediaCopyPolicy.availableBytes,
                   checkpoint: () throws -> Void = { try Task.checkCancellation() }) throws -> MediaImportLease {
    try checkpoint()
    guard copyLock.try() else { throw MediaCopyError.copyBusy }
    defer { copyLock.unlock() }
    try checkpoint()
    let fm = FileManager.default
    guard source.isFileURL, root.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
    let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
    guard values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let expected = Int64(size)
    try MediaCopyPolicy.validateSize(expected)
    try MediaCopyPolicy.checkSpace(remaining: expected, available: availableBytes(root))
    try checkpoint()
    // Open without following a substituted symlink or blocking on a substituted FIFO.
    let fd = source.withUnsafeFileSystemRepresentation { path in
      guard let path else { return Int32(-1) }
      return open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    }
    guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
    let reader = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? reader.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG), Int64(info.st_size) == expected else {
      throw MediaCopyError.sourceChanged
    }
    let initialSource = try fm.attributesOfItem(atPath: source.path)
    guard (initialSource[.size] as? NSNumber)?.int64Value == expected,
          initialSource[.type] as? FileAttributeType == .typeRegular,
          (initialSource[.systemFileNumber] as? NSNumber).map({ $0.uint64Value == UInt64(info.st_ino) }) != false else { throw MediaCopyError.sourceChanged }
    let directory = root.appendingPathComponent("LinguaBridge-media-" + UUID().uuidString, isDirectory: true)
    #if os(iOS)
    let attributes: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.complete]
    #else
    let attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
    #endif
    try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: attributes)
    do {
      let name = source.lastPathComponent
      guard !name.isEmpty, name != ".", name != ".." else { throw CocoaError(.fileReadInvalidFileName) }
      let url = directory.appendingPathComponent(name, isDirectory: false)
      #if os(iOS)
      let fileAttributes = attributes
      #else
      let fileAttributes: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
      #endif
      guard fm.createFile(atPath: url.path, contents: nil, attributes: fileAttributes) else { throw CocoaError(.fileWriteUnknown) }
      do {
        let writer = try FileHandle(forWritingTo: url)
        var writerClosed = false
        defer { if !writerClosed { try? writer.close() } }
        var written: Int64 = 0, nextCheck = MediaCopyPolicy.capacityCheckInterval
        while written < expected {
          try checkpoint()
          let limit = Int(min(Int64(MediaCopyPolicy.chunkBytes), expected - written))
          guard let data = try reader.read(upToCount: limit), !data.isEmpty, data.count <= limit else { throw MediaCopyError.sourceChanged }
          try checkpoint()
          try writer.write(contentsOf: data)
          written += Int64(data.count)
          if written >= nextCheck {
            try MediaCopyPolicy.checkSpace(remaining: expected - written, available: availableBytes(root))
            nextCheck = written + MediaCopyPolicy.capacityCheckInterval
          }
        }
        try checkpoint()
        guard (try reader.read(upToCount: 1))?.isEmpty != false, fstat(fd, &info) == 0, Int64(info.st_size) == expected else { throw MediaCopyError.sourceChanged }
        try writer.close(); writerClosed = true
      }
      #if os(iOS)
      try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
      #endif
      try checkpoint()
      try MediaCopyPolicy.checkSpace(remaining: 0, available: availableBytes(root))
      // A coordinated read is used by the Files picker. This additional check is
      // best-effort, not a cryptographic guarantee against same-size source edits.
      let finalSource = try fm.attributesOfItem(atPath: source.path)
      guard (finalSource[.size] as? NSNumber)?.int64Value == expected,
            finalSource[.type] as? FileAttributeType == .typeRegular,
            initialSource[.modificationDate] as? Date == finalSource[.modificationDate] as? Date,
            initialSource[.systemFileNumber] as? NSNumber == finalSource[.systemFileNumber] as? NSNumber else { throw MediaCopyError.sourceChanged }
      let copied = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
      guard copied.fileSize == size, copied.isRegularFile == true, copied.isSymbolicLink != true else { throw CocoaError(.fileReadCorruptFile) }
      try checkpoint()
      return MediaImportLease(url: url, directory: directory)
    } catch { try? fm.removeItem(at: directory); throw error }
  }
  deinit { try? FileManager.default.removeItem(at: directory) }
}

// Only app-owned recognition excerpts live under this dedicated root. The
// root is cleaned once on first use in a new app process, never while another
// window in this process is using it. Imported originals and exports are separate.
final class MediaRecognitionScratch: @unchecked Sendable {
  let url: URL
  private let directory: URL
  private init(directory: URL) {
    self.directory = directory; url = directory.appendingPathComponent("excerpt.m4a")
  }
  private static var protection: [FileAttributeKey: Any] {
    #if os(iOS)
    return [.protectionKey: FileProtectionType.complete]
    #else
    return [.posixPermissions: 0o700]
    #endif
  }
  private static let processRoot: Result<URL, Error> = Result {
    try prepareRoot(in: FileManager.default.temporaryDirectory)
  }
  // Called exactly once by processRoot in production. Test parents are isolated.
  static func prepareRoot(in parent: URL) throws -> URL {
    let root = parent.appendingPathComponent("LinguaBridge-recognition-v110", isDirectory: true)
    let fm = FileManager.default
    if let values = try? root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) {
      guard values.isDirectory == true, values.isSymbolicLink != true else { throw CocoaError(.fileWriteInvalidFileName) }
      try fm.removeItem(at: root)
    }
    try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: protection)
    return root
  }
  static func make() throws -> MediaRecognitionScratch { try make(in: processRoot.get()) }
  static func make(in root: URL) throws -> MediaRecognitionScratch {
    try Task.checkCancellation()
    let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: protection)
    return MediaRecognitionScratch(directory: directory)
  }
  deinit { try? FileManager.default.removeItem(at: directory) }
}

// Recognition confidence is an engine heuristic, not a calibrated probability.
// Zero, non-finite and out-of-range values are treated as unavailable.
enum MediaRecognitionMode: String, CaseIterable, Identifiable {
  case speed, balanced, accuracy
  var id: String { rawValue }
  var label: String {
    switch self { case .speed: return "速度优先"; case .balanced: return "智能平衡（默认）"; case .accuracy: return "准确度优先" }
  }
  var explanation: String {
    switch self {
    case .speed: return "仅识别一次，速度最快。"
    case .balanced: return "先显示原文及译文，再复核低置信度片段。"
    case .accuracy: return "先显示原文及译文，再复核每个片段；耗时更长。"
    }
  }
  func needsReview(_ candidates: [MediaRecognitionCandidate]) -> Bool {
    guard !candidates.isEmpty else { return false }
    switch self {
    case .speed: return false
    case .balanced: return candidates.contains { ($0.confidence ?? 0) < 0.85 }
    case .accuracy: return true
    }
  }
}
struct MediaRecognitionCandidate: Sendable {
  let cue: MediaSubtitleCue
  let confidence: Double?
  init(cue: MediaSubtitleCue, confidence: Double?) {
    self.cue = cue
    self.confidence = confidence.flatMap { $0.isFinite && $0 > 0 && $0 <= 1 ? $0 : nil }
  }
}
enum MediaRecognitionReview {
  // Refuse ambiguous alignment, timing changes, missing confidence, numbers changed,
  // or large text edits. Only replace text, never cue identity or first-pass timing.
  static func proposals(first: [MediaRecognitionCandidate], second: [MediaRecognitionCandidate]) -> [UUID: String] {
    guard first.count == second.count, first.count <= MediaSubtitle.maximumCues,
          (try? MediaSubtitle.validate(first.map(\.cue), durationMS: MediaSubtitle.maximumDurationMS)) != nil,
          (try? MediaSubtitle.validate(second.map(\.cue), durationMS: MediaSubtitle.maximumDurationMS)) != nil else { return [:] }
    var result = [UUID: String]()
    for (a, b) in zip(first, second) {
      let x = a.cue, y = b.cue
      guard let p = a.confidence, let q = b.confidence, q >= 0.85, q - p >= 0.10,
            x.startMS >= 0, y.startMS >= 0, x.endMS <= MediaSubtitle.maximumDurationMS, y.endMS <= MediaSubtitle.maximumDurationMS,
            x.endMS > x.startMS, y.endMS > y.startMS else { continue }
      let overlap = max(0, min(x.endMS, y.endMS) - max(x.startMS, y.startMS))
      let span = max(x.endMS, y.endMS) - min(x.startMS, y.startMS)
      guard abs(x.startMS - y.startMS) <= 300, abs(x.endMS - y.endMS) <= 300,
            Double(overlap) / Double(span) >= 0.8 else { continue }
      let old = MediaSubtitle.clean(x.original), new = MediaSubtitle.clean(y.original)
      guard !old.isEmpty, !new.isEmpty, old != new, old.count >= 8, new.count >= 8, old.count <= 256, new.count <= 256,
            old.filter(\.isNumber) == new.filter(\.isNumber) else { continue }
      let lhs = Array(old.lowercased()), rhs = Array(new.lowercased())
      let limit = min(8, max(1, max(lhs.count, rhs.count) / 5))
      guard abs(lhs.count - rhs.count) <= limit, distance(lhs, rhs) <= limit else { continue }
      result[x.id] = new
    }
    return result
  }
  private static func distance(_ a: [Character], _ b: [Character]) -> Int {
    var row = Array(0...b.count)
    for (i, c) in a.enumerated() {
      var next = [i + 1]
      for (j, d) in b.enumerated() { next.append(min(next[j] + 1, row[j + 1] + 1, row[j] + (c == d ? 0 : 1))) }
      row = next
    }
    return row[b.count]
  }
}

// A filename is a hint, never a proof of the actual codec or content.
enum MediaImportPolicy {
  static func hint(for ext: String) -> String {
    switch ext.lowercased() {
    case "ogg", "oga", "opus": return OpusImportPolicy.failureHint
    case "mkv", "webm", "avi": return "此容器可能不受系统支持，请先转换为含音轨的 MP4。仅改扩展名无效。"
    default: return "请检查文件是否已下载、是否有音轨及文件权限；必要时转换为 M4A、WAV 或 MP4。"
    }
  }
}

// Pure policy for Ogg Opus import: header sniffing, opusfile error
// classification and progress clamping. Deliberately free of COpus and
// AVFoundation so portable tests cover it; OpusTranscoder applies it.
enum OpusImportPolicy {
  // opusfile error codes (include/opusfile.h in vendored opusfile 0.12).
  // Literals keep this file independent of the COpus module; keep in sync
  // with Vendor/COpus/Sources/COpus/include/opusfile.h.
  static let opFalse: Int32 = -1         // OP_FALSE
  static let opEOF: Int32 = -2           // OP_EOF
  static let opHole: Int32 = -3          // OP_HOLE
  static let opERead: Int32 = -128       // OP_EREAD
  static let opEFault: Int32 = -129      // OP_EFAULT
  static let opEImpl: Int32 = -130       // OP_EIMPL
  static let opEInval: Int32 = -131      // OP_EINVAL
  static let opENotFormat: Int32 = -132  // OP_ENOTFORMAT
  static let opEBadHeader: Int32 = -133  // OP_EBADHEADER
  static let opEVersion: Int32 = -134    // OP_EVERSION
  static let opENotAudio: Int32 = -135   // OP_ENOTAUDIO
  static let opEBadPacket: Int32 = -136  // OP_EBADPACKET
  static let opEBadLink: Int32 = -137    // OP_EBADLINK
  static let opENoSeek: Int32 = -138     // OP_ENOSEEK
  static let opEBadTimestamp: Int32 = -139 // OP_EBADTIMESTAMP

  enum Failure: Equatable {
    case notOpusFormat, badHeader, corruptStream, unsupportedChannels, writerFailed, cancelled
    var message: String {
      switch self {
      case .notOpusFormat: return "文件不是 Ogg Opus 格式"
      case .badHeader: return "Opus 文件头损坏或不完整"
      case .corruptStream: return "Opus 文件数据损坏或不完整"
      case .unsupportedChannels: return "不支持该 Opus 文件的声道布局（仅支持单声道或立体声）"
      case .writerFailed: return "转换输出失败，请检查存储空间后重试"
      case .cancelled: return "转换已取消"
      }
    }
  }

  // Shown only when Opus transcoding itself fails; a successful transcode
  // needs no hint. Kept in one place so import errors stay consistent.
  static let failureHint = "OGG/Opus 语音转换失败：请确认文件完整且为 WhatsApp 导出的 Opus 语音；也可先离线转换为 M4A 或 WAV 再导入。仅改扩展名无效。"

  // First Ogg page: "OggS" capture pattern at offset 0 and the "OpusHead"
  // magic inside the first 64 bytes. A real first page carries OpusHead at
  // offset 28, so fewer than 36 bytes can never prove the format.
  static func isOggOpus(header: Data) -> Bool {
    let bytes = [UInt8](header.prefix(64))
    guard bytes.count >= 36 else { return false }
    guard Array(bytes[0..<4]) == [0x4F, 0x67, 0x67, 0x53] else { return false } // "OggS"
    let magic: [UInt8] = [0x4F, 0x70, 0x75, 0x73, 0x48, 0x65, 0x61, 0x64] // "OpusHead"
    for start in 4...(bytes.count - magic.count) where Array(bytes[start..<(start + magic.count)]) == magic {
      return true
    }
    return false
  }

  static func classify(code: Int32) -> Failure {
    switch code {
    case opENotFormat, opENotAudio: return .notOpusFormat
    case opEBadHeader, opEVersion: return .badHeader
    case opEImpl: return .unsupportedChannels
    default: return .corruptStream
    }
  }

  // op_pcm_total estimates truncated streams from the last granulepos, so
  // raw fractions can jump backwards; UI progress must never decrease.
  static func monotonicProgress(decoded: Int64, total: Int64, previous: Double) -> Double {
    let base = previous.isFinite ? min(1, max(0, previous)) : 0
    guard total > 0, decoded > 0 else { return base }
    return max(base, min(1, Double(decoded) / Double(total)))
  }
}

// Bound the experimental Core Animation render workload before building layers.
enum MediaBurnPolicy {
  static let maximumDurationMS = 1_800_000
  static let maximumCues = 600
  static func validate(_ cues: [MediaSubtitleCue], durationMS: Int, language: MediaSubtitleLanguage) throws {
    guard durationMS <= maximumDurationMS, cues.count <= maximumCues else {
      throw NSError(domain: "LinguaBridge.MediaBurn", code: 1, userInfo: [NSLocalizedDescriptionKey: "实验版视频导出最多30分钟、600条字幕；仍可导出完整字幕文件。"])
    }
    guard !cues.isEmpty else { throw MediaSubtitleError.emptyText }
    try MediaSubtitle.validate(cues, durationMS: durationMS, requireTranslation: language != .original)
    // At 30 fps, a cue shorter than a frame may disappear entirely.
    guard cues.allSatisfy({ $0.endMS - $0.startMS >= 34 }) else { throw MediaSubtitleError.invalidTimeline }
  }
  static func renderSize(width: Double, height: Double) -> (width: Int, height: Int)? {
    guard width.isFinite, height.isFinite, width >= 2, height >= 2, width <= 16384, height <= 16384 else { return nil }
    let scale = min(1, 1920 / max(width, height), 1080 / min(width, height))
    let w = Int((width * scale / 2).rounded(.down)) * 2
    let h = Int((height * scale / 2).rounded(.down)) * 2
    guard w >= 2, h >= 2 else { return nil }
    return (w, h)
  }
}

// A stall is measured against monotonic time and the highest playback position,
// not the last poll. Oscillating timestamps cannot repeatedly reset the timeout.
// This limits only stalled playback, never the length of a progressing file.
struct LiveVideoProgressWatchdog {
  static let timeout: TimeInterval = 30
  private var highWater: Int
  private var lastProgress: TimeInterval
  private var lastObservation: TimeInterval
  init(position: Int, uptime: TimeInterval) {
    highWater = position; lastProgress = uptime; lastObservation = uptime
  }
  mutating func observe(position: Int, uptime: TimeInterval) -> Bool {
    guard position >= 0, highWater >= 0, uptime.isFinite, lastObservation.isFinite,
      lastObservation >= 0, uptime >= lastObservation,
      uptime - lastProgress < Self.timeout else { return false }
    lastObservation = uptime
    if position > highWater { highWater = position; lastProgress = uptime }
    return true
  }
}

// Playback-only windows are independent of batch/export limits. The clock is
// bounded by representability, not a fixed movie length; only two windows live.
struct LiveVideoWindow: Equatable, Sendable {
  static let spanMS = 12_000
  let startMS: Int
  let endMS: Int
  static func duration(_ seconds: Double) -> Int? {
    guard seconds.isFinite, seconds > 0, seconds < Double(Int.max / 2000) else { return nil }
    return max(1, Int((seconds * 1000).rounded(.up)))
  }
  static func clock(_ ms: Int) -> String {
    let t = max(0, ms)
    let hours = String(t / 3_600_000)
    return (hours.count < 2 ? "0" + hours : hours) + String(format: ":%02d:%02d.%03d", (t / 60_000) % 60, (t / 1000) % 60, t % 1000)
  }
  static func next(at start: Int, total: Int) -> Self? {
    guard start >= 0, start < total else { return nil }
    return .init(startMS: start, endMS: start + min(spanMS, total - start))
  }
  func validate(_ cues: [MediaSubtitleCue]) throws {
    guard cues.count <= 256, Set(cues.map(\.id)).count == cues.count else { throw MediaSubtitleError.tooManyCues }
    var previous = startMS, bytes = 0
    for cue in cues {
      guard cue.startMS >= previous, cue.endMS > cue.startMS, cue.endMS <= endMS else { throw MediaSubtitleError.invalidTimeline }
      guard !MediaSubtitle.clean(cue.original).isEmpty, !MediaSubtitle.clean(cue.translated).isEmpty else { throw MediaSubtitleError.incompleteTranslation }
      bytes += cue.original.utf8.count + cue.translated.utf8.count
      guard bytes <= 128_000 else { throw MediaSubtitleError.tooManyCues }
      previous = cue.endMS
    }
  }
  func caption(at clock: Int, cues: [MediaSubtitleCue]) -> MediaSubtitleCue? {
    guard clock >= startMS, clock < endMS else { return nil }
    return cues.first { $0.startMS <= clock && clock < $0.endMS }
  }
}

// Recognition uses padded audio, but each word belongs to one half-open playback
// window according to its midpoint. Recognition jitter is still possible.
extension LiveVideoWindow {
  static let recognitionPaddingMS = 1_500
  func recognitionRange(total: Int) -> Range<Int> {
    let lower = max(0, startMS - Self.recognitionPaddingMS)
    let upper = endMS + min(Self.recognitionPaddingMS, max(0, total - endMS))
    return lower..<upper
  }
  func ownedWord(start: Double, duration: Double, extraction: Range<Int>) throws -> (start: Double, duration: Double)? {
    guard startMS >= 0, endMS > startMS, endMS - startMS <= Self.spanMS,
          extraction.lowerBound >= 0, extraction.lowerBound <= startMS,
          extraction.upperBound >= endMS, extraction.count <= Self.spanMS + 2 * Self.recognitionPaddingMS else { throw MediaSubtitleError.invalidTimeline }
    let limit = Double(extraction.count) / 1000
    guard start.isFinite, duration.isFinite, start >= 0, duration >= 0,
          start <= limit + 0.05, duration <= limit + 1 else { throw MediaSubtitleError.invalidTimeline }
    // Quantize at the source-millisecond boundary, not the floating-point
    // midpoint: equivalent timestamps in two excerpts need the same owner.
    let offset = extraction.lowerBound - startMS
    let length = endMS - startMS
    let relativeStart = offset + Int((start * 1000).rounded())
    let relativeEnd = min(extraction.upperBound - startMS, offset + Int(((start + duration) * 1000).rounded()))
    let midpoint2 = relativeStart + max(relativeStart, relativeEnd)
    guard midpoint2 >= 0, midpoint2 < 2 * length else { return nil }
    let clippedStart = max(0, relativeStart), clippedEnd = min(length, max(relativeStart + 10, relativeEnd))
    guard clippedEnd > clippedStart else { return nil }
    return (Double(clippedStart) / 1000, Double(clippedEnd - clippedStart) / 1000)
  }
  // Deliberately stringent: only near-digital-zero decoded PCM qualifies.
  static func isDigitalSilence(peak: Float, decodedFrames: Int64, sampleRate: Double, expectedSeconds: Double) -> Bool {
    guard peak.isFinite, peak >= 0, peak <= 0.000001, decodedFrames > 0,
          sampleRate.isFinite, sampleRate > 0, expectedSeconds.isFinite, expectedSeconds > 0 else { return false }
    return abs(Double(decodedFrames) / sampleRate - expectedSeconds) <= min(0.100, expectedSeconds * 0.02)
  }
}

// Bounded, exact-context cache. No credentials or disk persistence; FIFO bounds
// apply to BOTH keys and values, including the previous cue context.
struct LiveVideoTranslationCache {
  struct Key: Hashable { let text: String; let previousSource: String; let previousTranslation: String }
  private var values: [Key: String] = [:]
  private var order: [Key] = []
  private(set) var bytes = 0
  let maxEntries = 128, maxBytes = 128_000
  var count: Int { values.count }
  private func size(_ key: Key, _ value: String) -> Int {
    key.text.utf8.count + key.previousSource.utf8.count + key.previousTranslation.utf8.count + value.utf8.count
  }
  func get(_ key: Key) -> String? { values[key] }
  mutating func put(_ key: Key, _ value: String) {
    let weight = size(key, value)
    guard !MediaSubtitle.clean(value).isEmpty, weight <= maxBytes else { return }
    if let old = values.removeValue(forKey: key) { bytes -= size(key, old); order.removeAll { $0 == key } }
    while order.count >= maxEntries || bytes > maxBytes - weight {
      let first = order.removeFirst()
      if let old = values.removeValue(forKey: first) { bytes -= size(first, old) }
    }
    values[key] = value; order.append(key); bytes += weight
  }
  static func context(previous: MediaSubtitleCue?, next: MediaSubtitleCue) -> MediaSubtitleCue? {
    guard let previous, previous.endMS <= next.startMS, next.startMS - previous.endMS <= 3_000 else { return nil }
    return previous
  }
}


// Scoped to an open file and exact configuration. Never retain credentials in
// this container; the caller supplies a credential fingerprint in its scope.
// A run token prevents late completions from populating a replacement cache.
struct LiveVideoSessionCache<Scope: Equatable> {
  private var scope: Scope?
  private var run: UUID?
  private var cache = LiveVideoTranslationCache()
  var count: Int { cache.count }
  var bytes: Int { cache.bytes }
  mutating func begin(_ scope: Scope) -> UUID {
    if self.scope != scope { cache = LiveVideoTranslationCache(); self.scope = scope }
    let token = UUID(); run = token; return token
  }
  mutating func endRun() { run = nil }
  mutating func reset() { endRun(); scope = nil; cache = LiveVideoTranslationCache() }
  func get(_ key: LiveVideoTranslationCache.Key, run token: UUID) -> String? {
    guard run == token else { return nil }; return cache.get(key)
  }
  mutating func put(_ key: LiveVideoTranslationCache.Key, _ value: String, run token: UUID) {
    guard run == token else { return }; cache.put(key, value)
  }
}

// A resume anchor is valid only at the exact automatic resume point and for
// the same file/configuration. Explicit seeks and file changes clear it.
struct LiveVideoResumeContext<Scope: Equatable> {
  private var anchor: (scope: Scope, position: Int, cue: MediaSubtitleCue)?
  mutating func clear() { anchor = nil }
  mutating func remember(scope: Scope, position: Int, cues: [MediaSubtitleCue]) {
    guard let cue = cues.last(where: { $0.endMS <= position }),
          cue.endMS > cue.startMS, cue.startMS >= 0,
          position - cue.endMS <= 3_000,
          !MediaSubtitle.clean(cue.original).isEmpty,
          !MediaSubtitle.clean(cue.translated).isEmpty,
          cue.original.utf8.count + cue.translated.utf8.count <= 128_000 else { clear(); return }
    anchor = (scope, position, cue)
  }
  mutating func previous(scope: Scope, position: Int) -> MediaSubtitleCue? {
    guard let anchor, anchor.scope == scope, anchor.position == position else { clear(); return nil }
    return anchor.cue
  }
}

extension LiveVideoWindow {
  // Use native CMTime completion evidence, not merely a paused player near a
  // boundary. A manual pause 1 ms early must not mark unheard audio as played.
  func resumePosition(observed: Int, reachedNativeEnd: Bool) -> Int {
    if reachedNativeEnd && observed >= max(startMS, endMS - 2) { return endMS }
    return min(endMS, max(startMS, observed))
  }
}

// Independent foreground playback modes; only portable track policy and storage
// keys are shared. Never change the existing video preference keys.
enum LiveMediaKind: String, CaseIterable, Sendable {
  case audio, video
  var settingsPrefix: String { self == .video ? "liveVideoAudio" : "liveStandaloneAudio" }
  var label: String { self == .video ? "视频" : "音频" }
  var title: String { self == .video ? "边播放边翻译声音" : "实时音频翻译" }
  var transcriptModel: String { self == .video ? "实时视频声音翻译" : "实时音频翻译" }
  func accepts(audioTracks: Int, videoTracks: Int) -> Bool {
    guard audioTracks == 1, videoTracks >= 0 else { return false }
    return self == .video ? videoTracks > 0 : videoTracks == 0
  }
  func settingKey(_ suffix: String) -> String { settingsPrefix + suffix + "V110" }
}

// Audio/video in-memory transcript (legacy type name retained). Append completed cues in playback order;
// exact replays are deduplicated, but alternate recognition on replay is kept.
// When full, stop collecting rather than silently deleting earlier content.
struct LiveAudioTranscript {
  struct Record: Hashable, Identifiable {
    let id = UUID()
    let startMS: Int
    let endMS: Int
    let original: String
    let translated: String
    let source: String
    let target: String
    let engine: String
    fileprivate var key: Key { .init(startMS: startMS, endMS: endMS, original: original, translated: translated, source: source, target: target, engine: engine) }
  }
  fileprivate struct Key: Hashable {
    let startMS: Int; let endMS: Int; let original: String; let translated: String
    let source: String; let target: String; let engine: String
  }
  private(set) var records: [Record] = []
  private var keys: Set<Key> = []
  private(set) var bytes = 0
  private(set) var full = false
  static let maxRecords = 2000, maxBytes = 192_000
  var isEmpty: Bool { records.isEmpty }
  mutating func append(_ cue: MediaSubtitleCue, playedThrough: Int, source: String, target: String, engine: String) {
    guard !full, cue.startMS >= 0, cue.endMS > cue.startMS, cue.endMS <= playedThrough else { return }
    let original = MediaSubtitle.clean(cue.original), translated = MediaSubtitle.clean(cue.translated)
    guard !original.isEmpty, !translated.isEmpty else { return }
    let record = Record(startMS: cue.startMS, endMS: cue.endMS, original: original, translated: translated,
                        source: MediaSubtitle.clean(source), target: MediaSubtitle.clean(target), engine: MediaSubtitle.clean(engine))
    guard !keys.contains(record.key) else { return }
    // Include conservative per-record formatting overhead and both copies of
    // metadata in the history fields; this bounds payload, not heap usage.
    let cost = original.utf8.count + translated.utf8.count + 2 * (record.source.utf8.count + record.target.utf8.count + record.engine.utf8.count + 100)
    guard records.count < Self.maxRecords, cost <= Self.maxBytes - bytes else { full = true; return }
    records.append(record); keys.insert(record.key); bytes += cost
  }
  // Unlike the listening-order TXT archive, SRT is a source-time track.
  // Refuse conflicting replay alternatives or mixed language pairs instead of
  // silently selecting one. The live clock has no batch-export two-hour cap.
  func srt(durationMS: Int, language: MediaSubtitleLanguage) throws -> String {
    guard let first = records.first else { throw MediaSubtitleError.emptyText }
    let ordered = records.sorted { $0.startMS < $1.startMS }
    var previousEnd = 0
    var blocks: [String] = []
    for (index, record) in ordered.enumerated() {
      guard durationMS > 0, record.startMS >= previousEnd,
            record.endMS > record.startMS, record.endMS <= durationMS,
            record.source == first.source, record.target == first.target else {
        throw MediaSubtitleError.invalidTimeline
      }
      let cue = MediaSubtitleCue(startMS: record.startMS, endMS: record.endMS,
                                 original: record.original, translated: record.translated)
      let text = MediaSubtitle.markupEscape(MediaSubtitle.playbackText(cue, language: language))
      guard !text.isEmpty else { throw MediaSubtitleError.emptyText }
      let start = LiveVideoWindow.clock(record.startMS).replacingOccurrences(of: ".", with: ",")
      let end = LiveVideoWindow.clock(record.endMS).replacingOccurrences(of: ".", with: ",")
      blocks.append("\(index + 1)\n\(start) --> \(end)\n\(text)")
      previousEnd = record.endMS
    }
    return blocks.joined(separator: "\n\n") + "\n\n"
  }
  func text(language: MediaSubtitleLanguage) -> String {
    let header = "[已完成播放的字幕；按播放顺序，可能包含重复时间段或跳过的片段]" + (full ? "\n[记录达到上限，后续内容未收录]" : "")
    return ([header] + records.map { r in
      let stamp = "\(LiveVideoWindow.clock(r.startMS)) – \(LiveVideoWindow.clock(r.endMS)) [\(r.source) → \(r.target) · \(r.engine)]"
      switch language {
      case .original: return stamp + "\n" + r.original
      case .translation: return stamp + "\n" + r.translated
      case .bilingual: return stamp + "\n" + r.original + "\n" + r.translated
      }
    }).joined(separator: "\n\n") + "\n"
  }
}

// One terminal outcome for a file-recognition request. The callback and the
// watchdog may race on different threads; only the first may publish a result.
// A cancelled consumer never needs a second callback to release its stream.
final class MediaRecognitionCompletion<Value: Sendable>: @unchecked Sendable {
  let stream: AsyncStream<Result<Value, Error>>
  private let continuation: AsyncStream<Result<Value, Error>>.Continuation
  private let lock = NSLock()
  private var completed = false
  init() {
    let pair = AsyncStream<Result<Value, Error>>.makeStream(bufferingPolicy: .bufferingOldest(1))
    stream = pair.stream; continuation = pair.continuation
  }
  @discardableResult func finish(_ result: Result<Value, Error>) -> Bool {
    lock.lock()
    guard !completed else { lock.unlock(); return false }
    completed = true; lock.unlock()
    continuation.yield(result); continuation.finish()
    return true
  }
  deinit { continuation.finish() }
}

// A timeout is retryable only when the previous native attempt has drained.
// The attempt returns this typed error AFTER releasing its child lease. Never
// retry cloud speech automatically: that would replay user audio externally.
struct MediaSpeechAttemptTimeout: LocalizedError {
  var errorDescription: String? { "该片段语音识别超时；请重试" }
}
@MainActor enum MediaSpeechRetry {
  static func run<T: Sendable>(onDevice: Bool, authorize: () throws -> Void,
                               attempt: () async throws -> T) async throws -> T {
    try Task.checkCancellation(); try authorize()
    do { return try await attempt() }
    catch is MediaSpeechAttemptTimeout {
      guard onDevice else { throw MediaSpeechAttemptTimeout() }
      try Task.checkCancellation(); try authorize()
      // A fresh recognizer/request; at most one retry, same local excerpt.
      return try await attempt()
    }
  }
}

// A cancellation request is not native completion. Await a separate, uncancelled
// cleanup task so a cancelled caller cannot release its media lease prematurely.
// A stuck native service intentionally retains the lease; there is no unsafe timeout release.
@MainActor enum MediaNativeDrain {
  static func waitUntilTerminal(isTerminal: @escaping @MainActor () -> Bool,
                                pause: @escaping @MainActor () async -> Void = {
    try? await Task.sleep(for: .milliseconds(500))
  }) async {
    let cleanup = Task { @MainActor in
      while !isTerminal() { await pause() }
    }
    await cleanup.value
  }
}

// One app-process media/audio worker at a time. Only the exact owner may release;
// cancellation is not release. A new view cannot steal a retiring worker's slot.
@MainActor final class MediaWorkerGate {
  static let shared = MediaWorkerGate()
  private var owner: UUID?
  private var children: Set<UUID> = []
  private var rendererChild: UUID?
  var isBusy: Bool { owner != nil || !children.isEmpty || rendererChild != nil }
  func holdsRenderer(_ token: UUID) -> Bool { rendererChild == token }
  func ownsRenderer(_ token: UUID, of root: UUID) -> Bool { owner == root && holdsRenderer(token) }
  // Dedicated renderer slot, independent of the one translation worker.
  func acquireRenderer(of root: UUID) -> UUID? {
    guard owner == root, rendererChild == nil else { return nil }
    let token = UUID(); rendererChild = token; return token
  }
  func owns(_ token: UUID) -> Bool { owner == token }
  func acquire() -> UUID? {
    guard !isBusy else { return nil }
    let token = UUID(); owner = token; return token
  }
  // One subordinate worker per root. Each has its own release token so a
  // duplicate or stale release cannot free another still-running worker.
  func canAcquireChild(of token: UUID) -> Bool { owner == token && children.isEmpty }
  func acquireChild(of token: UUID) -> UUID? {
    guard canAcquireChild(of: token) else { return nil }
    let child = UUID(); children.insert(child); return child
  }
  func release(_ token: UUID) {
    if owner == token { owner = nil }
    else if rendererChild == token { rendererChild = nil }
    else { children.remove(token) }
  }
}

// Bound app-owned recognition/translation payloads before accumulating an
// entire excerpt. Never truncate a result to fit: callers report a failure.
struct MediaPayloadBudget {
  let maxItems: Int
  let maxBytes: Int
  private(set) var items = 0
  private(set) var bytes = 0
  mutating func add(_ text: String) throws {
    let count = text.utf8.count
    guard items < maxItems, count <= maxBytes - bytes else { throw MediaSubtitleError.tooManyCues }
    items += 1; bytes += count
  }
}

// MARK: - Segmented cue persistence (P2-B)
//
// Completed segments are written to disk as one JSON file per segment so a
// long batch job keeps only the current segment in memory. Export, playback
// and history read the full timeline back from the store; nothing is dropped
// when a file spans several segments.
//
// Storage invariant (R2-05): a cue is stored in the segment whose range
// contains its startMS, and every segment file is sorted by startMS, so
// file order is timeline order. Edits that move a cue across segments are
// reassigned to the true segment; multi-file commits go through a
// write-ahead journal (staged temp files + atomic renames) so a crash
// mid-commit is replayed idempotently on next open instead of duplicating
// or losing the cue. Stores opened with segment ranges also repair legacy
// stores written before reassignment existed.
struct MediaCueReassignment: Sendable {
  let cue: MediaSubtitleCue
  let sourceIndex: Int
  let sourceCues: [MediaSubtitleCue]
  let targetIndex: Int
  let targetCues: [MediaSubtitleCue]
}
// R3-03: an unresolved journal transaction locks the store. Reads and
// writes that could expose a half-committed timeline fail with this
// error until recovery completes every file and recomputes counts; the
// journal and staged temps are retained while locked.
enum MediaCueStoreError: LocalizedError {
  case recoveryRequired(String)
  case journalUnreadable(String)
  case stagingRejected(String)
  var errorDescription: String? {
    switch self {
    case .recoveryRequired(let detail):
      return "字幕存储恢复未完成，已暂停导出、播放、保存与编辑，恢复数据已保留，请重试恢复。\(detail)"
    case .journalUnreadable(let detail):
      return "字幕存储恢复记录不可读，已暂停导出、播放、保存与编辑，恢复数据已保留。\(detail)"
    case .stagingRejected(let detail):
      return "字幕存储恢复数据校验未通过，已暂停导出、播放、保存与编辑，恢复数据已保留。\(detail)"
    }
  }
}
final class MediaCueStore: @unchecked Sendable {
  let directory: URL
  let segmentRanges: [Range<Int>]
  private let lock = NSLock()
  private var counts: [Int] = []
  // R3-07 repair accounting: segments read by the repair check/staging
  // passes on open, and the peak number of segment payloads resident at
  // once during those passes (id/key indexes are not segment payloads).
  private(set) var lastRepairSegmentsRead = 0
  private(set) var lastRepairPeakResidentSegments = 0
  private var recoveryRequired = false
  private var recoveryFailure = ""
  var segmentCount: Int { lock.lock(); defer { lock.unlock() }; return counts.count }
  var count: Int { lock.lock(); defer { lock.unlock() }; return counts.reduce(0, +) }
  // True while a journal transaction is unresolved (R3-03). While true,
  // every read/write entry point first retries recovery and throws if it
  // still cannot complete, so a half-committed timeline is never exposed.
  // `count`/`segmentCount` keep their last verified values while locked.
  var isRecoveryRequired: Bool { lock.lock(); defer { lock.unlock() }; return recoveryRequired }
  var recoveryFailureDescription: String { lock.lock(); defer { lock.unlock() }; return recoveryFailure }
  init(directory: URL, segmentRanges: [Range<Int>] = []) throws {
    self.directory = directory
    self.segmentRanges = segmentRanges
    let fm = FileManager.default
    #if os(iOS)
    let attributes: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.complete]
    #else
    let attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
    #endif
    if !fm.fileExists(atPath: directory.path) {
      try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: attributes)
    }
    try recoverJournalLocked()
    try repairMisplacedCues()
  }
  // MARK: Journal-based multi-segment commit
  // v2 journals (R3-03) carry a transaction id plus per-entry checksum
  // and cue count so recovery can prove each staged temp (or an
  // already-renamed final) belongs to this transaction before touching
  // any file. Legacy v1 compatibility boundary (R4 P2-2): a v1
  // journal (entries only, no checksum) replays only while every
  // staged temp is present and decodable. If a v1 temp is missing,
  // the scene is indistinguishable from lost staging — a decodable
  // final cannot prove it belongs to that old transaction — so
  // recovery quarantines instead: recovery-required with the
  // journal, temps and finals retained and a legacy-specific error,
  // never silently adopted (which would delete the journal and
  // unlock a possibly half-committed timeline) and never silently
  // deleted. Restoring the missing temp makes the scene verifiable
  // again and the retry then completes it.
  struct Journal: Codable {
    struct Entry: Codable {
      var index: Int
      var tempName: String
      var checksum: String? = nil
      var cueCount: Int? = nil
    }
    var entries: [Entry]
    var transactionID: String? = nil
    var version: Int? = nil
  }
  static func journalURL(directory: URL) -> URL {
    directory.appendingPathComponent("reassign-journal.json", isDirectory: false)
  }
  static func tempURL(directory: URL, index: Int, token: String) -> URL {
    directory.appendingPathComponent(String(format: "segment-%05d.json.tmp-%@", index, token), isDirectory: false)
  }
  private static func renameOver(_ temp: URL, _ final: URL) throws {
    guard rename(temp.path, final.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
  }
  private struct StagedEntry {
    let index: Int
    let tempName: String
    let checksum: String
    let cueCount: Int
  }
  private struct ValidatedEntry {
    let index: Int
    let tempName: String
    let checksum: String?
    let cueCount: Int?
    let needsRename: Bool
  }
  private static func recomputeCounts(directory: URL) throws -> [Int] {
    try segmentIndexes(in: directory).map { try decode(directory: directory, index: $0).count }
  }
  private func discardOrphanTempsLocked(staged: Set<String>) throws {
    let fm = FileManager.default
    for name in try fm.contentsOfDirectory(atPath: directory.path)
    where name.hasPrefix("segment-") && name.contains(".json.tmp-") && !staged.contains(name) {
      // Orphans belong to no transaction; finals stay authoritative and a
      // leftover temp can never be renamed by a later recovery, so a
      // failed cleanup does not lock the store.
      try? fm.removeItem(at: directory.appendingPathComponent(name, isDirectory: false))
    }
  }
  private static func readJournal(_ url: URL) throws -> Journal {
    let data: Data
    do { data = try Data(contentsOf: url) }
    catch { throw MediaCueStoreError.journalUnreadable("无法读取恢复记录：\(error.localizedDescription)") }
    do { return try JSONDecoder().decode(Journal.self, from: data) }
    catch { throw MediaCueStoreError.journalUnreadable("恢复记录损坏：\(error.localizedDescription)") }
  }
  private func readStagingFile(_ url: URL, _ what: String) throws -> Data {
    do { return try Data(contentsOf: url) }
    catch { throw MediaCueStoreError.stagingRejected("无法读取\(what)：\(error.localizedDescription)") }
  }
  private func decodeStagingCues(_ data: Data, _ what: String) throws -> [MediaSubtitleCue] {
    do { return try JSONDecoder().decode([MediaSubtitleCue].self, from: data) }
    catch { throw MediaCueStoreError.stagingRejected("\(what)内容损坏：\(error.localizedDescription)") }
  }
  // Verify the whole transaction before any rename: entry shape, v2
  // token/name binding, and each temp's (or already-renamed final's)
  // checksum, cue count and ordering. Foreign or tampered staging
  // rejects the recovery with finals untouched.
  private func validateJournal(_ journal: Journal) throws -> [ValidatedEntry] {
    let fm = FileManager.default
    guard !journal.entries.isEmpty else {
      throw MediaCueStoreError.stagingRejected("恢复记录为空")
    }
    let isV2 = journal.version != nil || journal.transactionID != nil
    var token = ""
    if isV2 {
      guard journal.version == 2, let transactionID = journal.transactionID, !transactionID.isEmpty else {
        throw MediaCueStoreError.stagingRejected("恢复事务标识无效")
      }
      token = transactionID
    }
    var seenIndexes = Set<Int>()
    var validated: [ValidatedEntry] = []
    for entry in journal.entries {
      guard entry.index >= 0, seenIndexes.insert(entry.index).inserted else {
        throw MediaCueStoreError.stagingRejected("恢复记录包含重复或无效段")
      }
      guard !entry.tempName.contains("/"), entry.tempName.hasPrefix("segment-"),
            entry.tempName.contains(".json.tmp-") else {
        throw MediaCueStoreError.stagingRejected("恢复暂存文件名无效")
      }
      if isV2 {
        guard entry.tempName == Self.tempURL(directory: directory, index: entry.index, token: token).lastPathComponent else {
          throw MediaCueStoreError.stagingRejected("暂存文件与恢复事务不匹配")
        }
        guard let checksum = entry.checksum, !checksum.isEmpty,
              let cueCount = entry.cueCount, cueCount >= 0 else {
          throw MediaCueStoreError.stagingRejected("恢复记录缺少校验信息")
        }
      }
      let temp = directory.appendingPathComponent(entry.tempName, isDirectory: false)
      if fm.fileExists(atPath: temp.path) {
        let data = try readStagingFile(temp, "暂存文件")
        if isV2, MediaJobChecksum.fnv1a(data) != entry.checksum {
          throw MediaCueStoreError.stagingRejected("暂存文件校验不匹配")
        }
        let cues = try decodeStagingCues(data, "暂存文件")
        if isV2 {
          guard cues.count == entry.cueCount else {
            throw MediaCueStoreError.stagingRejected("暂存文件字幕数不匹配")
          }
          guard cues == Self.sortedCues(cues) else {
            throw MediaCueStoreError.stagingRejected("暂存文件顺序无效")
          }
        }
        validated.append(ValidatedEntry(index: entry.index, tempName: entry.tempName,
                                        checksum: entry.checksum, cueCount: entry.cueCount, needsRename: true))
      } else {
        // The temp is gone: either its rename already landed or the
        // staging was lost. Only a final proving this transaction's
        // content may stand in for it; anything else fails closed.
        // A v1 journal carries no checksum, so no final can prove
        // that: quarantine the indistinguishable legacy scene with
        // the journal and finals retained (R4 P2-2) instead of
        // silently adopting a merely decodable final.
        guard isV2 else {
          throw MediaCueStoreError.stagingRejected(
            "旧版恢复记录的暂存文件缺失，无法确认正式文件属于该旧版恢复事务，已隔离保留恢复数据，请补回暂存文件后重试恢复")
        }
        let final = Self.fileURL(directory: directory, index: entry.index)
        guard fm.fileExists(atPath: final.path) else {
          throw MediaCueStoreError.stagingRejected("恢复暂存文件缺失")
        }
        let data = try readStagingFile(final, "正式文件")
        if isV2, MediaJobChecksum.fnv1a(data) != entry.checksum {
          throw MediaCueStoreError.stagingRejected("恢复暂存文件缺失且正式文件未完成提交")
        }
        let cues = try decodeStagingCues(data, "正式文件")
        if isV2, cues.count != entry.cueCount {
          throw MediaCueStoreError.stagingRejected("正式文件字幕数不匹配")
        }
        validated.append(ValidatedEntry(index: entry.index, tempName: entry.tempName,
                                        checksum: entry.checksum, cueCount: entry.cueCount, needsRename: false))
      }
    }
    return validated
  }
  // After every rename landed: prove each final carries the transaction
  // content, recompute counts from disk, remove the journal, and only
  // then unlock. Any failure leaves the store recovery-required with
  // the journal retained; a retry revalidates idempotently.
  private func finalizeJournalLocked(entries: [ValidatedEntry]) throws {
    for entry in entries {
      let data = try readStagingFile(Self.fileURL(directory: directory, index: entry.index), "正式文件")
      if let checksum = entry.checksum, MediaJobChecksum.fnv1a(data) != checksum {
        throw MediaCueStoreError.stagingRejected("正式文件校验不匹配")
      }
      let cues = try decodeStagingCues(data, "正式文件")
      if let cueCount = entry.cueCount, cues.count != cueCount {
        throw MediaCueStoreError.stagingRejected("正式文件字幕数不匹配")
      }
    }
    let recomputed = try Self.recomputeCounts(directory: directory)
    try FileManager.default.removeItem(at: Self.journalURL(directory: directory))
    counts = recomputed
    try discardOrphanTempsLocked(staged: Set(entries.map(\.tempName)))
    recoveryRequired = false
    recoveryFailure = ""
  }
  // Replay an interrupted commit. Callers hold `lock` (or are in init,
  // before the store is shared). An existing but unreadable journal
  // fails closed: it is never deleted as if unwritten, and no temp is
  // renamed or discarded until the whole transaction validates.
  private func recoverJournalLocked() throws {
    do {
      let fm = FileManager.default
      let journal = Self.journalURL(directory: directory)
      guard fm.fileExists(atPath: journal.path) else {
        // No pending transaction: staged temps are pre-journal orphans
        // and the finals are authoritative.
        try discardOrphanTempsLocked(staged: [])
        counts = try Self.recomputeCounts(directory: directory)
        recoveryRequired = false
        recoveryFailure = ""
        return
      }
      let validated = try validateJournal(try Self.readJournal(journal))
      for entry in validated where entry.needsRename {
        try Self.renameOver(directory.appendingPathComponent(entry.tempName, isDirectory: false),
                            Self.fileURL(directory: directory, index: entry.index))
      }
      try finalizeJournalLocked(entries: validated)
    } catch {
      recoveryRequired = true
      recoveryFailure = error.localizedDescription
      throw error
    }
  }
  // Gate for every read/write entry point: retry recovery first, and
  // refuse the operation while the transaction cannot complete.
  private func ensureRecoveredLocked() throws {
    if recoveryRequired || FileManager.default.fileExists(atPath: Self.journalURL(directory: directory).path) {
      try recoverJournalLocked()
    }
  }
  // Explicit recovery retry (View "重试恢复"); a no-op when unlocked.
  func attemptRecovery() throws {
    lock.lock(); defer { lock.unlock() }
    try ensureRecoveredLocked()
  }
  // Commit staged temps as one journal transaction. The caller has
  // already run ensureRecoveredLocked, so a new transaction never
  // overwrites an unresolved journal. Once the journal lands the store
  // is recovery-required until finalizeJournalLocked unlocks it.
  private func commitStagedLocked(_ staged: [StagedEntry], token: String) throws {
    let journal = Journal(entries: staged.map {
      Journal.Entry(index: $0.index, tempName: $0.tempName, checksum: $0.checksum, cueCount: $0.cueCount)
    }, transactionID: token, version: 2)
    do {
      try JSONEncoder().encode(journal).write(to: Self.journalURL(directory: directory), options: [.atomic])
    } catch {
      // The journal never landed: finals stay authoritative.
      for entry in staged {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(entry.tempName, isDirectory: false))
      }
      throw error
    }
    recoveryRequired = true
    do {
      for entry in staged {
        try Self.renameOver(directory.appendingPathComponent(entry.tempName, isDirectory: false),
                            Self.fileURL(directory: directory, index: entry.index))
      }
      try finalizeJournalLocked(entries: staged.map {
        ValidatedEntry(index: $0.index, tempName: $0.tempName, checksum: $0.checksum, cueCount: $0.cueCount, needsRename: false)
      })
    } catch {
      let wrapped = MediaCueStoreError.recoveryRequired(error.localizedDescription)
      recoveryFailure = wrapped.errorDescription ?? error.localizedDescription
      throw wrapped
    }
  }
  // Commit complete replacement contents for one or more segment files.
  // Callers hold `lock` (or are in init, before the store is shared).
  private func commitSegments(_ replacements: [(index: Int, cues: [MediaSubtitleCue])]) throws {
    try ensureRecoveredLocked()
    let changed = replacements.filter { counts.indices.contains($0.index) }
    guard !changed.isEmpty else { return }
    if changed.count == 1 {
      // A single file replaces atomically; no journal is needed and a
      // failed write leaves the previous final and counts untouched.
      try Self.encode(directory: directory, index: changed[0].index, cues: changed[0].cues)
      counts[changed[0].index] = changed[0].cues.count
      return
    }
    let token = UUID().uuidString
    var staged: [StagedEntry] = []
    do {
      for replacement in changed {
        let data = try JSONEncoder().encode(replacement.cues)
        let temp = Self.tempURL(directory: directory, index: replacement.index, token: token)
        try data.write(to: temp)
        staged.append(StagedEntry(index: replacement.index, tempName: temp.lastPathComponent,
                                  checksum: MediaJobChecksum.fnv1a(data), cueCount: replacement.cues.count))
      }
    } catch {
      // No journal landed yet: drop the staging, finals stay authoritative.
      for entry in staged {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(entry.tempName, isDirectory: false))
      }
      throw error
    }
    try commitStagedLocked(staged, token: token)
  }
  static func sortedCues(_ cues: [MediaSubtitleCue]) -> [MediaSubtitleCue] {
    cues.sorted { ($0.startMS, $0.endMS, $0.id.uuidString) < ($1.startMS, $1.endMS, $1.id.uuidString) }
  }
  // Heal stores written before reassignment: any cue filed under a
  // segment that does not contain its startMS (or duplicated across
  // files) is redistributed by true time. Only runs on a complete
  // store (every planned segment present), which is exactly the
  // post-edit state. R3-07: the check streams one segment at a time
  // and only records which buckets a correction could change; a
  // correction is staged bucket-by-bucket to temp files and committed
  // as one journal transaction, so peak residency stays at two segment
  // payloads (the bucket being rebuilt plus the segment being read)
  // instead of the whole store. Dedup keeps the first copy in global
  // sorted order, matching the previous whole-store repair.
  private func repairMisplacedCues() throws {
    guard !segmentRanges.isEmpty, counts.count == segmentRanges.count else { return }
    var reads = 0
    var peak = 0
    func load(_ index: Int) throws -> [MediaSubtitleCue] {
      reads += 1
      return try Self.decode(directory: directory, index: index)
    }
    func trueBucket(_ startMS: Int) -> Int {
      segmentRanges.firstIndex { $0.contains(startMS) }
        ?? segmentRanges.lastIndex { $0.lowerBound <= startMS } ?? 0
    }
    // Pass 1 (streaming check): record only dirty buckets.
    var seen = Set<UUID>()
    var dirty = Set<Int>()
    for index in counts.indices {
      let segment = try load(index)
      peak = max(peak, 1)
      if segment != Self.sortedCues(segment) { dirty.insert(index) }
      for cue in segment {
        let bucket = trueBucket(cue.startMS)
        if bucket != index { dirty.insert(index); dirty.insert(bucket) }
        if !seen.insert(cue.id).inserted { dirty.insert(index); dirty.insert(bucket) }
      }
    }
    lastRepairSegmentsRead = reads
    lastRepairPeakResidentSegments = peak
    guard !dirty.isEmpty else { return }
    // Pass 2a: winning (startMS, endMS) key per cue id in global sorted
    // order; only the key is retained, never the cue payloads.
    var bestKeyByID: [UUID: (start: Int, end: Int)] = [:]
    for index in counts.indices {
      let segment = try load(index)
      peak = max(peak, 1)
      for cue in segment {
        if let best = bestKeyByID[cue.id] {
          if (cue.startMS, cue.endMS) < (best.start, best.end) {
            bestKeyByID[cue.id] = (cue.startMS, cue.endMS)
          }
        } else {
          bestKeyByID[cue.id] = (cue.startMS, cue.endMS)
        }
      }
    }
    // Pass 2b: rebuild each dirty bucket streaming and stage changed
    // buckets to temp files (bounded staging), then commit the staged
    // temps as one journal transaction. Runs in init after journal
    // recovery, so no unresolved journal can be overwritten.
    let token = UUID().uuidString
    var staged: [StagedEntry] = []
    do {
      for bucket in dirty.sorted() {
        var collected: [MediaSubtitleCue] = []
        var collectedIDs = Set<UUID>()
        for index in counts.indices {
          let segment = try load(index)
          peak = max(peak, 2)
          for cue in segment where trueBucket(cue.startMS) == bucket {
            guard let best = bestKeyByID[cue.id], best.start == cue.startMS, best.end == cue.endMS,
                  collectedIDs.insert(cue.id).inserted else { continue }
            collected.append(cue)
          }
        }
        let rebuilt = Self.sortedCues(collected)
        let current = try load(bucket)
        peak = max(peak, 2)
        guard rebuilt != current else { continue }
        let data = try JSONEncoder().encode(rebuilt)
        let temp = Self.tempURL(directory: directory, index: bucket, token: token)
        try data.write(to: temp)
        staged.append(StagedEntry(index: bucket, tempName: temp.lastPathComponent,
                                  checksum: MediaJobChecksum.fnv1a(data), cueCount: rebuilt.count))
      }
    } catch {
      for entry in staged {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(entry.tempName, isDirectory: false))
      }
      lastRepairSegmentsRead = reads
      lastRepairPeakResidentSegments = peak
      throw error
    }
    lastRepairSegmentsRead = reads
    lastRepairPeakResidentSegments = peak
    guard !staged.isEmpty else { return }
    try commitStagedLocked(staged, token: token)
  }
  // Plan moving `cue` to the segment containing its (edited) startMS.
  // Returns nil when no stored cue has this id. The plan is not committed
  // until commitReassignment, so callers can validate the proposed
  // timeline first and leave the store untouched on rejection.
  func planReassignment(_ cue: MediaSubtitleCue, segments: [Range<Int>]) throws -> MediaCueReassignment? {
    lock.lock(); defer { lock.unlock() }
    try ensureRecoveredLocked()
    guard let target = segments.firstIndex(where: { $0.contains(cue.startMS) }),
          counts.indices.contains(target) else { throw MediaSubtitleError.invalidTimeline }
    for index in counts.indices {
      let segment = try Self.decode(directory: directory, index: index)
      guard let position = segment.firstIndex(where: { $0.id == cue.id }) else { continue }
      if index == target {
        var edited = segment
        edited[position] = cue
        let sorted = Self.sortedCues(edited)
        return MediaCueReassignment(cue: cue, sourceIndex: index, sourceCues: sorted,
                                    targetIndex: index, targetCues: sorted)
      }
      var source = segment
      source.remove(at: position)
      let targetCues = Self.sortedCues(try Self.decode(directory: directory, index: target) + [cue])
      return MediaCueReassignment(cue: cue, sourceIndex: index, sourceCues: source,
                                  targetIndex: target, targetCues: targetCues)
    }
    return nil
  }
  func commitReassignment(_ plan: MediaCueReassignment) throws {
    lock.lock(); defer { lock.unlock() }
    if plan.sourceIndex == plan.targetIndex {
      try commitSegments([(index: plan.targetIndex, cues: plan.targetCues)])
    } else {
      try commitSegments([(index: plan.sourceIndex, cues: plan.sourceCues),
                          (index: plan.targetIndex, cues: plan.targetCues)])
    }
  }
  private static func segmentIndexes(in directory: URL) throws -> [Int] {
    let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    return names.compactMap { name -> Int? in
      guard name.hasPrefix("segment-"), name.hasSuffix(".json") else { return nil }
      return Int(name.dropFirst("segment-".count).dropLast(".json".count))
    }.sorted()
  }
  private static func fileURL(directory: URL, index: Int) -> URL {
    directory.appendingPathComponent(String(format: "segment-%05d.json", index), isDirectory: false)
  }
  private static func decode(directory: URL, index: Int) throws -> [MediaSubtitleCue] {
    let data = try Data(contentsOf: fileURL(directory: directory, index: index))
    return try JSONDecoder().decode([MediaSubtitleCue].self, from: data)
  }
  private static func encode(directory: URL, index: Int, cues: [MediaSubtitleCue]) throws {
    let data = try JSONEncoder().encode(cues)
    try data.write(to: fileURL(directory: directory, index: index), options: [.atomic])
  }
  // Append one completed segment. Empty segments are recorded too, so the
  // segment index always matches the processing plan.
  func append(cues: [MediaSubtitleCue]) throws {
    lock.lock(); defer { lock.unlock() }
    try ensureRecoveredLocked()
    let index = counts.count
    try Self.encode(directory: directory, index: index, cues: cues)
    counts.append(cues.count)
  }
  func loadSegment(_ index: Int) throws -> [MediaSubtitleCue] {
    lock.lock(); defer { lock.unlock() }
    try ensureRecoveredLocked()
    guard counts.indices.contains(index) else { return [] }
    return try Self.decode(directory: directory, index: index)
  }
  func loadAll() throws -> [MediaSubtitleCue] {
    lock.lock(); defer { lock.unlock() }
    try ensureRecoveredLocked()
    var all: [MediaSubtitleCue] = []
    for index in counts.indices { all += try Self.decode(directory: directory, index: index) }
    return all
  }
  // Segment-at-a-time iteration: only one segment's cues are in memory at
  // once, so export/validation of a multi-segment timeline never needs
  // the loadAll() materialization. Segments appended during iteration are
  // not visited; the visited count is snapshotted up front.
  func forEachSegment(_ body: ([MediaSubtitleCue]) throws -> Void) throws {
    let total = segmentCount
    for index in 0..<total { try body(try loadSegment(index)) }
  }
  func forEachCue(_ body: (MediaSubtitleCue) throws -> Void) throws {
    try forEachSegment { segment in for cue in segment { try body(cue) } }
  }
  // Stream the stored timeline to a subtitle file chunk by chunk. On
  // throw, chunks already delivered to sink are partial output. The
  // recovery gate runs before the header so a locked store exports
  // nothing at all.
  func exportStreaming(format: MediaSubtitleFormat, language: MediaSubtitleLanguage,
                       durationMS: Int, sink: (String) throws -> Void) throws {
    try attemptRecovery()
    var exporter = try MediaSubtitleStreamingExporter(format: format, language: language, durationMS: durationMS)
    try sink(exporter.header)
    try forEachCue { cue in try sink(try exporter.write(cue)) }
    try sink(try exporter.finish())
  }
  // Rewrite the segment file that owns this cue (post-completion editing).
  // When the store knows its segment ranges, an edit that moves the cue
  // into another segment's time range is reassigned atomically; without
  // ranges (legacy callers/tests) the cue is replaced in place. Callers
  // that must validate before committing use planReassignment +
  // commitReassignment instead.
  @discardableResult func update(_ cue: MediaSubtitleCue) throws -> Bool {
    if !segmentRanges.isEmpty {
      guard let plan = try planReassignment(cue, segments: segmentRanges) else { return false }
      try commitReassignment(plan)
      return true
    }
    lock.lock(); defer { lock.unlock() }
    try ensureRecoveredLocked()
    for index in counts.indices {
      var segment = try Self.decode(directory: directory, index: index)
      guard let position = segment.firstIndex(where: { $0.id == cue.id }) else { continue }
      segment[position] = cue
      try Self.encode(directory: directory, index: index, cues: Self.sortedCues(segment))
      return true
    }
    return false
  }
  func clear() throws {
    lock.lock(); defer { lock.unlock() }
    // Never wipe an unresolved transaction's recovery data.
    try ensureRecoveredLocked()
    var firstError: Error?
    for index in counts.indices {
      do { try FileManager.default.removeItem(at: Self.fileURL(directory: directory, index: index)) }
      catch { if firstError == nil { firstError = error } }
    }
    counts = (try? Self.recomputeCounts(directory: directory)) ?? counts
    if let firstError { throw firstError }
  }
}

// MARK: - Cross-process job manifest (R2-08)
//
// Long media jobs persist a manifest under Application Support/Jobs/
// <jobID>/manifest.json next to their segment files and an app-owned
// source copy, so killing the app mid-job loses nothing committed.
// Commit order is segment files first, manifest cursor second; recovery
// trusts segment files + checksums and reconciles the cursor (advance
// when a manifest update was lost, roll back when a segment is corrupt).
// Patterns absorbed from mature download/task managers (manifest +
// per-segment checksum + launch state reconciliation); all code here is
// written against Foundation file I/O only — no third-party dependency.
enum MediaJobChecksum {
  static func fnv1a(_ data: Data) -> String {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in data { hash ^= UInt64(byte); hash &*= 0x100_0000_01b3 }
    return String(hash, radix: 16)
  }
}
struct MediaJobSegmentRecord: Codable, Equatable, Sendable {
  var index: Int
  var status: String // "pending" | "committed"
  var attempts: Int
  var cueCount: Int
  var checksum: String // FNV-1a of the segment file bytes; "" while pending
}
struct MediaJobPlanSnapshot: Codable, Equatable, Sendable {
  var fromID: String
  var toID: String
  var engineKind: String // "apple" | "cloud"
  var providerID: UUID?
  var providerName: String?
  var model: String?
  var onDevice: Bool
  var custom: String
  var mode: String
  var scene: String
  var glossary: String
  // Non-secret authorization snapshot (R3-02): the normalized
  // credential scope (scheme/host/port/path + provider mode), the
  // provider mode, the credential revision (a random version id
  // minted when the credential was saved, stored in credential
  // metadata — never the key, never derived from it) and the
  // request parameters that shape cloud requests. All nil on
  // legacy manifests written before the snapshot existed.
  var scope: String? = nil
  var providerMode: String? = nil
  var credentialRevision: String? = nil
  var temperature: Double? = nil
  var maxOutputTokens: Int? = nil
  var planHash: String
  init(fromID: String, toID: String, engineKind: String, providerID: UUID?, providerName: String?,
       model: String?, onDevice: Bool, custom: String, mode: String, scene: String, glossary: String,
       scope: String? = nil, providerMode: String? = nil, credentialRevision: String? = nil,
       temperature: Double? = nil, maxOutputTokens: Int? = nil) {
    self.fromID = fromID; self.toID = toID; self.engineKind = engineKind
    self.providerID = providerID; self.providerName = providerName; self.model = model
    self.onDevice = onDevice; self.custom = custom; self.mode = mode
    self.scene = scene; self.glossary = glossary
    self.scope = scope; self.providerMode = providerMode
    self.credentialRevision = credentialRevision
    self.temperature = temperature; self.maxOutputTokens = maxOutputTokens
    self.planHash = ""
    self.planHash = computedHash
  }
  var computedHash: String {
    let temperatureText: String = temperature.map { String($0) } ?? ""
    let tokensText: String = maxOutputTokens.map { String($0) } ?? ""
    let fields: [String] = [fromID, toID, engineKind, providerID?.uuidString ?? "",
                            providerName ?? "", model ?? "", onDevice ? "1" : "0",
                            custom, mode, scene, glossary,
                            scope ?? "", providerMode ?? "", credentialRevision ?? "",
                            temperatureText, tokensText]
    return MediaJobChecksum.fnv1a(Data(fields.joined(separator: "|").utf8))
  }
  // Pre-R3-02 hash formula, accepted only when no authorization
  // fields are present so legacy manifests stay readable (their
  // resume is still blocked by the authorization decision).
  var legacyComputedHash: String {
    MediaJobChecksum.fnv1a(Data([fromID, toID, engineKind, providerID?.uuidString ?? "",
                                 providerName ?? "", model ?? "", onDevice ? "1" : "0",
                                 custom, mode, scene, glossary].joined(separator: "|").utf8))
  }
  var hasValidHash: Bool {
    planHash == computedHash
      || (scope == nil && providerMode == nil && credentialRevision == nil
          && temperature == nil && maxOutputTokens == nil && planHash == legacyComputedHash)
  }
  var hasAuthorizationSnapshot: Bool {
    engineKind == "apple" || (scope != nil && providerMode != nil && credentialRevision != nil)
  }
}
// The current configuration a resume would send to, in the same
// non-secret terms as the snapshot. `credentialRevision == nil`
// means the vault could not be read; "" means no credential stored.
struct MediaJobAuthorizationConfig: Equatable, Sendable {
  var engineKind: String
  var providerID: UUID?
  var providerName: String?
  var scope: String?
  var providerMode: String?
  var model: String?
  var credentialRevision: String?
  var temperature: Double?
  var maxOutputTokens: Int?
}
// Resume authorization decision (R3-02): the frozen snapshot is
// compared item by item against the current configuration. Any
// mismatch stops the resume — the remaining recognized text is
// never sent to a changed endpoint, mode, model or credential
// until the user explicitly re-authorizes or restarts.
enum MediaJobResumeAuthorization {
  enum Decision: Equatable {
    case allowed
    case mismatch([String])
    case unavailable(String)
  }
  static func decide(snapshot: MediaJobPlanSnapshot, current: MediaJobAuthorizationConfig?) -> Decision {
    switch snapshot.engineKind {
    case "apple":
      guard let current else { return .unavailable("原翻译引擎不可用，可放弃任务后重新开始") }
      return current.engineKind == "apple" ? .allowed : .mismatch(["翻译引擎"])
    case "cloud":
      guard snapshot.hasAuthorizationSnapshot else {
        return .unavailable("原任务未保存完整的授权快照，无法核对原配置；可放弃任务后使用新配置重新开始")
      }
      guard let current else { return .unavailable("原翻译服务商已不可用，可放弃任务后重新选择") }
      guard current.engineKind == "cloud" else { return .mismatch(["翻译引擎"]) }
      guard current.credentialRevision != nil else {
        return .unavailable("密钥暂时无法读取，请解锁设备后重试；不会自动改用新配置")
      }
      var changed: [String] = []
      if current.providerID != snapshot.providerID { changed.append("服务商") }
      if current.providerMode != snapshot.providerMode { changed.append("接口模式") }
      else if current.scope != snapshot.scope { changed.append("服务地址") }
      if current.model != snapshot.model { changed.append("模型") }
      if current.credentialRevision != snapshot.credentialRevision { changed.append("密钥") }
      if current.temperature != snapshot.temperature || current.maxOutputTokens != snapshot.maxOutputTokens {
        changed.append("请求参数")
      }
      return changed.isEmpty ? .allowed : .mismatch(changed)
    default:
      return .unavailable("原任务翻译配置不可用，可放弃任务后重新开始")
    }
  }
  // Explicit re-authorization: the snapshot is rebuilt from the
  // current configuration the user just consented to. The engine
  // kind follows the consented configuration (a cloud<->Apple
  // switch must not leave the old kind behind), and Apple mode
  // forces on-device speech in the rebuilt snapshot (R4 P1-B).
  static func reauthorizedSnapshot(_ snapshot: MediaJobPlanSnapshot,
                                   current: MediaJobAuthorizationConfig) -> MediaJobPlanSnapshot {
    var next = snapshot
    next.engineKind = current.engineKind
    if current.engineKind == "apple" { next.onDevice = true }
    next.providerID = current.providerID
    next.providerName = current.providerName
    next.model = current.model
    next.scope = current.scope
    next.providerMode = current.providerMode
    next.credentialRevision = current.credentialRevision
    next.temperature = current.temperature
    next.maxOutputTokens = current.maxOutputTokens
    next.planHash = next.computedHash
    return next
  }
}
struct MediaJobSourceRecord: Codable, Equatable, Sendable {
  var kind: String // "appCopy" | "bookmark"
  var fileName: String
  var relativePath: String?
  var bookmarkFileName: String?
  var fileSize: Int
  var modified: Date
  var durationMS: Int
}
struct MediaJobReviewCandidate: Codable, Equatable, Sendable {
  var cue: MediaSubtitleCue
  var confidence: Double?
}
// Durable intent for one manual skip (R3-06): persisted before any
// segment append so a kill between the segment write and the cursor
// write still restores to a state where the skip marker, cursor and
// timeline agree. Cleared by the same manifest write that records
// the skip in `skipped`.
struct MediaJobSkipIntent: Codable, Equatable, Sendable {
  var startMS: Int
  var endMS: Int
}
struct MediaJobManifest: Codable, Equatable, Sendable {
  var version: Int
  var jobID: UUID
  var state: String // running | interrupted | completed | cancelled | failed
  var createdAt: Date
  var updatedAt: Date
  var source: MediaJobSourceRecord
  var plan: MediaJobPlanSnapshot
  var durationMS: Int
  var segments: [MediaJobSegmentRecord]
  var cursorMS: Int
  var pendingEnd: Int?
  var flushedSegments: Int
  var windowCues: [MediaSubtitleCue]
  var pendingReview: [MediaJobReviewCandidate]
  var skipped: [Int]
  var pendingSkip: MediaJobSkipIntent? = nil
  var reviewedChanges: Int
  var reviewFailures: Int
  var historyID: UUID
  var hasVideo: Bool
}
enum MediaJobManifestError: LocalizedError {
  case notFound(UUID)
  case corrupt(UUID)
  case sourceUnavailable(String)
  case segmentCleanupFailed(String)
  case segmentWriteFailed(String)
  var errorDescription: String? {
    switch self {
    case .notFound: return "未找到可恢复的任务记录"
    case .corrupt: return "任务记录已损坏，无法恢复；可放弃该任务"
    case .sourceUnavailable(let detail): return "原文件不可用：\(detail)；可放弃该任务后重新选择文件"
    case .segmentCleanupFailed(let detail): return "无法清理任务分段文件：\(detail)；任务已保留，请检查存储空间后重试"
    case .segmentWriteFailed(let detail): return "无法写入任务分段文件：\(detail)；任务已保留，请检查存储空间后重试"
    }
  }
}
// A persisted manifest is untrusted input on relaunch: the plan hash
// covers only plan fields, so every recovery-state field is validated
// structurally before anything trusts it (R3-05). Validation is
// range-free here (segment sizes are a restore-time concern); restore
// adds the range-exact cursor/window checks and reconciles segment
// timelines. Scene and provider-mode raw sets mirror
// TranslationPreferences.Scene and Provider.Mode in API.swift — this
// file compiles without API.swift in portable tests, so the runner
// guards the mirror against drift.
enum MediaJobManifestValidator {
  static let knownScenes: Set<String> = ["general", "conversation", "business", "medical",
                                         "travel", "legal", "publicServices", "banking"]
  static let knownProviderModes: Set<String> = ["responses", "chat", "localChat",
                                                "gemini", "claude", "googleTranslate", "appleFoundationModels"]
  static let knownStates: Set<String> = ["running", "interrupted", "completed", "cancelled", "failed"]
  static func isSafeComponent(_ name: String) -> Bool {
    !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\")
      && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
  }
  static func validate(_ manifest: MediaJobManifest, jobID: UUID) throws {
    func corrupt() -> MediaJobManifestError { .corrupt(jobID) }
    guard manifest.version == 1, manifest.jobID == jobID, manifest.historyID == jobID,
          manifest.plan.hasValidHash else { throw corrupt() }
    guard knownStates.contains(manifest.state) else { throw corrupt() }
    guard (1...MediaSubtitle.maximumDurationMS).contains(manifest.durationMS) else { throw corrupt() }
    // Source record: confined to the job directory, consistent duration.
    let source = manifest.source
    guard source.durationMS == manifest.durationMS, source.fileSize > 0,
          isSafeComponent(source.fileName) else { throw corrupt() }
    switch source.kind {
    case "appCopy":
      guard source.relativePath == "source/\(source.fileName)", source.bookmarkFileName == nil else { throw corrupt() }
    case "bookmark":
      guard source.relativePath == nil, let name = source.bookmarkFileName,
            isSafeComponent(name) else { throw corrupt() }
    default: throw corrupt()
    }
    // Plan parameters.
    let plan = manifest.plan
    guard !plan.fromID.isEmpty, !plan.toID.isEmpty, plan.fromID != plan.toID,
          MediaRecognitionMode(rawValue: plan.mode) != nil,
          knownScenes.contains(plan.scene),
          plan.custom.count <= 2000, plan.glossary.count <= 4000 else { throw corrupt() }
    // Authorization snapshot fields are all-or-none (R3-02); a
    // partial snapshot is tampering, not a legacy manifest.
    let authPresent = [plan.scope != nil, plan.providerMode != nil, plan.credentialRevision != nil]
    guard authPresent.allSatisfy({ $0 }) || authPresent.allSatisfy({ !$0 }) else { throw corrupt() }
    if let providerMode = plan.providerMode {
      guard knownProviderModes.contains(providerMode) else { throw corrupt() }
    }
    if let scope = plan.scope { guard !scope.isEmpty else { throw corrupt() } }
    if let temperature = plan.temperature { guard temperature.isFinite else { throw corrupt() } }
    if let tokens = plan.maxOutputTokens { guard tokens > 0 else { throw corrupt() } }
    switch plan.engineKind {
    case "apple":
      guard plan.onDevice, plan.providerID == nil, plan.model == nil,
            plan.scope == nil, plan.providerMode == nil, plan.credentialRevision == nil,
            plan.temperature == nil, plan.maxOutputTokens == nil else { throw corrupt() }
    case "cloud":
      guard plan.providerID != nil, let model = plan.model, !model.isEmpty else { throw corrupt() }
    default: throw corrupt()
    }
    // Segment records: exact index sequence, flushed prefix committed.
    let segments = manifest.segments
    guard !segments.isEmpty, segments.count <= manifest.durationMS,
          (0...segments.count).contains(manifest.flushedSegments) else { throw corrupt() }
    for (index, segment) in segments.enumerated() {
      guard segment.index == index, segment.attempts >= 0,
            (0...MediaSubtitle.maximumCues).contains(segment.cueCount) else { throw corrupt() }
      if index < manifest.flushedSegments {
        guard segment.status == "committed", !segment.checksum.isEmpty else { throw corrupt() }
      } else {
        guard segment.status == "pending", segment.cueCount == 0, segment.checksum.isEmpty else { throw corrupt() }
      }
    }
    // Cursor / pending chunk.
    guard (0...manifest.durationMS).contains(manifest.cursorMS) else { throw corrupt() }
    if let pending = manifest.pendingEnd {
      guard pending > manifest.cursorMS, pending <= manifest.durationMS else { throw corrupt() }
    }
    if manifest.flushedSegments == segments.count {
      guard manifest.cursorMS == manifest.durationMS, manifest.pendingEnd == nil,
            manifest.windowCues.isEmpty else { throw corrupt() }
    }
    if manifest.cursorMS == manifest.durationMS {
      guard manifest.flushedSegments == segments.count else { throw corrupt() }
    }
    if manifest.flushedSegments > 0 { guard manifest.cursorMS > 0 else { throw corrupt() } }
    // Window cues: a valid partial timeline inside the pending chunk
    // (or behind the cursor once committed).
    let window = manifest.windowCues
    guard window.count <= MediaSubtitle.maximumCues else { throw corrupt() }
    let windowEndBound = manifest.pendingEnd ?? manifest.cursorMS
    var previousEnd = 0, seenIDs = Set<UUID>(), windowBytes = 0
    for cue in window {
      guard cue.startMS >= previousEnd, cue.endMS > cue.startMS,
            cue.endMS <= manifest.durationMS,
            cue.startMS < windowEndBound, cue.endMS <= windowEndBound,
            !MediaSubtitle.clean(cue.original).isEmpty,
            seenIDs.insert(cue.id).inserted else { throw corrupt() }
      windowBytes += cue.original.utf8.count + cue.translated.utf8.count
      guard windowBytes <= MediaSubtitle.maximumTextBytes else { throw corrupt() }
      previousEnd = cue.endMS
    }
    // Skipped chunk starts: strictly increasing, all behind the cursor.
    var previousSkip = -1
    for start in manifest.skipped {
      guard start > previousSkip, start >= 0, start < manifest.cursorMS else { throw corrupt() }
      previousSkip = start
    }
    // A pending skip intent (R3-06) brackets the cursor and excludes
    // a pending chunk; its start joins `skipped` only once the
    // cursor has advanced past it.
    if let skip = manifest.pendingSkip {
      guard skip.startMS >= 0, skip.endMS > skip.startMS, skip.endMS <= manifest.durationMS,
            skip.startMS <= manifest.cursorMS, manifest.cursorMS <= skip.endMS,
            manifest.pendingEnd == nil else { throw corrupt() }
      if manifest.cursorMS == skip.startMS {
        guard !manifest.skipped.contains(skip.startMS) else { throw corrupt() }
      }
    }
    // Pending review belongs to the pending chunk's window cues.
    if !manifest.pendingReview.isEmpty {
      guard let pending = manifest.pendingEnd else { throw corrupt() }
      let windowIDs = Set(window.map(\.id))
      for candidate in manifest.pendingReview {
        guard windowIDs.contains(candidate.cue.id),
              candidate.cue.startMS >= manifest.cursorMS,
              candidate.cue.endMS > candidate.cue.startMS,
              candidate.cue.endMS <= pending else { throw corrupt() }
        if let confidence = candidate.confidence {
          guard confidence.isFinite, confidence > 0, confidence <= 1 else { throw corrupt() }
        }
      }
    }
    guard manifest.reviewedChanges >= 0, manifest.reviewFailures >= 0 else { throw corrupt() }
  }
}
struct MediaJobResolvedSource: Sendable {
  let url: URL
  let refreshedBookmark: Data?
}
// Source resolution is injectable: production resolves app copies from
// the job directory and security-scoped bookmarks on device; portable
// tests substitute fakes. Real bookmark resolution needs device
// verification (security scope pairing is handled by the job's run()).
protocol MediaJobSourceResolving: Sendable {
  func resolve(_ manifest: MediaJobManifest, store: MediaJobManifestStore) throws -> MediaJobResolvedSource
}
struct MediaJobFileSourceResolver: MediaJobSourceResolving {
  func resolve(_ manifest: MediaJobManifest, store: MediaJobManifestStore) throws -> MediaJobResolvedSource {
    let record = manifest.source
    switch record.kind {
    case "appCopy":
      guard let relativePath = record.relativePath else {
        throw MediaJobManifestError.sourceUnavailable("缺少副本路径")
      }
      let url = store.jobDirectory(manifest.jobID).appendingPathComponent(relativePath, isDirectory: false)
      let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
      guard values?.isRegularFile == true, values?.fileSize == record.fileSize,
            values?.contentModificationDate == record.modified else {
        throw MediaJobManifestError.sourceUnavailable("副本已丢失或已改变")
      }
      return MediaJobResolvedSource(url: url, refreshedBookmark: nil)
    case "bookmark":
      guard let bookmarkFileName = record.bookmarkFileName else {
        throw MediaJobManifestError.sourceUnavailable("缺少安全书签")
      }
      let bookmarkURL = store.jobDirectory(manifest.jobID).appendingPathComponent(bookmarkFileName, isDirectory: false)
      guard let data = try? Data(contentsOf: bookmarkURL) else {
        throw MediaJobManifestError.sourceUnavailable("安全书签已丢失")
      }
      #if os(iOS)
      var stale = false
      let url: URL
      do {
        // iOS has no .withSecurityScope resolution option; a bookmark
        // resolved from security-scoped data stays security-scoped and
        // startAccessingSecurityScopedResource() applies as before.
        url = try URL(resolvingBookmarkData: data, options: [.withoutUI],
                      relativeTo: nil, bookmarkDataIsStale: &stale)
      } catch { throw MediaJobManifestError.sourceUnavailable("安全书签无法解析") }
      var refreshed: Data?
      if stale {
        let scoped = url.startAccessingSecurityScopedResource()
        refreshed = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        if scoped { url.stopAccessingSecurityScopedResource() }
      }
      return MediaJobResolvedSource(url: url, refreshedBookmark: refreshed)
      #else
      throw MediaJobManifestError.sourceUnavailable("安全书签只能在设备上解析")
      #endif
    default:
      throw MediaJobManifestError.sourceUnavailable("未知来源类型")
    }
  }
}
final class MediaJobManifestStore: @unchecked Sendable {
  let root: URL
  private let lock = NSLock()
  // Removal seam (same injection pattern as MediaSegmentCommit's
  // append closure): production removes through FileManager; tests
  // inject failures to prove deletes surface instead of swallowing.
  private let removeItem: @Sendable (URL) throws -> Void
  init(root: URL, removeItem: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) {
    self.root = root
    self.removeItem = removeItem
  }
  static func defaultRoot() -> URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    return base.appendingPathComponent("LinguaBridge/Jobs", isDirectory: true)
  }
  func jobDirectory(_ jobID: UUID) -> URL { root.appendingPathComponent(jobID.uuidString, isDirectory: true) }
  func manifestURL(_ jobID: UUID) -> URL { jobDirectory(jobID).appendingPathComponent("manifest.json", isDirectory: false) }
  func segmentsDirectory(_ jobID: UUID) -> URL { jobDirectory(jobID).appendingPathComponent("segments", isDirectory: true) }
  func sourceDirectory(_ jobID: UUID) -> URL { jobDirectory(jobID).appendingPathComponent("source", isDirectory: true) }
  private static var directoryAttributes: [FileAttributeKey: Any] {
    #if os(iOS)
    return [.protectionKey: FileProtectionType.complete]
    #else
    return [.posixPermissions: 0o700]
    #endif
  }
  func save(_ manifest: MediaJobManifest) throws {
    lock.lock(); defer { lock.unlock() }
    let fm = FileManager.default
    try fm.createDirectory(at: segmentsDirectory(manifest.jobID), withIntermediateDirectories: true,
                           attributes: Self.directoryAttributes)
    try fm.createDirectory(at: sourceDirectory(manifest.jobID), withIntermediateDirectories: true,
                           attributes: Self.directoryAttributes)
    var stamped = manifest
    stamped.updatedAt = Date()
    let data = try JSONEncoder().encode(stamped)
    try data.write(to: manifestURL(manifest.jobID), options: [.atomic])
    #if os(iOS)
    try? fm.setAttributes([.protectionKey: FileProtectionType.complete],
                          ofItemAtPath: manifestURL(manifest.jobID).path)
    #endif
  }
  func load(_ jobID: UUID) throws -> MediaJobManifest {
    lock.lock(); defer { lock.unlock() }
    let url = manifestURL(jobID)
    guard FileManager.default.fileExists(atPath: url.path) else { throw MediaJobManifestError.notFound(jobID) }
    guard let data = try? Data(contentsOf: url),
          let manifest = try? JSONDecoder().decode(MediaJobManifest.self, from: data) else {
      throw MediaJobManifestError.corrupt(jobID)
    }
    try MediaJobManifestValidator.validate(manifest, jobID: jobID)
    return manifest
  }
  // Deletes report failure instead of swallowing it (R3-05/R3-06): a
  // caller must never present a job as abandoned or completed while
  // its files survive. Deleting an absent file is success, so a
  // failed delete can simply be retried.
  func deleteManifest(_ jobID: UUID) throws {
    lock.lock(); defer { lock.unlock() }
    let url = manifestURL(jobID)
    guard FileManager.default.fileExists(atPath: url.path) else { return }
    try removeItem(url)
    guard !FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteUnknown) }
  }
  func deleteJob(_ jobID: UUID) throws {
    lock.lock(); defer { lock.unlock() }
    let directory = jobDirectory(jobID)
    guard FileManager.default.fileExists(atPath: directory.path) else { return }
    try removeItem(directory)
    guard !FileManager.default.fileExists(atPath: directory.path) else { throw CocoaError(.fileWriteUnknown) }
  }
  struct LaunchScan {
    var resumable: [MediaJobManifest]
    var corruptJobIDs: [UUID]
    // Jobs whose GC delete failed; they stay on disk and the next
    // launch retries, but the failure is reported, never silent.
    var deletionFailures: [UUID] = []
  }
  // Launch reconciliation: running jobs become interrupted (resumable);
  // terminal-state jobs and manifest-less orphan directories are GC'd;
  // corrupt manifests are reported and kept for explicit abandon.
  func scanOnLaunch() -> LaunchScan {
    let fm = FileManager.default
    guard let names = try? fm.contentsOfDirectory(atPath: root.path) else {
      return LaunchScan(resumable: [], corruptJobIDs: [])
    }
    var resumable: [MediaJobManifest] = []
    var corrupt: [UUID] = []
    var deletionFailures: [UUID] = []
    for name in names.sorted() {
      guard let jobID = UUID(uuidString: name) else { continue }
      guard fm.fileExists(atPath: manifestURL(jobID).path) else {
        do { try deleteJob(jobID) } catch { deletionFailures.append(jobID) }
        continue
      }
      guard let manifest = try? load(jobID) else { corrupt.append(jobID); continue }
      switch manifest.state {
      case "completed", "cancelled", "failed":
        do { try deleteJob(jobID) } catch { deletionFailures.append(jobID) }
      case "running":
        var interrupted = manifest
        interrupted.state = "interrupted"
        try? save(interrupted)
        resumable.append(interrupted)
      default:
        resumable.append(manifest)
      }
    }
    resumable.sort { $0.updatedAt > $1.updatedAt }
    return LaunchScan(resumable: resumable, corruptJobIDs: corrupt, deletionFailures: deletionFailures)
  }
  // Raw segment-file evidence for reconciliation: existence, decode and
  // checksum state per planned segment, read directly (a corrupt file
  // must not prevent opening the store during recovery).
  struct SegmentFileState {
    var exists: Bool
    var decodable: Bool
    var cueCount: Int
    var checksum: String
  }
  func segmentFileStates(_ manifest: MediaJobManifest, segmentCount: Int) -> [SegmentFileState] {
    (0..<segmentCount).map { index in
      let url = segmentsDirectory(manifest.jobID)
        .appendingPathComponent(String(format: "segment-%05d.json", index), isDirectory: false)
      guard let data = try? Data(contentsOf: url) else {
        return SegmentFileState(exists: false, decodable: false, cueCount: 0, checksum: "")
      }
      let cues = try? JSONDecoder().decode([MediaSubtitleCue].self, from: data)
      return SegmentFileState(exists: true, decodable: cues != nil,
                              cueCount: cues?.count ?? 0, checksum: MediaJobChecksum.fnv1a(data))
    }
  }
  // Decoded cues of one segment file, nil when absent or undecodable.
  func segmentCues(_ manifest: MediaJobManifest, index: Int) -> [MediaSubtitleCue]? {
    let url = segmentsDirectory(manifest.jobID)
      .appendingPathComponent(String(format: "segment-%05d.json", index), isDirectory: false)
    guard let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode([MediaSubtitleCue].self, from: data)
  }
  // Segment indexes actually present on disk (including any stray file
  // beyond the plan, which restore must reject rather than append past).
  func segmentFileIndexes(_ jobID: UUID) -> [Int] {
    let directory = segmentsDirectory(jobID)
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
    return names.compactMap { name -> Int? in
      guard name.hasPrefix("segment-"), name.hasSuffix(".json") else { return nil }
      return Int(name.dropFirst("segment-".count).dropLast(".json".count))
    }.sorted()
  }
  // Removal failure throws (R3-05): recovery must not open a cue store
  // over segment files it failed to roll back.
  func removeSegmentFiles(_ jobID: UUID, fromIndex: Int, segmentCount: Int) throws {
    lock.lock(); defer { lock.unlock() }
    guard fromIndex <= segmentCount else { throw MediaJobManifestError.corrupt(jobID) }
    for index in fromIndex..<segmentCount {
      let url = segmentsDirectory(jobID)
        .appendingPathComponent(String(format: "segment-%05d.json", index), isDirectory: false)
      guard FileManager.default.fileExists(atPath: url.path) else { continue }
      try removeItem(url)
      guard !FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteUnknown) }
    }
  }
}
struct MediaJobRestoredJob {
  var manifest: MediaJobManifest
  var cueStore: MediaCueStore
  var cursorMS: Int
  var pendingEnd: Int?
  var flushedSegments: Int
  var windowCues: [MediaSubtitleCue]
}
enum MediaJobRestore {
  // Segment records derived from the files actually on disk (committed
  // where a decodable file exists), preserving attempt counters.
  static func segmentRecords(manifest: MediaJobManifest, store: MediaJobManifestStore) -> [MediaJobSegmentRecord] {
    let count = manifest.segments.isEmpty
      ? MediaSubtitle.segmentRanges(durationMS: manifest.durationMS).count
      : manifest.segments.count
    let states = store.segmentFileStates(manifest, segmentCount: count)
    return (0..<count).map { index in
      let attempts = manifest.segments.first { $0.index == index }?.attempts ?? 0
      let state = states[index]
      return state.decodable
        ? MediaJobSegmentRecord(index: index, status: "committed", attempts: attempts,
                                cueCount: state.cueCount, checksum: state.checksum)
        : MediaJobSegmentRecord(index: index, status: "pending", attempts: attempts, cueCount: 0, checksum: "")
    }
  }
  // Reconcile manifest state against segment files. The durable prefix
  // is the longest run of segments whose files decode and match their
  // recorded checksum/cue count (a pending record with a decodable file
  // counts as durable: the commit landed, the manifest update did not).
  // Advance when files are ahead of the manifest, roll back to the
  // first non-durable segment when they are behind or corrupt.
  static func restore(manifest: MediaJobManifest, store: MediaJobManifestStore,
                      segmentRanges: [Range<Int>]) throws -> MediaJobRestoredJob {
    // Structural validation first (R3-05): restore never trusts a
    // manifest that load would reject, even when handed one directly.
    try MediaJobManifestValidator.validate(manifest, jobID: manifest.jobID)
    guard !segmentRanges.isEmpty, segmentRanges.count == manifest.segments.count,
          segmentRanges.first?.lowerBound == 0,
          segmentRanges.last?.upperBound == manifest.durationMS,
          zip(segmentRanges, segmentRanges.dropFirst()).allSatisfy({ $0.upperBound == $1.lowerBound }) else {
      throw MediaJobManifestError.corrupt(manifest.jobID)
    }
    // Range-exact cursor/window invariants the range-free validator
    // cannot express: the cursor sits inside the segment being
    // processed and the window holds only that segment's cues onward.
    let flushedBoundary = manifest.flushedSegments == 0 ? 0 : segmentRanges[manifest.flushedSegments - 1].upperBound
    let flushedCeiling = manifest.flushedSegments < segmentRanges.count
      ? segmentRanges[manifest.flushedSegments].upperBound : manifest.durationMS
    guard manifest.cursorMS >= flushedBoundary, manifest.cursorMS <= flushedCeiling,
          manifest.windowCues.allSatisfy({ $0.startMS >= flushedBoundary }) else {
      throw MediaJobManifestError.corrupt(manifest.jobID)
    }
    let states = store.segmentFileStates(manifest, segmentCount: segmentRanges.count)
    var durable = 0
    // The durable prefix must also form a legal translated timeline:
    // each segment's cues belong to its range and extend the streaming
    // validation (ordering, budgets, unique ids, translations present).
    // A segment that fails rolls the job back to its start instead of
    // being trusted on checksum alone.
    var timeline = try MediaSubtitleStreamingValidator(durationMS: manifest.durationMS, requireTranslation: true)
    for index in segmentRanges.indices {
      let state = states[index]
      let record = manifest.segments[index]
      let checksumOK = record.checksum.isEmpty || record.checksum == state.checksum
      let countOK = record.status != "committed" || record.cueCount == state.cueCount
      guard state.decodable, checksumOK, countOK, let cues = store.segmentCues(manifest, index: index) else { break }
      var trial = timeline
      do {
        for cue in cues {
          guard segmentRanges[index].contains(cue.startMS) else { throw MediaSubtitleError.invalidTimeline }
          try trial.consume(cue)
        }
      } catch { break }
      timeline = trial
      durable += 1
    }
    let boundary = durable == 0 ? 0 : segmentRanges[durable - 1].upperBound
    var cursor = manifest.cursorMS
    var pending = manifest.pendingEnd
    var window = manifest.windowCues
    var review = manifest.pendingReview
    var skipped = manifest.skipped
    if durable > manifest.flushedSegments {
      cursor = max(cursor, boundary)
      window = window.filter { $0.startMS >= boundary }
      if let end = pending, end <= boundary { pending = nil; review = [] }
      // Review candidates whose first-pass cue fell behind the new
      // boundary are dropped with it; the optional second pass simply
      // has nothing to correct for those cues.
      let windowIDs = Set(window.map(\.id))
      review = review.filter { windowIDs.contains($0.cue.id) }
    } else if durable < manifest.flushedSegments {
      cursor = boundary
      window = []
      pending = nil
      review = []
      skipped = skipped.filter { $0 < boundary }
    } else {
      window = window.filter { $0.startMS >= boundary }
    }
    // Invalid tail files must go before the store opens (it decodes
    // every segment); rolled-back segments reprocess from `boundary`.
    // A removal failure aborts recovery with the job preserved: the
    // store must never open over files that failed to roll back, and
    // no append may land on a wrong index (R3-05).
    if durable < segmentRanges.count {
      do {
        try store.removeSegmentFiles(manifest.jobID, fromIndex: durable, segmentCount: segmentRanges.count)
      } catch {
        throw MediaJobManifestError.segmentCleanupFailed(error.localizedDescription)
      }
    }
    guard store.segmentFileIndexes(manifest.jobID) == Array(0..<durable) else {
      throw MediaJobManifestError.corrupt(manifest.jobID)
    }
    let cueStore = try MediaCueStore(directory: store.segmentsDirectory(manifest.jobID),
                                     segmentRanges: segmentRanges)
    guard cueStore.segmentCount == durable else {
      throw MediaJobManifestError.corrupt(manifest.jobID)
    }
    // Apply a durable skip intent (R3-06) when reconciliation did not
    // roll back below it: append any segment the intent completes
    // from the surviving window, advance the cursor and record the
    // skip. After a rollback the intent is dropped instead — the
    // chunk reprocesses from the boundary and the user re-decides —
    // so the marker can never claim a skip the timeline did not take.
    if let intent = manifest.pendingSkip, durable >= manifest.flushedSegments {
      while durable < segmentRanges.count && segmentRanges[durable].upperBound <= intent.endMS {
        let segmentCues = window.filter { segmentRanges[durable].contains($0.startMS) }
        do {
          try MediaSubtitle.validate(segmentCues, durationMS: manifest.durationMS)
          try cueStore.append(cues: segmentCues)
        } catch {
          throw MediaJobManifestError.segmentWriteFailed(error.localizedDescription)
        }
        durable += 1
      }
      cursor = max(cursor, intent.endMS)
      if !skipped.contains(intent.startMS) { skipped.append(intent.startMS); skipped.sort() }
      let newBoundary = durable == 0 ? 0 : segmentRanges[durable - 1].upperBound
      window = window.filter { $0.startMS >= newBoundary }
    }
    let finalStates = store.segmentFileStates(manifest, segmentCount: segmentRanges.count)
    var restored = manifest
    restored.state = "interrupted"
    restored.cursorMS = cursor
    restored.pendingEnd = pending
    restored.flushedSegments = durable
    restored.windowCues = window
    restored.pendingReview = review
    restored.skipped = skipped
    restored.pendingSkip = nil
    restored.segments = segmentRanges.indices.map { index in
      let old = manifest.segments.first { $0.index == index }
      if index < durable {
        return MediaJobSegmentRecord(index: index, status: "committed",
                                     attempts: old?.attempts ?? 0,
                                     cueCount: finalStates[index].cueCount, checksum: finalStates[index].checksum)
      }
      let rolledBack = old?.status == "committed"
      return MediaJobSegmentRecord(index: index, status: "pending",
                                   attempts: (old?.attempts ?? 0) + (rolledBack ? 1 : 0),
                                   cueCount: 0, checksum: "")
    }
    // The opened store must agree with the reconciled durable prefix
    // before any append is allowed to extend it.
    guard cueStore.segmentCount == durable,
          cueStore.count == restored.segments[0..<durable].reduce(0, { $0 + $1.cueCount }) else {
      throw MediaJobManifestError.corrupt(manifest.jobID)
    }
    try MediaJobManifestValidator.validate(restored, jobID: manifest.jobID)
    return MediaJobRestoredJob(manifest: restored, cueStore: cueStore, cursorMS: cursor,
                               pendingEnd: pending, flushedSegments: durable, windowCues: window)
  }
}

// MARK: - Automatic source-language identification (P2-B)
//
// Pure scoring/selection only; MediaLanguageIdentifier (MediaTranslationView)
// gathers the recognition evidence with system frameworks.
struct MediaLanguageIDCandidate: Sendable {
  let localeID: String
  let averageConfidence: Double
  let textLength: Int
  // Whether NLLanguageRecognizer's dominant language matches this candidate's
  // language; nil when the check could not run.
  let naturalLanguageMatch: Bool?
  init(localeID: String, averageConfidence: Double, textLength: Int, naturalLanguageMatch: Bool? = nil) {
    self.localeID = localeID
    self.averageConfidence = averageConfidence.isFinite ? min(1, max(0, averageConfidence)) : 0
    self.textLength = max(0, textLength)
    self.naturalLanguageMatch = naturalLanguageMatch
  }
}
extension MediaSubtitle {
  static let languageIDExcerptMS = 20_000
  static let languageIDMinimumScore = 0.30
  // Up to three excerpts (head/middle/tail, each at most 20 s); short files
  // are sampled whole.
  static func languageIDExcerpts(durationMS: Int) -> [Range<Int>] {
    guard durationMS > 0 else { return [] }
    guard durationMS > languageIDExcerptMS else { return [0..<durationMS] }
    let middle = max(0, durationMS / 2 - languageIDExcerptMS / 2)
    return [0..<languageIDExcerptMS,
            middle..<(middle + languageIDExcerptMS),
            (durationMS - languageIDExcerptMS)..<durationMS]
  }
  // Candidate locales: the preferred pair first, then the remaining
  // supported speech locales in app order, capped at limit.
  static func languageIDCandidates(supported: [String], preferred: [String], limit: Int = 8) -> [String] {
    guard limit > 0 else { return [] }
    let supportedSet = Set(supported)
    var result: [String] = []
    for id in preferred + supported where supportedSet.contains(id) && !result.contains(id) {
      result.append(id)
      if result.count == limit { break }
    }
    return result
  }
  // Score = mean confidence x text-length weight x natural-language factor.
  // A dominant-language match boosts, a mismatch penalizes; ties keep the
  // earlier candidate, and anything under the threshold selects nothing.
  static func languageIDScore(_ candidate: MediaLanguageIDCandidate) -> Double {
    let lengthWeight = min(1, Double(candidate.textLength) / 80)
    let factor: Double
    switch candidate.naturalLanguageMatch {
    case .some(true): factor = 1.15
    case .some(false): factor = 0.6
    case .none: factor = 1.0
    }
    return candidate.averageConfidence * lengthWeight * factor
  }
  static func selectLanguageID(_ candidates: [MediaLanguageIDCandidate]) -> String? {
    var best: (id: String, score: Double)?
    for candidate in candidates {
      let score = languageIDScore(candidate)
      if best == nil || score > best!.score { best = (candidate.localeID, score) }
    }
    guard let best, best.score >= languageIDMinimumScore else { return nil }
    return best.id
  }
}

// MARK: - Shared caption style (P2-B)
//
// One style drives the batch player, the live player, custom fullscreen and
// the PiP rasterizer. Values are clamped on construction; persistence keys
// are shared so editing the style in one player updates the other.
enum MediaCaptionPosition: String, CaseIterable, Identifiable, Sendable {
  case top, bottom
  var id: String { rawValue }
  var label: String { self == .top ? "顶部" : "底部" }
}
struct MediaCaptionStyle: Equatable, Sendable {
  var position: MediaCaptionPosition
  var fontSize: Double
  var backgroundOpacity: Double
  static let positionKey = "mediaCaptionPosition"
  static let fontSizeKey = "mediaCaptionFontSize"
  static let opacityKey = "mediaCaptionOpacity"
  static let fontSizeRange: ClosedRange<Double> = 14...34
  static let opacityRange: ClosedRange<Double> = 0...1
  static let standard = MediaCaptionStyle(position: .bottom, fontSize: 22, backgroundOpacity: 0.82)
  init(position: MediaCaptionPosition, fontSize: Double, backgroundOpacity: Double) {
    self.position = position
    self.fontSize = Self.clamp(fontSize, to: Self.fontSizeRange, fallback: 22)
    self.backgroundOpacity = Self.clamp(backgroundOpacity, to: Self.opacityRange, fallback: 0.82)
  }
  private static func clamp(_ value: Double, to range: ClosedRange<Double>, fallback: Double) -> Double {
    guard value.isFinite else { return fallback }
    return min(range.upperBound, max(range.lowerBound, value))
  }
  var clamped: MediaCaptionStyle { MediaCaptionStyle(position: position, fontSize: fontSize, backgroundOpacity: backgroundOpacity) }
}

// MARK: - Playback interruption policy (P2-B)
enum MediaInterruptionAction: Equatable {
  case pause, resume, none
}
extension MediaSubtitle {
  // Resume only when playback was running before the interruption and the
  // system says resuming is appropriate.
  static func interruptionAction(wasPlaying: Bool, shouldResume: Bool) -> MediaInterruptionAction {
    wasPlaying && shouldResume ? .resume : .none
  }
  // Losing the output device (headphones unplugged) pauses; other route
  // changes leave playback alone.
  static func routeChangeAction(oldDeviceUnavailable: Bool, isPlaying: Bool) -> MediaInterruptionAction {
    oldDeviceUnavailable && isPlaying ? .pause : .none
  }
}

// MARK: - PiP caption raster layout (P2-B)
//
// Pure geometry for the burned-in PiP caption: the on-screen font size (in
// points at a 390 pt reference width) scales with the render width, and the
// caption box is centered horizontally at the styled vertical position.
enum MediaPiPLayout {
  static let referenceWidth: Double = 390
  static func scaledFontSize(renderWidth: Double, baseFontSize: Double) -> Double {
    guard renderWidth.isFinite, renderWidth > 0, baseFontSize.isFinite, baseFontSize > 0 else { return 12 }
    return max(10, baseFontSize * renderWidth / referenceWidth)
  }
  static func captionRect(renderWidth: Double, renderHeight: Double, position: MediaCaptionPosition,
                          textHeight: Double) -> (x: Double, y: Double, width: Double, height: Double) {
    guard renderWidth.isFinite, renderHeight.isFinite, renderWidth > 0, renderHeight > 0 else { return (0, 0, 0, 0) }
    let margin = max(4, min(renderWidth, renderHeight) * 0.04)
    let width = max(0, renderWidth - 2 * margin)
    let height = min(max(0, textHeight.isFinite ? textHeight : 0), max(0, renderHeight - 2 * margin))
    let y = position == .top ? margin : max(margin, renderHeight - margin - height)
    return (margin, y, width, height)
  }
}
