import Foundation

// R2-04 regression: absolute emission offsets must not drift when a
// grapheme cluster is split across streaming deltas. Swift's
// String.count counts extended grapheme clusters, which is not
// additive across arbitrary delta boundaries: "e" + U+0301 is two
// one-Character deltas but a single Character once joined. The fix
// accounts in UTF-8 bytes (additive), aligns emission ranges to
// grapheme boundaries via index(atUTF8Offset:rounding:), holds back
// the volatile last cluster until finalized or flushed, derives the
// credential floor from the retained text itself, and reports
// unemitted bytes lost to trimming instead of clamping silently.
// Red on grapheme accounting: combining second emission was [88,10]
// ("X\n"), losing U+0301 (769).
@main struct ClusterCR204GraphemeScalarSmoke {
  struct Emitter {
    var emitted = 0
    var reportedLoss = 0
    mutating func emitRaw(_ buffer: LiveCaptionBuffer, flush: Bool = false) -> String {
      let result = buffer.unemittedText(since: emitted, flush: flush)
      precondition(result.newOffset >= emitted, "offset moved backwards")
      emitted = result.newOffset
      reportedLoss += result.trimmedUnemittedBytes
      return result.text
    }
  }

  static func scalars(_ s: String) -> [UInt32] { s.unicodeScalars.map(\.value) }

  static func checkExact(_ actual: String, _ expected: String, _ label: String) {
    precondition(
      scalars(actual) == scalars(expected),
      "\(label): scalar mismatch actual=\(scalars(actual)) expected=\(scalars(expected))")
  }

  static func checkInvariant(_ buffer: LiveCaptionBuffer, _ label: String) {
    precondition(
      buffer.totalText.utf8.count == buffer.appendedBytes - buffer.droppedBytes,
      "\(label): UTF-8 accounting invariant broken")
  }

  // Cumulative emissions must always end on a grapheme boundary of
  // the stream (no split clusters in emitted segments).
  static func checkBoundary(_ cumulative: String, _ stream: String, _ label: String) {
    precondition(stream.hasPrefix(cumulative), "\(label): cumulative emission not a stream prefix")
    let rest = String(stream.dropFirst(cumulative.count))
    precondition(
      cumulative.count + rest.count == stream.count,
      "\(label): cumulative emission ends mid-grapheme")
  }

  // Feed frames with an emission after each, then flush; the joined
  // emissions must reproduce the stream exactly at grapheme-safe
  // boundaries.
  static func splitFrames(_ frames: [String], _ label: String) {
    var buffer = LiveCaptionBuffer()
    var emitter = Emitter()
    var stream = "", joined = ""
    for frame in frames {
      precondition(buffer.appendNative(frame), "\(label): append rejected")
      stream += frame
      joined += emitter.emitRaw(buffer)
      checkInvariant(buffer, label)
      checkBoundary(joined, stream, label)
    }
    joined += emitter.emitRaw(buffer, flush: true)
    checkExact(joined, stream, "\(label) reconstruction")
    precondition(emitter.emitRaw(buffer, flush: true).isEmpty, "\(label): duplicate emission")
    precondition(emitter.reportedLoss == 0, "\(label): unexpected reported loss")
    print("PASS: R2-04 \(label) emitted exactly once at grapheme boundaries")
  }

  static func combiningSplit() {
    // The volatile last cluster ("e") is held back, then emitted
    // whole once the combining mark and following text arrive.
    var buffer = LiveCaptionBuffer()
    var emitter = Emitter()
    precondition(buffer.appendNative("e"))
    checkExact(emitter.emitRaw(buffer), "", "combining hold-back")
    precondition(buffer.appendNative("\u{301}X\n"))
    checkExact(emitter.emitRaw(buffer), "e\u{301}X\n", "combining finalized")
    print("PASS: R2-04 combining mark split across deltas, last cluster held then emitted whole")
  }

  static func archiveTrimCombining() {
    var buffer = LiveCaptionBuffer(
      windowCharacterCap: 30, windowByteCap: 300,
      archiveCharacterCap: 60, archiveByteCap: 600)
    var emitter = Emitter()
    var stream = "", joined = ""
    for turn in 0..<40 {
      precondition(buffer.appendNative("e"))
      stream += "e"
      joined += emitter.emitRaw(buffer)
      let tail = "\u{301}字<\(turn)>\n"
      precondition(buffer.appendNative(tail))
      stream += tail
      joined += emitter.emitRaw(buffer)
      checkInvariant(buffer, "archive/trim")
      checkBoundary(joined, stream, "archive/trim")
      if turn == 20 { buffer.clearScreen() }
    }
    joined += emitter.emitRaw(buffer, flush: true)
    checkExact(joined, stream, "archive/trim reconstruction")
    precondition(emitter.reportedLoss == 0, "archive/trim: emitted-every-turn reported loss")
    precondition(buffer.droppedBytes > 0, "archive/trim: scenario never trimmed")
    print("PASS: R2-04 archive trimming with split combining marks reconstructs stream")
  }

  static func replaceHidesSplitGrapheme() {
    var buffer = LiveCaptionBuffer()
    var emitter = Emitter()
    precondition(buffer.appendNative("第一句。\n"))
    checkExact(emitter.emitRaw(buffer), "第一句。\n", "replace first")
    precondition(buffer.appendNative("e"))
    precondition(buffer.appendNative("\u{301}secret"))
    buffer.replace("[已隐藏可能包含密钥的字幕]")
    checkInvariant(buffer, "replace")
    precondition(emitter.emitRaw(buffer, flush: true).isEmpty, "replace: hidden text emitted")
    // Replace seam: a combining mark merging into the replacement's
    // last grapheme is part of the hidden grapheme (outward
    // expansion) and must not leak as a lone mark.
    precondition(buffer.appendNative("\u{301}"))
    precondition(emitter.emitRaw(buffer, flush: true).isEmpty, "replace seam: hidden grapheme fragment emitted")
    precondition(buffer.appendNative("新会话。\n"))
    checkExact(emitter.emitRaw(buffer), "新会话。\n", "replace resume")
    print("PASS: R2-04 credential replace hides split grapheme and seam fragment, emission resumes")
  }

