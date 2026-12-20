import Foundation

@main struct Build110Stage5Smoke {
  static func main() throws {
    func rejects(_ cues: [MediaSubtitleCue], duration: Int = 1000, language: MediaSubtitleLanguage = .bilingual) {
      do { try MediaBurnPolicy.validate(cues, durationMS: duration, language: language); fatalError("accepted invalid burn request") }
      catch { }
    }
    let valid = MediaSubtitleCue(startMS: 0, endMS: 1000, original: "Buongiorno", translated: "你好")
    for language in MediaSubtitleLanguage.allCases { try MediaBurnPolicy.validate([valid], durationMS: 1000, language: language) }
    rejects([]); rejects([valid], duration: 0); rejects([valid], duration: -1); rejects([valid], duration: 1_800_001)
    rejects([valid], duration: Int.max); rejects([valid], duration: 999); rejects([valid, valid])
    var short = valid; short.endMS = 33; rejects([short]); short.endMS = 34; try MediaBurnPolicy.validate([short], durationMS: 1000, language: .translation)
    var incomplete = valid; incomplete.translated = "  "; rejects([incomplete]); rejects([incomplete], language: .translation)
    try MediaBurnPolicy.validate([incomplete], durationMS: 1000, language: .original)
    let many = (0..<601).map { MediaSubtitleCue(startMS: $0 * 1000, endMS: $0 * 1000 + 500, original: "Ciao", translated: "你好") }
    try MediaBurnPolicy.validate(Array(many.prefix(600)), durationMS: 1_800_000, language: .bilingual)
    rejects(many, duration: 1_800_000)
    // Existing sidecar export still accepts all 601, and is not constrained by burn policy.
    let srt = try MediaSubtitle.export(many, durationMS: 1_800_000, format: .srt, language: .bilingual)
    precondition(srt.contains("601\n"))
    let dimensions = [Double.nan, .infinity, -.infinity, -1, 0, 1, 2, 3, 10, 160, 320, 480, 720, 1080, 1081, 1920, 2160, 3840, 4096, 8192, 16384, 16385]
    var cases = 0
    for w in dimensions { for h in dimensions {
      let result = MediaBurnPolicy.renderSize(width: w, height: h)
      if let result {
        precondition(w.isFinite && h.isFinite && w >= 2 && h >= 2 && w <= 16384 && h <= 16384)
        precondition(result.width >= 2 && result.height >= 2 && result.width % 2 == 0 && result.height % 2 == 0)
        precondition(max(result.width,result.height) <= 1920 && min(result.width,result.height) <= 1080)
        precondition(Double(result.width) <= w && Double(result.height) <= h)
      } else if w.isFinite && h.isFinite && (2...16384).contains(w) && (2...16384).contains(h) {
        let scale = min(1, 1920 / max(w,h), 1080 / min(w,h))
        precondition(min(w,h) * scale < 2)
      }
      cases += 1
    } }
    let landscape = MediaBurnPolicy.renderSize(width: 3840, height: 2160)!
    let portrait = MediaBurnPolicy.renderSize(width: 2160, height: 3840)!
    precondition(landscape.width == 1920 && landscape.height == 1080 && portrait.width == 1080 && portrait.height == 1920)
    for ext in ["ogg", "OGG", "oga", "OPUS"] { precondition(MediaImportPolicy.hint(for: ext).contains("仅改扩展名无效")) }
    for ext in ["MKV", "webm", "avi"] { precondition(MediaImportPolicy.hint(for: ext).contains("MP4")) }
    for ext in ["mp4", "m4a", "wav", "", "pdf"] { precondition(MediaImportPolicy.hint(for: ext).contains("音轨")) }
    // Opus import policy: header sniffing, error classification, monotonic progress.
    var opusHeader = Data("OggS".utf8); opusHeader.append(Data(repeating: 0, count: 24)); opusHeader.append(Data("OpusHead".utf8))
    precondition(OpusImportPolicy.isOggOpus(header: opusHeader))
    precondition(!OpusImportPolicy.isOggOpus(header: Data()))
    precondition(!OpusImportPolicy.isOggOpus(header: Data("OggS".utf8)))
    precondition(!OpusImportPolicy.isOggOpus(header: Data(repeating: 0x41, count: 64)))
    var noMagic = Data("OggS".utf8); noMagic.append(Data(repeating: 0, count: 60))
    precondition(!OpusImportPolicy.isOggOpus(header: noMagic))
    var vorbis = Data("OggS".utf8); vorbis.append(Data(repeating: 0, count: 25)); vorbis.append(Data("\u{01}vorbis".utf8))
    precondition(!OpusImportPolicy.isOggOpus(header: vorbis))
    // OpusHead ending beyond the 64-byte window is not proof of format.
    var late = Data("OggS".utf8); late.append(Data(repeating: 0, count: 60)); late.append(Data("OpusHead".utf8))
    precondition(!OpusImportPolicy.isOggOpus(header: late))
    precondition(OpusImportPolicy.classify(code: OpusImportPolicy.opENotFormat) == .notOpusFormat)
    precondition(OpusImportPolicy.classify(code: OpusImportPolicy.opENotAudio) == .notOpusFormat)
    precondition(OpusImportPolicy.classify(code: OpusImportPolicy.opEBadHeader) == .badHeader)
    precondition(OpusImportPolicy.classify(code: OpusImportPolicy.opEVersion) == .badHeader)
    precondition(OpusImportPolicy.classify(code: OpusImportPolicy.opEImpl) == .unsupportedChannels)
    precondition(OpusImportPolicy.classify(code: OpusImportPolicy.opEBadTimestamp) == .corruptStream)
    precondition(OpusImportPolicy.classify(code: OpusImportPolicy.opHole) == .corruptStream)
    precondition(OpusImportPolicy.classify(code: -999) == .corruptStream)
    precondition(OpusImportPolicy.monotonicProgress(decoded: 50, total: 100, previous: 0) == 0.5)
    precondition(OpusImportPolicy.monotonicProgress(decoded: 10, total: 100, previous: 0.5) == 0.5)
    precondition(OpusImportPolicy.monotonicProgress(decoded: 200, total: 100, previous: 0) == 1)
    precondition(OpusImportPolicy.monotonicProgress(decoded: 0, total: 0, previous: 0.25) == 0.25)
    precondition(OpusImportPolicy.monotonicProgress(decoded: 10, total: -1, previous: 0.25) == 0.25)
    precondition(OpusImportPolicy.monotonicProgress(decoded: 10, total: 100, previous: .nan) == 0.1)
    var progress = 0.0
    for decoded in stride(from: Int64(0), through: 1000, by: 37) {
      let next = OpusImportPolicy.monotonicProgress(decoded: decoded, total: 1000, previous: progress)
      precondition(next >= progress && next <= 1)
      progress = next
    }
    precondition(progress == 999.0 / 1000.0)
    precondition(OpusImportPolicy.monotonicProgress(decoded: 1000, total: 1000, previous: progress) == 1)
    precondition(!OpusImportPolicy.failureHint.isEmpty)
    for failure in [OpusImportPolicy.Failure.notOpusFormat, .badHeader, .corruptStream, .unsupportedChannels, .writerFailed, .cancelled] {
      precondition(!failure.message.isEmpty)
    }
    precondition(MediaImportPolicy.hint(for: "opus") == OpusImportPolicy.failureHint)

    // P2-B segmented duration policy: no 2-hour total rejection; budgets
    // apply per 2-hour segment under a 7-day sanity bound.
    precondition(MediaSubtitle.segmentDurationMS == 7_200_000)
    precondition(MediaSubtitle.maximumDurationMS == 604_800_000)
    precondition(MediaSubtitle.segmentRanges(durationMS: 0).isEmpty)
    precondition(MediaSubtitle.segmentRanges(durationMS: -5).isEmpty)
    precondition(MediaSubtitle.segmentRanges(durationMS: 1000, segmentMS: 0).isEmpty)
    precondition(MediaSubtitle.segmentRanges(durationMS: 1000) == [0..<1000])
    precondition(MediaSubtitle.segmentRanges(durationMS: 7_200_000) == [0..<7_200_000])
    precondition(MediaSubtitle.segmentRanges(durationMS: 7_200_001) == [0..<7_200_000, 7_200_000..<7_200_001])
    let fiveHours = MediaSubtitle.segmentRanges(durationMS: 18_000_000)
    precondition(fiveHours.count == 3 && fiveHours[2] == 14_400_000..<18_000_000)
    precondition(fiveHours.allSatisfy { $0.count <= MediaSubtitle.segmentDurationMS })
    // 4001 cues spread across two segments validate; 4001 in one segment do not.
    let spread = (0..<4001).map { i -> MediaSubtitleCue in
      let start = i < 4000 ? i * 1000 : 7_200_000
      return MediaSubtitleCue(startMS: start, endMS: start + 500, original: "Ciao", translated: "你好")
    }
    try MediaSubtitle.validate(spread, durationMS: 7_201_000, requireTranslation: true)
    let crowded = (0..<4001).map { MediaSubtitleCue(startMS: $0 * 100, endMS: $0 * 100 + 50, original: "a", translated: "b") }
    do { try MediaSubtitle.validate(crowded, durationMS: 500_000); fatalError("per-segment cue cap not enforced") } catch { }
    // A cue in the third hour exports with its real timestamp (no 2h clamp).
    let lateCue = MediaSubtitleCue(startMS: 10_800_000, endMS: 10_801_000, original: "Tardi", translated: "晚了")
    let lateSRT = try MediaSubtitle.export([lateCue], durationMS: 10_802_000, format: .srt, language: .translation)
    precondition(lateSRT.contains("03:00:00,000 --> 03:00:01,000"))
    precondition(MediaSubtitle.clock(10_800_000) == "03:00:00,000")
    do { try MediaSubtitle.validate([valid], durationMS: 604_800_001); fatalError("7-day sanity bound not enforced") } catch { }

    // P2-B cue store: segment round-trip, update, count and clear.
    let storeDir = FileManager.default.temporaryDirectory.appendingPathComponent("p2b-store-" + UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: storeDir) }
    let store = try MediaCueStore(directory: storeDir)
    let segA = [MediaSubtitleCue(startMS: 0, endMS: 1000, original: "Uno", translated: "一"),
                MediaSubtitleCue(startMS: 1000, endMS: 2000, original: "Due", translated: "二")]
    let segB = [MediaSubtitleCue(startMS: 7_200_000, endMS: 7_201_000, original: "Tre", translated: "三")]
    try store.append(cues: segA); try store.append(cues: []); try store.append(cues: segB)
    precondition(store.segmentCount == 3 && store.count == 3)
    let loadedAll = try store.loadAll()
    precondition(loadedAll == segA + segB)
    let emptySegment = try store.loadSegment(1); let missingSegment = try store.loadSegment(9)
    precondition(emptySegment.isEmpty && missingSegment.isEmpty)
    var edited = segB[0]; edited.translated = "三（改）"
    let didUpdate = try store.update(edited)
    precondition(didUpdate)
    let afterEdit = try store.loadAll()
    precondition(afterEdit.last?.translated == "三（改）")
    let didUpdateMissing = try store.update(MediaSubtitleCue(startMS: 0, endMS: 1, original: "x", translated: "y"))
    precondition(!didUpdateMissing)
    let reopened = try MediaCueStore(directory: storeDir)
    let reopenedAll = try reopened.loadAll()
    precondition(reopened.count == 3 && reopenedAll.count == 3)
    try reopened.clear()
    let clearedAll = try reopened.loadAll()
    precondition(reopened.count == 0 && reopened.segmentCount == 0 && clearedAll.isEmpty)

