import Foundation

@main struct Build110Stage16E6Smoke {
  static func main() {
    var count = 0
    func check(_ condition: @autoclosure () -> Bool, line: UInt = #line) {
      precondition(condition(), line: line); count += 1
    }
    let admission = OCRWorkAdmission()
    for _ in 0..<1000 {
      let first = admission.reserve()!
      check(admission.reserve() == nil)
      admission.abandon(first)
      let second = admission.reserve()!
      check(first != second); check(admission.lane(for: first) != admission.lane(for: second)); check(admission.reserve() == nil)
      admission.release(UUID()); check(admission.reserve() == nil)
      admission.release(first); admission.abandon(second)
      let third = admission.reserve()!; check(third != first)
      admission.release(first); check(admission.reserve() == nil)
      admission.release(second); admission.release(third)
    }
    for _ in 0..<100 {
      DispatchQueue.concurrentPerform(iterations: 32) { _ in
        if let ticket = admission.reserve() {
          Thread.sleep(forTimeInterval: 0.0001)
          admission.release(ticket)
        }
      }
      let a = admission.reserve()!
      check(admission.reserve() == nil); admission.release(a)
    }
    let values = [Int.min, -1, 0, 1, 2, 1800, 1920, 2048, 2049, 2160, 3840, 4096, 4097, 8192, 8193, Int.max]
    for w in values { for h in values {
      let expected = w >= 2 && h >= 2 && w <= 8192 && h <= 8192 && Double(w)*Double(h) <= 16_777_216
      for size in [-1, 0, 1, 96*1024*1024, 96*1024*1024+1, Int.max] {
        check(RegionBroadcastRasterBudget.allows(width:w,height:h,dataSize:size) == (expected && size >= 0 && size <= 96*1024*1024))
      }
      check(OCRRasterBudget.positionedAllowed(width:w,height:h) == (w >= 1 && h >= 1 && w <= 2048 && h <= 2048))
    }}
    check(OCRRasterBudget.sourceAllowed(width:8064,height:6048))
    check(!OCRRasterBudget.sourceAllowed(width:16384,height:16384))
    check(!OCRRasterBudget.sourceAllowed(width:.nan,height:100))
    check(!OCRRasterBudget.sourceAllowed(width:100,height:.infinity))
    check(!OCRRasterBudget.sourceAllowed(width:0,height:100))
    print("PASS Stage16E6: \(count) assertions (admission, concurrent drain, raster bounds)")
  }
}
