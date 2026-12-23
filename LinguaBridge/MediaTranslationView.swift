import AVFoundation
import AVKit
import Combine
import CoreTransferable
import NaturalLanguage
import PhotosUI
import Speech
import QuartzCore
import UIKit
import SwiftUI
import UniformTypeIdentifiers

// PhotosPicker's transferred URL is temporary. Copy it before the callback returns,
// without decoding an entire movie into Data or touching the source asset.
private struct ImportedPhotoMovie: Transferable {
  let lease: MediaImportLease
  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(importedContentType: .movie) { received in
      ImportedPhotoMovie(lease: try MediaImportLease.copy(from: received.file))
    }
  }
}

// File speech uses Apple's supported URL recognizer on bounded audio excerpts.
// This is intentionally separate from the existing microphone and live controllers.
@MainActor enum MediaFileSpeech {
  static func authorize() async throws {
    try Task.checkCancellation()
    let existing = SFSpeechRecognizer.authorizationStatus()
    let granted: Bool
    if existing == .notDetermined {
      granted = try await NativePermissionDecision.request { callback in
        SFSpeechRecognizer.requestAuthorization { callback($0 == .authorized) }
      }
    } else { granted = existing == .authorized }
    try Task.checkCancellation()
    guard granted else { throw AppError(message: "请在系统设置授权语音识别") }
  }
  struct Word: Sendable { let text: String; let start: Double; let duration: Double; let confidence: Double }
  static func checkAvailability(locale: String, onDevice: Bool) throws -> SFSpeechRecognizer {
    guard SFSpeechRecognizer.authorizationStatus() == .authorized else { throw AppError(message: "请在系统设置授权语音识别") }
    guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)), recognizer.isAvailable else {
      throw AppError(message: "该语言的 Apple 语音识别暂不可用")
    }
    if onDevice && !recognizer.supportsOnDeviceRecognition { throw AppError(message: "该语言不支持本机文件语音识别。Apple 离线引擎不会联网识别；请选择受支持的语言，或主动选择其他引擎及识别方式。") }
    return recognizer
  }
  static func recognize(_ scratch: MediaRecognitionScratch, locale: String, onDevice: Bool, owner: UUID,
                        authorize: () throws -> Void) async throws -> [Word] {
    try await MediaSpeechRetry.run(onDevice: onDevice, authorize: authorize) {
      try await recognizeAttempt(scratch, locale: locale, onDevice: onDevice, owner: owner)
    }
  }
  private static func recognizeAttempt(_ scratch: MediaRecognitionScratch, locale: String, onDevice: Bool, owner: UUID) async throws -> [Word] {
    let recognizer = try checkAvailability(locale: locale, onDevice: onDevice)
    let request = SFSpeechURLRecognitionRequest(url: scratch.url)
    request.requiresOnDeviceRecognition = onDevice
    request.shouldReportPartialResults = false
    request.addsPunctuation = true
    try Task.checkCancellation()
    guard let child = MediaWorkerGate.shared.acquireChild(of: owner) else {
      throw AppError(message: "上一段语音识别仍在清理，请稍后重试")
    }
    var transferred = false
    defer { if !transferred { MediaWorkerGate.shared.release(child) } }
    let completion = MediaRecognitionCompletion<[Word]>()
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(90))
    let timedOut = MediaSpeechAttemptTimeout()
    let recognition = recognizer.recognitionTask(with: request) { result, error in
      if clock.now >= deadline { completion.finish(.failure(timedOut)); return }
      if error != nil {
        // Never mistake network/recognizer errors for silence or silently omit speech.
        completion.finish(.failure(AppError(message: "该片段语音识别失败；请重试，或确认没有语音后手动跳过")))
      } else if let result, result.isFinal {
        do {
          let segments = result.bestTranscription.segments
          guard segments.count <= 4096 else { throw MediaSubtitleError.tooManyCues }
          var budget = MediaPayloadBudget(maxItems: 4096, maxBytes: 128_000)
          var words = [Word](); words.reserveCapacity(segments.count)
          for segment in segments {
            try budget.add(segment.substring)
            words.append(Word(text: segment.substring, start: segment.timestamp, duration: segment.duration, confidence: Double(segment.confidence)))
          }
          completion.finish(clock.now >= deadline ? .failure(timedOut) : .success(words))
        } catch { completion.finish(.failure(error)) }
      }
    }
    let timeout = Task {
      do { try await clock.sleep(until: deadline) } catch { return }
      completion.finish(.failure(timedOut))
    }
    let outcome: Result<[Word], Error>
    do {
      var received: Result<[Word], Error>?
      for await result in completion.stream { received = result; break }
      try Task.checkCancellation()
      guard clock.now < deadline else { throw timedOut }
      guard let received else { throw AppError(message: "未取得完整的语音识别结果") }
      outcome = received
    } catch { outcome = .failure(error) }
    timeout.cancel()
    completion.finish(.failure(CancellationError()))
    // Allow a short normal native cleanup. If it stalls, transfer the exact
    // scratch lease and a child gate token to an independent retirement task.
    // The UI can return an error, but another native worker cannot steal the slot.
    if recognition.state != .completed { recognition.cancel() }
    let cleanupDeadline = clock.now.advanced(by: .seconds(5))
    while recognition.state != .completed && clock.now < cleanupDeadline && !Task.isCancelled {
      do { try await clock.sleep(for: .milliseconds(100)) } catch { break }
    }
    if recognition.state != .completed {
      transferred = true
      Task { @MainActor [scratch, recognizer, recognition] in
        defer { MediaWorkerGate.shared.release(child); withExtendedLifetime(scratch) {}; withExtendedLifetime(recognizer) {} }
        await MediaNativeDrain.waitUntilTerminal(isTerminal: { recognition.state == .completed })
      }
      try Task.checkCancellation()
      throw AppError(message: "系统语音识别未能及时退出，已保留完成字幕；正在后台清理，若长期无响应请重新打开 App")
    }
    withExtendedLifetime(recognizer) {}
    withExtendedLifetime(scratch) {}
    try Task.checkCancellation()
    return try outcome.get()
  }
  static func cues(_ words: [Word], startMS: Int, endMS: Int, locale: String) throws -> [MediaRecognitionCandidate] {
    let separator = locale.hasPrefix("zh") || locale.hasPrefix("ja") ? "" : " "
    var result = [MediaRecognitionCandidate]()
    var confidence: Double? = nil; var unknownConfidence = false
    var current = "", currentStart = startMS, currentEnd = startMS, previousStart = startMS
    func flush() {
      if !current.isEmpty, currentEnd > currentStart {
        result.append(.init(cue: .init(startMS: currentStart, endMS: currentEnd, original: current, translated: ""), confidence: unknownConfidence ? nil : confidence))
      }
      current = ""; confidence = nil; unknownConfidence = false
    }
    for word in words {
      let text = MediaSubtitle.clean(word.text)
      guard !text.isEmpty else { continue }
      let limit = Double(endMS - startMS) / 1000
      guard word.start.isFinite, word.duration.isFinite, word.start >= 0, word.duration >= 0,
        word.start <= limit + 0.05, word.duration <= limit + 1 else { throw MediaSubtitleError.invalidTimeline }
      let start = min(endMS, startMS + Int((word.start * 1000).rounded()))
      let end = min(endMS, startMS + Int(((word.start + word.duration) * 1000).rounded()))
      guard start >= previousStart, start < endMS else { throw MediaSubtitleError.invalidTimeline }
      previousStart = start
      if !current.isEmpty && start >= currentEnd && (start - currentStart >= 7500 || start - currentEnd >= 800 || current.count >= 100 || current.last.map { "。！？.!?".contains($0) } == true) { flush() }
      if current.isEmpty {
        currentStart = max(start, result.last?.cue.endMS ?? startMS)
        currentEnd = currentStart
      }
      if word.confidence.isFinite && word.confidence > 0 && word.confidence <= 1 { confidence = min(confidence ?? 1, word.confidence) } else { unknownConfidence = true }
      current += (current.isEmpty ? "" : separator) + text
      currentEnd = max(currentEnd, min(endMS, max(start + 10, end)))
    }
    flush()
    return result
  }
}

// Automatic source-language identification after import: sample up to three
// excerpts, run each candidate locale serially through the same file speech
// recognizer, then let the pure MediaSubtitle scoring pick a winner. The
// NaturalLanguage check only adjusts scores; it never overrides recognition.
@MainActor enum MediaLanguageIdentifier {
  struct Outcome: Sendable {
    let localeID: String?
    let note: String
  }
  static func identify(asset: AVURLAsset, durationMS: Int, preferred: [String], onDevice: Bool) async -> Outcome {
    guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
      return Outcome(localeID: nil, note: "授权语音识别后可自动识别源语言，已保留手动选择")
    }
    let excerpts = MediaSubtitle.languageIDExcerpts(durationMS: durationMS)
    guard !excerpts.isEmpty else { return Outcome(localeID: nil, note: "未能自动识别源语言，请手动选择") }
    func canonical(_ id: String) -> String { Locale(identifier: id).identifier.replacingOccurrences(of: "_", with: "-").lowercased() }
    let supported = Set(SFSpeechRecognizer.supportedLocales().map { canonical($0.identifier) })
    let supportedIDs = Language.all.map(\.id).filter { supported.contains(canonical($0)) }
    let candidates = MediaSubtitle.languageIDCandidates(supported: supportedIDs, preferred: preferred)
    guard !candidates.isEmpty else { return Outcome(localeID: nil, note: "未能自动识别源语言，请手动选择") }
    guard let owner = MediaWorkerGate.shared.acquire() else {
      return Outcome(localeID: nil, note: "其他音视频任务进行中，未自动识别源语言")
    }
    defer { MediaWorkerGate.shared.release(owner) }
    var confidences: [String: [Double]] = [:]
    var texts: [String: String] = [:]
    var unavailable = Set<String>()
    for range in excerpts {
      if Task.isCancelled { break }
      let scratch: MediaRecognitionScratch
      do {
        scratch = try MediaRecognitionScratch.make()
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A),
              exporter.supportedFileTypes.contains(.m4a) else { break }
        let end = CMTimeMinimum(CMTime(value: Int64(range.upperBound), timescale: 1000), try await asset.load(.duration))
        exporter.timeRange = CMTimeRange(start: CMTime(value: Int64(range.lowerBound), timescale: 1000), end: end)
        try await exporter.export(to: scratch.url, as: .m4a)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: scratch.url.path)
      } catch { break }
      for localeID in candidates where !unavailable.contains(localeID) {
        if Task.isCancelled { break }
        do {
          _ = try MediaFileSpeech.checkAvailability(locale: localeID, onDevice: onDevice)
        } catch { unavailable.insert(localeID); continue }
        do {
          let words = try await MediaFileSpeech.recognize(scratch, locale: localeID, onDevice: onDevice, owner: owner) {
            try Task.checkCancellation()
          }
          let valid = words.map(\.confidence).filter { $0.isFinite && $0 > 0 && $0 <= 1 }
          confidences[localeID, default: []] += valid
          let separator = localeID.hasPrefix("zh") || localeID.hasPrefix("ja") ? "" : " "
          texts[localeID, default: ""] += words.map { MediaSubtitle.clean($0.text) }.filter { !$0.isEmpty }.joined(separator: separator)
        } catch {
          if Task.isCancelled { break }
          // A failed candidate excerpt is missing evidence, not silence proof.
          continue
        }
      }
      withExtendedLifetime(scratch) {}
    }
    func candidate(_ localeID: String, match: Bool?) -> MediaLanguageIDCandidate {
      let values = confidences[localeID] ?? []
      let average = values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
      return MediaLanguageIDCandidate(localeID: localeID, averageConfidence: average,
                                      textLength: texts[localeID]?.count ?? 0, naturalLanguageMatch: match)
    }
    let preliminary = candidates.map { candidate($0, match: nil) }
    guard let bestID = MediaSubtitle.selectLanguageID(preliminary), let bestText = texts[bestID], !bestText.isEmpty else {
      return Outcome(localeID: nil, note: "未能自动识别源语言，请手动选择")
    }
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(String(bestText.prefix(4000)))
    let dominant = recognizer.dominantLanguage?.rawValue.split(separator: "-").first.map(String.init)
    func languageCode(_ localeID: String) -> String {
      localeID.split(separator: "-").first.map(String.init)?.lowercased() ?? localeID.lowercased()
    }
    let scored = candidates.map { localeID -> MediaLanguageIDCandidate in
      let match = dominant.map { $0.lowercased() == languageCode(localeID) }
      return candidate(localeID, match: match)
    }
    guard let winner = MediaSubtitle.selectLanguageID(scored) else {
      return Outcome(localeID: nil, note: "未能自动识别源语言，请手动选择")
    }
    return Outcome(localeID: winner, note: "")
  }
}

private struct MediaSpeechFailure: LocalizedError {
  let underlying: Error
  var errorDescription: String? { underlying.localizedDescription }
}

// Throttles transcode progress to whole-percent changes so the main actor
// is not flooded by per-chunk callbacks from the decode worker.
private final class TranscodePercentBox: @unchecked Sendable {
  private let lock = NSLock()
  private var shown = -1
  func update(_ fraction: Double) -> Int? {
    guard fraction.isFinite else { return nil }
    let percent = Int(min(1, max(0, fraction)) * 100)
    lock.lock(); defer { lock.unlock() }
    guard percent != shown else { return nil }
    shown = percent
    return percent
  }
}

