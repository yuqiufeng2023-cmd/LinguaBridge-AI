import XCTest
@testable import SegmentQueueCore
final class SegmentQueueTests: XCTestCase {
  func testOrderAndDirection() {
    var q = SegmentQueue()
    let a = SegmentQueue.Segment(text: "你好", up: true)
    let b = SegmentQueue.Segment(text: "Buongiorno", up: false)
    XCTAssertTrue(q.enqueue(a)); XCTAssertTrue(q.enqueue(b))
    XCTAssertEqual(q.dequeue(), a); XCTAssertEqual(q.dequeue(), b)
    XCTAssertTrue(q.isEmpty); XCTAssertNil(q.dequeue()); XCTAssertEqual(q.byteCount, 0)
  }
  func testFullQueueDoesNotEvict() {
    var q = SegmentQueue(maxCount: 2)
    XCTAssertTrue(q.enqueue(.init(text: "1", up: true)))
    XCTAssertTrue(q.enqueue(.init(text: "2", up: false)))
    XCTAssertFalse(q.enqueue(.init(text: "3", up: true)))
    XCTAssertEqual(q.dequeue()?.text, "1")
    XCTAssertTrue(q.enqueue(.init(text: "3", up: true)))
    XCTAssertEqual(q.dequeue()?.text, "2"); XCTAssertEqual(q.dequeue()?.text, "3")
  }
  func testUnicodeByteLimit() {
    var q = SegmentQueue(maxBytes: 6)
    XCTAssertTrue(q.enqueue(.init(text: "你好", up: true)))
    XCTAssertEqual(q.byteCount, 6)
    XCTAssertFalse(q.enqueue(.init(text: "a", up: false)))
    XCTAssertNotNil(q.dequeue()); XCTAssertEqual(q.byteCount, 0)
    XCTAssertFalse(q.enqueue(.init(text: "👋👋", up: true)))
  }
  func testCancelClearsAndCanReuse() {
    var q = SegmentQueue()
    XCTAssertTrue(q.enqueue(.init(text: "ciao", up: false)))
    q.removeAll(); XCTAssertTrue(q.isEmpty); XCTAssertEqual(q.byteCount, 0)
    XCTAssertTrue(q.enqueue(.init(text: "新会话", up: true)))
    XCTAssertEqual(q.dequeue()?.text, "新会话")
  }
  func testEmptySegmentsRejected() {
    var q = SegmentQueue()
    XCTAssertFalse(q.enqueue(.init(text: " \n\t", up: true)))
    XCTAssertFalse(q.enqueue(.init(text: "", up: false)))
    XCTAssertEqual(q.count, 0); XCTAssertEqual(q.byteCount, 0)
  }
  func testRepeatedUse() {
    var q = SegmentQueue(maxCount: 4, maxBytes: 32)
    for _ in 0..<1000 {
      for _ in 0..<4 { XCTAssertTrue(q.enqueue(.init(text: "ciao", up: true))) }
      XCTAssertFalse(q.enqueue(.init(text: "extra", up: true)))
      for _ in 0..<4 { XCTAssertEqual(q.dequeue()?.text, "ciao") }
      XCTAssertEqual(q.byteCount, 0)
    }
  }
  func testInFlightRemainsRecoverableUntilCompletion() {
    var q = SegmentQueue(maxCount: 2)
    let first = SegmentQueue.Segment(text: "prima", up: false)
    let second = SegmentQueue.Segment(text: "第二段", up: true)
    XCTAssertTrue(q.enqueue(first)); XCTAssertTrue(q.enqueue(second))
    XCTAssertEqual(q.beginNext(), first)
    XCTAssertNil(q.beginNext())
    XCTAssertEqual(q.unfinished, [first, second])
    q.completeCurrent()
    XCTAssertEqual(q.unfinished, [second])
    XCTAssertEqual(q.beginNext(), second)
    q.removeAll()
    XCTAssertTrue(q.unfinished.isEmpty)
    XCTAssertNil(q.inFlight)
  }
  func testInFlightDoesNotConsumePendingCapacity() {
    var q = SegmentQueue(maxCount: 1, maxBytes: 4)
    let a = SegmentQueue.Segment(text: "ciao", up: false)
    XCTAssertTrue(q.enqueue(a)); XCTAssertEqual(q.beginNext(), a)
    XCTAssertTrue(q.enqueue(a)); XCTAssertFalse(q.enqueue(a))
    XCTAssertEqual(q.unfinished, [a, a]); XCTAssertEqual(q.byteCount, 4)
  }
}
