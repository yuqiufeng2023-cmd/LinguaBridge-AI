import Foundation

@main struct Build110Stage14ASmoke {
  static func main() {
    var caption = LiveCaptionBuffer()
    // One enormous composed character previously bypassed the character cap.
    let giant = "a" + String(repeating: "\u{0301}", count: 40_001)
    precondition(giant.count == 1 && giant.utf8.count > 80_000)
    precondition(!caption.appendNative(giant) && caption.full.isEmpty)
    precondition(!caption.appendNative("你好" + giant + "fine"))
    precondition(caption.full == "你好" && caption.visible == caption.full)
    caption = LiveCaptionBuffer()
    let emoji = "👨‍👩‍👧‍👦"
    let n = 80_000 / emoji.utf8.count
    // Overflow rolls into the archive instead of rejecting the delta.
    precondition(caption.appendNative(String(repeating: emoji, count: n + 1)))
    precondition(caption.full == String(repeating: emoji, count: n))
    precondition(caption.archived == emoji)
    precondition(caption.full.utf8.count <= 80_000)
    caption = LiveCaptionBuffer()
    for _ in 0..<2_000 { precondition(caption.appendNative("abcdefghij")) }
    precondition(caption.full.count == 20_000 && caption.appendNative("\n"))
    precondition(caption.full.count == 20_000 && caption.full.hasSuffix("\n"))
    precondition(caption.archived == "a" && caption.totalText.count == 20_001)
    caption = LiveCaptionBuffer()
    precondition(caption.appendNative("old")); caption.clearScreen(suppressUntilReset: true)
    precondition(caption.appendNative("新字幕") && caption.visible.isEmpty && caption.full == "old新字幕")
    // Event-boundary combining characters, normal Unicode, and long-session
    // overflow: the window never exceeds limits and archived + window
    // always reconstruct the full accepted stream.
    var checks = 0
    for token in ["a", "中", "é", "e\u{0301}", "👩🏽‍💻", "\u{0301}", "\r\n"] {
      var actual = LiveCaptionBuffer(), expected = ""
      for _ in 0..<100 {
        let chunk = String(repeating: token, count: 400)
        let success = actual.appendNative(chunk)
        precondition(success)
        precondition(actual.full.utf8.count <= 80_000 && actual.full.count <= 20_000)
        precondition(actual.visible == actual.full)
        expected += chunk
        precondition(actual.totalText == expected)
        checks += 1
      }
    }
    print("PASS Stage14A native dual caption bounds: \(checks) mixed Unicode iterations, giant grapheme, rolling archive, clear suppression")
    // 10 minutes of 10 ms chunks, no real-time sleep. Accounting must remain exact.
    let long = LiveCaptureLoss()
    for i in 0..<60_000 {
      precondition(long.beginInput())
      precondition(long.observeInput(sampleTime: Int64(i * 480), frames: 480, sampleRate: 48_000))
      long.recordCaptured(480); long.recordTransmitted(480); long.endInput()
    }
    let a = long.accounting
    precondition(a.inputFrames == 28_800_000 && a.captured == 28_800_000 && a.transmitted == a.captured && a.timestampDeviation == 0)
    for _ in 0..<1_000 {
      let failed = LiveCaptureLoss(), drain = DispatchSemaphore(value: 0)
      precondition(failed.beginInput()); failed.closeInput { drain.signal() }
      precondition(failed.mark("test failure") && !failed.mark("later failure"))
      failed.endInput()
      precondition(drain.wait(timeout: .now()) == .timedOut && failed.message == "test failure" && !failed.beginInput())
      let open = LiveCaptureLoss(); precondition(open.mark())
      DispatchQueue.concurrentPerform(iterations: 8) { _ in precondition(!open.beginInput()) }
      open.closeInput { drain.signal() }
      precondition(drain.wait(timeout: .now()) == .timedOut)
    }
    let good = LiveCaptureLoss(), drain = DispatchSemaphore(value: 0)
    precondition(good.beginInput()); good.closeInput { drain.signal() }; good.endInput()
    precondition(drain.wait(timeout: .now()) == .success && !good.beginInput())
    print("PASS Stage14A 60,000 simulated audio callbacks, 1,000 failure/drain checks and 8,000 blocked admissions; graceful stop preserved")
  }
}