    // P2-B language identification scoring and selection.
    precondition(MediaSubtitle.languageIDExcerpts(durationMS: 0).isEmpty)
    precondition(MediaSubtitle.languageIDExcerpts(durationMS: 15_000) == [0..<15_000])
    let excerpts = MediaSubtitle.languageIDExcerpts(durationMS: 600_000)
    precondition(excerpts.count == 3 && excerpts[0] == 0..<20_000 && excerpts[2] == 580_000..<600_000)
    precondition(excerpts.allSatisfy { $0.count <= 20_000 })
    let picked = MediaSubtitle.languageIDCandidates(supported: ["en-US", "it-IT", "zh-CN", "fr-FR"], preferred: ["zh-CN", "it-IT"])
    precondition(picked == ["zh-CN", "it-IT", "en-US", "fr-FR"])
    precondition(MediaSubtitle.languageIDCandidates(supported: ["en-US"], preferred: ["de-DE"]) == ["en-US"])
    precondition(MediaSubtitle.languageIDCandidates(supported: ["en-US", "it-IT"], preferred: [], limit: 1) == ["en-US"])
    func idCandidate(_ id: String, _ conf: Double, _ len: Int, _ match: Bool? = nil) -> MediaLanguageIDCandidate {
      MediaLanguageIDCandidate(localeID: id, averageConfidence: conf, textLength: len, naturalLanguageMatch: match)
    }
    precondition(MediaSubtitle.selectLanguageID([idCandidate("it-IT", 0.9, 200), idCandidate("en-US", 0.6, 200)]) == "it-IT")
    precondition(MediaSubtitle.selectLanguageID([idCandidate("it-IT", 0.2, 200)]) == nil)
    precondition(MediaSubtitle.selectLanguageID([idCandidate("it-IT", 0.9, 0)]) == nil)
    precondition(MediaSubtitle.selectLanguageID([]) == nil)
    // Natural-language mismatch penalizes enough to flip the winner.
    precondition(MediaSubtitle.selectLanguageID([idCandidate("it-IT", 0.8, 80, false), idCandidate("en-US", 0.6, 80, true)]) == "en-US")
    // Exact ties keep the earlier candidate.
    precondition(MediaSubtitle.selectLanguageID([idCandidate("it-IT", 0.7, 80), idCandidate("en-US", 0.7, 80)]) == "it-IT")
    precondition(MediaSubtitle.languageIDScore(idCandidate("it-IT", .nan, 80)) == 0)

