import Foundation
@main struct Smoke {
  static func main() {
    var count = 0
    func check(_ condition: @autoclosure () -> Bool, _ label: String) {
      precondition(condition(), label); count += 1
    }
    // Screen-only admission must reject every camera or microphone selection.
    for microphone in [false, true] {
      for camera in [false, true] {
        check(RegionNativeCaptureAdmission.permits(microphoneEnabled: microphone, cameraEnabled: camera) == (!microphone && !camera),
          "screen-only picker consent")
      }
    }
    for _ in 0..<100 {
      let id = UUID(), old = UUID()
      var state = RegionNativeProbeLifecycle()
      check(state.begin(id), "begin"); check(!state.begin(old), "no parallel picker")
      check(!state.selected(old), "old selection"); state.pickerEnded(old); check(state.phase == .picking, "old cancel")
      check(state.requestStop() == .dismissPicker, "cancel picker"); check(state.phase == .idle, "picker idle")
      check(!state.selected(id), "late picker")
      check(state.begin(id), "reopen"); check(state.selected(id), "select"); check(!state.selected(id), "duplicate selection")
      check(state.requestStop() == .waitForStart, "stop during startup"); check(state.requestStop() == .waitForStart, "repeat stop")
      check(state.startReturned(old, success: true) == .none, "old completion"); check(state.startReturned(id, success: true) == .stopStream, "drain start")
      check(state.phase == .stopping && !state.begin(old), "stop owns stream"); state.systemEnded(id); check(state.phase == .stopping, "terminal callback must drain stop")
      state.stopReturned(id, confirmed: false); check(state.phase == .idle, "terminal plus stop exit")
      check(state.begin(id) && state.selected(id), "next start"); state.systemEnded(id); check(state.phase == .starting && state.stopPending, "terminal during startup")
      check(state.startReturned(id, success: false) == .stopStream, "drain failed start"); state.stopReturned(id, confirmed: false); check(state.phase == .idle, "confirmed terminal")
      check(state.begin(id) && state.selected(id), "normal start"); check(state.startReturned(id, success: true) == .none, "running"); check(state.phase == .running, "run")
      state.systemEnded(old); check(state.phase == .running, "stale stream end"); check(state.requestStop() == .stopStream, "stop"); state.stopReturned(old, confirmed: true); check(state.phase == .stopping, "stale stop")
      state.stopReturned(id, confirmed: false); check(state.phase == .quarantined && !state.begin(old), "quarantine"); check(state.requestStop() == .none, "no duplicate stop"); state.systemEnded(id); check(state.phase == .idle, "terminal releases quarantine")
      check(state.begin(old) && state.selected(old), "new identity"); check(state.startReturned(old, success: true) == .none, "running again"); state.systemEnded(id); check(state.phase == .running, "old session cannot clear new"); state.systemEnded(old); check(state.phase == .idle, "system stop")
      check(state.begin(id), "picker cancel"); state.pickerEnded(id); check(state.phase == .idle && state.ticket == nil, "reset")
    }
    print("PASS \(count) native probe lifecycle assertions (portable)")
  }
}
