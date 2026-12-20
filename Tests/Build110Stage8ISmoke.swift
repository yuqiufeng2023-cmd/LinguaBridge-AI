import Foundation
@main struct Stage8ISmoke {
  static func main() {
    func fresh() -> RegionNativeCaptionAuthorization {
      let caption = RegionPiPCaption.make(sessionID: UUID(), expectedSource: "Ciao", currentSource: "Ciao", translation: "你好", frameAge: 0, uptime: 100)!
      return RegionNativeCaptionAuthorization(caption: caption)
    }
    var a = fresh()
    precondition(a.validate(at: 101, foreground: true, captureStopped: false))
    precondition(a.text(at: 102, foreground: true, captureStopped: false) == nil)
    precondition(!a.authorize(at: 103, foreground: true, captureStopped: false) && !a.revoked)
    precondition(a.authorize(at: 104, foreground: true, captureStopped: true))
    precondition(a.text(at: 105, foreground: true, captureStopped: true) == "你好")
    precondition(!a.authorize(at: 110, foreground: true, captureStopped: true))
    precondition(a.text(at: 119.999, foreground: true, captureStopped: true) == "你好")
    precondition(a.text(at: 120, foreground: true, captureStopped: true) == nil && a.revoked)
    precondition(!a.authorize(at: 110, foreground: true, captureStopped: true))
    for (foreground, stopped) in [(false,true),(true,false),(false,false)] {
      var b = fresh()
      precondition(b.authorize(at: 101, foreground: true, captureStopped: true))
      precondition(b.text(at: 102, foreground: foreground, captureStopped: stopped) == nil && b.revoked)
      precondition(b.text(at: 103, foreground: true, captureStopped: true) == nil)
    }
    for time in [99.0, 100.5, 120, .nan, .infinity] {
      var b = fresh()
      precondition(b.authorize(at: 101, foreground: true, captureStopped: true))
      precondition(!b.validate(at: time, foreground: true, captureStopped: true) && b.revoked)
    }
    var pending = fresh()
    precondition(!pending.validate(at: 101, foreground: false, captureStopped: false))
    precondition(!pending.authorize(at: 102, foreground: true, captureStopped: true))
    for _ in 0..<10000 {
      var b = fresh()
      precondition(b.authorize(at: 101, foreground: true, captureStopped: true))
      b.revoke(); b.revoke()
      precondition(b.revoked && b.text(at: 102, foreground: true, captureStopped: true) == nil)
      precondition(!b.authorize(at: 103, foreground: true, captureStopped: true))
    }
    print("PASS: Stage 8I explicit one-shot native authorization, pending capture stop, fixed deadline, foreground/capture/clock revocation, 10000 repeated close cycles")
  }
}