// CLUSTER-C-PORTABLE-BEGIN: pure segment-commit coordination (P1-03).
import Foundation
// Compiled directly by Tests/run-clusterC-p103-smoke.sh; keep this region
// free of SwiftUI/AVFoundation so the Linux logic tests exercise the exact
// production state machine with an injected persistence closure.
//
// Invariant: cursorMS/pendingEnd commit only after every segment covered by
// the chunk end has been persisted through `append`. Segments that did
// persist before a failure stay flushed (no duplicate append on retry),
// while the cursor never claims work that is not on disk.
struct MediaSegmentCommitState: Equatable {
  var cursorMS: Int
  var pendingEnd: Int?
  var flushedSegments: Int
}
enum MediaSegmentCommitError: LocalizedError {
  case unpersistedSegments(remainingSegments: Int, windowCues: Int)
  var errorDescription: String? {
    switch self {
    case .unpersistedSegments(let segments, let cues):
      return "仍有 \(segments) 段字幕（\(cues) 条）未保存到磁盘，已保留进度，请重试"
    }
  }
}
enum MediaSegmentCommit {
  static func commit(state: inout MediaSegmentCommitState, window: inout [MediaSubtitleCue],
                     segments: [Range<Int>], durationMS: Int, to end: Int,
                     append: ([MediaSubtitleCue]) throws -> Void) throws {
    while state.flushedSegments < segments.count, end >= segments[state.flushedSegments].upperBound {
      let segment = segments[state.flushedSegments]
      let segmentCues = window.filter { segment.contains($0.startMS) }
      try MediaSubtitle.validate(segmentCues, durationMS: durationMS)
      try append(segmentCues)
      window.removeAll { $0.startMS < segment.upperBound }
      state.flushedSegments += 1
    }
    state.cursorMS = end
    state.pendingEnd = nil
  }
  // Finalization gate: a job may only report completion when every segment
  // is on disk and no cue remains solely in the in-memory window.
  static func requireFullyPersisted(state: MediaSegmentCommitState, window: [MediaSubtitleCue],
                                    segments: [Range<Int>]) throws {
    guard state.flushedSegments == segments.count, window.isEmpty else {
      throw MediaSegmentCommitError.unpersistedSegments(
        remainingSegments: max(0, segments.count - state.flushedSegments), windowCues: window.count)
    }
  }
}
struct MediaJobSkipState: Equatable {
  var cursorMS: Int
  var flushedSegments: Int
  var skipped: [Int]
  var pendingSkip: MediaJobSkipIntent?
}
// One recoverable skip transaction (R3-06): the intent is persisted
// before any segment append, then a single manifest write advances
// the cursor, records the skip and clears the intent. Every failure
// leaves `state` describing exactly what is durable, so a retry —
// in process, or after relaunch through MediaJobRestore — completes
// the same skip once: never twice, never silently lost.
enum MediaJobSkipCommit {
  static func recordIntent(state: inout MediaJobSkipState, window: [MediaSubtitleCue],
                           manifest: inout MediaJobManifest, store: MediaJobManifestStore,
                           chunkMS: Int, durationMS: Int) throws -> MediaJobSkipIntent {
    if let existing = state.pendingSkip { return existing }
    let intent = MediaJobSkipIntent(startMS: state.cursorMS, endMS: min(durationMS, state.cursorMS + chunkMS))
    var intentManifest = manifest
    intentManifest.cursorMS = state.cursorMS
    intentManifest.pendingEnd = nil
    intentManifest.flushedSegments = state.flushedSegments
    intentManifest.windowCues = window
    intentManifest.skipped = state.skipped
    intentManifest.pendingSkip = intent
    intentManifest.segments = records(manifest: intentManifest, store: store, flushedSegments: state.flushedSegments)
    try store.save(intentManifest)
    manifest = intentManifest
    state.pendingSkip = intent
    return intent
  }
  static func complete(state: inout MediaJobSkipState, window: inout [MediaSubtitleCue],
                       manifest: inout MediaJobManifest, store: MediaJobManifestStore,
                       segments: [Range<Int>], durationMS: Int,
                       append: ([MediaSubtitleCue]) throws -> Void) throws {
    guard let intent = state.pendingSkip else { return }
    var commitState = MediaSegmentCommitState(cursorMS: state.cursorMS, pendingEnd: nil, flushedSegments: state.flushedSegments)
    var win = window
    var commitError: Error?
    do {
      try MediaSegmentCommit.commit(state: &commitState, window: &win, segments: segments,
                                    durationMS: durationMS, to: intent.endMS, append: append)
    } catch { commitError = error }
    window = win
    state.flushedSegments = commitState.flushedSegments
    state.cursorMS = commitState.cursorMS
    let advanced = commitError == nil
    if advanced && !state.skipped.contains(intent.startMS) {
      state.skipped.append(intent.startMS)
      state.skipped.sort()
    }
    // One write carries cursor and flushed progress; the skip record
    // and the intent clearing join it only when the cursor advanced.
    var completed = manifest
    completed.cursorMS = state.cursorMS
    completed.pendingEnd = nil
    completed.flushedSegments = state.flushedSegments
    completed.windowCues = window
    completed.skipped = state.skipped
    completed.pendingSkip = advanced ? nil : intent
    completed.segments = records(manifest: completed, store: store, flushedSegments: state.flushedSegments)
    do {
      try store.save(completed)
      manifest = completed
      if advanced { state.pendingSkip = nil }
    } catch { if commitError == nil { commitError = error } }
    if let commitError { throw commitError }
  }
  static func commit(state: inout MediaJobSkipState, window: inout [MediaSubtitleCue],
                     manifest: inout MediaJobManifest, store: MediaJobManifestStore,
                     segments: [Range<Int>], durationMS: Int, chunkMS: Int,
                     append: ([MediaSubtitleCue]) throws -> Void) throws {
    _ = try recordIntent(state: &state, window: window, manifest: &manifest, store: store,
                         chunkMS: chunkMS, durationMS: durationMS)
    try complete(state: &state, window: &window, manifest: &manifest, store: store,
                 segments: segments, durationMS: durationMS, append: append)
  }
  // Segment records consistent with `flushedSegments`: a file ahead
  // of the flushed count (append landed, manifest write did not)
  // keeps a pending record so the manifest itself stays valid;
  // restore reconciles it from disk.
  private static func records(manifest: MediaJobManifest, store: MediaJobManifestStore, flushedSegments: Int) -> [MediaJobSegmentRecord] {
    var records = MediaJobRestore.segmentRecords(manifest: manifest, store: store)
    for index in records.indices where index >= flushedSegments {
      records[index] = MediaJobSegmentRecord(index: index, status: "pending",
                                             attempts: records[index].attempts, cueCount: 0, checksum: "")
    }
    return records
  }
}
// Segment-streamed cue access for long media (P2): validation, export and
// playback lookup read one persisted segment at a time through the injected
// loader, so peak memory stays at one segment instead of the full timeline.
// Expected Cluster D replacement in MediaSubtitle.swift:
//   MediaSubtitle.validateStreaming(segmentCount:loadSegment:durationMS:requireTranslation:) throws -> Int
//   MediaSubtitle.exportStreaming(segmentCount:loadSegment:durationMS:format:language:write:) throws
//   MediaCueStore.segmentCueCount(_:) -> Int
enum MediaCueStreaming {
  // Equivalent to MediaSubtitle.validate over the concatenated timeline:
  // per-segment budgets are accounted by cue startMS segment across files,
  // ordering carries across segment boundaries, duplicate ids are global.
  static func validate(segmentCount: Int, loadSegment: (Int) throws -> [MediaSubtitleCue],
                       durationMS: Int, requireTranslation: Bool = false) throws -> Int {
    // Delegates to MediaSubtitleStreamingValidator (MediaSubtitle.swift):
    // identical accept/reject rules, O(1) memory besides the seen-ID set.
    var validator = try MediaSubtitleStreamingValidator(durationMS: durationMS,
                                                        requireTranslation: requireTranslation)
    for index in 0..<segmentCount {
      for cue in try loadSegment(index) { try validator.consume(cue) }
    }
    return validator.cueCount
  }
  // Byte-identical to MediaSubtitle.export over the full timeline, written
  // incrementally. A validation pass runs first so a failed export writes
  // nothing; callers write to a temp file and present it only on success.
  static func export(segmentCount: Int, loadSegment: (Int) throws -> [MediaSubtitleCue],
                     durationMS: Int, format: MediaSubtitleFormat, language: MediaSubtitleLanguage,
                     write: (String) throws -> Void) throws {
    let total = try validate(segmentCount: segmentCount, loadSegment: loadSegment,
                             durationMS: durationMS, requireTranslation: language != .original)
    guard total > 0 else { throw MediaSubtitleError.emptyText }
    if format == .ass {
      for index in 0..<segmentCount {
        for cue in try loadSegment(index) {
          guard cue.endMS / 10 > cue.startMS / 10 else { throw MediaSubtitleError.invalidTimeline }
        }
      }
    }
    // Delegates to MediaSubtitleStreamingExporter (MediaSubtitle.swift),
    // byte-identical to MediaSubtitle.export; the validation pass above
    // (plus the ASS centisecond pre-check) keeps failed exports at zero
    // bytes written.
    var exporter = try MediaSubtitleStreamingExporter(format: format, language: language, durationMS: durationMS)
    try write(exporter.header)
    for index in 0..<segmentCount {
      for cue in try loadSegment(index) { try write(exporter.write(cue)) }
    }
    try write(exporter.finish())
  }
  static func segmentIndex(forMS ms: Int, segments: [Range<Int>]) -> Int? {
    guard ms >= 0, !segments.isEmpty else { return nil }
    var lower = 0, upper = segments.count
    while lower < upper {
      let mid = lower + (upper - lower) / 2
      if segments[mid].lowerBound <= ms { lower = mid + 1 } else { upper = mid }
    }
    guard lower > 0 else { return nil }
    let index = lower - 1
    return ms < segments[index].upperBound ? index : nil
  }
  // Windowed equivalent of MediaSubtitle.cueAt over the full timeline.
  // Cues are stored under the segment containing their startMS (R2-05),
  // but a long cue may end several segments later, so the lookup walks
  // backwards from the containing segment until a non-empty segment ends
  // at or before `ms` — under the store invariant (global ordering, no
  // overlap) no earlier cue can cover `ms` past that point. Empty
  // segments never stop the walk.
  static func cueAt(segmentCount: Int, segments: [Range<Int>],
                    loadSegment: (Int) throws -> [MediaSubtitleCue], atMS ms: Int) throws -> MediaSubtitleCue? {
    guard let index = segmentIndex(forMS: ms, segments: segments), index < segmentCount else { return nil }
    if let cue = MediaSubtitle.cueAt(in: try loadSegment(index), atMS: ms) { return cue }
    var previous = index - 1
    while previous >= 0 {
      let segment = try loadSegment(previous)
      if let cue = MediaSubtitle.cueAt(in: segment, atMS: ms) { return cue }
      if let latestEnd = segment.map(\.endMS).max(), latestEnd <= ms { return nil }
      previous -= 1
    }
    return nil
  }
  // Post-completion edit (R2-05): plan the cue's move to the segment
  // containing its edited startMS, validate the whole proposed timeline,
  // and only then commit the reassignment atomically. A rejected edit
  // leaves every segment file untouched.
  static func applyEdit(_ cue: MediaSubtitleCue, segments: [Range<Int>], store: MediaCueStore,
                        durationMS: Int) throws -> MediaCueReassignment? {
    guard let plan = try store.planReassignment(cue, segments: segments) else { return nil }
    _ = try validate(segmentCount: store.segmentCount, loadSegment: { index in
      if index == plan.targetIndex { return plan.targetCues }
      if index == plan.sourceIndex { return plan.sourceCues }
      return try store.loadSegment(index)
    }, durationMS: durationMS, requireTranslation: true)
    try store.commitReassignment(plan)
    return plan
  }
}
// Segment-browsing state (R3-07): visibility and movement bind to the
// planned/stored segment counts, never to the shown segment having
// cues, so empty segments (silence, skipped spans, edit-emptied) stay
// browsable with an explanatory note instead of losing navigation.
struct MediaSegmentNavigationState: Equatable {
  var segmentCount: Int
  var storedSegmentCount: Int
  var shownSegmentIndex: Int
  var shownCueCount: Int
  var recoveryRequired: Bool
  var isSectionVisible: Bool { storedSegmentCount > 0 || shownCueCount > 0 }
  var isNavigationVisible: Bool { segmentCount > 1 && storedSegmentCount > 0 }
  var canGoPrevious: Bool { isNavigationVisible && !recoveryRequired && shownSegmentIndex > 0 }
  var canGoNext: Bool { isNavigationVisible && !recoveryRequired && shownSegmentIndex < storedSegmentCount - 1 }
  var showsEmptySegmentNote: Bool { isSectionVisible && shownCueCount == 0 }
}
// History-save confirmation state (R2-06): the "历史已保存" note may only
// appear after the store confirms the write for the exact saveRevision
// that produced the entries. Failures (history off, disk rejection) stay
// retryable, and a stale completion — an edit bumped the revision while
// the save was in flight — never overwrites the newer state.
struct MediaHistorySaveState: Equatable {
  enum Phase: Equatable { case idle, saving, saved, failed }
  private(set) var phase: Phase = .idle
  private(set) var revision = -1
  private(set) var entryCount = 0
  private(set) var totalCues = 0
  private(set) var failureMessage = ""
  var isSaving: Bool { phase == .saving }
  var isSaved: Bool { phase == .saved }
  mutating func begin(revision: Int) {
    if phase == .saving, revision == self.revision { return }
    phase = .saving; self.revision = revision; failureMessage = ""
  }
  mutating func confirm(revision: Int, entryCount: Int, totalCues: Int, currentRevision: Int) {
    guard phase == .saving, revision == self.revision, revision == currentRevision else { return }
    phase = .saved; self.entryCount = entryCount; self.totalCues = totalCues
  }
  mutating func fail(revision: Int, message: String, currentRevision: Int) {
    guard revision == currentRevision else { return }
    if phase == .saved, revision == self.revision { return }
    phase = .failed; self.revision = revision; failureMessage = message
  }
  // An edit invalidates any earlier save outcome: the note must never
  // claim the edited cues are saved.
  mutating func noteEdited() {
    phase = .idle; revision = -1; entryCount = 0; totalCues = 0; failureMessage = ""
  }
  func note(maximumCuesPerEntry: Int) -> String {
    switch phase {
    case .idle: return ""
    case .saving: return "正在保存历史…"
    case .saved:
      return entryCount > 1
        ? "历史已保存全部 \(totalCues) 条字幕，共 \(entryCount) 条记录（单条上限 \(maximumCuesPerEntry) 条字幕）。"
        : "历史已保存。"
    case .failed:
      return failureMessage.isEmpty
        ? "历史保存失败，未写入记录，可重试。"
        : "历史未保存：\(failureMessage)（可重试）"
    }
  }
}
// Resume authorization orchestration (R4 P1-B, closing the R3-02
// remainder): the gate compares the user's REAL current engine
// selection — resolved through the production
// FeatureTranslationEngine resolver against the live provider
// list — with the job's frozen authorization snapshot. Nothing
// rewrites the selection to the manifest's old engine before the
// comparison. The orchestrator is the single production path the
// View and MediaTranslationJob resume through: it resolves both
// the current selection and the frozen original, decides, and
// only its `perform` exit may enter the launch path. Any mismatch
// stops with a presentation naming the original and current
// engine, address (credential scope) and model (never a key or
// credential revision) and offers explicit choices: re-authorize
// to the current configuration (snapshot rebuilt), continue with
// the original configuration, or abandon and restart. A
// consistent cloud configuration still requires the existing
// cloud-consent switch; consent is never manufactured here.
// Apple mode always forces on-device speech, and a deleted
// provider, unreadable configuration or a same-UUID change to
// address/mode/model/credential fails closed.
enum MediaResumeUserChoice: Equatable {
  case none
  case useCurrentConfiguration
  case useOriginalConfiguration
  case abandon
}
struct MediaResumeEngineDescription: Equatable {
  var displayName: String
  var scope: String?
  var model: String?
  var isApple: Bool
}
// In-memory only; the revision is a random non-secret credential version.
struct MediaResumeConfirmation: Equatable {
  var snapshot: MediaJobPlanSnapshot
  var selection: String
  var current: MediaJobAuthorizationConfig?
  var original: MediaJobAuthorizationConfig?
  var canUseCurrent: Bool
  var canUseOriginal: Bool
}
struct MediaResumePresentation: Equatable {
  var confirmation: MediaResumeConfirmation
  var changed: [String]
  var original: MediaResumeEngineDescription
  var current: MediaResumeEngineDescription?
  var canUseCurrent: Bool
  var canUseOriginal: Bool
  var message: String
}
struct MediaResumeProceed: Equatable {
  var engine: FeatureTranslationEngine
  var effectiveSnapshot: MediaJobPlanSnapshot
  var effectiveOnDevice: Bool
  // Selection string the ongoing authorization gate resolves live
  // while the resumed job runs: the user's selection for a
  // current-configuration resume, the frozen provider for an
  // original-configuration resume.
  var liveSelection: String
  var usedOriginal: Bool
}
enum MediaResumeOutcome: Equatable {
  case proceed(MediaResumeProceed)
  case needsChoice(MediaResumePresentation)
  case needsConsent(MediaResumePresentation)
  case unavailable(String)
  case abandoned
}
struct MediaResumeInput {
  var snapshot: MediaJobPlanSnapshot
  // The user's real current picker selection, captured before any
  // resume handling. Never rewritten by the resume path.
  var selection: String
  var providers: [Provider]
  var current: Provider
  var configurationWritable: Bool
  // State of the existing cloud-consent switch for the resolved
  // current engine. Read-only input; never set by the resume path.
  var cloudConsent: Bool
  var choice: MediaResumeUserChoice
  var confirmation: MediaResumeConfirmation? = nil
  // Vault boundary: the non-secret credential revision for a
  // provider (nil = vault unreadable). Production passes
  // KeyStore.credentialRevision.
  var credentialRevision: (Provider) -> String?
  // Whether a cloud provider currently has a usable key and
  // authenticable endpoint. Production checks KeyStore +
  // TranslationAPI; the key itself never enters the orchestrator.
  var cloudKeyUsable: (Provider) -> Bool
}
enum MediaResumeOrchestrator {
  // Production selection resolution, shared by the resume gate
  // and the ongoing authorization gate: explicit provider IDs and
  // follow-current resolve through FeatureTranslationEngine, and
  // cloud engines fail closed while the configuration is
  // unreadable. Apple never depends on cloud configuration.
  static func resolveSelection(_ selection: String, providers: [Provider], current: Provider,
                               configurationWritable: Bool) -> FeatureTranslationEngine? {
    guard let engine = try? FeatureTranslationEngine.resolve(
      selection, providers: providers, current: current) else { return nil }
    if case .cloud = engine, !engine.isOnDevice, !configurationWritable { return nil }
    return engine
  }
  // The current configuration in the snapshot's non-secret terms:
  // normalized scope, mode, model, credential revision and
  // request parameters, read live from the resolved engine.
  static func authorizationConfig(engine: FeatureTranslationEngine?,
                                  credentialRevision: (Provider) -> String?) -> MediaJobAuthorizationConfig? {
    guard let engine else { return nil }
    switch engine {
    case .apple:
      return MediaJobAuthorizationConfig(engineKind: "apple", providerID: nil, providerName: nil,
                                         scope: nil, providerMode: nil, model: nil,
                                         credentialRevision: nil, temperature: nil, maxOutputTokens: nil)
    case .cloud(let provider):
      return MediaJobAuthorizationConfig(engineKind: "cloud", providerID: provider.id, providerName: provider.name,
                                         scope: TranslationAPI.credentialScope(provider),
                                         providerMode: provider.mode.rawValue, model: provider.model,
                                         credentialRevision: credentialRevision(provider),
                                         temperature: provider.temperature, maxOutputTokens: provider.maxOutputTokens)
    }
  }
  static func originalSelection(_ snapshot: MediaJobPlanSnapshot) -> String {
    if snapshot.engineKind == "apple" { return FeatureTranslationEngine.appleID }
    // The free on-device engine is selected by its fixed ID, not by the
    // preset provider UUID frozen in the snapshot.
    if snapshot.providerMode == Provider.Mode.appleFoundationModels.rawValue {
      return FeatureTranslationEngine.appleFoundationModelsID
    }
    return snapshot.providerID?.uuidString ?? FeatureTranslationEngine.appleID
  }
  // The orchestrator exit: `outbound` (the job's launch path in
  // production) runs only on an authorized proceed, so a
  // mismatch, a missing consent or an unavailable configuration
  // can never send anything.
  static func perform(_ input: MediaResumeInput,
                      outbound: (MediaResumeProceed) -> Void) -> MediaResumeOutcome {
    let outcome = evaluate(input)
    if case .proceed(let payload) = outcome { outbound(payload) }
    return outcome
  }
  static func evaluate(_ input: MediaResumeInput) -> MediaResumeOutcome {
    if input.choice == .abandon { return .abandoned }
    let snapshot = input.snapshot
    guard snapshot.engineKind == "apple" || snapshot.engineKind == "cloud" else {
      return .unavailable("原任务翻译配置不可用，可放弃任务后重新开始")
    }
    guard snapshot.engineKind == "apple" || snapshot.hasAuthorizationSnapshot else {
      return .unavailable("原任务未保存完整的授权快照，无法核对原配置；可放弃任务后使用新配置重新开始")
    }
    let currentEngine = resolveSelection(input.selection, providers: input.providers,
                                         current: input.current,
                                         configurationWritable: input.configurationWritable)
    let currentConfig = authorizationConfig(engine: currentEngine,
                                            credentialRevision: input.credentialRevision)
    let decision = MediaJobResumeAuthorization.decide(snapshot: snapshot, current: currentConfig)
    let originalEngine = resolveSelection(originalSelection(snapshot), providers: input.providers,
                                          current: input.current,
                                          configurationWritable: input.configurationWritable)
    let originalConfig = authorizationConfig(engine: originalEngine,
                                             credentialRevision: input.credentialRevision)
    let originalDecision = MediaJobResumeAuthorization.decide(snapshot: snapshot, current: originalConfig)
    let canUseOriginal = originalDecision == .allowed
      && engineUsable(originalEngine, config: originalConfig, input: input)
    let canUseCurrent = engineUsable(currentEngine, config: currentConfig, input: input)
    let confirmation = MediaResumeConfirmation(
      snapshot: snapshot, selection: input.selection, current: currentConfig, original: originalConfig,
      canUseCurrent: canUseCurrent, canUseOriginal: canUseOriginal)
    let confirmed = input.confirmation == confirmation
    switch input.choice {
    case .useCurrentConfiguration where canUseCurrent && confirmed:
      guard let currentEngine, let currentConfig else { break }
      return .proceed(proceed(engine: currentEngine, snapshot: snapshot,
                              effectiveSnapshot: MediaJobResumeAuthorization.reauthorizedSnapshot(snapshot, current: currentConfig),
                              liveSelection: input.selection, usedOriginal: false))
    case .useOriginalConfiguration where canUseOriginal && confirmed:
      guard let originalEngine else { break }
      return .proceed(proceed(engine: originalEngine, snapshot: snapshot,
                              effectiveSnapshot: snapshot,
                              liveSelection: originalSelection(snapshot), usedOriginal: true))
    case .none where decision == .allowed:
      guard let currentEngine else {
        return .unavailable("原翻译服务商已不可用，可放弃任务后重新选择")
      }
      guard canUseCurrent else {
        return .unavailable("原翻译服务商或密钥已变化，可放弃任务后重新授权；不会自动切换服务商")
      }
      if case .cloud = currentEngine, !currentEngine.isOnDevice, !input.cloudConsent {
        return .needsConsent(presentation(snapshot: snapshot, currentEngine: currentEngine,
                                          confirmation: confirmation, changed: [], canUseCurrent: canUseCurrent,
                                          canUseOriginal: canUseOriginal,
                                          message: "配置与原任务一致。继续前请打开「允许发送识别文字至所选服务商」授权开关，确认允许发送剩余识别文字；未授权前不会发送任何文字。"))
      }
      return .proceed(proceed(engine: currentEngine, snapshot: snapshot,
                              effectiveSnapshot: snapshot,
                              liveSelection: input.selection, usedOriginal: false))
    default:
      break
    }
    guard canUseCurrent || canUseOriginal else {
      if case .unavailable(let message) = decision { return .unavailable(message) }
      return .unavailable("原翻译服务商或密钥已变化，可放弃任务后重新授权；不会自动切换服务商")
    }
    let changed: [String]
    let message: String
    if case .mismatch(let axes) = decision {
      changed = axes
      message = "原翻译配置已变化（\(axes.joined(separator: "、"))），已停止继续；不会自动改用新配置。请选择使用当前配置重新授权、按原配置继续，或放弃任务后重新开始。"
    } else if currentEngine == nil {
      changed = []
      message = "当前选择的翻译引擎不可用，已停止继续；不会自动改用其他配置。可按原配置继续，或放弃任务后重新选择。"
    } else {
      changed = []
      message = "原翻译配置已变化，已停止继续；不会自动改用新配置。请选择使用当前配置重新授权、按原配置继续，或放弃任务后重新开始。"
    }
    let staleConfirmation = input.choice != .none && !confirmed
    return .needsChoice(presentation(snapshot: snapshot, currentEngine: currentEngine,
                                     confirmation: confirmation, changed: changed, canUseCurrent: canUseCurrent,
                                     canUseOriginal: canUseOriginal,
                                     message: staleConfirmation
                                       ? "确认期间配置可能已变化，请核对下方最新配置并重新选择；未重新确认前不会发送任何文字。"
                                       : message))
  }
  private static func engineUsable(_ engine: FeatureTranslationEngine?,
                                   config: MediaJobAuthorizationConfig?,
                                   input: MediaResumeInput) -> Bool {
    guard let engine else { return false }
    switch engine {
    case .apple: return true
    case .cloud(let provider):
      return input.cloudKeyUsable(provider) && config?.credentialRevision != nil
    }
  }
  private static func proceed(engine: FeatureTranslationEngine, snapshot: MediaJobPlanSnapshot,
                              effectiveSnapshot: MediaJobPlanSnapshot, liveSelection: String,
                              usedOriginal: Bool) -> MediaResumeProceed {
    MediaResumeProceed(engine: engine, effectiveSnapshot: effectiveSnapshot,
                       effectiveOnDevice: engine.requiresOnDeviceSpeech(preference: snapshot.onDevice),
                       liveSelection: liveSelection, usedOriginal: usedOriginal)
  }
  private static func presentation(snapshot: MediaJobPlanSnapshot,
                                   currentEngine: FeatureTranslationEngine?,
                                   confirmation: MediaResumeConfirmation,
                                   changed: [String], canUseCurrent: Bool,
                                   canUseOriginal: Bool, message: String) -> MediaResumePresentation {
    let original: MediaResumeEngineDescription
    if snapshot.engineKind == "apple" {
      original = MediaResumeEngineDescription(displayName: "Apple 离线翻译", scope: nil, model: nil, isApple: true)
    } else {
      original = MediaResumeEngineDescription(displayName: snapshot.providerName ?? "云端服务商",
                                              scope: snapshot.scope, model: snapshot.model, isApple: false)
    }
    let current: MediaResumeEngineDescription?
    switch currentEngine {
    case .apple:
      current = MediaResumeEngineDescription(displayName: "Apple 离线翻译", scope: nil, model: nil, isApple: true)
    case .cloud(let provider):
      current = MediaResumeEngineDescription(displayName: provider.name,
                                             scope: TranslationAPI.credentialScope(provider),
                                             model: provider.model, isApple: false)
    case nil:
      current = nil
    }
    return MediaResumePresentation(confirmation: confirmation, changed: changed, original: original, current: current,
                                   canUseCurrent: canUseCurrent, canUseOriginal: canUseOriginal,
                                   message: message)
  }
}
// CLUSTER-C-PORTABLE-END