    // P2-B caption style clamping.
    precondition(MediaCaptionStyle(position: .top, fontSize: 13, backgroundOpacity: 0.5).fontSize == 14)
    precondition(MediaCaptionStyle(position: .top, fontSize: 35, backgroundOpacity: 0.5).fontSize == 34)
    precondition(MediaCaptionStyle(position: .bottom, fontSize: 20, backgroundOpacity: -0.2).backgroundOpacity == 0)
    precondition(MediaCaptionStyle(position: .bottom, fontSize: 20, backgroundOpacity: 1.4).backgroundOpacity == 1)
    precondition(MediaCaptionStyle(position: .bottom, fontSize: .nan, backgroundOpacity: .infinity) == MediaCaptionStyle.standard)
    precondition(MediaCaptionStyle.positionKey == "mediaCaptionPosition")
    precondition(MediaCaptionStyle.fontSizeKey == "mediaCaptionFontSize")
    precondition(MediaCaptionStyle.opacityKey == "mediaCaptionOpacity")

    // P2-B interruption and route-change policy.
    precondition(MediaSubtitle.interruptionAction(wasPlaying: true, shouldResume: true) == .resume)
    precondition(MediaSubtitle.interruptionAction(wasPlaying: true, shouldResume: false) == .none)
    precondition(MediaSubtitle.interruptionAction(wasPlaying: false, shouldResume: true) == .none)
    precondition(MediaSubtitle.routeChangeAction(oldDeviceUnavailable: true, isPlaying: true) == .pause)
    precondition(MediaSubtitle.routeChangeAction(oldDeviceUnavailable: true, isPlaying: false) == .none)
    precondition(MediaSubtitle.routeChangeAction(oldDeviceUnavailable: false, isPlaying: true) == .none)

