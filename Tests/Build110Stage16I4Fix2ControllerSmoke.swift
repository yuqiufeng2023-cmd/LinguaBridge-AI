// Runs the exact LiveController with the existing Apple-platform mocks.
// Cluster D (fix2): target-validation failure must preserve the existing
// transcript/history and must not acquire the media worker or open a socket.
extension LiveController {
  @MainActor static func testValidationPreservesHistory() async {
    var count = 0
    func check(_ condition: Bool, _ label: String) { precondition(condition, label); count += 1 }
    let from = Language(id: "it-IT", name: "意大利语", english: "Italian")
    let arabic = Language(id: "ar", name: "阿拉伯语", english: "Arabic")
    let italian = Language(id: "it", name: "意大利语", english: "Italian")

    // Unsupported realtime-translate target: validation throws before any
    // owner acquisition, socket creation or caption mutation.
    let rejected = LiveController()
    rejected.sourceCaption.append("confirmed history")
    await rejected.start(backend: .openAI, model: "gpt-realtime-translate", key: "fixture-key",
      from: from, to: arabic, playback: false, custom: "", authorize: { true })
    check(!rejected.active, "rejected target does not activate")
    check(rejected.socket == nil && rejected.session == nil, "rejected target opens no socket")
    check(rejected.source == "confirmed history", "rejected target preserves transcript")
    check(!MediaWorkerGate.shared.isBusy, "rejected target acquires no media worker")
    check(!rejected.status.isEmpty && rejected.status != "等待麦克风权限 · 尚未开始录音", "rejected target reports the validation error")

    // Supported target but microphone permission denied: validation passes,
    // yet the old transcript still survives until a caption actually starts.
    AVAudioApplication.granted = false
    let denied = LiveController()
    denied.sourceCaption.append("confirmed history")
    await denied.start(backend: .openAI, model: "gpt-realtime-translate", key: "fixture-key",
      from: from, to: italian, playback: false, custom: "", authorize: { true })
    check(!denied.active, "permission denial does not activate")
    check(denied.socket == nil && denied.session == nil, "permission denial opens no socket")
    check(denied.source == "confirmed history", "permission denial preserves transcript")
    check(!MediaWorkerGate.shared.isBusy, "permission denial releases the media worker")

    print("PASS Fix2Controller: \(count) validation/history-preservation assertions; no network")
  }
}
@main struct Fix2ControllerSmoke { @MainActor static func main() async { await LiveController.testValidationPreservesHistory() } }