  static func laggingTrimInCluster() {
    // Trim boundary lands inside combining-rich content while
    // emission lags: emitted text stays a grapheme-boundary suffix,
    // and emitted bytes + reported loss account for the stream.
    var buffer = LiveCaptionBuffer(
      windowCharacterCap: 20, windowByteCap: 200,
      archiveCharacterCap: 30, archiveByteCap: 300)
    var emitter = Emitter()
    var stream = ""
    for turn in 0..<30 {
      precondition(buffer.appendNative("e"))
      stream += "e"
      let tail = "\u{301}<\(turn)>\n"
      precondition(buffer.appendNative(tail))
      stream += tail
      checkInvariant(buffer, "lagging")
    }
    let emittedText = emitter.emitRaw(buffer, flush: true)
    precondition(!emittedText.isEmpty, "lagging: nothing emitted")
    precondition(
      emitter.reportedLoss > 0,
      "lagging: trimmed unemitted bytes must be reported, not silently clamped")
    precondition(
      emittedText.utf8.count + emitter.reportedLoss == stream.utf8.count,
      "lagging: emitted + reported loss must account for the whole stream")
    precondition(stream.hasSuffix(emittedText), "lagging: emitted text is not a stream suffix")
    let prefix = String(stream.dropLast(emittedText.count))
    precondition(
      prefix.count + emittedText.count == stream.count,
      "lagging: trim boundary split a grapheme")
    precondition(emitter.emitRaw(buffer, flush: true).isEmpty, "lagging: duplicate emission")
    print("PASS: R2-04 lagging trim inside clusters stays boundary-safe with reported loss")
  }

  static func alignmentHelper() {
    let text = "e\u{301}X\u{1F468}\u{200D}\u{1F469}\n"
    // Byte offsets: e=0..1, mark=1..3, X=3..4, man=4..8, ZWJ=8..11, woman=11..15, \n=15..16
    func bytes(_ index: String.Index) -> Int { text[..<index].utf8.count }
    precondition(bytes(LiveCaptionBuffer.index(atUTF8Offset: 1, in: text, rounding: .down)) == 0, "align down mid-cluster")
    precondition(bytes(LiveCaptionBuffer.index(atUTF8Offset: 1, in: text, rounding: .up)) == 3, "align up mid-cluster")
    precondition(bytes(LiveCaptionBuffer.index(atUTF8Offset: 3, in: text, rounding: .down)) == 3, "align exact boundary")
    precondition(bytes(LiveCaptionBuffer.index(atUTF8Offset: 9, in: text, rounding: .down)) == 4, "align down ZWJ")
    precondition(bytes(LiveCaptionBuffer.index(atUTF8Offset: 9, in: text, rounding: .up)) == 15, "align up ZWJ")
    precondition(bytes(LiveCaptionBuffer.index(atUTF8Offset: 16, in: text, rounding: .down)) == 16, "align end")
    precondition(bytes(LiveCaptionBuffer.index(atUTF8Offset: 999, in: text, rounding: .up)) == 16, "align clamp")
    print("PASS: R2-04 index(atUTF8Offset:rounding:) aligns both directions")
  }

  static func propertySplits() {
    // Enumerate every scalar-boundary two-frame split of tricky
    // strings; reconstruction must be exact and boundaries precise.
    let samples = [
      "e\u{301}X\n",
      "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\n",
      "\u{1F1EE}\u{1F1F9}中\n",
      "a\r\nb\n",
      "\u{1F44D}\u{1F3FD}!\n",
      "\u{2708}\u{FE0F}\n",
      "\u{1100}\u{1161}\u{11A8}\n",
      "1\u{FE0F}\u{20E3}\n",
    ]
    for (sampleIndex, sample) in samples.enumerated() {
      let scalarCount = sample.unicodeScalars.count
      for split in 0...scalarCount {
        let cut = sample.unicodeScalars.index(sample.unicodeScalars.startIndex, offsetBy: split)
        splitFrames(
          [String(sample[..<cut]), String(sample[cut...])],
          "property sample \(sampleIndex) split \(split)")
      }
    }
    print("PASS: R2-04 property test over all scalar-boundary splits")
  }

  static func main() {
    combiningSplit()
    splitFrames(["\u{1F468}", "\u{200D}\u{1F469}", "\u{200D}\u{1F467}\n"], "ZWJ emoji split")
    splitFrames(["\u{1F1E8}", "\u{1F1F3}中\n"], "regional indicators split")
    splitFrames(["a\r", "\nb\n"], "CRLF split")
    splitFrames(["\u{1F44D}", "\u{1F3FD}好\n"], "skin tone split")
    splitFrames(["\u{2708}", "\u{FE0F}飞\n"], "variation selector split")
    splitFrames(["\u{1100}", "\u{1161}", "\u{11A8}\n"], "Hangul jamo split")
    splitFrames(["e", "\u{301}", "\u{302}多\n"], "stacked combining marks split")
    archiveTrimCombining()
    replaceHidesSplitGrapheme()
    laggingTrimInCluster()
    alignmentHelper()
    propertySplits()
    print("PASS: R2-04 grapheme-split UTF-8 accounting smoke complete")
  }
}
