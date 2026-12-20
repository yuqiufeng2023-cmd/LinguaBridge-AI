import Foundation

@main struct Stage16G4Smoke {
  static func main() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: dir) }
    let manualURL = dir.appendingPathComponent("manual")
    let autoURL = dir.appendingPathComponent("auto")
    var clock = Date().addingTimeInterval(2)
    let manual = ScreenshotInboxStorage(file: manualURL, now: { clock })
    let auto = ScreenshotInboxStorage(file: autoURL, now: { clock })
    var n = 0
    func check(_ condition: Bool, _ label: String) { precondition(condition, label); n += 1 }
    func rejects(_ label: String, _ action: () throws -> Void) {
      do { try action(); preconditionFailure("accepted \(label)") } catch { n += 1 }
    }
    let a = Data([1, 2, 3]), b = Data([4, 5, 6, 7])
    check(!manual.hasImage, "starts empty")
    try manual.put(a); try auto.put(b)
    check(manual.hasImage && auto.hasImage, "independent slots")
    rejects("manual overwrite") { try manual.put(b) }
    rejects("auto overwrite") { try auto.put(a) }
    let first = try manual.peek()!, automatic = try auto.peek()!
    check(first.data == a && automatic.data == b, "no overwrite")
    check(try manual.peek()!.identity == first.identity, "peek does not consume")
    check(manual.hasImage, "cancel before ack preserves disk")
    let reopened = ScreenshotInboxStorage(file: manualURL, now: { clock })
    check(try reopened.peek()!.data == a, "view recreation preserves file")
    check(auto.claimAutomaticAttempt(automatic), "first automatic attempt")
    check(!auto.claimAutomaticAttempt(automatic), "second automatic attempt denied")
    let autoReopened = ScreenshotInboxStorage(file: autoURL, now: { clock })
    check(!autoReopened.claimAutomaticAttempt(automatic), "attempt suppression persists across recreation")
    check(autoReopened.markConfirmedAttempt(automatic), "explicit confirmation allowed")
    check(try autoReopened.acknowledge(automatic), "consume before translation")
    check(!auto.hasImage && !auto.claimAutomaticAttempt(automatic), "no repeat after consume")
    check(try !auto.acknowledge(automatic), "duplicate acknowledgement denied")
    try auto.put(a)
    let fresh = try auto.peek()!
    check(auto.claimAutomaticAttempt(fresh), "new screenshot resets marker")
    check(try !auto.acknowledge(automatic), "stale ticket cannot delete new image")
    check(try auto.peek()!.data == a, "fresh image intact")
    check(try manual.acknowledge(first), "manual ack after OCR")
    check(!manual.hasImage, "manual consumed")
    rejects("empty file") { try manual.put(Data()) }
    rejects("oversized file") { try manual.put(Data(count: OCRPhotoImport.screenshotLimit + 1)) }
    try manual.put(a)
    let old = try manual.peek()!
    try fm.setAttributes([.modificationDate: clock.addingTimeInterval(-601)], ofItemAtPath: manualURL.path)
    check(!manual.hasImage, "expired file purged")
    try manual.put(b)
    check(try !manual.acknowledge(old), "expired generation cannot remove replacement")
    check(try manual.peek()!.data == b, "replacement retained")
    try fm.setAttributes([.modificationDate: clock.addingTimeInterval(60)], ofItemAtPath: manualURL.path)
    rejects("future timestamp") { _ = try manual.peek() }
    rejects("unknown timestamp overwrite") { try manual.put(a) }
    check(fm.fileExists(atPath: manualURL.path), "future file preserved")
    clock = clock.addingTimeInterval(61)
    let retry = try manual.peek()!
    check(retry.data == b, "clock restored")
    check(try manual.acknowledge(retry), "restored file acknowledged")
    try fm.createSymbolicLink(at: manualURL, withDestinationURL: autoURL)
    rejects("symbolic link") { _ = try manual.peek() }
    rejects("symbolic link overwrite") { try manual.put(a) }
    try fm.removeItem(at: manualURL)
    // Real file replacement with identical size and modification date still cannot
    // be consumed by an old ticket: inode and exact byte comparison are checked.
    try manual.put(a)
    let prior = try manual.peek()!
    try Data([8, 8, 8]).write(to: manualURL, options: .atomic)
    try fm.setAttributes([.modificationDate: prior.identity.modified], ofItemAtPath: manualURL.path)
    check(try !manual.acknowledge(prior), "replacement same timestamp and length")
    check(try manual.peek()!.data == Data([8,8,8]), "replacement stays")
    let replaced = try manual.peek()!
    check(try manual.acknowledge(replaced), "new ticket accepted")
    // Manual confirmation itself also marks the attempt, even if auto was off.
    check(try auto.acknowledge(fresh), "clear previous automatic")
    try auto.put(b)
    let confirmed = try auto.peek()!
    check(auto.markConfirmedAttempt(confirmed), "manual confirmation persisted")
    check(!auto.claimAutomaticAttempt(confirmed), "no automatic retry after confirmation cancelled")
    check(try auto.peek()!.data == b, "unsubmitted confirmation retained")
    // Cross-product of result attribution and consolidated text snapshot decisions.
    let providers = Provider.presets
    let p = providers[0]
    let base = ScreenResultRoute(mode: "full", sourceID: "it-IT", targetID: "zh-CN", selection: p.id.uuidString, engine: .cloud(p), positioned: true, crop: nil, custom: "")
    for mode in ["full", "shortcut", "region"] {
      for source in ["it-IT", "en-US"] {
        for target in ["zh-CN", "it-IT"] {
          for engine: FeatureTranslationEngine? in [.cloud(p), .apple, nil] {
            for positioned in [false, true] {
              for custom in ["", "formal"] {
                let other = ScreenResultRoute(mode: mode, sourceID: source, targetID: target, selection: p.id.uuidString, engine: engine, positioned: positioned, crop: nil, custom: custom)
                check(base.permits(current: other, available: true) == (base == other), "route attribution")
                check(!base.permits(current: other, available: false), "inactive never publishes")
              }
            }
          }
        }
      }
    }
    var changed = p; changed.model += "-changed"
    let changedModel = ScreenResultRoute(mode: "full", sourceID: "it-IT", targetID: "zh-CN", selection: p.id.uuidString, engine: .cloud(changed), positioned: true, crop: nil, custom: "")
    check(!base.permits(current: changedModel, available: true), "changed model rejects old result")
    let changedSelection = ScreenResultRoute(mode: "full", sourceID: "it-IT", targetID: "zh-CN", selection: "", engine: .cloud(p), positioned: true, crop: nil, custom: "")
    check(!base.permits(current: changedSelection, available: true), "changed selection rejects old result")
    let cropA = ScreenCropRegion(width: 0.9, height: 0.16, horizontal: 0.5, vertical: 0.82)
    let cropB = ScreenCropRegion(width: 0.8, height: 0.16, horizontal: 0.5, vertical: 0.82)
    let regionA = ScreenResultRoute(mode: "region", sourceID: "it-IT", targetID: "zh-CN", selection: "apple-offline", engine: .apple, positioned: false, crop: cropA, custom: "")
    let regionB = ScreenResultRoute(mode: "region", sourceID: "it-IT", targetID: "zh-CN", selection: "apple-offline", engine: .apple, positioned: false, crop: cropB, custom: "")
    check(regionA.permits(current: regionA, available: true), "valid crop route")
    check(!regionA.permits(current: regionB, available: true), "changed crop rejects old result")
    let invalid = ScreenResultRoute(mode: "full", sourceID: "it-IT", targetID: "it-IT", selection: p.id.uuidString, engine: .cloud(p), positioned: true, crop: nil, custom: "")
    check(!invalid.permits(current: invalid, available: true), "same language invalid route")
    let oldText = TextTranslationSnapshot(input: "ciao", sourceID: "it-IT", targetID: "zh-CN")
    let reverse = TextTranslationSnapshot(input: "你好", sourceID: "zh-CN", targetID: "it-IT")
    let sameInput = TextTranslationSnapshot(input: "ciao", sourceID: "zh-CN", targetID: "it-IT")
    let empty = TextTranslationSnapshot(input: "  ", sourceID: "zh-CN", targetID: "it-IT")
    check(TextSnapshotTransition.shouldSchedule(old: oldText, next: reverse, confirmedSwap: reverse), "swap translation schedules once")
    check(TextSnapshotTransition.shouldSchedule(old: oldText, next: sameInput, confirmedSwap: sameInput), "equal text confirmed swap")
    check(!TextSnapshotTransition.shouldSchedule(old: oldText, next: sameInput, confirmedSwap: nil), "manual language picker does not silently submit")
    check(!TextSnapshotTransition.shouldSchedule(old: oldText, next: sameInput, confirmedSwap: reverse), "stale swap ignored")
    check(!TextSnapshotTransition.shouldSchedule(old: oldText, next: empty, confirmedSwap: empty), "empty swap not sent")
    check(TextSnapshotTransition.shouldSchedule(old: oldText, next: reverse, confirmedSwap: nil), "normal input edit schedules")
    print("PASS Stage16G4: \(n) file and production route/transition assertions")
  }
}
