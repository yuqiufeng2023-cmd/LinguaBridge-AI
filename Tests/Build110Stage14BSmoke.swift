import Foundation

private final class WeakObservation<T: AnyObject> {
  weak var value: T?
  init(_ value: T?) { self.value = value }
}

private final class FakePCM {
  let capacity: UInt32
  var length = 0
  let bytes: UnsafeMutablePointer<UInt8>
  init(_ capacity: UInt32) {
    self.capacity = capacity
    bytes = .allocate(capacity: Int(capacity) * 2)
    bytes.initialize(repeating: 0, count: Int(capacity) * 2)
  }
  deinit { bytes.deinitialize(count: Int(capacity) * 2); bytes.deallocate() }
  func snapshot() -> Data { Data(bytes: bytes, count: length * 2) }
}

@main struct Build110Stage14BSmoke {
  static func main() {
    var allocations = 0
    var resets = 0
    let allocate: (UInt32) -> FakePCM? = { n in allocations += 1; return FakePCM(n) }
    let reset: (FakePCM) -> Void = { b in resets += 1; b.length = 0 }
    var scratch: LiveCaptureScratch<FakePCM>? = LiveCaptureScratch()
    weak var retained: FakePCM?
    var firstSnapshot = Data()
    for i in 0..<60_000 {
      let b = scratch!.acquire(capacity: 1056, allocate: allocate, reset: reset)!
      precondition(b.capacity == 1056 && b.length == 0)
      if i == 0 { retained = b }
      precondition(retained === b)
      b.length = i % 1056 + 1
      let marker = UInt8(i % 251)
      b.bytes.update(repeating: marker, count: b.length * 2)
      let copied = b.snapshot()
      precondition(copied.count == b.length * 2 && copied.first == marker && copied.last == marker)
      if i == 0 { firstSnapshot = copied }
      precondition(firstSnapshot == Data([0, 0]))
    }
    precondition(allocations == 1 && resets == 60_000)
    print("PASS Stage14B 60,000 equal-capacity callbacks: one scratch allocation, valid lengths reset, copied output independent")
    weak var oversized: FakePCM?
    do {
      let b = scratch!.acquire(capacity: 8193, allocate: allocate, reset: reset)!
      oversized = b
      precondition(b.capacity == 8193)
    }
    precondition(oversized == nil && retained != nil)
    precondition(scratch!.acquire(capacity: 1056, allocate: allocate, reset: reset) === retained)
    let beforeZero = allocations
    precondition(scratch!.acquire(capacity: 0, allocate: allocate, reset: reset) == nil && allocations == beforeZero)
    precondition(scratch!.acquire(capacity: 8192, allocate: allocate, reset: reset)?.capacity == 8192)
    precondition(retained == nil)
    let changed = WeakObservation<FakePCM>(scratch!.acquire(capacity: 8192, allocate: allocate, reset: reset))
    precondition(changed.value != nil)
    precondition(scratch!.acquire(capacity: 100, allocate: { _ in nil }, reset: reset) == nil && changed.value == nil)
    precondition(scratch!.acquire(capacity: 100, allocate: allocate, reset: reset)?.capacity == 100)
    for i in 1...1000 {
      let n = UInt32(i % 2 == 0 ? 1056 : 2048)
      precondition(scratch!.acquire(capacity: n, allocate: allocate, reset: reset)?.capacity == n)
    }
    let last = WeakObservation<FakePCM>(scratch!.acquire(capacity: 1056, allocate: allocate, reset: reset))
    precondition(last.value != nil)
    scratch = nil
    precondition(last.value == nil)
    print("PASS Stage14B 1,000 varying capacities, exact cap, oversized bypass, zero size, allocation failure and generation teardown")
  }
}
