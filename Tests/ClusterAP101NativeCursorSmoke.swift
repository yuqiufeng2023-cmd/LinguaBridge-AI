import Foundation

// P1-01 regression: native-mode segment emission must survive archive
// trimming. The emitter below mirrors LiveController.emitNativeSegment,
// which now uses the buffer's monotonic absolute offsets
// (unemittedText(since:)) instead of retained-window lengths. The
// legacy retained-offset algorithm emitted only 52 of 60 segments in
// the Chinese scenario below (red run before the fix): after
// trimArchive dropped the oldest archived lines, its guard stalled
// and later turns were lost. This test asserts every turn's text is
// emitted exactly once, in order, across character-limit trimming,
// byte-limit trimming, clear-screen, rotation offset save/restore,
// lagging emission, and credential replace.
@main struct ClusterAP101NativeCursorSmoke {
  // Mirrors the production emitNativeSegment algorithm.
  struct Emitter {
    var emitted = 0
    mutating func emit(_ buffer: LiveCaptionBuffer) -> String {
      let result = buffer.unemittedText(since: emitted)
      emitted = result.newOffset
      return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
  }

  static func chunk(_ unit: String, characters: Int, tag: Int) -> String {
    var text = ""
    while text.count < characters { text += unit }
    text = String(text.prefix(characters))
    return text + "<\(tag)>\n"
  }

  static func checkInvariant(_ buffer: LiveCaptionBuffer, _ label: String) {
    precondition(
      buffer.totalText.utf8.count == buffer.appendedBytes - buffer.droppedBytes,
      "\(label): absolute accounting invariant broken")
  }

  static func runScenario(
    unit: String, chunkCharacters: Int, turns: Int, label: String,
    makeBuffer: () -> LiveCaptionBuffer = { LiveCaptionBuffer() }
  ) {
    var buffer = makeBuffer()
    var emitter = Emitter()
    var expected: [String] = []
    var actual: [String] = []
    for turn in 0..<turns {
      let text = chunk(unit, characters: chunkCharacters, tag: turn)
      precondition(buffer.appendNative(text), "\(label): append rejected at turn \(turn)")
      checkInvariant(buffer, label)
      expected.append(text.trimmingCharacters(in: .whitespacesAndNewlines))
      if turn == turns / 3 { buffer.clearScreen() }
      if turn == turns / 2 {
        // Rotation: absolute offsets are preserved while buffers persist.
        let saved = emitter.emitted
        emitter = Emitter()
        emitter.emitted = saved
      }
      let segment = emitter.emit(buffer)
      if !segment.isEmpty { actual.append(segment) }
    }
    var mismatch = -1
    for i in 0..<min(actual.count, expected.count) where actual[i] != expected[i] { mismatch = i; break }
    precondition(
      actual == expected,
      "\(label): emitted \(actual.count) segments, expected \(expected.count); first mismatch at \(mismatch)")
    precondition(buffer.droppedBytes > 0, "\(label): scenario never trimmed the archive")
    print("PASS: P1-01 \(label): \(turns) turns emitted exactly once across archive trimming")
  }

  static func laggingScenario() {
    // Emission lags two turns behind while already-emitted history is
    // trimmed; the retained unemitted suffix must come back whole.
    var buffer = LiveCaptionBuffer(
      windowCharacterCap: 40, windowByteCap: 400,
      archiveCharacterCap: 100, archiveByteCap: 1000)
    var emitter = Emitter()
    for turn in 0..<10 {
      precondition(buffer.appendNative(chunk("你好世界。", characters: 27, tag: turn)))
      _ = emitter.emit(buffer)
    }
    precondition(buffer.droppedBytes > 0, "lagging: archive never trimmed")
    var expected = ""
    for turn in 10..<12 {
      let text = chunk("你好世界。", characters: 27, tag: turn)
      precondition(buffer.appendNative(text))
      expected += text
    }
    checkInvariant(buffer, "lagging")
    let segment = emitter.emit(buffer)
    precondition(
      segment == expected.trimmingCharacters(in: .whitespacesAndNewlines),
      "lagging: retained unemitted suffix not returned whole")
    precondition(emitter.emit(buffer).isEmpty, "lagging: duplicate emission")
    print("PASS: P1-01 lagging emission returns retained suffix exactly once")
  }

  static func replaceScenario() {
    // Credential replace: hidden text must never be emitted, and the
    // cursor must not stall afterwards.
    var buffer = LiveCaptionBuffer(
      windowCharacterCap: 40, windowByteCap: 400,
      archiveCharacterCap: 100, archiveByteCap: 1000)
    var emitter = Emitter()
    precondition(buffer.appendNative("第一句。\n"))
    precondition(emitter.emit(buffer) == "第一句。")
    precondition(buffer.appendNative("可能包含密钥的尾巴"))
    buffer.replace("[已隐藏可能包含密钥的字幕]")
    checkInvariant(buffer, "replace")
    precondition(emitter.emit(buffer).isEmpty, "replace: hidden text emitted")
    precondition(buffer.appendNative("新会话文本。\n"))
    precondition(emitter.emit(buffer) == "新会话文本。", "replace: cursor stalled after replace")
    print("PASS: P1-01 replace hides unemitted text without stalling the cursor")
  }

  static func main() {
    // Small caps: precise, fast trimming in both languages.
    runScenario(
      unit: "你好世界，这是同传测试。", chunkCharacters: 30, turns: 30,
      label: "Chinese small-cap",
      makeBuffer: {
        LiveCaptionBuffer(
          windowCharacterCap: 50, windowByteCap: 600,
          archiveCharacterCap: 120, archiveByteCap: 1500)
      })
    runScenario(
      unit: "Buongiorno, questo è un test. ", chunkCharacters: 30, turns: 30,
      label: "Italian small-cap",
      makeBuffer: {
        LiveCaptionBuffer(
          windowCharacterCap: 50, windowByteCap: 600,
          archiveCharacterCap: 120, archiveByteCap: 1500)
      })
    // Small byte caps: 1 grapheme = 25 UTF-8 bytes trips byte trimming.
    runScenario(
      unit: "👨‍👩‍👧‍👦", chunkCharacters: 6, turns: 30,
      label: "grapheme small byte-cap",
      makeBuffer: {
        LiveCaptionBuffer(
          windowCharacterCap: 500, windowByteCap: 100,
          archiveCharacterCap: 5000, archiveByteCap: 250)
      })
    laggingScenario()
    replaceScenario()
    // Production limits: Chinese 3 bytes/char, ~480k chars total.
    runScenario(unit: "你好世界，这是同传测试。", chunkCharacters: 8_000, turns: 60, label: "Chinese character-limit")
    // Production limits: Italian, same character-limit path.
    runScenario(unit: "Buongiorno, questo è un test di interpretazione. ", chunkCharacters: 8_000, turns: 60, label: "Italian character-limit")
    // Production limits: 80 turns x 1,000 graphemes = 2,000,000 bytes.
    runScenario(unit: "👨‍👩‍👧‍👦", chunkCharacters: 1_000, turns: 80, label: "grapheme byte-limit")
    print("PASS: P1-01 native cursor survives trimming, clear-screen, rotation restore, lag and replace")
  }
}
