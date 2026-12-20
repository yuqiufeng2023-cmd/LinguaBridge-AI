import Foundation

// Cluster D: behavioral tests for the media seek/drain state machine.
// Drives MediaSeekState (the pure model of MediaLiveJob.seek/stop/
// handleInterruptionEnded in LiveVideoAudio.swift) through actual
// seek/drain/repeated-drag sequences and verifies caption resync via
// MediaSubtitle.cueAt after a mid-playback drag.
@main struct Build110ClusterDSeekSmoke {
  static func main() {
    var checks = 0
    func check(_ condition: Bool, _ label: String) { precondition(condition, label); checks += 1 }

    let duration = 60_000
    let cues = [
      MediaSubtitleCue(startMS: 0, endMS: 10_000, original: "one", translated: "一"),
      MediaSubtitleCue(startMS: 10_000, endMS: 20_000, original: "two", translated: "二"),
      MediaSubtitleCue(startMS: 30_000, endMS: 40_000, original: "four", translated: "四"),
    ]
    func caption(at ms: Int) -> String? { MediaSubtitle.cueAt(in: cues, atMS: ms)?.translated }

    // Seek while paused: plain position selection, no restart, caption cleared.
    var paused = MediaSeekState()
    check(paused.seek(toMS: 35_000, durationMS: duration) == .positionSet(35_000), "paused seek sets position")
    check(paused.positionMS == 35_000 && paused.requestedPosition == 35_000, "paused seek records target")
    check(paused.pendingSeekMS == nil && !paused.running && !paused.draining, "paused seek leaves no pending work")
    check(paused.captionCleared, "paused seek clears caption for resync")

    // Clamping and guards.
    var clamp = MediaSeekState()
    check(clamp.seek(toMS: -5_000, durationMS: duration) == .positionSet(0), "seek clamps below zero")
    check(clamp.seek(toMS: 999_999, durationMS: duration) == .positionSet(duration), "seek clamps to duration")
    var opening = MediaSeekState()
    opening.setOpening(true)
    check(opening.seek(toMS: 1_000, durationMS: duration) == .ignored, "seek ignored while opening")
    check(opening.seek(toMS: 1_000, durationMS: 0) == .ignored, "seek ignored without duration")
    check(opening.positionMS == 0 && opening.pendingSeekMS == nil, "ignored seek mutates nothing")

    // Seek during playback with no retiring worker: immediate restart at target.
    var playing = MediaSeekState()
    playing.startRunning()
    playing.setWorkerRetiring(false)
    check(playing.seek(toMS: 12_000, durationMS: duration) == .restart(12_000), "playing seek restarts immediately")
    check(playing.pendingSeekMS == nil && playing.requestedPosition == 12_000 && playing.positionMS == 12_000, "restart consumes pending seek")
    check(playing.running && playing.captionCleared, "restart keeps running with cleared caption")
    // Caption resync after the drag: new position shows the cue covering it.
    check(caption(at: playing.positionMS) == "二", "caption resyncs to dragged position")
    check(caption(at: 25_000) == nil, "caption gap stays empty after seek")

    // Seek during playback with a retiring worker: queued until drain completes.
    var draining = MediaSeekState()
    draining.startRunning()
    draining.setWorkerRetiring(true)
    check(draining.seek(toMS: 5_000, durationMS: duration) == .queued(5_000), "seek during drain queues")
    check(draining.draining && draining.pendingSeekMS == 5_000 && !draining.running, "queued seek waits for drain")
    // Repeated drags during the drain: the latest target wins, earlier ones never restart.
    check(draining.seek(toMS: 32_000, durationMS: duration) == .queued(32_000), "second drag overwrites pending")
    check(draining.seek(toMS: 38_000, durationMS: duration) == .queued(38_000), "third drag overwrites pending")
    check(draining.pendingSeekMS == 38_000 && draining.positionMS == 38_000 && draining.requestedPosition == 38_000, "latest drag is the only pending target")
    check(draining.drainCompleted() == .restart(38_000), "drain completion restarts at latest target")
    check(draining.pendingSeekMS == nil && draining.running && !draining.draining, "drain completion consumes pending exactly once")
    check(draining.drainCompleted() == .none, "second drain completion is a no-op")
    check(caption(at: draining.positionMS) == "四", "caption resyncs after drain restart")

    // Drain completing with nothing queued: no restart.
    var idle = MediaSeekState()
    idle.startRunning()
    idle.setWorkerRetiring(true)
    idle.stop()
    check(idle.draining, "stop with retiring worker drains")
    check(idle.drainCompleted() == .none && !idle.running, "empty drain does not restart")

    // Stop without a retiring worker: no drain, position preserved for resume.
    var plain = MediaSeekState()
    plain.startRunning()
    plain.setWorkerRetiring(false)
    plain.stop()
    check(!plain.draining && !plain.running, "stop without worker does not drain")
    check(plain.resumeAfterInterruption(currentPositionMS: 0) == .restart(0), "interruption resume restarts immediately without drain")

    // Interruption resume: restarts at the paused position; during a drain it queues.
    var resumed = MediaSeekState()
    resumed.startRunning()
    check(resumed.seek(toMS: 15_000, durationMS: duration) == .queued(15_000), "playing seek queues behind retiring worker")
    check(resumed.drainCompleted() == .restart(15_000), "drain restart lands at seek target")
    resumed.stop()
    check(resumed.resumeAfterInterruption(currentPositionMS: 15_000) == .queued(15_000), "interruption resume queues behind the drain")
    check(resumed.drainCompleted() == .restart(15_000), "queued resume restarts at position after drain")
    check(resumed.running && resumed.pendingSeekMS == nil, "resume consumes its pending seek")
    var resumedDrain = MediaSeekState()
    resumedDrain.startRunning()
    resumedDrain.setWorkerRetiring(true)
    resumedDrain.stop()
    check(resumedDrain.resumeAfterInterruption(currentPositionMS: 0) == .queued(0), "interruption resume queues during drain")
    check(resumedDrain.drainCompleted() == .restart(0), "queued resume restarts after drain")

    // A drag queued during the drain survives an interruption-ended that
    // arrives before the drain completes (regression: the old code
    // overwrote the queued target with the interruption position).
    var dragSurvives = MediaSeekState()
    dragSurvives.startRunning()
    check(dragSurvives.seek(toMS: 40_000, durationMS: duration) == .queued(40_000), "drag queues behind retiring worker")
    check(dragSurvives.resumeAfterInterruption(currentPositionMS: 12_000) == .queued(40_000), "interruption resume keeps the queued drag target")
    check(dragSurvives.drainCompleted() == .restart(40_000), "drain restarts at the drag target, not the interruption position")

    // A seek queued during drain, then close: pending work is dropped.
    var closed = MediaSeekState()
    closed.startRunning()
    closed.setWorkerRetiring(true)
    _ = closed.seek(toMS: 9_000, durationMS: duration)
    closed.close()
    check(closed.pendingSeekMS == nil && closed.drainCompleted() == .none, "close drops queued seek")

    print("PASS ClusterD seek: \(checks) behavioral assertions (seek/drain/repeated drag/caption resync)")
  }
}