@MainActor private final class MediaTranslationJob: ObservableObject {
  @Published private(set) var cues = [MediaSubtitleCue]()
  @Published private(set) var busy = false
  @Published private(set) var draining = false
  @Published private(set) var status = ""
  @Published private(set) var error = ""
  @Published private(set) var durationMS = 0
  @Published private(set) var cursorMS = 0
  @Published private(set) var skipped = [Int]()
  @Published private(set) var finished = false
  @Published private(set) var hasFailedSpeech = false
  @Published private(set) var canSave = false
  @Published private var file: URL?
  @Published private(set) var importingPhoto = false
  @Published private(set) var cancellingImport = false
  @Published private(set) var hasVideo = false
  // Segmented processing: `cues` is only the in-memory window (the segment
  // being processed, or the last segment after completion); completed
  // segments live in cueStore and totalCueCount spans both.
  @Published private(set) var totalCueCount = 0
  @Published private(set) var segmentIndex = 1
  @Published private(set) var segmentCount = 1
  @Published private(set) var historySave = MediaHistorySaveState()
  // The saved wording is derived from the confirmed save state only
  // (R2-06); building entries never claims success by itself.
  var historyNote: String { historySave.note(maximumCuesPerEntry: HistoryTools.maximumCuesPerEntry) }
  private var pendingHistorySave: (revision: Int, entryCount: Int, totalCues: Int)?
  @Published private(set) var identifyingLanguage = false
  @Published private(set) var autoLanguageID: String?
  @Published private(set) var languageIDNote = ""
  private var cueStore: MediaCueStore?
  // Cross-process resume (R2-08): the manifest + segment files + source
  // copy live under Application Support/Jobs/<historyID>/, so process
  // death mid-job is recoverable on next launch.
  private let manifestStore = MediaJobManifestStore(root: MediaJobManifestStore.defaultRoot())
  private var activeManifest: MediaJobManifest?
  @Published private(set) var resumable: MediaJobManifest?
  @Published private(set) var corruptJobIDs: [UUID] = []
  @Published private(set) var resumeError = ""
  // Configuration axes that changed since the resumable job froze
  // its authorization snapshot (R3-02); non-empty offers the user
  // an explicit re-authorize / restart choice.
  @Published private(set) var resumeMismatch: [String] = []
  // The resume gate's stop-and-choose presentation (R4 P1-B):
  // original vs current engine/address/model and which explicit
  // choices are available. Non-nil while the resume is stopped
  // awaiting the user's choice or cloud consent; nothing is sent
  // in that state.
  @Published private(set) var resumePresentation: MediaResumePresentation?
  private var segments: [Range<Int>] = []
  private var flushedSegments = 0
  private var languageIDGeneration = UUID()
  private var languageIDTask: Task<Void, Never>?
  private var photoTask: Task<Void, Never>?
  private var photoGeneration = UUID()
  private(set) var importedLease: MediaImportLease?
  private var historyID = UUID()
  private var sourceStamp: SourceStamp?
  private struct SourceStamp: Equatable { let size: Int; let modified: Date }
  private var task: Task<Void, Never>?
  private var generation = UUID()
  private var pendingEnd: Int?
  private var pendingSkip: MediaJobSkipIntent?
  private var pendingReview: [MediaRecognitionCandidate]?
  @Published private(set) var reviewFailures = 0
  @Published private(set) var reviewedChanges = 0
  let appleTranslator = AppleFeatureTranslator()
  @Published private var plan: Plan?
  private let chunkMS = 40_000
  private struct Plan {
    let from: Language; let to: Language; let engine: FeatureTranslationEngine; let key: String; let onDevice: Bool; let custom: String; let mode: MediaRecognitionMode; let preferences: TranslationPreferences.Snapshot
    let credentialRevision: String
    let authorizationSnapshot: MediaJobPlanSnapshot
    let authorized: @MainActor @Sendable () -> Bool
  }
  // Whether a cloud provider currently has a usable key and an
  // authenticable endpoint. The orchestrator's cloud gate; the
  // key itself is fetched again only when a plan is frozen.
  private static func cloudKeyUsable(_ provider: Provider) -> Bool {
    guard let key = KeyStore.availableKey(provider), !provider.model.isEmpty,
          TranslationAPI.canAuthenticate(provider, key: key), provider.textModelIssue == nil else {
      return false
    }
    return true
  }
  private static func planSnapshot(from: Language, to: Language, engine: FeatureTranslationEngine,
                                   onDevice: Bool, custom: String, mode: MediaRecognitionMode,
                                   preferences: TranslationPreferences.Snapshot,
                                   credentialRevision: String) -> MediaJobPlanSnapshot {
    switch engine {
    case .apple:
      return MediaJobPlanSnapshot(fromID: from.id, toID: to.id, engineKind: "apple",
        providerID: nil, providerName: nil, model: nil, onDevice: onDevice,
        custom: custom, mode: mode.rawValue,
        scene: preferences.scene.rawValue, glossary: preferences.glossary)
    case .cloud(let provider):
      return MediaJobPlanSnapshot(fromID: from.id, toID: to.id, engineKind: "cloud",
        providerID: provider.id, providerName: provider.name, model: provider.model,
        onDevice: onDevice, custom: custom, mode: mode.rawValue,
        scene: preferences.scene.rawValue, glossary: preferences.glossary,
        scope: TranslationAPI.credentialScope(provider), providerMode: provider.mode.rawValue,
        credentialRevision: credentialRevision, temperature: provider.temperature,
        maxOutputTokens: provider.maxOutputTokens)
    }
  }
  // Ongoing authorization: the live configuration must still match
  // the frozen snapshot item by item (R3-02) and the frozen key.
  private static func authorization(snapshot: MediaJobPlanSnapshot, engine: FeatureTranslationEngine,
                                    key: String,
                                    currentEngine: @escaping @MainActor () -> FeatureTranslationEngine?) -> @MainActor @Sendable () -> Bool {
    {
      let current = currentEngine()
      let currentKey: String?
      if case .cloud(let provider)? = current { currentKey = KeyStore.availableKey(provider) }
      else { currentKey = nil }
      return MediaJobResumeAuthorization.decide(snapshot: snapshot, current: MediaResumeOrchestrator.authorizationConfig(engine: current, credentialRevision: { KeyStore.credentialRevision($0) })) == .allowed
        && MediaTranslationAuthorization.matches(engine: engine, key: key, current: current, currentKey: currentKey)
    }
  }
  var selectedName: String { file?.lastPathComponent ?? "未选择文件" }
  var hasFile: Bool { file != nil }
  var hasStarted: Bool { plan != nil }
  var providerName: String { plan.map { $0.engine.displayName } ?? "" }
  var usesApple: Bool { if let plan, case .apple = plan.engine { return true }; return false }
  var usesOnDeviceEngine: Bool { plan?.engine.isOnDevice ?? false }
  // Importing and inspecting a private file never activates AVAudioSession.
  // Use one bounded process-wide import domain, not the live audio gate. A
  // hung provider retains its own lease, but cannot hold the microphone hostage.
  private static let importWait = NativeProviderWait(
    busyMessage: "音视频提供商仍在处理旧导入，请稍后重试",
    timeoutMessage: "音视频导入超过10分钟；可重试，系统可能仍在清理旧任务")
  private static let importTimeout: Duration = .seconds(600)
  private struct ValidatedImport: Sendable {
    let lease: MediaImportLease
    // Effective file to process: the lease copy itself, or its transcoded
    // M4A sibling inside the lease directory (cleaned up with the lease).
    let url: URL
    let video: Bool
  }
  func choose(_ url: URL, expectsVideo: Bool) {
    guard !busy, !draining, !hasStarted, !importingPhoto else { return }
    let scoped = url.startAccessingSecurityScopedResource()
    beginImport(expectsVideo: expectsVideo, hint: MediaImportPolicy.hint(for: url.pathExtension)) {
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      return try await Self.copyCoordinated(url)
    }
  }
  // Synchronous provider I/O belongs on a GCD worker, not a cooperative Swift
  // executor. The outer provider ticket stays occupied until this continuation
  // actually returns; cancel merely signals the copy and invalidates its reply.
  private static func copyCoordinated(_ url: URL) async throws -> MediaImportLease {
    let cancellation = MediaCopyCancellation()
    return try await withTaskCancellationHandler(operation: {
      try Task.checkCancellation()
      return try await withCheckedThrowingContinuation { (reply: CheckedContinuation<MediaImportLease, Error>) in
        DispatchQueue.global(qos: .userInitiated).async {
          let result = Result<MediaImportLease, Error> {
            try cancellation.check()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try cancellation.check()
            var coordinationError: NSError?
            var copied: Result<MediaImportLease, Error>?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
              copied = Result { try MediaImportLease.copy(from: readable, checkpoint: cancellation.check) }
            }
            try cancellation.check()
            if let coordinationError { throw coordinationError }
            guard let copied else { throw AppError(message: "文件提供商没有返回可读取的文件") }
            return try copied.get()
          }
          reply.resume(with: result)
        }
      }
    }, onCancel: { cancellation.cancel() })
  }
  // Transcode a leased Ogg Opus copy to an M4A sibling in the lease
  // directory. Lease deinit removes the whole directory, so the M4A is
  // cleaned up with the lease; the Opus copy is dropped once converted.
  private static func transcodeOpus(lease: MediaImportLease,
                                    progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
    let directory = lease.url.deletingLastPathComponent()
    let base = lease.url.deletingPathExtension().lastPathComponent
    var output = directory.appendingPathComponent(base + ".m4a", isDirectory: false)
    if output == lease.url {
      output = directory.appendingPathComponent(base + "-converted.m4a", isDirectory: false)
    }
    try await OpusTranscoder.transcodeToM4A(input: lease.url, output: output, progress: progress)
    try? FileManager.default.removeItem(at: lease.url)
    return output
  }
  private static func validateImport(_ url: URL) async throws -> Bool {
    let asset = AVURLAsset(url: url)
    let seconds = try await asset.load(.duration).seconds
    let audio = try await asset.loadTracks(withMediaType: .audio)
    let video = try await asset.loadTracks(withMediaType: .video)
    // No 2-hour total cap: any finite positive duration up to the 7-day
    // sanity bound imports; batch processing segments it later.
    guard seconds.isFinite, seconds > 0, seconds <= Double(MediaSubtitle.maximumDurationMS) / 1000, !audio.isEmpty,
      let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A), exporter.supportedFileTypes.contains(.m4a) else {
      throw AppError(message: "文件没有可转换的音轨，或时长超出可处理范围（最长7天）")
    }
    return !video.isEmpty
  }
  func importPhoto(_ item: PhotosPickerItem) {
    beginImport(expectsVideo: true, hint: "请确认相册视频已下载到本机") {
      guard let movie = try await item.loadTransferable(type: ImportedPhotoMovie.self) else {
        throw AppError(message: "相册未返回可读取的视频文件")
      }
      return movie.lease
    }
  }
  private func beginImport(expectsVideo: Bool, hint: String,
                           load: @escaping @MainActor @Sendable () async throws -> MediaImportLease) {
    guard !busy, !draining, !hasStarted, !importingPhoto else { return }
    let id = UUID(); photoGeneration = id; importingPhoto = true; cancellingImport = false; error = ""
    // Transcode status updates hop back to the main actor and only apply
    // while this import generation is still current.
    let noteTranscoding: @MainActor @Sendable () -> Void = { [weak self] in
      guard let self, self.photoGeneration == id else { return }
      self.status = "正在转换 Opus 音频…"
    }
    let percentBox = TranscodePercentBox()
    let onTranscodeProgress: @Sendable (Double) -> Void = { [weak self] fraction in
      guard let percent = percentBox.update(fraction) else { return }
      Task { @MainActor [weak self] in
        guard let self, self.photoGeneration == id else { return }
        self.status = "正在转换 Opus 音频… \(percent)%"
      }
    }
    photoTask = Task { [weak self] in
      // No new UI import can start until this outer reply has finished. The
      // retained native worker below has no reference to this view or job.
      defer { self?.importingPhoto = false; self?.cancellingImport = false; self?.photoTask = nil }
      do {
        let result = try await Self.importWait.run(timeout: Self.importTimeout) {
          let lease = try await load()
          try Task.checkCancellation()
          var effectiveURL = lease.url
          if OpusTranscoder.isOggOpus(lease.url) {
            noteTranscoding()
            effectiveURL = try await Self.transcodeOpus(lease: lease, progress: onTranscodeProgress)
            try Task.checkCancellation()
          }
          let video = try await Self.validateImport(effectiveURL)
          try Task.checkCancellation()
          guard video == expectsVideo else { throw AppError(message: expectsVideo ? "请选择含视频轨的视频文件" : "请选择纯音频文件，视频请使用视频翻译") }
          return ValidatedImport(lease: lease, url: effectiveURL, video: video)
        }
        try Task.checkCancellation()
        guard let self, self.photoGeneration == id else { return }
        // A failed cleanup of the previous job aborts the import: the
        // old job stays selected and its files stay authoritative.
        guard self.clearSelection() else { return }
        self.importedLease = result.lease; self.file = result.url; self.hasVideo = result.video
      } catch {
        if let self, self.photoGeneration == id, !Task.isCancelled {
          self.error = "导入失败：\(error.localizedDescription)\n\(hint)"
        }
      }
    }
  }
  func cancelPhotoImport() {
    guard let photoTask, !cancellingImport else { return }
    photoGeneration = UUID(); cancellingImport = true; photoTask.cancel()
  }
  func reset() {
    guard !busy, !draining, !importingPhoto else { return }
    cancel(); clearSelection()
  }
  // Abandoning the job removes its manifest, segments and source
  // copy. A failed delete keeps the whole selection (R3-05/R3-06):
  // the job must not look cleared while its files survive to be
  // resurrected as a resumable task on next launch.
  @discardableResult private func clearSelection() -> Bool {
    do { try manifestStore.deleteJob(historyID) } catch {
      self.error = "旧任务文件删除失败，请检查存储空间后重试；任务已保留"
      return false
    }
    languageIDGeneration = UUID(); languageIDTask?.cancel(); languageIDTask = nil
    identifyingLanguage = false; autoLanguageID = nil; languageIDNote = ""
    activeManifest = nil
    cueStore = nil; segments = []; flushedSegments = 0; totalCueCount = 0; segmentIndex = 1; segmentCount = 1; historySave = MediaHistorySaveState(); pendingHistorySave = nil
    displaySegmentIndex = nil; displayCues = []; saveRevision = 0; cueStoreRecoveryRequired = false; cueStoreRecoveryMessage = ""
    file = nil; importedLease = nil; hasVideo = false; plan = nil; historyID = UUID(); sourceStamp = nil; cues = []; pendingEnd = nil; pendingSkip = nil; pendingReview = nil; reviewFailures = 0; reviewedChanges = 0; durationMS = 0; cursorMS = 0; skipped = []; finished = false; error = ""; status = ""; hasFailedSpeech = false; canSave = false
    return true
  }
  // Run once per import; the view decides whether to apply the result, so a
  // manual language choice made meanwhile is never overwritten.
  func identifyLanguage(preferred: [String], onDevice: Bool) {
    guard let file, !busy, !hasStarted, !identifyingLanguage, autoLanguageID == nil else { return }
    let id = languageIDGeneration
    identifyingLanguage = true; languageIDNote = ""
    languageIDTask = Task { [weak self] in
      let outcome: MediaLanguageIdentifier.Outcome
      do {
        let asset = AVURLAsset(url: file)
        let seconds = try await asset.load(.duration).seconds
        guard seconds.isFinite, seconds > 0 else { throw AppError(message: "无法读取文件时长") }
        outcome = await MediaLanguageIdentifier.identify(asset: asset, durationMS: Int((seconds * 1000).rounded(.up)), preferred: preferred, onDevice: onDevice)
      } catch {
        outcome = MediaLanguageIdentifier.Outcome(localeID: nil, note: "未能自动识别源语言，请手动选择")
      }
      guard let self, self.languageIDGeneration == id, !Task.isCancelled else { return }
      self.identifyingLanguage = false; self.languageIDTask = nil
      self.autoLanguageID = outcome.localeID; self.languageIDNote = outcome.note
    }
  }
  // Segment-streamed access to the persisted timeline. Callers validate,
  // export, play and save history one segment at a time instead of
  // materializing every cue in memory.
  func cueSource() throws -> MediaCueSource {
    if let cueStore {
      do { try cueStore.attemptRecovery() }
      catch { refreshCueStoreRecoveryState(); throw error }
      refreshCueStoreRecoveryState()
      guard flushedSegments == segments.count, cueStore.segmentCount == segments.count else {
        throw AppError(message: "字幕尚未全部保存到磁盘，请继续处理后重试")
      }
      return MediaCueSource(segmentCount: cueStore.segmentCount, segments: segments, totalCount: cueStore.count) {
        try cueStore.loadSegment($0)
      }
    }
    let snapshot = cues
    return MediaCueSource(segmentCount: 1, segments: [0..<max(durationMS, 1)], totalCount: snapshot.count) { _ in snapshot }
  }
  // Segment browsing: the display window is separate from the processing
  // window, so browsing a stored segment never disturbs a paused job.
  @Published private(set) var displaySegmentIndex: Int?
  @Published private(set) var displayCues = [MediaSubtitleCue]()
  @Published private(set) var saveRevision = 0
  // R3-03: while the cue store is recovery-required (an unresolved
  // journal transaction), export/playback/history/edit entries are
  // disabled and the recovery failure is presented with a retry entry;
  // the store itself also refuses those operations.
  @Published private(set) var cueStoreRecoveryRequired = false
  @Published private(set) var cueStoreRecoveryMessage = ""
  func refreshCueStoreRecoveryState() {
    if let cueStore {
      cueStoreRecoveryRequired = cueStore.isRecoveryRequired
      cueStoreRecoveryMessage = cueStore.recoveryFailureDescription
    }
    if cueStoreRecoveryRequired { canSave = false }
    else if finished { canSave = totalCueCount > 0 }
  }
  func retryCueStoreRecovery() {
    guard !busy, !draining else { return }
    do {
      if let cueStore { try cueStore.attemptRecovery() }
      else { _ = try makeCueStore() }
      refreshCueStoreRecoveryState()
      if let cueStore, cueStore.segmentCount > 0 {
        cues = try cueStore.loadSegment(cueStore.segmentCount - 1)
        totalCueCount = cueStore.count
        if let displaySegmentIndex { displayCues = try cueStore.loadSegment(displaySegmentIndex) }
      }
      refreshCueStoreRecoveryState()
      error = ""
      status = "字幕存储已恢复"
    } catch {
      refreshCueStoreRecoveryState()
      self.error = error.localizedDescription
    }
  }
  var shownCues: [MediaSubtitleCue] { displaySegmentIndex == nil ? cues : displayCues }
  var storedSegmentCount: Int { cueStore?.segmentCount ?? 0 }
  var segmentNavigation: MediaSegmentNavigationState {
    MediaSegmentNavigationState(segmentCount: segmentCount, storedSegmentCount: storedSegmentCount,
                                shownSegmentIndex: shownSegmentIndex, shownCueCount: shownCues.count,
                                recoveryRequired: cueStoreRecoveryRequired)
  }
  var shownSegmentIndex: Int {
    if let displaySegmentIndex { return displaySegmentIndex }
    return finished ? max(0, storedSegmentCount - 1) : min(flushedSegments, max(0, segments.count - 1))
  }
  func showSegment(_ index: Int) {
    guard !busy, !draining, let cueStore, (0..<cueStore.segmentCount).contains(index) else { return }
    do { displayCues = try cueStore.loadSegment(index); displaySegmentIndex = index; error = ""; refreshCueStoreRecoveryState() }
    catch { refreshCueStoreRecoveryState(); self.error = error.localizedDescription }
  }
  func showLiveWindow() { displaySegmentIndex = nil; displayCues = [] }
  private func makeCueStore() throws -> MediaCueStore {
    if let cueStore { return cueStore }
    // Segment files live in the persistent job directory (R2-08), never
    // in a purgeable temp lease directory.
    do {
      let store = try MediaCueStore(directory: manifestStore.segmentsDirectory(historyID), segmentRanges: segments)
      cueStore = store
      refreshCueStoreRecoveryState()
      return store
    } catch {
      if error is MediaCueStoreError {
        cueStoreRecoveryRequired = true
        cueStoreRecoveryMessage = error.localizedDescription
        canSave = false
      }
      throw error
    }
  }
  // Persist the source copy + manifest before the plan freezes, so a
  // job that started is always resumable. Returns the persistent file.
  private func persistJobIfNeeded(file: URL, plan: Plan, stamp: SourceStamp, total: Int) throws -> URL {
    if activeManifest != nil { return file }
    let sourceDir = manifestStore.sourceDirectory(historyID)
    let destination = sourceDir.appendingPathComponent(file.lastPathComponent, isDirectory: false)
    let fm = FileManager.default
    try fm.createDirectory(at: sourceDir, withIntermediateDirectories: true)
    if file.path != destination.path {
      if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
      do { try fm.linkItem(at: file, to: destination) }
      catch {
        try MediaCopyPolicy.checkSpace(remaining: Int64(stamp.size),
                                       available: try MediaCopyPolicy.availableBytes(at: sourceDir))
        try fm.copyItem(at: file, to: destination)
      }
    }
    let values = try destination.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
    guard values.isRegularFile == true, let size = values.fileSize, let modified = values.contentModificationDate else {
      throw AppError(message: "无法保存任务文件到设备存储，请检查空间后重试")
    }
    let destStamp = SourceStamp(size: size, modified: modified)
    // The authorization snapshot frozen when the plan was authorized
    // (R3-02) is what resume later compares against.
    let snapshot = plan.authorizationSnapshot
    let manifest = MediaJobManifest(
      version: 1, jobID: historyID, state: "running",
      createdAt: Date(), updatedAt: Date(),
      source: MediaJobSourceRecord(kind: "appCopy", fileName: file.lastPathComponent,
        relativePath: "source/\(file.lastPathComponent)", bookmarkFileName: nil,
        fileSize: destStamp.size, modified: destStamp.modified, durationMS: total),
      plan: snapshot, durationMS: total,
      segments: segments.indices.map {
        MediaJobSegmentRecord(index: $0, status: "pending", attempts: 0, cueCount: 0, checksum: "")
      },
      cursorMS: cursorMS, pendingEnd: pendingEnd, flushedSegments: flushedSegments,
      windowCues: cues,
      pendingReview: (pendingReview ?? []).map { MediaJobReviewCandidate(cue: $0.cue, confidence: $0.confidence) },
      skipped: skipped, reviewedChanges: reviewedChanges, reviewFailures: reviewFailures,
      historyID: historyID, hasVideo: hasVideo)
    try manifestStore.save(manifest)
    activeManifest = manifest
    self.file = destination
    sourceStamp = destStamp
    return destination
  }
  // Snapshot the resumable state. Segment files are committed first
  // (commitChunk), so a lost snapshot is reconciled from disk on resume.
  // Segment records are rebuilt from the files on disk and forced
  // consistent with `flushedSegments`, so a snapshot can never
  // persist a state the manifest validator would reject (R3-05).
  private func saveManifestSnapshot(stateOverride: String? = nil) throws {
    guard var manifest = activeManifest else { return }
    // A finished job's manifest is only a cleanup marker: segments
    // on disk are authoritative, so the in-memory last-segment
    // window must not be persisted as resumable state.
    manifest.state = finished ? "completed" : (stateOverride ?? (busy ? "running" : "interrupted"))
    manifest.cursorMS = cursorMS
    manifest.pendingEnd = finished ? nil : pendingEnd
    manifest.flushedSegments = flushedSegments
    manifest.windowCues = finished ? [] : cues
    manifest.pendingReview = finished ? [] : (pendingReview ?? []).map { MediaJobReviewCandidate(cue: $0.cue, confidence: $0.confidence) }
    manifest.skipped = skipped
    manifest.pendingSkip = finished ? nil : pendingSkip
    manifest.reviewedChanges = reviewedChanges
    manifest.reviewFailures = reviewFailures
    manifest.durationMS = durationMS
    var records = MediaJobRestore.segmentRecords(manifest: manifest, store: manifestStore)
    for index in records.indices where index >= flushedSegments {
      records[index] = MediaJobSegmentRecord(index: index, status: "pending",
                                             attempts: records[index].attempts, cueCount: 0, checksum: "")
    }
    manifest.segments = records
    try manifestStore.save(manifest)
    activeManifest = manifest
  }
  private func saveManifestBestEffort(stateOverride: String? = nil) {
    try? saveManifestSnapshot(stateOverride: stateOverride)
  }
  func checkForResumable(expectsVideo: Bool) {
    guard !hasFile, !busy, resumable == nil else { return }
    let scan = manifestStore.scanOnLaunch()
    corruptJobIDs = scan.corruptJobIDs
    resumable = scan.resumable.first { $0.hasVideo == expectsVideo }
    if !scan.deletionFailures.isEmpty {
      resumeError = "部分旧任务文件未能删除，将在下次打开应用时重试清理"
    }
  }
  // Abandoning reports failure and keeps the task listed for retry;
  // it must never look abandoned while its files survive (R3-06).
  func abandonResumable() {
    guard let resumable else { return }
    do {
      try manifestStore.deleteJob(resumable.jobID)
      self.resumable = nil
      resumeError = ""
      resumeMismatch = []
      resumePresentation = nil
    } catch {
      resumeError = "放弃任务失败：任务文件未能删除，请检查存储空间后重试"
    }
  }
  func abandonCorruptJobs() {
    var remaining: [UUID] = []
    for jobID in corruptJobIDs {
      do { try manifestStore.deleteJob(jobID) } catch { remaining.append(jobID) }
    }
    corruptJobIDs = remaining
    resumeError = remaining.isEmpty ? "" : "部分损坏任务未能删除，请检查存储空间后重试"
  }
  // Restore a persisted job and continue it. The resume gate
  // (R4 P1-B) compares the user's real current selection,
  // resolved live against the provider list, with the frozen
  // authorization snapshot: any change to engine, scope, mode,
  // model, credential revision or request parameters stops the
  // resume with an explicit choice (re-authorize to the current
  // configuration, continue with the original, or abandon), and
  // a consistent cloud configuration still requires the existing
  // consent switch. Consent is never granted automatically, and
  // nothing is restored or launched before the gate proceeds.
  func resumeFromManifest(selection: String, providers: [Provider], current: Provider,
                          configurationWritable: Bool, cloudConsent: Bool,
                          choice: MediaResumeUserChoice, confirmation: MediaResumeConfirmation?,
                          liveEngine: @escaping @MainActor (String) -> FeatureTranslationEngine?) {
    guard let manifest = resumable, !busy, !draining else { return }
    let input = MediaResumeInput(
      snapshot: manifest.plan, selection: selection, providers: providers, current: current,
      configurationWritable: configurationWritable, cloudConsent: cloudConsent, choice: choice,
      confirmation: confirmation == resumePresentation?.confirmation ? confirmation : nil,
      credentialRevision: { KeyStore.credentialRevision($0) },
      cloudKeyUsable: { Self.cloudKeyUsable($0) })
    // The orchestrator exit is the launch gate: the outbound
    // closure runs only on an authorized proceed, so a mismatch,
    // a missing consent or an unavailable configuration can never
    // reach restore or launch.
    var authorized: MediaResumeProceed?
    let outcome = MediaResumeOrchestrator.perform(input) { authorized = $0 }
    switch outcome {
    case .proceed:
      guard let authorized else { return }
      executeResume(manifest: manifest, authorized: authorized, liveEngine: liveEngine)
    case .needsChoice(let presentation):
      resumePresentation = presentation
      resumeMismatch = presentation.changed
      resumeError = presentation.message
    case .needsConsent(let presentation):
      resumePresentation = presentation
      resumeMismatch = []
      resumeError = presentation.message
    case .unavailable(let message):
      resumePresentation = nil
      resumeMismatch = []
      resumeError = message
    case .abandoned:
      break
    }
  }
  // Execute an authorized resume: resolve the source, freeze the
  // plan from the orchestrator's proceed payload (engine,
  // effective snapshot, forced on-device speech for Apple), and
  // launch. The ongoing authorization gate resolves the payload's
  // live selection, so an original-configuration resume keeps
  // tracking the frozen provider rather than the picker.
  private func executeResume(manifest: MediaJobManifest, authorized: MediaResumeProceed,
                             liveEngine: @escaping @MainActor (String) -> FeatureTranslationEngine?) {
    do {
      let resolved = try MediaJobFileSourceResolver().resolve(manifest, store: manifestStore)
      if let refreshed = resolved.refreshedBookmark, let name = manifest.source.bookmarkFileName {
        try? refreshed.write(to: manifestStore.jobDirectory(manifest.jobID)
          .appendingPathComponent(name, isDirectory: false), options: [.atomic])
      }
      guard let from = Language.all.first(where: { $0.id == manifest.plan.fromID }),
            let to = Language.all.first(where: { $0.id == manifest.plan.toID }), from.id != to.id else {
        throw AppError(message: "原任务语言配置不可用，可放弃任务后重新开始")
      }
      let engine = authorized.engine
      let effectiveSnapshot = authorized.effectiveSnapshot
      var key = ""
      var revision = ""
      if case .cloud(let provider) = engine {
        guard let available = KeyStore.availableKey(provider), !provider.model.isEmpty,
              TranslationAPI.canAuthenticate(provider, key: available), provider.textModelIssue == nil,
              let currentRevision = KeyStore.credentialRevision(provider) else {
          throw AppError(message: "原翻译服务商或密钥已变化，可放弃任务后重新授权；不会自动切换服务商")
        }
        key = available
        revision = currentRevision
      }
      let frozenKey = key
      let liveSelection = authorized.liveSelection
      let ongoingAuthorization = Self.authorization(snapshot: effectiveSnapshot, engine: engine, key: frozenKey,
                                                    currentEngine: { liveEngine(liveSelection) })
      let restoredPlan = Plan(from: from, to: to, engine: engine, key: frozenKey,
        onDevice: authorized.effectiveOnDevice,
        custom: manifest.plan.custom,
        mode: MediaRecognitionMode(rawValue: manifest.plan.mode) ?? .balanced,
        preferences: TranslationPreferences.Snapshot(scene: manifest.plan.scene, glossary: manifest.plan.glossary),
        credentialRevision: revision, authorizationSnapshot: effectiveSnapshot,
        authorized: ongoingAuthorization)
      let ranges = MediaSubtitle.segmentRanges(durationMS: manifest.durationMS)
      let restored = try MediaJobRestore.restore(manifest: manifest, store: manifestStore, segmentRanges: ranges)
      historyID = manifest.historyID
      segments = ranges
      cueStore = restored.cueStore
      flushedSegments = restored.flushedSegments
      cursorMS = restored.cursorMS
      pendingEnd = restored.pendingEnd
      cues = restored.windowCues
      let review = restored.manifest.pendingReview.map {
        MediaRecognitionCandidate(cue: $0.cue, confidence: $0.confidence)
      }
      pendingReview = review.isEmpty ? nil : review
      skipped = restored.manifest.skipped
      pendingSkip = restored.manifest.pendingSkip
      reviewedChanges = restored.manifest.reviewedChanges
      reviewFailures = restored.manifest.reviewFailures
      durationMS = manifest.durationMS
      segmentCount = max(1, ranges.count)
      segmentIndex = min(flushedSegments + 1, segmentCount)
      totalCueCount = restored.cueStore.count + cues.count
      sourceStamp = SourceStamp(size: manifest.source.fileSize, modified: manifest.source.modified)
      file = resolved.url
      hasVideo = manifest.hasVideo
      plan = restoredPlan
      // A re-authorized resume persists the rebuilt snapshot, so
      // later checkpoints compare against the consented configuration.
      var restoredManifest = restored.manifest
      restoredManifest.plan = effectiveSnapshot
      activeManifest = restoredManifest
      resumable = nil
      resumeError = ""
      resumeMismatch = []
      resumePresentation = nil
      error = ""
      status = "已恢复未完成任务，正在继续处理"
      saveManifestBestEffort(stateOverride: "running")
      launch(restoredPlan)
    } catch {
      resumeError = error.localizedDescription
      if error is MediaCueStoreError {
        cueStoreRecoveryRequired = true
        cueStoreRecoveryMessage = error.localizedDescription
      }
    }
  }
  private func segmentLabel(forMS ms: Int) -> String {
    guard segments.count > 1 else { return "" }
    let index = segments.firstIndex { $0.contains(ms) } ?? min(flushedSegments, segments.count - 1)
    return "第 \(index + 1)/\(segments.count) 段 · "
  }
  // Persist every segment fully covered by `end`, then commit the cursor.
  // On failure the cursor and pendingEnd stay put (the chunk stays
  // retryable) while segments that did persist remain flushed.
  private func commitChunk(to end: Int) throws {
    guard let cueStore else { throw AppError(message: "字幕存储未就绪，已保留当前进度，请重试") }
    var state = MediaSegmentCommitState(cursorMS: cursorMS, pendingEnd: pendingEnd, flushedSegments: flushedSegments)
    var window = cues
    var commitError: Error?
    do {
      try MediaSegmentCommit.commit(state: &state, window: &window, segments: segments, durationMS: durationMS, to: end) { segmentCues in
        try cueStore.append(cues: segmentCues)
      }
    } catch { commitError = error }
    cues = window; flushedSegments = state.flushedSegments
    cursorMS = state.cursorMS; pendingEnd = state.pendingEnd
    segmentIndex = segments.isEmpty ? 1 : min(flushedSegments + 1, segments.count)
    totalCueCount = cueStore.count + cues.count
    // Commit order (R2-08): segment files first, manifest cursor second.
    // A failed snapshot pauses the job; recovery reconciles from disk.
    // The snapshot rebuilds segment records from the files on disk.
    if activeManifest != nil {
      do { try saveManifestSnapshot() } catch { if commitError == nil { commitError = error } }
    }
    refreshCueStoreRecoveryState()
    if let commitError { throw commitError }
  }
  private func requireFullyPersisted() throws {
    try MediaSegmentCommit.requireFullyPersisted(
      state: MediaSegmentCommitState(cursorMS: cursorMS, pendingEnd: pendingEnd, flushedSegments: flushedSegments),
      window: cues, segments: segments)
  }
  func cancel() {
    cancelPhotoImport()
    guard !draining else { return }
    generation = UUID(); appleTranslator.cancel()
    if let task {
      draining = true; status = "正在停止并清理当前任务…"; task.cancel()
      // Do not allow another recognition/export until the cancelled worker exits.
    } else { busy = false }
  }
  func setError(_ value: String) { error = value }
  // History-save confirmation (R2-06): only the store's commit result for
  // the exact revision that built the entries may mark them saved. An
  // edit bumps saveRevision and clears the state, so a stale completion
  // is ignored instead of overwriting the newer outcome.
  func confirmHistorySave(revision: Int) {
    guard let pending = pendingHistorySave, pending.revision == revision else { return }
    historySave.confirm(revision: revision, entryCount: pending.entryCount,
                        totalCues: pending.totalCues, currentRevision: saveRevision)
    if historySave.isSaved { canSave = false; pendingHistorySave = nil }
  }
  func failHistorySave(revision: Int, message: String) {
    historySave.fail(revision: revision, message: message, currentRevision: saveRevision)
    if historySave.phase == .failed { canSave = true; pendingHistorySave = nil }
  }
  func noteHistoryUnavailable() {
    historySave.fail(revision: saveRevision,
                     message: "历史保存已关闭，请在设置启用或直接导出字幕",
                     currentRevision: saveRevision)
    canSave = true
  }
  // Starting real work preempts identification so it never blocks the gate.
  func cancelLanguageIdentification() {
    guard identifyingLanguage else { return }
    languageIDGeneration = UUID(); languageIDTask?.cancel(); languageIDTask = nil
    identifyingLanguage = false
    if autoLanguageID == nil { languageIDNote = "已开始处理，未自动识别源语言" }
  }
  func start(from: Language, to: Language, engine: FeatureTranslationEngine, onDevice: Bool, custom: String, mode: MediaRecognitionMode,
             cloudConsent: Bool, currentEngine: @escaping @MainActor () -> FeatureTranslationEngine?) {
    guard !busy, !draining, !importingPhoto, file != nil, from.id != to.id, !finished, plan == nil else { return }
    cancelLanguageIdentification()
    var key = ""
    var revision = ""
    if case .cloud(let provider) = engine {
      // The free on-device engine sends nothing out: no cloud consent.
      guard cloudConsent || provider.isAppleFoundationModels,
            let available = KeyStore.availableKey(provider), !provider.model.isEmpty,
            TranslationAPI.canAuthenticate(provider, key: available), provider.textModelIssue == nil,
            let minted = KeyStore.ensureCredentialRevision(provider) else {
        error = "请先确认云端授权并配置可用的文字翻译服务商及密钥"; return
      }
      key = available
      revision = minted
    }
    let frozenKey = key
    let preferences = TranslationPreferences.Snapshot()
    let effectiveCustom = String(custom.prefix(2000))
    let effectiveOnDevice = engine.requiresOnDeviceSpeech(preference: onDevice)
    // Freeze the authorization snapshot now (R3-02): the same
    // snapshot gates every later request and the cross-process
    // resume comparison.
    let snapshot = Self.planSnapshot(from: from, to: to, engine: engine, onDevice: effectiveOnDevice,
                                     custom: effectiveCustom, mode: mode, preferences: preferences,
                                     credentialRevision: revision)
    let authorized = Self.authorization(snapshot: snapshot, engine: engine, key: frozenKey,
                                        currentEngine: currentEngine)
    let candidate = Plan(from: from, to: to, engine: engine, key: frozenKey, onDevice: effectiveOnDevice, custom: effectiveCustom, mode: mode, preferences: preferences, credentialRevision: revision, authorizationSnapshot: snapshot, authorized: authorized)
    launch(candidate)
  }
  func resume() {
    guard let plan else { return }
    // Finish an interrupted skip transaction before processing more
    // audio, so the skip marker and the cursor never diverge (R3-06).
    if pendingSkip != nil, !completePendingSkip() { return }
    launch(plan)
  }
  private func launch(_ plan: Plan) {
    guard !busy, !draining, !importingPhoto, !finished, let file else { return }
    guard plan.authorized() else { error = "翻译服务商或密钥已变化。请恢复原配置，或清除进度后重新授权；不会自动切换服务商。"; return }
    guard let owner = MediaWorkerGate.shared.acquire() else { error = "其他音视频任务仍在处理或清理，请稍后重试"; return }
    let id = UUID(); generation = id; busy = true; error = ""; hasFailedSpeech = false
    status = "正在检查语音权限、翻译引擎和源文件"
    task = Task { [weak self, lease = importedLease] in
      defer { MediaWorkerGate.shared.release(owner) }
      guard let self else { return }
      defer { withExtendedLifetime(lease) {} }
      defer {
        if self.generation == id || self.draining {
          if self.draining { self.status = "已暂停，当前页面保留已完成片段" }
          self.draining = false; self.busy = false; self.task = nil
          self.saveManifestBestEffort(stateOverride: "interrupted")
        }
      }
      do { try await self.run(file: file, plan: plan, id: id, owner: owner) }
      catch {
        if self.generation == id && !Task.isCancelled { self.error = error.localizedDescription; self.status = self.plan == nil ? "预检未完成；可以修改配置后重新开始" : "已保留完成的片段，可以继续" }
        self.saveManifestBestEffort(stateOverride: "interrupted")
      }
    }
  }
  private func check(_ id: UUID) throws {
    try Task.checkCancellation(); guard id == generation else { throw CancellationError() }
  }
  // Retain every completed translation in memory; failure resumes only at the first missing cue.
  private func run(file: URL, plan: Plan, id: UUID, owner: UUID) async throws {
    let scoped = file.startAccessingSecurityScopedResource()
    defer { if scoped { file.stopAccessingSecurityScopedResource() } }
    try verifyAuthorization(plan)
    if case .apple = plan.engine { try await appleTranslator.requireInstalled(from: plan.from.id, to: plan.to.id); try check(id) }
    try await MediaFileSpeech.authorize(); try check(id)
    _ = try MediaFileSpeech.checkAvailability(locale: plan.from.id, onDevice: plan.onDevice)
    let values = try file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
    guard values.isRegularFile == true, let size = values.fileSize, size > 0, let modified = values.contentModificationDate else {
      throw AppError(message: "无法验证原文件状态，请先将音视频保存到本机文件")
    }
    let stamp = SourceStamp(size: size, modified: modified)
    if let sourceStamp, sourceStamp != stamp { throw AppError(message: "原文件已改变，请重新选择文件，避免时间轴混合") }
    let asset = AVURLAsset(url: file)
    let seconds = try await asset.load(.duration).seconds
    guard seconds.isFinite, seconds > 0, seconds <= Double(MediaSubtitle.maximumDurationMS) / 1000 else {
      throw AppError(message: "仅支持时长大于零且不超过7天的音视频文件（将按每2小时一段分段处理）")
    }
    let total = Int((seconds * 1000).rounded(.up))
    guard total > 0, !(try await asset.loadTracks(withMediaType: .audio)).isEmpty else { throw AppError(message: "文件没有可读取的音轨") }
    try check(id)
    if durationMS != 0 && durationMS != total { throw AppError(message: "原文件时长已改变，请重新选择文件") }
    try verifyAuthorization(plan)
    try verifySource(file, stamp: stamp)
    sourceStamp = stamp; durationMS = total
    segments = MediaSubtitle.segmentRanges(durationMS: total)
    segmentCount = max(1, segments.count)
    segmentIndex = min(flushedSegments + 1, segmentCount)
    _ = try makeCueStore()
    // Persist source + manifest before freezing the plan (R2-08): a
    // started job is always resumable after process death.
    _ = try persistJobIfNeeded(file: file, plan: plan, stamp: stamp, total: total)
    // Freeze only after permission, language support and file preflight succeed.
    if self.plan == nil { self.plan = plan }
    totalCueCount = (cueStore?.count ?? 0) + cues.count
    while cursorMS < durationMS {
      try check(id); try verifyAuthorization(plan)
      try verifySource(file, stamp: stamp)
      if pendingEnd == nil {
        let start = cursorMS, end = min(durationMS, start + chunkMS)
        status = segmentLabel(forMS: start) + "正在识别 \(MediaSubtitle.clock(start)) – \(MediaSubtitle.clock(end))"
        do {
          let incoming = try await recognizeExcerpt(asset: asset, start: start, end: end, plan: plan, id: id, owner: owner)
          try check(id); try verifySource(file, stamp: stamp)
          guard !incoming.isEmpty else { throw MediaSpeechFailure(underlying: AppError(message: "未识别到文字；请确认是否为静音片段")) }
          let combined = cues + incoming.map(\.cue)
          try MediaSubtitle.validate(combined, durationMS: total)
          cues = combined; pendingEnd = end
          totalCueCount = (cueStore?.count ?? 0) + cues.count
          pendingReview = plan.mode.needsReview(incoming) ? incoming : nil
          saveManifestBestEffort()
        } catch {
          try check(id); try verifyAuthorization(plan); hasFailedSpeech = error is MediaSpeechFailure; throw error
        }
      }
      // Publish first-pass translations before optional second recognition.
      while let index = cues.firstIndex(where: { $0.translated.isEmpty }) {
        try check(id)
        let cue = cues[index]
        status = "正在翻译字幕 \(index + 1)/\(cues.count)"
        let previous = index > 0 ? cues[index - 1] : nil
        try verifySource(file, stamp: stamp)
        let text = try await translate(cue.original, plan: plan, previous: previous)
        try check(id); try verifySource(file, stamp: stamp)
        var next = cues; next[index].translated = MediaSubtitle.clean(text)
        guard !next[index].translated.isEmpty else { throw MediaSubtitleError.emptyText }
        try MediaSubtitle.validate(next, durationMS: total)
        cues = next
      }
      if let first = pendingReview, let end = pendingEnd {
        status = "正在二次识别；保留第一遍字幕"
        do {
          let second = try await recognizeExcerpt(asset: asset, start: cursorMS, end: end, plan: plan, id: id, owner: owner)
          try check(id)
          let proposals = MediaRecognitionReview.proposals(first: first, second: second)
          var next = cues
          var changes = 0
          // A correction is published atomically with its matching translation.
          // On any failure, the complete first-pass result stays intact.
          for index in next.indices {
            guard let replacement = proposals[next[index].id] else { continue }
            try check(id)
            let previous = index > 0 ? next[index - 1] : nil
            let text = try await translate(replacement, plan: plan, previous: previous)
            try check(id)
            next[index].original = replacement; next[index].translated = MediaSubtitle.clean(text)
            guard !next[index].translated.isEmpty else { throw MediaSubtitleError.emptyText }
            changes += 1
          }
          try MediaSubtitle.validate(next, durationMS: total, requireTranslation: true)
          try check(id); try verifySource(file, stamp: stamp)
          cues = next; reviewedChanges += changes
        } catch {
          try check(id) // Pause/cancel retains pendingReview for explicit resume.
          try verifyAuthorization(plan)
          // A retiring Speech child must not be followed by another excerpt.
          // Keep the first pass and pending review for explicit resume.
          guard MediaWorkerGate.shared.canAcquireChild(of: owner) else { throw error }
          reviewFailures += 1
        }
        pendingReview = nil
      }
      try verifySource(file, stamp: stamp)
      guard let end = pendingEnd else { throw MediaSubtitleError.invalidTimeline }
      // Persist first, commit the cursor second: a failed append leaves
      // pendingEnd set so resume retries the flush instead of skipping it.
      try commitChunk(to: end)
    }
    try check(id); try verifyAuthorization(plan)
    // Force any remaining window segment to disk and prove nothing is left
    // unpersisted before completion may be reported.
    try commitChunk(to: durationMS)
    try requireFullyPersisted()
    // The full timeline is authoritative on disk; validate it segment by
    // segment so later segments are never lost behind the in-memory
    // window and the whole timeline is never materialized at once.
    let totalCues = try cueSource().validate(durationMS: total, requireTranslation: true)
    if let cueStore, cueStore.segmentCount > 0 {
      cues = try cueStore.loadSegment(cueStore.segmentCount - 1)
    }
    totalCueCount = totalCues
    historySave.noteEdited(); pendingHistorySave = nil
    finished = true; canSave = totalCues > 0; status = skipped.isEmpty ? "已处理完成" : "处理结束（含手动跳过的片段）"
    // Completion removes the manifest (segments + source stay for
    // playback/export until the job is cleared). If the delete
    // fails, a completed-state manifest stays behind so launch GC
    // retries the cleanup instead of resurrecting the job (R3-06).
    do { try manifestStore.deleteManifest(historyID); activeManifest = nil }
    catch {
      saveManifestBestEffort(stateOverride: "completed")
      self.error = "任务已完成，但任务记录清理失败；下次打开应用时将自动重试清理"
    }
  }
  private func verifyAuthorization(_ plan: Plan) throws {
    guard plan.authorized() else { throw AppError(message: "翻译授权或密钥已变化，已停止后续请求。已发送部分可能计费。", recovery: .pause) }
  }
  private func translate(_ text: String, plan: Plan, previous: MediaSubtitleCue?) async throws -> String {
    try verifyAuthorization(plan)
    let result: String
    switch plan.engine {
    case .apple:
      result = try await appleTranslator.translate(text, from: plan.from.id, to: plan.to.id)
    case .cloud(let provider):
      result = try await TranslationAPI(provider: provider, key: plan.key).translate(text, from: plan.from.english, to: plan.to.english, custom: plan.custom,
        contextSource: previous?.original ?? "", contextTranslation: previous?.translated ?? "", preferenceSnapshot: plan.preferences, authorizePart: plan.authorized)
    }
    try Task.checkCancellation(); try verifyAuthorization(plan)
    return result
  }
  private func verifySource(_ file: URL, stamp: SourceStamp) throws {
    let now = try file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
    guard now.isRegularFile == true, now.fileSize == stamp.size, now.contentModificationDate == stamp.modified else {
      throw AppError(message: "处理期间原文件已改变，请重新选择文件")
    }
  }
  private func recognizeExcerpt(asset: AVURLAsset, start: Int, end: Int, plan: Plan, id: UUID, owner: UUID) async throws -> [MediaRecognitionCandidate] {
    let scratch = try MediaRecognitionScratch.make()
    defer { withExtendedLifetime(scratch) {} }
    let excerpt = scratch.url
    guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A), exporter.supportedFileTypes.contains(.m4a) else {
      throw AppError(message: "当前音视频格式无法转换，请先转为 M4A、MP3 或 MP4")
    }
    let startTime = CMTime(value: Int64(start), timescale: 1000)
    let endTime = CMTimeMinimum(CMTime(value: Int64(end), timescale: 1000), try await asset.load(.duration))
    exporter.timeRange = CMTimeRange(start: startTime, end: endTime)
    try await exporter.export(to: excerpt, as: .m4a)
    try check(id)
    try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: excerpt.path)
    try verifyAuthorization(plan)
    do {
      let words = try await MediaFileSpeech.recognize(scratch, locale: plan.from.id, onDevice: plan.onDevice, owner: owner) {
        try check(id); try verifyAuthorization(plan)
      }
      try check(id); try verifyAuthorization(plan)
      return try MediaFileSpeech.cues(words, startMS: start, endMS: end, locale: plan.from.id)
    } catch {
      try check(id); try verifyAuthorization(plan); throw MediaSpeechFailure(underlying: error)
    }
  }
  // Only an explicit user action can skip a failed speech segment.
  // The skip is one recoverable transaction (R3-06): the intent is
  // persisted first, segment appends follow, and a single manifest
  // write advances the cursor and records the skip. A failure keeps
  // the failed-speech state and the intent, so the same skip retries
  // idempotently instead of skipping the next chunk.
  func skipFailedSpeech() {
    guard !busy, !draining, let plan, hasFailedSpeech || pendingSkip != nil,
          pendingEnd == nil, cursorMS < durationMS || pendingSkip != nil else { return }
    guard plan.authorized() else { error = "翻译授权已变化，请恢复原配置后继续"; return }
    if completePendingSkip() {
      hasFailedSpeech = false; error = ""; status = "已手动跳过该片段；字幕可能不完整"
    }
  }
  @discardableResult private func completePendingSkip() -> Bool {
    guard let cueStore, var manifest = activeManifest else {
      error = "字幕存储未就绪，已保留当前进度，请重试"; return false
    }
    var state = MediaJobSkipState(cursorMS: cursorMS, flushedSegments: flushedSegments,
                                  skipped: skipped, pendingSkip: pendingSkip)
    var window = cues
    do {
      try MediaJobSkipCommit.commit(state: &state, window: &window, manifest: &manifest,
                                    store: manifestStore, segments: segments,
                                    durationMS: durationMS, chunkMS: chunkMS) { segmentCues in
        try cueStore.append(cues: segmentCues)
      }
      activeManifest = manifest
      applySkipState(state, window: window)
      return true
    } catch let caughtError {
      activeManifest = manifest
      applySkipState(state, window: window)
      error = caughtError.localizedDescription
      return false
    }
  }
  private func applySkipState(_ state: MediaJobSkipState, window: [MediaSubtitleCue]) {
    cues = window; cursorMS = state.cursorMS; flushedSegments = state.flushedSegments
    skipped = state.skipped; pendingSkip = state.pendingSkip
    segmentIndex = segments.isEmpty ? 1 : min(flushedSegments + 1, segments.count)
    totalCueCount = (cueStore?.count ?? 0) + cues.count
  }
  func update(_ cue: MediaSubtitleCue) {
    guard !busy, finished else { return }
    do {
      guard let cueStore else {
        var all = cues
        guard let index = all.firstIndex(where: { $0.id == cue.id }) else { return }
        all[index] = cue
        try MediaSubtitle.validate(all, durationMS: durationMS, requireTranslation: true)
        cues = all; totalCueCount = all.count; saveRevision += 1
        historySave.noteEdited(); pendingHistorySave = nil
        canSave = true; error = ""
        return
      }
      // Reassign the cue to the segment containing its edited startMS:
      // the proposed timeline is validated streamed, then committed
      // atomically, so playback, export and history all read the cue
      // under its true time range (R2-05).
      guard let plan = try MediaCueStreaming.applyEdit(cue, segments: segments, store: cueStore,
                                                       durationMS: durationMS) else { return }
      displayCues = plan.targetCues; displaySegmentIndex = plan.targetIndex
      cues = try cueStore.loadSegment(max(0, cueStore.segmentCount - 1))
      totalCueCount = cueStore.count
      saveRevision += 1
      historySave.noteEdited(); pendingHistorySave = nil
      canSave = true; error = ""
      refreshCueStoreRecoveryState()
    } catch {
      refreshCueStoreRecoveryState()
      self.error = cueStoreRecoveryRequired ? cueStoreRecoveryMessage : error.localizedDescription
    }
  }
  // Playback is read-only and uses the same source metadata checks as translation.
  func playbackSource() throws -> URL {
    guard finished, !busy, let file, let sourceStamp else { throw AppError(message: "请先完成音视频翻译") }
    let scoped = file.startAccessingSecurityScopedResource()
    defer { if scoped { file.stopAccessingSecurityScopedResource() } }
    let values = try file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
    guard values.isRegularFile == true, values.fileSize == sourceStamp.size, values.contentModificationDate == sourceStamp.modified else {
      throw AppError(message: "原文件已改变或不可读取，请重新导入")
    }
    _ = try cueSource().validate(durationMS: durationMS, requireTranslation: true)
    return file
  }
  // History keeps every cue: segments stream into the accumulator, which
  // splits across entries at the per-entry bounds instead of truncating.
  // Building entries only begins the save (R2-06): the saved wording
  // waits for confirmHistorySave after the store commits.
  func historyEntries() -> [Entry]? {
    guard let plan, finished else { return nil }
    do {
      let source = try cueSource()
      var accumulator = HistoryTools.MediaHistoryAccumulator(
        baseID: historyID, from: plan.from.name, to: plan.to.name,
        model: plan.engine.modelName, isVideo: hasVideo, skippedCount: skipped.count)
      for index in 0..<source.segmentCount {
        try accumulator.add(cues: source.loadSegment(index).map {
          HistoryCue(startMS: $0.startMS, endMS: $0.endMS, original: $0.original, translated: $0.translated)
        })
      }
      let entries = try accumulator.finish()
      guard !entries.isEmpty else {
        failHistorySave(revision: saveRevision, message: "没有可保存的字幕")
        return nil
      }
      historySave.begin(revision: saveRevision)
      pendingHistorySave = (revision: saveRevision, entryCount: entries.count,
                            totalCues: accumulator.totalCueCount)
      return entries
    } catch {
      failHistorySave(revision: saveRevision, message: error.localizedDescription)
      return nil
    }
  }
}

