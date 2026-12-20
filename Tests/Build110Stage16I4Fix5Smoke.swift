import Foundation
private final class Audit: @unchecked Sendable {
  private let lock = NSLock()
  private var values: [String] = []
  func add(_ value: String) { lock.lock(); defer { lock.unlock() }; values.append(value) }
  var snapshot: [String] { lock.lock(); defer { lock.unlock() }; return values }
}
@main struct Fix5Smoke {
  static func main() {
    var checks = 0
    func check(_ condition: @autoclosure () -> Bool, _ label: String) {
      precondition(condition(), label); checks += 1
    }
    let log = Audit(), old = LiveCaptureLoss(), new = LiveCaptureLoss()
    let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0), drained = DispatchSemaphore(value: 0)
    let router = LiveCaptureRouter<Int, Int>(.init(loss: old) { frame, time in
      log.add("old:\(frame):\(time)"); entered.signal()
      precondition(release.wait(timeout: .now()+5) == .success)
      log.add("old finished")
    })
    DispatchQueue.global().async { router.route(1, 100); ended.signal() }
    check(entered.wait(timeout: .now()+5) == .success, "old admitted")
    router.replace(.init(loss: new) { frame, time in log.add("new:\(frame):\(time)") })
    old.closeInput { log.add("old drained"); drained.signal() }
    check(drained.wait(timeout: .now()) == .timedOut, "drain waits for admitted old callback")
    router.route(2, 200); router.route(3, 300)
    check(log.snapshot == ["old:1:100", "new:2:200", "new:3:300"], "new callbacks progress while old conversion still in flight")
    release.signal()
    check(ended.wait(timeout: .now()+5) == .success, "old callback finished")
    check(drained.wait(timeout: .now()+5) == .success, "old drained exactly after callback")
    check(log.snapshot.suffix(2) == ["old finished", "old drained"], "ordered old finalization")
    router.route(4, 400)
    check(log.snapshot.last == "new:4:400", "old closure does not consume new samples")
    new.cancelInput(); router.route(5, 500)
    check(log.snapshot.last == "new:4:400", "cancel closes admission immediately")
    router.clear(); router.route(6, 600)
    check(log.snapshot.last == "new:4:400", "removed tap cannot dispatch")
    let next = LiveCaptureLoss(), fresh = LiveCaptureRouter<Int, Int>(.init(loss: next) { frame, _ in log.add("fresh:\(frame)") })
    router.route(7, 700); fresh.route(8, 800)
    check(log.snapshot.last == "fresh:8" && !log.snapshot.contains("fresh:7"), "fresh router independent of stale tap")
    let ordered = Audit(), a = LiveCaptureLoss()
    let rotating = LiveCaptureRouter<Int, Int>(.init(loss: a) { frame, _ in ordered.add("0:\(frame)") })
    rotating.route(0, 0)
    var previous = a
    for i in 1...1000 {
      let current = LiveCaptureLoss()
      rotating.replace(.init(loss: current) { frame, _ in ordered.add("\(i):\(frame)") })
      previous.closeInput {}
      rotating.route(i, i)
      previous = current
    }
    rotating.clear(); rotating.route(1001, 1001)
    check(ordered.snapshot == (0...1000).map { "\($0):\($0)" }, "no duplicated, missing or misrouted frames across 1000 replacements")
    print("PASS Fix5: \(checks) assertions (one in-flight callback, cancellation, stale tap, 1000 replacements)")
  }
}
