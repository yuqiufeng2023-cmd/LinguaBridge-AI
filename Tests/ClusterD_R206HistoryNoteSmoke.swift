import Foundation

// Cluster D R2-06: the "历史已保存" note must be bound to the store's
// commit confirmation for the exact saveRevision. Failures (history off,
// disk rejection) stay retryable, and a stale completion never overwrites
// newer state.
@main struct ClusterD_R206HistoryNoteSmoke {
  static func main() {
    let cap = HistoryTools.maximumCuesPerEntry

    // A: history switched off — retryable failure, never "saved".
    var off = MediaHistorySaveState()
    off.fail(revision: 1, message: "历史保存已关闭，请在设置启用或直接导出字幕", currentRevision: 1)
    precondition(off.phase == .failed)
    precondition(off.note(maximumCuesPerEntry: cap).contains("可重试"))
    precondition(!off.note(maximumCuesPerEntry: cap).contains("已保存"))
    print("PASS R2-06 A: keepHistory=false yields retryable failure, no saved claim")

    // B: disk rejection after begin — saving note is not a saved claim,
    // failure is retryable, a late confirm cannot resurrect it.
    var disk = MediaHistorySaveState()
    disk.begin(revision: 2)
    precondition(disk.phase == .saving && disk.isSaving)
    precondition(disk.note(maximumCuesPerEntry: cap) == "正在保存历史…")
    disk.fail(revision: 2, message: "历史记录写入失败，请检查存储空间", currentRevision: 2)
    precondition(disk.phase == .failed && !disk.isSaving)
    precondition(disk.note(maximumCuesPerEntry: cap).contains("可重试"))
    disk.confirm(revision: 2, entryCount: 1, totalCues: 10, currentRevision: 2)
    precondition(disk.phase == .failed, "confirm after failure must be ignored")
    print("PASS R2-06 B: disk rejection stays failed and retryable")

    // C: revision changes — stale success never overwrites a newer
    // failure, stale failure never overwrites a newer success.
    var rev = MediaHistorySaveState()
    rev.begin(revision: 3)
    rev.noteEdited() // user edited while the save was in flight
    rev.confirm(revision: 3, entryCount: 1, totalCues: 5, currentRevision: 4)
    precondition(rev.phase == .idle, "stale confirm marked edited cues as saved")
    rev.begin(revision: 4)
    rev.fail(revision: 4, message: "写入失败", currentRevision: 4)
    precondition(rev.phase == .failed)
    rev.confirm(revision: 3, entryCount: 1, totalCues: 5, currentRevision: 4)
    precondition(rev.phase == .failed, "old success overwrote new failure")
    rev.begin(revision: 5)
    rev.confirm(revision: 5, entryCount: 1, totalCues: 5, currentRevision: 5)
    precondition(rev.phase == .saved && rev.isSaved)
    rev.fail(revision: 4, message: "写入失败", currentRevision: 5)
    precondition(rev.phase == .saved, "stale failure overwrote newer success")
    print("PASS R2-06 C: stale completions never overwrite newer state")

    // D: saved wording — multi-entry keeps the full legacy sentence,
    // single-entry confirms plainly; both only after confirmation.
    var multi = MediaHistorySaveState()
    precondition(multi.note(maximumCuesPerEntry: cap).isEmpty)
    multi.begin(revision: 7)
    precondition(!multi.note(maximumCuesPerEntry: cap).contains("已保存"))
    multi.confirm(revision: 7, entryCount: 3, totalCues: 9000, currentRevision: 7)
    precondition(multi.note(maximumCuesPerEntry: cap)
                 == "历史已保存全部 9000 条字幕，共 3 条记录（单条上限 \(cap) 条字幕）。")
    var single = MediaHistorySaveState()
    single.begin(revision: 1)
    single.confirm(revision: 1, entryCount: 1, totalCues: 42, currentRevision: 1)
    precondition(single.note(maximumCuesPerEntry: cap) == "历史已保存。")
    print("PASS R2-06 D: saved wording appears only after confirmation")

    // E: editing after a confirmed save clears the saved claim.
    single.noteEdited()
    precondition(single.phase == .idle && single.note(maximumCuesPerEntry: cap).isEmpty)
    print("PASS R2-06 E: edit clears the saved note")

    // F: begin is idempotent per revision and switches cleanly to a
    // newer revision; the superseded revision can no longer confirm.
    var again = MediaHistorySaveState()
    again.begin(revision: 2)
    again.begin(revision: 2)
    precondition(again.phase == .saving && again.revision == 2)
    again.begin(revision: 3)
    precondition(again.phase == .saving && again.revision == 3)
    again.confirm(revision: 2, entryCount: 1, totalCues: 1, currentRevision: 3)
    precondition(again.phase == .saving, "superseded revision confirmed")
    again.confirm(revision: 3, entryCount: 2, totalCues: 9, currentRevision: 3)
    precondition(again.phase == .saved && again.entryCount == 2 && again.totalCues == 9)
    print("PASS R2-06 F: begin idempotence and revision supersession")
  }
}