// Segment-streamed view of a finished job's persisted cues.
struct MediaCueSource {
  let segmentCount: Int
  let segments: [Range<Int>]
  let totalCount: Int
  let loadSegment: (Int) throws -> [MediaSubtitleCue]
  func validate(durationMS: Int, requireTranslation: Bool = false) throws -> Int {
    try MediaCueStreaming.validate(segmentCount: segmentCount, loadSegment: loadSegment,
                                   durationMS: durationMS, requireTranslation: requireTranslation)
  }
  // Bounded materialization for policies that cap cue count up front
  // (burned-in export): refuses before loading when over the limit.
  func materializedCues(limit: Int) throws -> [MediaSubtitleCue] {
    guard totalCount <= limit else { throw MediaSubtitleError.tooManyCues }
    var all: [MediaSubtitleCue] = []
    all.reserveCapacity(totalCount)
    for index in 0..<segmentCount { all += try loadSegment(index) }
    return all
  }
}

struct MediaSubtitleDocument: FileDocument {
  static var readableContentTypes: [UTType] { [.plainText, .data] }
  var data: Data
  // File-backed exports stream to a temp file segment by segment; the
  // wrapper references it lazily and the caller deletes it after export.
  var fileURL: URL?
  init(data: Data) { self.data = data; self.fileURL = nil }
  init(fileURL: URL) { self.data = Data(); self.fileURL = fileURL }
  init(configuration: ReadConfiguration) throws {
    guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
    self.data = data; self.fileURL = nil
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    if let fileURL { return try FileWrapper(url: fileURL, options: []) }
    return FileWrapper(regularFileWithContents: data)
  }
}
// Home-screen entry mode: each entry opens the page already in its mode;
// the in-page mode switch stays available before a file is chosen.
enum MediaTranslationInitialMode: Sendable {
  case audio, video
}
@MainActor struct MediaTranslationView: View {
  @State private var video: Bool
  @State private var importing = false
  // Set when the audio/video entry switches mode: the recreated mode
  // view consumes it in onAppear and only then presents its picker, so
  // the picker always belongs to the new mode (no next-run-loop race).
  @State private var pendingImport = false
  // Embedded in the tab bar: no 完成 button, and leaving the tab does
  // not cancel a running batch job. Presented as a sheet, 完成 shows
  // and disappearing cancels as before.
  let embedded: Bool
  init(initialMode: MediaTranslationInitialMode = .audio, embedded: Bool = false) {
    _video = State(initialValue: initialMode == .video)
    self.embedded = embedded
  }
  var body: some View {
    MediaTranslationModeView(video: $video, importing: $importing,
                             pendingImport: $pendingImport, embedded: embedded).id(video)
  }
}
@MainActor private struct MediaTranslationModeView: View {
  @Binding var video: Bool
  @Binding var importing: Bool
  @Binding var pendingImport: Bool
  let embedded: Bool
  @AppStorage(wrappedValue: MediaEnginePicker.migratedSelection, MediaEnginePicker.sharedKey)
  private var sharedEngine
  @State private var showPacks = false
  @State private var showLiveAudio = false
  @State private var showHistory = false
  @State private var showSettings = false
  @AppStorage("fontSize") private var fontSize = 23.0
  @State private var consentedEngine: FeatureTranslationEngine?
  private var resolvedEngine: FeatureTranslationEngine? { try? FeatureTranslationEngine.resolve(engineSelection.wrappedValue, providers: store.providers, current: store.current) }
  private var engineSelection: Binding<String> { $sharedEngine }
  @EnvironmentObject private var store: Store
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @StateObject private var job = MediaTranslationJob()
  @AppStorage private var fromID: String
  @AppStorage private var toID: String
  @AppStorage private var onDevice: Bool
  @AppStorage private var recognitionMode: MediaRecognitionMode
  init(video: Binding<Bool>, importing: Binding<Bool>, pendingImport: Binding<Bool>, embedded: Bool) {
    _video = video
    _importing = importing
    _pendingImport = pendingImport
    self.embedded = embedded
    let prefix = video.wrappedValue ? "video" : "media"
    _fromID = AppStorage(wrappedValue: "it-IT", "\(prefix)FromV110")
    _toID = AppStorage(wrappedValue: "zh-CN", "\(prefix)ToV110")
    _onDevice = AppStorage(wrappedValue: true, "\(prefix)SpeechLocalV110")
    _recognitionMode = AppStorage(wrappedValue: MediaRecognitionMode.balanced, "\(prefix)RecognitionModeV110")
  }
  @State private var photoSelection: PhotosPickerItem?
  @State private var confirmSkip = false
  @State private var confirmExit = false
  @State private var confirmReset = false
  @AppStorage(MediaSubtitleFormatSetting.storageKey) private var format = MediaSubtitleFormat.srt
  @State private var language = MediaSubtitleLanguage.translation
  @State private var exporting = false
  @State private var document: MediaSubtitleDocument?
  @State private var exportType: UTType = .plainText
  @State private var exportName = "LinguaBridge.srt"
  @State private var editing: MediaSubtitleCue?
  @State private var playback: MediaPlaybackRequest?
  @State private var burnRequest: MediaBurnRequest?
  @State private var languageManuallyChosen = false
  private var from: Language { Language.all.first { $0.id == fromID } ?? Language.all[1] }
  private var to: Language { Language.all.first { $0.id == toID } ?? Language.all[0] }
  var body: some View {
    NavigationStack {
      List {
        Section {
          HStack(spacing: 12) {
            entryButton(videoMode: false)
            entryButton(videoMode: true)
          }.listRowInsets(EdgeInsets())
          if job.importingPhoto {
            ProgressView(job.cancellingImport ? "正在取消导入；旧文件任务将独立清理…" : "正在分块复制并检查音视频文件，云端文件可能需要下载")
            Button("取消导入", role: .destructive) { job.cancelPhotoImport() }.disabled(job.cancellingImport)
          } else if job.hasFile {
            Text(job.selectedName).font(.caption).textSelection(.enabled)
          }
          if video {
            PhotosPicker(selection: $photoSelection, matching: .videos, preferredItemEncoding: .current) {
              Label("从相册选择视频", systemImage: "photo.on.rectangle").font(.caption)
            }.disabled(job.busy || job.hasStarted || job.importingPhoto)
          }
          Button("边播放边翻译") { showLiveAudio = true }
            .font(.caption).disabled(job.hasFile || job.busy || job.importingPhoto)
        }
        if let resumable = job.resumable {
          Section("未完成任务") {
            Text("发现未完成的任务：\(resumable.source.fileName)，已处理 \(MediaSubtitle.clock(resumable.cursorMS)) / \(MediaSubtitle.clock(resumable.durationMS))。原翻译配置：\(originalConfigText(resumable))。继续时将以你当前选择的引擎核对服务商、服务地址、模型与密钥版本：配置一致且已打开云端授权开关时继续；配置已变化时会停止并请你选择，不会自动改用新配置。").font(.caption)
            if !job.resumeError.isEmpty { Text(job.resumeError).foregroundStyle(.red).font(.caption) }
            Button("继续任务") { resumeJob(resumable, choice: .none) }
            if let presentation = job.resumePresentation {
              Text("原配置：\(describeEngine(presentation.original))").font(.caption)
              if let current = presentation.current {
                Text("当前选择：\(describeEngine(current))").font(.caption)
              } else {
                Text("当前选择：不可用").font(.caption)
              }
              if !presentation.changed.isEmpty {
                Text("已变化：\(presentation.changed.joined(separator: "、"))。使用当前配置继续将把剩余识别文字发送至当前服务商与模型，可能产生不同译文与费用；按原配置继续则仍发送至原服务商与模型。未选择前不会发送任何文字。").foregroundStyle(.orange).font(.caption)
              }
              if presentation.canUseCurrent {
                Button("使用当前配置继续（重新授权）") {
                  resumeJob(resumable, choice: .useCurrentConfiguration, confirmation: presentation.confirmation)
                }
              }
              if presentation.canUseOriginal {
                Button("按原配置继续") {
                  resumeJob(resumable, choice: .useOriginalConfiguration, confirmation: presentation.confirmation)
                }
              }
              Button("放弃任务，使用新配置重新开始", role: .destructive) {
                job.abandonResumable()
                job.checkForResumable(expectsVideo: video)
              }
            } else {
              Button("放弃任务", role: .destructive) {
                job.abandonResumable()
                job.checkForResumable(expectsVideo: video)
              }
            }
          }
        }
        if !job.corruptJobIDs.isEmpty {
          Section("任务记录损坏") {
            Text("发现 \(job.corruptJobIDs.count) 个损坏的任务记录，无法恢复。").font(.caption)
            if !job.resumeError.isEmpty { Text(job.resumeError).foregroundStyle(.red).font(.caption) }
            Button("放弃损坏任务", role: .destructive) { job.abandonCorruptJobs() }
          }
        }
        if job.resumable == nil && job.corruptJobIDs.isEmpty && !job.resumeError.isEmpty {
          Section("任务记录") {
            Text(job.resumeError).foregroundStyle(.red).font(.caption)
          }
        }
        Section {
          if !job.hasStarted {
            MediaEnginePicker(providers: store.providers, selection: engineSelection).disabled(job.busy)
            if MediaEnginePicker.isUnselected(engineSelection.wrappedValue) {
              Text("请选择识别引擎后再开始。").font(.caption).foregroundStyle(.secondary)
            }
          } else { Text(job.providerName).font(.caption) }
          Picker("识别精度", selection: $recognitionMode) { ForEach(MediaRecognitionMode.allCases) { Text($0.label).tag($0) } }.disabled(job.hasStarted || job.busy)
          Text(recognitionMode.explanation).font(.caption).foregroundStyle(.secondary)
          MediaSubtitleFormatPicker(format: $format)
          Picker("字幕语言", selection: $language) { ForEach(MediaSubtitleLanguage.allCases) { Text($0.label).tag($0) } }
          Picker("原始语音语言", selection: $fromID) { ForEach(Language.all.filter { $0.id != toID }) { Text($0.name).tag($0.id) } }.disabled(job.hasStarted || job.busy)
          if job.identifyingLanguage {
            HStack { ProgressView(); Text("正在自动识别源语言…").font(.caption) }
          } else if let autoID = job.autoLanguageID, fromID == autoID, let name = Language.all.first(where: { $0.id == autoID })?.name {
            Text("已自动识别源语言：\(name)（可修改）").font(.caption).foregroundStyle(.secondary)
          } else if !job.languageIDNote.isEmpty {
            Text(job.languageIDNote).font(.caption).foregroundStyle(.secondary)
          }
          Picker("翻译语言", selection: $toID) { ForEach(Language.all.filter { $0.id != fromID }) { Text($0.name).tag($0.id) } }.disabled(job.hasStarted || job.busy)
          if job.hasStarted ? job.usesOnDeviceEngine : resolvedEngine?.isOnDevice == true {
            Label((job.hasStarted ? job.usesApple : resolvedEngine == .apple)
                  ? "Apple 离线模式：仅设备端语音识别"
                  : "苹果AI（免费·端侧）：仅设备端语音识别，不发送至云端",
                  systemImage: "lock.shield").font(.caption)
          } else if job.hasStarted || !MediaEnginePicker.isUnselected(engineSelection.wrappedValue) {
            Toggle("仅设备端语音识别", isOn: $onDevice).disabled(job.hasStarted || job.busy)
          }
          if !job.hasStarted, let engine = resolvedEngine, case .cloud = engine, !engine.isOnDevice {
            Toggle("允许发送识别文字至所选服务商（可能计费）", isOn: Binding(get: { consentedEngine == engine }, set: { consentedEngine = $0 ? engine : nil })).disabled(job.busy)
          }
          if job.hasStarted ? job.usesApple : engineSelection.wrappedValue == FeatureTranslationEngine.appleID {
            Button("检查 / 下载 Apple 语言包") { showPacks = true }.disabled(job.busy)
            Text("使用已安装语言包，不需要第三方 API Key。Apple 翻译不使用云端术语提示。") .font(.caption).foregroundStyle(.secondary)
          }
          if job.draining {
            ProgressView("正在停止并清理当前任务…")
            Text("须等待系统确认结束，期间不会启动新任务。如果系统长期不响应，请重新打开 App；未保存的片段可能丢失。") .font(.caption).foregroundStyle(.secondary)
          }
          else if job.busy { Button("暂停处理", role: .destructive) { job.cancel() } }
          else if !job.finished {
            Button(job.hasStarted ? "继续处理" : "开始识别及翻译") {
              guard phase == .active else { return }
              if job.hasStarted { job.resume(); return }
              guard !MediaEnginePicker.isUnselected(engineSelection.wrappedValue) else {
                job.setError("请选择识别引擎"); return
              }
              do {
                let selection = engineSelection.wrappedValue
                let engine = try FeatureTranslationEngine.resolve(selection, providers: store.providers, current: store.current)
                job.start(from: from, to: to, engine: engine, onDevice: onDevice, custom: UserDefaults.standard.string(forKey: "translationPrompt") ?? "", mode: recognitionMode,
                          cloudConsent: engine.isOnDevice || consentedEngine == engine, currentEngine: { [store] in
                  guard let current = try? FeatureTranslationEngine.resolve(selection, providers: store.providers, current: store.current),
                      current.isOnDevice || store.configurationWritable else { return nil }
                return current
                })
              } catch { job.setError(error.localizedDescription) }
            }.disabled(!job.hasFile || from.id == to.id || job.importingPhoto || phase != .active || job.cueStoreRecoveryRequired
                       || (!job.hasStarted && MediaEnginePicker.isUnselected(engineSelection.wrappedValue)))
          }
          if job.durationMS > 0 { ProgressView(value: Double(job.cursorMS), total: Double(job.durationMS)) }
          if job.segmentCount > 1 { Text("分段进度：第 \(job.segmentIndex)/\(job.segmentCount) 段（每段最长2小时，自动续跑）").font(.caption).foregroundStyle(.secondary) }
          if !job.status.isEmpty { Text(job.status).font(.caption) }
          if job.reviewedChanges > 0 { Text("已复核修正 \(job.reviewedChanges) 条字幕").font(.caption) }
          if job.reviewFailures > 0 { Text("\(job.reviewFailures) 段复核失败，已保留首遍字幕").foregroundStyle(.orange).font(.caption) }
          if !job.error.isEmpty { Text(job.error).foregroundStyle(.red).font(.caption) }
          if job.cueStoreRecoveryRequired {
            Text("字幕存储恢复未完成：导出、播放、保存与继续编辑已暂停，恢复数据已保留。").foregroundStyle(.red).font(.caption)
            if !job.cueStoreRecoveryMessage.isEmpty { Text(job.cueStoreRecoveryMessage).foregroundStyle(.orange).font(.caption) }
            Button("重试恢复") {
              if let resumable = job.resumable { resumeJob(resumable, choice: .none) }
              else { job.retryCueStoreRecovery() }
            }.disabled(job.busy || job.draining)
          }
          if job.hasFailedSpeech && !job.busy && !job.draining { Button("确认无语音，跳过本段", role: .destructive) { confirmSkip = true }.disabled(job.busy) }
          if !job.skipped.isEmpty { Text("已手动跳过 \(job.skipped.count) 段，导出的字幕可能不完整。") .foregroundStyle(.orange).font(.caption) }
        }
        if job.segmentNavigation.isSectionVisible || job.hasStarted {
          Section(video ? "当前一句 · 共 \(job.totalCueCount) 条" : "译文 · 共 \(job.totalCueCount) 条") {
            if job.segmentNavigation.isNavigationVisible {
              HStack {
                Button("上一段") { job.showSegment(job.shownSegmentIndex - 1) }
                  .disabled(job.busy || !job.segmentNavigation.canGoPrevious)
                Text("第 \(job.shownSegmentIndex + 1)/\(job.segmentCount) 段").font(.caption)
                Button("下一段") { job.showSegment(job.shownSegmentIndex + 1) }
                  .disabled(job.busy || !job.segmentNavigation.canGoNext)
                if job.displaySegmentIndex != nil {
                  Button("最近一段") { job.showLiveWindow() }.disabled(job.busy || job.cueStoreRecoveryRequired)
                }
              }
              Text("长文件按段浏览字幕（每段最长2小时）；播放、导出与历史记录包含全部字幕。").font(.caption).foregroundStyle(.secondary)
            }
            if job.segmentNavigation.showsEmptySegmentNote {
              Text("本段暂无字幕（静音或已跳过的片段）；可使用上一段 / 下一段继续浏览其他段。").font(.caption).foregroundStyle(.secondary)
            }
            if video {
              // One sentence at a time; earlier sentences are not
              // accumulated on screen (they are in history / the saved
              // subtitle file below).
              if let cue = job.shownCues.last {
                VStack(alignment: .leading, spacing: 5) {
                  Text("\(MediaSubtitle.clock(cue.startMS)) – \(MediaSubtitle.clock(cue.endMS))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                  Text(cue.original).textSelection(.enabled)
                  Text(cue.translated.isEmpty ? "待翻译" : cue.translated).foregroundStyle(.indigo).textSelection(.enabled)
                  if job.finished { Button("编辑字幕及时间") { editing = cue }.buttonStyle(.borderless).disabled(job.cueStoreRecoveryRequired) }
                }
              } else if !job.segmentNavigation.showsEmptySegmentNote {
                Text("处理后这里逐句显示译文。").font(.caption).foregroundStyle(.secondary)
              }
            } else {
              // One box: the translation accumulates continuously.
              ScrollViewReader { proxy in
                ScrollView {
                  Text(job.shownCues.isEmpty ? "处理后译文会在这里连续累加显示。"
                       : job.shownCues.map { $0.translated.isEmpty ? "待翻译" : $0.translated }.joined(separator: "\n"))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .id("batchAccumulatedTranslationEnd")
                }.frame(minHeight: 120, maxHeight: 280)
                  .onChange(of: job.shownCues.count) { _, _ in
                    withAnimation { proxy.scrollTo("batchAccumulatedTranslationEnd", anchor: .bottom) }
                  }
              }
              if job.finished, !job.shownCues.isEmpty {
                Menu("编辑字幕及时间") {
                  ForEach(job.shownCues) { cue in
                    Button("\(MediaSubtitle.clock(cue.startMS)) \(cue.translated.isEmpty ? cue.original : cue.translated)") { editing = cue }
                  }
                }.disabled(job.cueStoreRecoveryRequired)
              }
            }
          }
        }
        if job.finished && job.totalCueCount > 0 {
          Section {
            Button {
              do { playback = MediaPlaybackRequest(url: try job.playbackSource(), lease: job.importedLease, source: try job.cueSource(), durationMS: job.durationMS, language: language) }
              catch { job.setError(error.localizedDescription) }
            } label: { Label("播放原音视频及同步字幕", systemImage: "play.rectangle") }
            .disabled(job.cueStoreRecoveryRequired)
            Text("播放时可切换原文、译文、双语字幕；不会重新翻译或修改原文件。") .font(.caption).foregroundStyle(.secondary)
          }
          if job.hasVideo {
            Section("视频内嵌字幕（实验版）") {
              Button {
                do {
                  let url = try job.playbackSource()
                  let source = try job.cueSource()
                  // Burned-in export is policy-capped; refuse from the
                  // segment counts before materializing any cues.
                  guard job.durationMS <= MediaBurnPolicy.maximumDurationMS, source.totalCount <= MediaBurnPolicy.maximumCues else {
                    throw AppError(message: "实验版视频导出最多\(MediaBurnPolicy.maximumDurationMS / 60_000)分钟、\(MediaBurnPolicy.maximumCues)条字幕；仍可导出完整字幕文件。")
                  }
                  let cues = try source.materializedCues(limit: MediaBurnPolicy.maximumCues)
                  try MediaBurnPolicy.validate(cues, durationMS: job.durationMS, language: language)
                  burnRequest = MediaBurnRequest(url: url, lease: job.importedLease, cues: cues, durationMS: job.durationMS, language: language)
                } catch { job.setError(error.localizedDescription) }
              } label: { Label("生成带字幕的 MP4 视频", systemImage: "film") }
              .disabled(job.cueStoreRecoveryRequired)
              Text("使用上方设置的字幕语言。重新编码为最高1080p级别、30帧/秒；实验版限30分钟、600条字幕，原文件不变。导出后请检查画面、声音与字幕。") .font(.caption).foregroundStyle(.secondary)
            }
          }
          Section("历史 / 保存") {
            Button("保存到历史记录") {
              // History-off is decided before any entry is built, and the
              // saved wording waits for the store's commit confirmation
              // for this revision (R2-06). Audio and video alike.
              guard store.keepHistory else { job.noteHistoryUnavailable(); return }
              guard let entries = job.historyEntries() else { return }
              let revision = job.saveRevision
              Task {
                if await store.recordMediaEntries(entries) { job.confirmHistorySave(revision: revision) }
                else { job.failHistorySave(revision: revision, message: "历史记录写入失败，请检查存储空间") }
              }
            }.disabled(!job.canSave || job.cueStoreRecoveryRequired || job.historySave.isSaving || store.pendingHistoryWrites > 0)
            if !job.historyNote.isEmpty { Text(job.historyNote).font(.caption).foregroundStyle(.orange) }
            Text("历史记录保存文字与字幕时间轴；也可导出字幕文件。").font(.caption).foregroundStyle(.secondary)
            Button { prepareExport() } label: {
              Label("保存字幕文件（\(format.label)）", systemImage: "square.and.arrow.up")
            }.disabled(job.cueStoreRecoveryRequired)
          }
        }
        if job.hasFile { Button("清除并选择新文件", role: .destructive) { confirmReset = true }.disabled(job.busy || job.importingPhoto) }
      }.navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .primaryAction) {
            Menu {
              Button { showHistory = true } label: { Label("历史记录", systemImage: "clock") }
              Button { showSettings = true } label: { Label("设置", systemImage: "gearshape") }
            } label: {
              Image(systemName: "ellipsis.circle")
            }.accessibilityLabel("更多")
          }
          ToolbarItem(placement: .confirmationAction) {
            if !embedded {
              Button("完成") { if job.hasStarted { confirmExit = true } else { dismiss() } }
            }
          }
        }
        .interactiveDismissDisabled(job.hasStarted)
        .onChange(of: photoSelection) { _, item in
          if let item { job.importPhoto(item); photoSelection = nil }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: exportType, defaultFilename: exportName) { result in
          if case .failure = result { job.setError("字幕导出失败，请检查存储空间和文件权限") }
          if let url = document?.fileURL { try? FileManager.default.removeItem(at: url) }
          document = nil
        }
        .background { AppleFeatureTranslationHost(translator: job.appleTranslator) }
        .sheet(isPresented: $showPacks) { OfflineTranslationView(initial: "", fromID: from.id, toID: to.id).environmentObject(store) }
        .sheet(isPresented: $showLiveAudio) { LiveVideoAudioView(kind: video ? .video : .audio).environmentObject(store) }
        .sheet(isPresented: $showHistory) { HistoryView().environmentObject(store) }
        .sheet(isPresented: $showSettings) { SettingsView(fontSize: $fontSize).environmentObject(store) }
        .sheet(item: $playback) { request in
          MediaSubtitlePlaybackView(request: request)
        }
        .sheet(item: $burnRequest) { request in
          MediaBurnView(request: request)
        }
        .sheet(item: $editing) { cue in
          MediaCueEditor(cue: cue) { job.update($0) }
        }
        .confirmationDialog("确认此段没有需要翻译的语音？跳过后字幕可能不完整。", isPresented: $confirmSkip, titleVisibility: .visible) {
          Button("跳过片段", role: .destructive) { job.skipFailedSpeech() }
        }
        .confirmationDialog("关闭页面后，未完成任务会保留，可在本页继续处理；已完成但未保存的字幕在清除任务后将丢失。确定关闭？", isPresented: $confirmExit, titleVisibility: .visible) {
          Button("关闭", role: .destructive) { job.cancel(); dismiss() }
        }
        .confirmationDialog("清除当前字幕和处理进度？", isPresented: $confirmReset, titleVisibility: .visible) {
          Button("清除", role: .destructive) { job.reset() }
        }
        .onChange(of: resolvedEngine) { _, _ in consentedEngine = nil; if job.busy { job.cancel() } }
        .onChange(of: fromID) { _, value in if value != job.autoLanguageID { languageManuallyChosen = true } }
        .onChange(of: job.hasFile) { _, hasFile in
          if hasFile {
            languageManuallyChosen = false
            job.identifyLanguage(preferred: [fromID, toID], onDevice: onDevice)
          }
        }
        .onChange(of: job.autoLanguageID) { _, autoID in
          // Fill the detected source language once; a manual choice wins.
          guard let autoID, !languageManuallyChosen, autoID != toID else { return }
          fromID = autoID
        }
        .onChange(of: phase) { _, value in if value == .background && (job.busy || job.importingPhoto) { job.cancel() } }
        .onAppear {
          job.checkForResumable(expectsVideo: video)
          // A mode switch recreated this view; now that the new mode's
          // fileImporter is in the hierarchy, present it exactly once.
          if pendingImport {
            pendingImport = false
            let job = job, video = video
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
              DocumentPickerPresenter.present(types: video ? MediaFileTypes.video : MediaFileTypes.audio) {
                job.choose($0, expectsVideo: video)
              }
            }
          }
        }
        // Embedded (tab): switching tabs must not cancel the batch job.
        // Sheet presentation keeps the old cancel-on-disappear behavior.
        .onDisappear { if !embedded { job.cancel() } }
    }
  }
  // Audio/video entry: tapping either opens that kind's file picker
  // directly; there is no separate file area below.
  @ViewBuilder private func entryButton(videoMode: Bool) -> some View {
    let selected = video == videoMode
    Button { pickFile(videoMode: videoMode) } label: {
      VStack(spacing: 6) {
        Image(systemName: videoMode ? "film" : "waveform").font(.title3)
        Text(videoMode ? "视频" : "音频").font(.headline)
        Text(videoMode ? "点按选择视频文件" : "点按选择音频文件").font(.caption2)
      }.frame(maxWidth: .infinity).padding(.vertical, 12)
        .background(selected ? Color.accentColor.opacity(0.16) : Color(uiColor: .secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12)
          .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1.5))
    }.buttonStyle(.plain)
      .disabled(job.busy || job.hasStarted || job.importingPhoto)
  }
  private func pickFile(videoMode: Bool) {
    // A stale resumable job must not grey out file selection: picking
    // a new file abandons it (same as the 放弃任务 button).
    if job.resumable != nil { job.abandonResumable() }
    if videoMode == video {
      pendingImport = false
      let job = job
      DocumentPickerPresenter.present(types: videoMode ? MediaFileTypes.video : MediaFileTypes.audio) {
        job.choose($0, expectsVideo: videoMode)
      }
    } else {
      // Switching mode recreates this view (.id(video)); hand the
      // request to the new view via pendingImport, which it consumes
      // in onAppear, so the picker (and its file types) is the new
      // mode's. No timer/run-loop guess about when recreation lands.
      pendingImport = true
      video = videoMode
    }
  }
  private func originalConfigText(_ manifest: MediaJobManifest) -> String {
    if manifest.plan.engineKind == "apple" { return "Apple 离线翻译" }
    let name = manifest.plan.providerName ?? "云端服务商"
    let model = manifest.plan.model ?? ""
    let scope = manifest.plan.scope ?? ""
    var parts = [name]
    if !model.isEmpty { parts.append(model) }
    if !scope.isEmpty { parts.append(scope) }
    return parts.joined(separator: " · ")
  }
  // Non-secret engine summary for the resume choice UI: engine,
  // model and service address (credential scope) only.
  private func describeEngine(_ description: MediaResumeEngineDescription) -> String {
    if description.isApple { return "Apple 离线翻译（仅设备端识别）" }
    var parts = [description.displayName]
    if let model = description.model, !model.isEmpty { parts.append("模型 \(model)") }
    if let scope = description.scope { parts.append("地址 \(scope)") }
    return parts.joined(separator: " · ")
  }
  // Resume a persisted job through the authorization gate
  // (R4 P1-B). The user's real current selection is captured
  // first and passed to the gate unchanged: it is never rewritten
  // to the manifest's old engine before the comparison, and the
  // cloud-consent switch state is read, never set, here. Only an
  // explicit choice (.useCurrentConfiguration /
  // .useOriginalConfiguration) may pass a mismatch.
  private func resumeJob(_ manifest: MediaJobManifest, choice: MediaResumeUserChoice,
                         confirmation: MediaResumeConfirmation? = nil) {
    guard job.resumable?.jobID == manifest.jobID else { return }
    let selection = engineSelection.wrappedValue
    fromID = manifest.plan.fromID
    toID = manifest.plan.toID
    recognitionMode = MediaRecognitionMode(rawValue: manifest.plan.mode) ?? .balanced
    job.resumeFromManifest(selection: selection, providers: store.providers, current: store.current,
                           configurationWritable: store.configurationWritable,
                           cloudConsent: resolvedEngine?.isOnDevice == true
                             || (consentedEngine != nil && consentedEngine == resolvedEngine),
                           choice: choice, confirmation: confirmation,
                           liveEngine: { [store] liveSelection in
      MediaResumeOrchestrator.resolveSelection(liveSelection, providers: store.providers,
                                               current: store.current,
                                               configurationWritable: store.configurationWritable)
    })
  }
  private func prepareExport() {
    do {
      // Stream segment by segment into a temp file; the document wraps
      // the file so the full subtitle text is never held in memory.
      let source = try job.cueSource()
      let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("LinguaBridge-export-" + UUID().uuidString + "." + format.rawValue, isDirectory: false)
      guard FileManager.default.createFile(atPath: url.path, contents: nil,
                                           attributes: [.protectionKey: FileProtectionType.complete]) else {
        throw AppError(message: "无法创建临时导出文件，请检查存储空间")
      }
      do {
        let handle = try FileHandle(forWritingTo: url)
        do {
          try MediaCueStreaming.export(segmentCount: source.segmentCount, loadSegment: source.loadSegment,
                                       durationMS: job.durationMS, format: format, language: language) { chunk in
            try handle.write(contentsOf: Data(chunk.utf8))
          }
          try handle.close()
        } catch { try? handle.close(); throw error }
      } catch { try? FileManager.default.removeItem(at: url); throw error }
      document = MediaSubtitleDocument(fileURL: url)
      // Dynamic UTType preserves the requested extension when the system has no registered type.
      exportType = UTType(filenameExtension: format.rawValue, conformingTo: .plainText) ?? .data
      exportName = "LinguaBridge-\(language.rawValue).\(format.rawValue)"
      exporting = true
    } catch { job.setError(error.localizedDescription) }
  }
}
@MainActor private struct MediaCueEditor: View {
  @Environment(\.dismiss) private var dismiss
  @State var cue: MediaSubtitleCue
  let save: (MediaSubtitleCue) -> Void
  var body: some View {
    NavigationStack {
      Form {
        Section("时间（毫秒）") {
          TextField("起始", value: $cue.startMS, format: .number.grouping(.never)).keyboardType(.numberPad)
          TextField("结束", value: $cue.endMS, format: .number.grouping(.never)).keyboardType(.numberPad)
        }
        Section("原文") { TextEditor(text: $cue.original).frame(minHeight: 100) }
        Section("译文") { TextEditor(text: $cue.translated).frame(minHeight: 100) }
      }.navigationTitle("编辑字幕").toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) { Button("保存") { save(cue); dismiss() } }
      }
    }
  }
}

