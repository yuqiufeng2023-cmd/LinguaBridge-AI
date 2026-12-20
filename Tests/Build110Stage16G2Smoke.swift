import Foundation
@main struct Stage16G2Smoke {
  static func main() {
    var count = 0
    func check(_ actual: Bool, _ expected: Bool) { precondition(actual == expected); count += 1 }
    for offline in [false, true] {
      for setting in [false, true] {
        check(InterpreterOfflinePolicy.requiresOnDevice(appleOffline: offline, setting: setting), offline || setting)
      }
      for detected in [false, true] { for requested in [false, true] {
        check(InterpreterOfflinePolicy.speechDirection(appleOffline: offline, detected: detected, requested: requested), offline ? requested : detected)
      } }
      for current in [false, true] { for active in [false, true] {
        check(InterpreterOfflinePolicy.permits(capturedOffline: offline, currentOffline: current, active: active), active && offline == current)
      } }
    }
    print("PASS \(count) exhaustive offline route assertions")
  }
}
