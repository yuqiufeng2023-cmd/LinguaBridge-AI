import Foundation
@main struct Build110Stage11HSmoke {
  static func main() {
    typealias R = RegionVideoFrameRoute
    for w in [0.0, 1, 320, 1920, 1921, 3840, -1, 1.5, .nan, .infinity] {
      for h in [0.0, 1, 1080, 1920, 1921, -1, 1.5, .nan, .infinity] {
        for identity in [true, false] { for plain in [true, false] {
          let valid = identity && plain && [1.0,320,1920].contains(w) && [1.0,1080,1920].contains(h)
          precondition(R.eligible(width:w,height:h,identityTransform:identity,plainGeometry:plain) == valid)
        } }
      }
    }
    for i in -10_000...10_000 {
      let t = Double(i) / 1000
      precondition(R.validTime(requested:10,presented:10+t) == (abs(10-(10+t)) <= 1))
    }
    for t in [Double.nan,.infinity,-.infinity,-1] { precondition(!R.validTime(requested:t,presented:0) && !R.validTime(requested:0,presented:t)) }
    for i in 0..<20_000 {
      var route = R(direct:true)
      precondition(!route.observe(.missing) && route.misses == 1)
      precondition(!route.observe(.missing) && route.misses == 2)
      route.newEpoch(); precondition(route.direct && route.misses == 0)
      precondition(!route.observe(.missing)); precondition(!route.observe(.fresh) && route.misses == 0)
      var evidence = RegionVideoFrameEvidence()
      precondition(evidence.record(pts:10,uptime:10) == .newFrame)
      // A missed frame does not call record: no duplicate confirmation or lease renewal.
      precondition(!route.observe(.missing)); precondition(evidence.pts == 10)
      precondition(!route.observe(.missing)); precondition(!evidence.permits(playbackTime:12,uptime:12.1,playing:true))
      precondition(route.observe(i % 2 == 0 ? .missing : .invalid))
      evidence.reset(); precondition(evidence.pts == nil)
      route.newEpoch(); precondition(!route.direct && !route.observe(.fresh) && !route.observe(.invalid))
      var off = R(direct:false); precondition(!off.observe(.fresh) && !off.direct)
    }
    var immediate = R(direct:true); precondition(immediate.observe(.invalid) && !immediate.direct)
    print("PASS Stage 11H: 360 eligibility combinations, 20,001 timestamp inputs, nonfinite guards, 20,000 miss/seek/fresh/fallback/evidence cycles, irreversible fallback")
  }
}