// A read-only playback session. The selected file is never rewritten or sent to a provider.
// Cues stream from the persisted segments; playback holds only a small
// segment window regardless of total length.
private struct MediaPlaybackRequest: Identifiable {
  let id = UUID()
  let url: URL
  let lease: MediaImportLease?
  let source: MediaCueSource
  let durationMS: Int
  let language: MediaSubtitleLanguage
}
// Burned-in export is policy-capped (30 minutes / 600 cues), so its
// request carries the bounded materialized cue list.
private struct MediaBurnRequest: Identifiable {
  let id = UUID()
  let url: URL
  let lease: MediaImportLease?
  let cues: [MediaSubtitleCue]
  let durationMS: Int
  let language: MediaSubtitleLanguage
}
// Windowed caption source for the batch player and PiP: loads the segment
// containing the playhead, walking back across boundaries for long cues
// (R2-05), and caches a few segments. Fullscreen and PiP share this box,
// so every surface shows the same cue at the same time.
@MainActor private final class MediaWindowedCaptionBox {
  var source: MediaCueSource?
  var language: MediaSubtitleLanguage = .translation
  private(set) var loadFailed = false
  private var cache: [Int: [MediaSubtitleCue]] = [:]
  private var cacheOrder: [Int] = []
  func text(atMS ms: Int) -> String? {
    guard let source else { return nil }
    do {
      let cue = try MediaCueStreaming.cueAt(segmentCount: source.segmentCount, segments: source.segments,
                                            loadSegment: { index in try self.segment(index, source: source) }, atMS: ms)
      return cue.map { MediaSubtitle.playbackText($0, language: language) }
    } catch { loadFailed = true; return nil }
  }
  private func segment(_ index: Int, source: MediaCueSource) throws -> [MediaSubtitleCue] {
    if let cached = cache[index] { return cached }
    let loaded = try source.loadSegment(index)
    cache[index] = loaded
    cacheOrder.append(index)
    if cacheOrder.count > 4 { cache.removeValue(forKey: cacheOrder.removeFirst()) }
    return loaded
  }
}
@MainActor private struct MediaSubtitlePlaybackView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  let request: MediaPlaybackRequest
  @State private var player: AVPlayer?
  @State private var scoped = false
  @State private var openID: UUID?
  @State private var language: MediaSubtitleLanguage = .translation
  @State private var errorMessage = ""
  @State private var video = false
  @State private var isPlaying = false
  @State private var scrubbing = false
  @State private var scrubMS = 0.0
  @State private var wasPlayingBeforeInterruption = false
  @State private var showFullscreen = false
  @State private var piPController: MediaPiPController?
  @State private var piPActive = false
  @State private var captionBox = MediaWindowedCaptionBox()
  @AppStorage(MediaCaptionPlacement.storageKey) private var captionPlacement = MediaCaptionPlacement.overlay
  @AppStorage(MediaCaptionStyle.positionKey) private var captionPositionRaw = MediaCaptionPosition.bottom.rawValue
  @AppStorage(MediaCaptionStyle.fontSizeKey) private var captionFontSize = MediaCaptionStyle.standard.fontSize
  @AppStorage(MediaCaptionStyle.opacityKey) private var captionOpacity = MediaCaptionStyle.standard.backgroundOpacity
  private var captionStyle: MediaCaptionStyle {
    MediaCaptionStyle(position: MediaCaptionPosition(rawValue: captionPositionRaw) ?? .bottom,
                      fontSize: captionFontSize, backgroundOpacity: captionOpacity)
  }
  var body: some View {
    NavigationStack {
      VStack(spacing: 16) {
        Picker("字幕", selection: $language) {
          ForEach(MediaSubtitleLanguage.allCases) { Text($0.label).tag($0) }
        }.pickerStyle(.segmented)
        if let player {
          // Custom surface and controls: the system fullscreen path would
          // drop these captions, so fullscreen is presented in-app instead.
          ZStack {
            if video {
              LiveVideoCanvas(player: player)
            } else {
              Image(systemName: "waveform").font(.system(size: 44)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(uiColor: .secondarySystemBackground))
            }
            if !video || captionPlacement == .overlay {
              TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                let ms = MediaPlaybackClock.displayMS(seconds: player.currentTime().seconds,
                  ready: player.currentItem?.status == .readyToPlay, durationMS: request.durationMS) ?? -1
                MediaCaptionOverlay(text: captionBox.text(atMS: ms) ?? "", style: captionStyle)
              }
            }
          }.frame(maxHeight: video ? 360 : 180).accessibilityLabel(video ? "视频播放器" : "音频播放器")
          if video {
            if captionPlacement == .below {
              TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                let ms = MediaPlaybackClock.displayMS(seconds: player.currentTime().seconds,
                  ready: player.currentItem?.status == .readyToPlay, durationMS: request.durationMS) ?? -1
                Text(captionBox.text(atMS: ms) ?? " ")
                  .frame(maxWidth: .infinity, minHeight: 52)
                  .multilineTextAlignment(.center)
                  .padding(.horizontal, 10).padding(.vertical, 6)
                  .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                  .textSelection(.enabled)
              }
            }
            Button { captionPlacement = captionPlacement.toggled } label: {
              Label(captionPlacement.label + "（点按切换）",
                    systemImage: captionPlacement == .overlay ? "captions.bubble" : "rectangle.bottomthird.inset.filled")
                .font(.caption)
            }
          }
          if player.currentItem?.status == .failed { Text("播放失败，请检查原文件和格式").foregroundStyle(.red) }
          TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let ms = MediaPlaybackClock.displayMS(seconds: player.currentTime().seconds,
              ready: player.currentItem?.status == .readyToPlay, durationMS: request.durationMS) ?? 0
            VStack(spacing: 4) {
              Slider(value: Binding(get: { scrubbing ? scrubMS : Double(ms) }, set: { scrubMS = $0 }),
                     in: 0...Double(max(1, request.durationMS))) { editing in
                scrubbing = editing
                if !editing, let target = MediaPlaybackClock.seekPosition(milliseconds: scrubMS, durationMS: request.durationMS) {
                  player.seek(to: CMTime(value: Int64(target), timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
                }
              }
              HStack {
                Text(MediaSubtitle.clock(scrubbing ? Int(scrubMS) : ms, separator: ".")).font(.caption.monospacedDigit())
                Spacer()
                Text(MediaSubtitle.clock(request.durationMS, separator: ".")).font(.caption.monospacedDigit())
              }.foregroundStyle(.secondary)
              if captionBox.loadFailed { Text("字幕读取失败，请重新打开播放页").font(.caption).foregroundStyle(.red) }
            }
          }
          HStack(spacing: 20) {
            Button { togglePlay(player) } label: {
              Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 40))
            }.accessibilityLabel(isPlaying ? "暂停" : "播放")
            // Landscape fullscreen is video-only.
            if video {
              Button { showFullscreen = true } label: { Label("横屏", systemImage: "arrow.up.left.and.arrow.down.right") }
            }
            Button { togglePiP(player) } label: { Label(piPActive ? "退出画中画" : "画中画", systemImage: "pip") }
              .disabled(!MediaPiPController.isSupported)
          }
          if video { MediaCaptionStyleControls() }
        } else if errorMessage.isEmpty { ProgressView("正在读取原文件") }
        if !errorMessage.isEmpty { Text(errorMessage).foregroundStyle(.red) }
        Spacer(minLength: 0)
      }.padding().navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { close(); dismiss() } } }
        .task { await open() }
        .onChange(of: language) { _, value in captionBox.language = value }
        .onChange(of: phase) { _, value in
          if value != .active {
            // Record pre-pause state in case an interruption notification
            // arrives after this scene change.
            if isPlaying { wasPlayingBeforeInterruption = true }
            player?.pause(); isPlaying = false
          }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: DispatchQueue.main)) { note in
          guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
          if MediaSubtitle.routeChangeAction(oldDeviceUnavailable: reason == .oldDeviceUnavailable, isPlaying: isPlaying) == .pause {
            player?.pause(); isPlaying = false
          }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: DispatchQueue.main)) { note in
          guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
          switch type {
          case .began:
            if isPlaying { wasPlayingBeforeInterruption = true }
            player?.pause(); isPlaying = false
          case .ended:
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map { AVAudioSession.InterruptionOptions(rawValue: $0) } ?? []
            if MediaSubtitle.interruptionAction(wasPlaying: wasPlayingBeforeInterruption, shouldResume: options.contains(.shouldResume)) == .resume {
              player?.play(); isPlaying = true
            }
            wasPlayingBeforeInterruption = false
          @unknown default: break
          }
        }
        .fullScreenCover(isPresented: $showFullscreen) {
          if let player {
            MediaFullscreenPlayerView(player: player, durationMS: request.durationMS, isVideo: video,
              captionText: { ms in captionBox.text(atMS: ms) },
              isPlaying: isPlaying,
              onTogglePlay: { togglePlay(player) },
              onSeek: { ms in player.seek(to: CMTime(value: Int64(ms), timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero) },
              onClose: { showFullscreen = false })
          }
        }
        .onDisappear { if !showFullscreen { close() } }
    }
  }
  private func togglePlay(_ player: AVPlayer) {
    if isPlaying { player.pause(); isPlaying = false; wasPlayingBeforeInterruption = false }
    else { player.play(); isPlaying = true }
  }
  private func togglePiP(_ player: AVPlayer) {
    if let piPController, piPActive { piPController.stop(); return }
    captionBox.source = request.source; captionBox.language = language
    let box = captionBox
    let controller = MediaPiPController(player: player, durationMS: request.durationMS,
      captionText: { ms in box.text(atMS: ms) },
      setPlaying: { [weak player] playing in if playing { player?.play() } else { player?.pause() } },
      onActiveChange: { active in piPActive = active })
    piPController = controller
    controller.start()
  }
  private func open() async {
    guard player == nil, openID == nil, !Task.isCancelled else { return }
    let id = UUID(); openID = id
    language = request.language
    scoped = request.url.startAccessingSecurityScopedResource()
    do {
      let asset = AVURLAsset(url: request.url)
      let duration = try await asset.load(.duration).seconds
      let playable = try await asset.load(.isPlayable)
      let tracks = try await asset.loadTracks(withMediaType: .video)
      try Task.checkCancellation()
      guard openID == id else { return }
      guard playable, duration.isFinite, duration > 0,
            abs(duration * 1000 - Double(request.durationMS)) <= 2 else {
        throw AppError(message: "原文件不能播放或时长发生变化")
      }
      video = !tracks.isEmpty
      captionBox.source = request.source; captionBox.language = language
      player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
    } catch {
      guard openID == id else { return }
      close()
      if !Task.isCancelled { errorMessage = "无法播放原文件，请检查格式和文件权限。" }
    }
  }
  private func close() {
    openID = nil
    piPController?.stop(); piPController = nil; piPActive = false
    player?.pause(); player?.replaceCurrentItem(with: nil); player = nil; isPlaying = false
    if scoped { request.url.stopAccessingSecurityScopedResource(); scoped = false }
  }
}