    // P2-B PiP caption layout geometry.
    precondition(MediaPiPLayout.scaledFontSize(renderWidth: 390, baseFontSize: 22) == 22)
    precondition(MediaPiPLayout.scaledFontSize(renderWidth: 780, baseFontSize: 22) == 44)
    precondition(MediaPiPLayout.scaledFontSize(renderWidth: 0, baseFontSize: 22) == 12)
    precondition(MediaPiPLayout.scaledFontSize(renderWidth: .nan, baseFontSize: 22) == 12)
    let bottomRect = MediaPiPLayout.captionRect(renderWidth: 1280, renderHeight: 720, position: .bottom, textHeight: 80)
    precondition(bottomRect.x > 0 && bottomRect.x + bottomRect.width < 1280)
    precondition(bottomRect.y + bottomRect.height <= 720 && bottomRect.height == 80)
    let topRect = MediaPiPLayout.captionRect(renderWidth: 1280, renderHeight: 720, position: .top, textHeight: 80)
    precondition(topRect.y < bottomRect.y && topRect.height == 80)
    let hugeRect = MediaPiPLayout.captionRect(renderWidth: 320, renderHeight: 180, position: .bottom, textHeight: 10_000)
    precondition(hugeRect.height <= 180 && hugeRect.y >= 0 && hugeRect.y + hugeRect.height <= 180)
    precondition(MediaPiPLayout.captionRect(renderWidth: -1, renderHeight: 720, position: .bottom, textHeight: 80).width == 0)
    print("PASS: P2-B segments, cue store, language ID, caption style, interruption, PiP layout")
    print("PASS: Stage 5 portable policy, \(cases) size combinations, portrait/landscape, cue/duration limits, frame boundaries, language validation, sidecar unchanged, format hints, opus import policy")
  }
}
