import Foundation
@main struct Stage8NSmoke {
  static func main() {
    typealias P = RegionPiPStartPolicy
    for mask in 0..<64 {
      let b = (0..<6).map { mask & (1 << $0) != 0 }
      precondition(P.canRequest(prepared: b[0], starting: b[1], active: b[2], foreground: b[3], captureAllowed: b[4], possible: b[5], uptime: 100) == (b[0] && !b[1] && !b[2] && b[3] && b[4] && b[5]))
    }
    for mask in 0..<16 {
      let b = (0..<4).map { mask & (1 << $0) != 0 }
      precondition(P.canComplete(prepared: b[0], starting: b[1], foreground: b[2], captureAllowed: b[3], uptime: 101, deadline: 108) == b.allSatisfy { $0 })
    }
    func callback(_ time: Double, deadline: Double? = 108) -> Bool {
      P.canComplete(prepared: true, starting: true, foreground: true, captureAllowed: true, uptime: time, deadline: deadline)
    }
    precondition(!callback(99.99) && callback(100) && callback(107.999) && !callback(108) && !callback(109))
    precondition(!callback(.nan) && !callback(.infinity) && !callback(-1) && !callback(101, deadline: nil) && !callback(101, deadline: .infinity))
    for real in [false, true] {
      for active in [false, true] {
        precondition(P.closeInBackground(realCaption: real, systemConfirmedActive: active) == (real || !active))
      }
    }
    print("PASS Stage 8N: 64 start predicate combinations, 16 callback combinations, deadline boundaries, invalid clocks and four background policies")
  }
}