// The output is owned separately from the source. Never overwrite user media.
private final class MediaBurnOutput {
  let url: URL
  private let directory: URL
  init() throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent("LinguaBridge-burn-" + UUID().uuidString, isDirectory: true)
    url = directory.appendingPathComponent("LinguaBridge-subtitled.mp4")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.protectionKey: FileProtectionType.complete])
  }
  deinit { try? FileManager.default.removeItem(at: directory) }
}

@MainActor private enum MediaBurnRenderer {
  static func render(_ request: MediaBurnRequest) async throws -> MediaBurnOutput {
    try Task.checkCancellation()
    guard let owner = MediaWorkerGate.shared.acquire() else { throw AppError(message: "其他音视频任务仍在处理或清理，请稍后重试") }
    defer { MediaWorkerGate.shared.release(owner) }
    try MediaBurnPolicy.validate(request.cues, durationMS: request.durationMS, language: request.language)
    let scoped = request.url.startAccessingSecurityScopedResource()
    defer { if scoped { request.url.stopAccessingSecurityScopedResource() }; withExtendedLifetime(request.lease) {} }
    let asset = AVURLAsset(url: request.url)
    let duration = try await asset.load(.duration)
    let videoTracks = try await asset.loadTracks(withMediaType: .video)
    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
    guard duration.seconds.isFinite, duration.seconds > 0, abs(duration.seconds * 1000 - Double(request.durationMS)) <= 2,
      videoTracks.count == 1, audioTracks.count == 1, let track = videoTracks.first else {
      throw AppError(message: "实验版仅支持单视频轨、单音轨的普通视频，且源时长必须一致")
    }
    let timeRange = try await track.load(.timeRange)
    guard abs(timeRange.start.seconds) <= 0.001, abs(timeRange.duration.seconds - duration.seconds) <= 0.05 else {
      throw AppError(message: "当前视频轨时间轴不适合内嵌字幕，请先转为普通 MP4")
    }
    let natural = try await track.load(.naturalSize)
    let preferred = try await track.load(.preferredTransform)
    let bounds = CGRect(origin: .zero, size: natural).applying(preferred).standardized
    guard bounds.minX.isFinite, bounds.minY.isFinite,
      let size = MediaBurnPolicy.renderSize(width: Double(bounds.width), height: Double(bounds.height)) else {
      throw AppError(message: "无法确定视频画面尺寸")
    }
    let width = CGFloat(size.width), height = CGFloat(size.height)
    let canvas = CGRect(x: 0, y: 0, width: width, height: height)
    // Fit without stretching or cropping, and normalize a rotated track's origin.
    let scale = min(width / bounds.width, height / bounds.height)
    let transform = preferred.concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
      .concatenating(CGAffineTransform(scaleX: scale, y: scale))
      .concatenating(CGAffineTransform(translationX: (width - bounds.width * scale) / 2, y: (height - bounds.height * scale) / 2))
    let instruction = AVMutableVideoCompositionInstruction()
    instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
    let trackInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
    trackInstruction.setTransform(transform, at: .zero)
    instruction.layerInstructions = [trackInstruction]
    let composition = AVMutableVideoComposition()
    composition.renderSize = canvas.size
    composition.frameDuration = CMTime(value: 1, timescale: 30)
    composition.instructions = [instruction]
    let parent = CALayer(); parent.frame = canvas
    let video = CALayer(); video.frame = canvas; parent.addSublayer(video)
    let overlay = CALayer(); overlay.frame = canvas; overlay.isGeometryFlipped = true; parent.addSublayer(overlay)
    let textWidth = width * 0.88
    let padding = max(4, min(width, height) * 0.012)
    guard textWidth > 2 * padding, height >= 160, width >= 160 else {
      throw AppError(message: "视频尺寸过小，无法安全排版字幕")
    }
    let font = UIFont.systemFont(ofSize: max(12, min(width, height) * 0.045), weight: .semibold)
    let style = NSMutableParagraphStyle(); style.alignment = .center; style.lineBreakMode = .byWordWrapping
    for cue in request.cues {
      try Task.checkCancellation()
      let text = MediaSubtitle.playbackText(cue, language: request.language)
      let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.white, .paragraphStyle: style])
      let measured = attributed.boundingRect(with: CGSize(width: textWidth - 2 * padding, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
      let textHeight = ceil(measured.height) + 2 * padding + 2
      guard textHeight.isFinite, textHeight <= height * 0.36, measured.width <= textWidth - 2 * padding + 1 else {
        throw AppError(message: "字幕过长无法安全排版，请缩短字幕或改为单语导出")
      }
      let background = CALayer(); background.frame = CGRect(x: (width - textWidth) / 2, y: height - height * 0.07 - textHeight, width: textWidth, height: textHeight)
      background.backgroundColor = UIColor.black.withAlphaComponent(0.82).cgColor; background.cornerRadius = padding; background.opacity = 0
      let caption = CATextLayer(); caption.frame = background.bounds.insetBy(dx: padding, dy: padding)
      caption.string = attributed; caption.alignmentMode = .center; caption.isWrapped = true; caption.contentsScale = 1
      background.addSublayer(caption); overlay.addSublayer(background)
      let show = CABasicAnimation(keyPath: "opacity")
      show.fromValue = 1; show.toValue = 1
      show.beginTime = AVCoreAnimationBeginTimeAtZero + Double(cue.startMS) / 1000
      show.duration = Double(cue.endMS - cue.startMS) / 1000
      show.fillMode = .removed; show.isRemovedOnCompletion = false
      background.add(show, forKey: "visibleDuringCue")
    }
    composition.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: video, in: parent)
    guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality), exporter.supportedFileTypes.contains(.mp4) else {
      throw AppError(message: "此视频不能导出为 MP4")
    }
    exporter.videoComposition = composition
    exporter.metadata = []
    exporter.shouldOptimizeForNetworkUse = true
    let output = try MediaBurnOutput()
    try await exporter.export(to: output.url, as: .mp4)
    try Task.checkCancellation()
    let result = AVURLAsset(url: output.url)
    let resultDuration = try await result.load(.duration).seconds
    let resultVideo = try await result.loadTracks(withMediaType: .video)
    let resultAudio = try await result.loadTracks(withMediaType: .audio)
    let playable = try await result.load(.isPlayable)
    let bytes = try output.url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    guard bytes > 0, resultDuration.isFinite, abs(resultDuration - duration.seconds) <= 0.15,
          resultVideo.count == 1, resultAudio.count == 1, playable else {
      throw AppError(message: "输出视频未通过时长、音轨或可播放性校验，未保留输出")
    }
    try Task.checkCancellation()
    return output
  }
}

