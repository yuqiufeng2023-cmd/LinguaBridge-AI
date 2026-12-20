import Foundation
@main struct Smoke {
 static func main() {
  var checks = 0
  func check(_ condition: @autoclosure () -> Bool, _ why: String) { precondition(condition(), why); checks += 1 }
  let c = RegionCaptureConfig(id: UUID(), armedAt: 0, x: 0.1, y: 0.7, width: 0.8, height: 0.2, landscape: true, language: "it-IT", diagnosticsOnly: true, ocrDiagnostic: true)
  let r = CGRect(x: 0, y: 0, width: 1280, height: 720)
  let crop = RegionNativeOCRPolicy.crop(config: c, width: 1280, height: 720, bytes: 1280*720*4, contentRect: r, orientation: 1)
  check(crop != nil, "landscape crop")
  check(abs(crop!.minX - 128) < 0.001 && abs(crop!.minY - 72) < 0.001, "normalized crop coordinates")
  for orientation in UInt32(0)...9 {
   let result = RegionNativeOCRPolicy.crop(config: c, width: 1280, height: 720, bytes: 0, contentRect: r, orientation: orientation)
   check((result != nil) == (1...4).contains(orientation), "orientation rejection")
   let rotated = RegionNativeOCRPolicy.crop(config: c, width: 720, height: 1280, bytes: 0, contentRect: CGRect(x: 0, y: 0, width: 720, height: 1280), orientation: orientation)
   check((rotated != nil) == (5...8).contains(orientation), "rotation crop")
  }
  for bad in [CGRect.zero, CGRect.null, CGRect.infinite, CGRect(x: 1,y: 0,width: 1279,height: 720), CGRect(x: 0,y: 0,width: 640,height: 360)] {
   check(RegionNativeOCRPolicy.crop(config: c, width: 1280,height: 720,bytes: 0,contentRect: bad,orientation: 1) == nil,"reject ambiguous geometry")
  }
  check(RegionNativeOCRPolicy.crop(config: c,width: 1280,height: 720,bytes: Int.max,contentRect: r,orientation: 1) == nil,"byte budget")
  check(RegionNativeOCRPolicy.crop(config: c,width: Int.max,height: 720,bytes: 0,contentRect: r,orientation: 1) == nil,"dimension budget")
  for i in 0..<200 {
   let t = Double(i)*100 + 1
   var p = RegionNativeOCRPolicy()
   check(p.reserve(now:t,pts:1) == nil,"no authorization")
   p.activate()
   let a = p.reserve(now:t,pts:1)!
   check(p.reserve(now:t+1,pts:2) == nil,"one in flight")
   p.finish(UUID(),text:"Ciao",now:t+0.1)
   check(p.inFlight == a && p.completed == 0,"wrong ticket")
   p.finish(a,text:"Ciao",now:t+0.1)
   check(p.completed == 1 && !p.stable(now:t+0.1),"first frame")
   check(p.reserve(now:t+0.2,pts:2) == nil,"throttle")
   let b = p.reserve(now:t+1,pts:2)!
   p.finish(b,text:"Ciao",now:t+1.1)
   check(p.stable(now:t+1.1),"stable matching frame")
   check(!p.stable(now:t+5.01),"expiry")
   check(!p.stable(now:t),"clock rollback")
   p.rejectFrame(); check(!p.stable(now:t+1.1),"bad metadata invalidates cue")
   let d = p.reserve(now:t+2,pts:3)!
   p.finish(d,text:"Ciao",now:t+7)
   check(p.completed == 2 && !p.stable(now:t+7),"stale completion")
   let e = p.reserve(now:t+8,pts:4)!
   p.revoke(); check(p.inFlight == e && !p.stable(now:t+8),"retain work until drain")
   p.finish(e,text:"Ciao",now:t+8.1)
   check(p.inFlight == nil && p.completed == 2 && !p.stable(now:t+8.1),"discard revoked result")
   check(p.reserve(now:t+9,pts:5) == nil,"revoked cannot restart")
   var q = RegionNativeOCRPolicy(); q.activate()
   let f = q.reserve(now:t,pts:1)!
   q.finish(f,text:"LBPIP6E",now:t+0.1)
   let g = q.reserve(now:t+1,pts:2)!
   q.finish(g,text:"LBPIP6E",now:t+1.1)
   check(!q.stable(now:t+1.1),"overlay marker never stable")
   check(q.reserve(now:t+2,pts:2) == nil,"duplicate PTS")
   check(q.reserve(now:Double.nan,pts:3) == nil,"nonfinite clock")
  }
  print("PASS \(checks) native OCR policy assertions (portable)")
 }
}
