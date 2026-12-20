import Foundation

/// Pending recognized segments only. An in-flight translation is owned by the UI worker.
/// Never evict queued speech silently: a full queue refuses the new segment.
struct SegmentQueue {
  struct Segment: Equatable {
    let text: String
    let up: Bool
    var committedAt: TimeInterval? = nil
  }
  private var items: [Segment] = []
  private(set) var inFlight: Segment?
  private(set) var byteCount = 0
  let maxCount: Int
  let maxBytes: Int

  init(maxCount: Int = 24, maxBytes: Int = 128 * 1024) {
    self.maxCount = max(1, maxCount)
    self.maxBytes = max(1, maxBytes)
  }
  var count: Int { items.count }
  var isEmpty: Bool { items.isEmpty }

  @discardableResult
  mutating func enqueue(_ segment: Segment) -> Bool {
    let size = segment.text.utf8.count
    guard !segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      items.count < maxCount, size <= maxBytes - byteCount
    else { return false }
    items.append(segment)
    byteCount += size
    return true
  }
  mutating func dequeue() -> Segment? {
    guard !items.isEmpty else { return nil }
    let first = items.removeFirst()
    byteCount -= first.text.utf8.count
    return first
  }
  /// Keep ownership of the current segment until translation succeeds.
  mutating func beginNext() -> Segment? {
    guard inFlight == nil else { return nil }
    inFlight = dequeue()
    return inFlight
  }
  mutating func completeCurrent() { inFlight = nil }
  var unfinished: [Segment] { (inFlight.map { [$0] } ?? []) + items }
  mutating func removeAll() {
    inFlight = nil
    items.removeAll()
    byteCount = 0
  }
}