@MainActor private struct MediaBurnView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  let request: MediaBurnRequest
  @State private var task: Task<Void, Never>?
  @State private var generation = UUID()
  @State private var cancelling = false
  @State private var output: MediaBurnOutput?
  @State private var error = ""
  var body: some View {
    NavigationStack {
      VStack(spacing: 20) {
        if let output {
          Label("带字幕视频已生成", systemImage: "checkmark.circle")
          ShareLink(item: output.url) { Label("分享 / 存储到文件", systemImage: "square.and.arrow.up") }
          Text("请先保存文件并核对字幕位置、同步与声音；关闭后临时输出将被清理。") .font(.caption).foregroundStyle(.secondary)
        } else if task != nil {
          ProgressView(cancelling ? "正在取消并清理临时文件" : "正在重新编码视频，请保持本页打开")
          Button("取消导出", role: .destructive) { cancel() }.disabled(cancelling)
        } else {
          if !error.isEmpty { Text(error).foregroundStyle(.red) }
          Button("开始生成视频") { start() }
        }
        Text("实验版：\(request.language.label) · 不修改原视频 · 不保证HDR或原始帧率保留。") .font(.caption).foregroundStyle(.secondary)
      }.padding().navigationTitle("内嵌字幕导出").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { cancel(); dismiss() } } }
        .interactiveDismissDisabled(task != nil)
        .onChange(of: phase) { _, value in if value == .background { cancel() } }
        .onDisappear { cancel() }
    }
  }
  private func start() {
    guard task == nil, output == nil else { return }
    error = ""; cancelling = false; let id = UUID(); generation = id
    task = Task {
      defer { if generation == id { task = nil; cancelling = false } }
      do {
        let completed = try await MediaBurnRenderer.render(request)
        try Task.checkCancellation()
        guard generation == id else { return }
        output = completed
      } catch {
        if generation == id, !Task.isCancelled { self.error = error.localizedDescription }
      }
    }
  }
  private func cancel() {
    if let task { task.cancel(); cancelling = true; error = "已取消导出，原文件未改变" }
    // Wait for the cancelled export to unwind before permitting another export.
  }
}
