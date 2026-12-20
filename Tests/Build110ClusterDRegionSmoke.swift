import Foundation

// Cluster D (P2 region): behavioral tests for the pure PiP playback tracker
// (extracted from RegionPiPPreview.swift) and the cross-app language-support
// text (extracted from RegionCaptureView.swift). The tracker mirrors the
// AVPictureInPictureController delegate lifecycle; the host cross-app state
// must follow it instead of a hardcoded playing flag.
@main struct Build110ClusterDRegionSmoke {
  static func main() {
    var checks = 0
    func check(_ condition: Bool, _ label: String) { precondition(condition, label); checks += 1 }

    // Fresh tracker: nothing started, nothing flowing.
    var tracker = RegionPiPPlaybackTracker()
    check(!tracker.systemActive && !tracker.playing && !tracker.isFlowing && !tracker.terminated, "fresh tracker idle")
    check(RegionCrossAppCaptionState.derive(active: false, playing: tracker.isFlowing,
      sessionExists: false, ended: tracker.terminated, broadcast: nil) == .notStarted, "fresh tracker reads notStarted")

    // Prepare alone does not flow: the system has not started PiP yet.
    tracker.apply(.prepared)
    check(tracker.playing && !tracker.systemActive && !tracker.isFlowing, "prepared is not flowing")

    // System start: captions flow.
    tracker.apply(.didStart)
    check(tracker.systemActive && tracker.isFlowing, "didStart flows")
    check(RegionCrossAppCaptionState.derive(active: true, playing: tracker.isFlowing,
      sessionExists: true, ended: tracker.terminated, broadcast: .running) == .running, "flowing reads running")

    // System pause via setPlaying(false): host must read paused, not running.
    tracker.apply(.setPlaying(false))
    check(tracker.systemActive && !tracker.playing && !tracker.isFlowing, "system pause stops flow")
    check(RegionCrossAppCaptionState.derive(active: true, playing: tracker.isFlowing,
      sessionExists: true, ended: tracker.terminated, broadcast: .running) == .paused, "system pause reads paused")
    // Host inactive (app backgrounded) with a live broadcast session and a
    // paused PiP must still read paused, never running.
    check(RegionCrossAppCaptionState.derive(active: false, playing: tracker.isFlowing,
      sessionExists: true, ended: tracker.terminated, broadcast: .running) == .paused, "backgrounded paused PiP reads paused")

    // System resume.
    tracker.apply(.setPlaying(true))
    check(tracker.isFlowing, "system resume flows again")

    // User pause/resume through the in-app controls.
    tracker.apply(.userPause)
    check(!tracker.isFlowing && tracker.systemActive, "user pause stops flow")
    tracker.apply(.userPause)
    check(!tracker.isFlowing, "repeated user pause is stable")
    tracker.apply(.userResume)
    check(tracker.isFlowing, "user resume flows again")
    tracker.apply(.userResume)
    check(tracker.isFlowing, "repeated user resume is stable")

    // User controls before system start do nothing.
    var early = RegionPiPPlaybackTracker()
    early.apply(.prepared)
    early.apply(.userPause)
    check(early.playing && !early.isFlowing, "user pause before start ignored")
    early.apply(.userResume)
    check(early.playing && !early.isFlowing, "user resume before start ignored")

    // Close (willStop/didStop/failedToStart all funnel here): ended, and
    // late delegate events cannot resurrect the session.
    tracker.apply(.closed)
    check(!tracker.systemActive && !tracker.playing && !tracker.isFlowing && tracker.terminated, "closed terminates")
    check(RegionCrossAppCaptionState.derive(active: true, playing: tracker.isFlowing,
      sessionExists: true, ended: tracker.terminated, broadcast: .running) == .ended, "closed reads ended")
    tracker.apply(.didStart)
    tracker.apply(.setPlaying(true))
    tracker.apply(.prepared)
    check(tracker.terminated && !tracker.isFlowing, "late events cannot resurrect a closed session")

    // Failed start: prepared then closed without ever flowing.
    var failed = RegionPiPPlaybackTracker()
    failed.apply(.prepared)
    failed.apply(.closed)
    check(failed.terminated && !failed.isFlowing, "failed start terminates without flowing")

    // Cross-app language support text names the full supported range.
    let range = RegionCrossAppSupportText.supportRange
    for source in RegionDynamicApplePair.Source.allCases {
      check(range.contains(source.label), "support range names \(source.label)")
    }
    check(range.contains("简体中文") && range.contains("繁體中文"), "support range names both Chinese targets")
    check(range.contains("拉丁文字") && range.contains("不会自动替换"), "support range states the Latin-to-Chinese limit")

    // Unsupported-pair explanation names the current pair and the remedy.
    let unsupported = RegionCrossAppSupportText.unsupported(sourceName: "中文", targetName: "意大利语")
    check(unsupported.contains("中文") && unsupported.contains("意大利语"), "unsupported text names the current pair")
    check(unsupported.contains("拉丁文字") && unsupported.contains("中文"), "unsupported text states the supported direction")
    check(unsupported.contains("不会自动替换"), "unsupported text promises no silent substitution")

    // The supported set itself: Latin sources to Chinese only.
    check(RegionDynamicApplePair.resolve(source: "it-IT", target: "zh-CN") != nil, "Italian to Simplified supported")
    check(RegionDynamicApplePair.resolve(source: "zh-CN", target: "it-IT") == nil, "Chinese to Italian unsupported")
    check(RegionDynamicApplePair.resolve(source: "it-IT", target: "en-US") == nil, "Latin to Latin unsupported")

    print("PASS ClusterD region: \(checks) PiP-lifecycle and language-support assertions")
  }
}
