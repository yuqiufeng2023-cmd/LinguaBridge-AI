import Foundation
@main struct Stage8OSmoke {
  static func main() {
    var pause = RegionBroadcastPauseState()
    precondition(!pause.paused && !pause.transition(to: false))
    for _ in 0..<1000 {
      precondition(pause.transition(to: true) && pause.paused)
      precondition(!pause.transition(to: true) && pause.paused)
      precondition(pause.transition(to: false) && !pause.paused)
      precondition(!pause.transition(to: false) && !pause.paused)
    }
    var stalled = LiveVideoProgressWatchdog(position: 100, uptime: 0)
    for i in 1..<30 { precondition(stalled.observe(position: i % 2 == 0 ? 99 : 100, uptime: Double(i))) }
    precondition(!stalled.observe(position: 100, uptime: 30))
    var moving = LiveVideoProgressWatchdog(position: 0, uptime: 0)
    for i in 1...86_400 { precondition(moving.observe(position: i * 1000, uptime: Double(i))) }
    precondition(moving.observe(position: 86_400_000, uptime: 86_429.999))
    precondition(!moving.observe(position: 86_400_000, uptime: 86_430))
    var advance = LiveVideoProgressWatchdog(position: 100, uptime: 100)
    precondition(advance.observe(position: 101, uptime: 129))
    precondition(advance.observe(position: 100, uptime: 158.99))
    precondition(!advance.observe(position: 101, uptime: 159))
    for bad in [Double.nan, .infinity, -1, 99] {
      var invalid = LiveVideoProgressWatchdog(position: 0, uptime: 100)
      precondition(!invalid.observe(position: 1, uptime: bad))
    }
    var invalid = LiveVideoProgressWatchdog(position: 0, uptime: .nan)
    precondition(!invalid.observe(position: 1, uptime: 100))
    print("PASS Stage 8O: 4000 pause/resume transition checks; monotonic stall boundary, oscillation, invalid clocks and 24 hours of simulated progressing playback")
  }
}
