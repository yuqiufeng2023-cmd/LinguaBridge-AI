import Foundation

@main struct Stage11WSmoke {
  static func main() {
    typealias Collector = RegionOCRTextCollector
    let budget = RegionCaptureSnapshot.maxTextBytes
    let large = String(repeating: "a", count: 1_000_000)
    var reads = 0
    func collect(_ lines: [String?], complete: Bool) -> String? {
      reads = 0
      return Collector.collect(count: lines.count, requireComplete: complete) { reads += 1; return lines[$0] }
    }
    precondition(collect([large, "must not read"], complete: false) == nil && reads == 1)
    precondition(collect([large, "must not read"], complete: true) == nil && reads == 1)
    precondition(collect([String(repeating: "a", count: budget)], complete: true)?.utf8.count == budget)
    precondition(collect([String(repeating: "a", count: budget), ""], complete: false) == nil)
    precondition(collect(["", "", "a"], complete: true) == "\n\na")
    precondition(collect(["a", nil, "b"], complete: false) == "a\nb")
    precondition(collect(["a", nil, "b"], complete: true) == nil && reads == 2)
    precondition(collect(Array(repeating: "a", count: 41), complete: true) == nil && reads == 0)
    precondition(collect(Array(repeating: "a", count: 41), complete: false)?.utf8.count == 79 && reads == 40)
    precondition(Collector.collect(count: -1, requireComplete: false) { _ in fatalError() } == nil)
    // Compare the new collector with the former compactMap/join semantics
    // for varied bounded and over-budget Unicode inputs.
    let tokens: [String?] = [nil, "", "你好", "caffe\u{300}", "👨‍👩‍👧‍👦", "a\n", String(repeating: "中", count: 1400)]
    for i in 0..<10000 {
      let n = i % 45
      let values = (0..<n).map { tokens[(i / 45 + $0 * 3) % tokens.count] }
      for complete in [false, true] {
        let lines = values.prefix(40).compactMap { $0 }
        let joined = lines.joined(separator: "\n")
        let expected = (complete && (n > 40 || lines.count != n)) || joined.utf8.count > budget ? nil : joined
        precondition(collect(values, complete: complete) == expected)
      }
    }
    print("PASS 11W bounded text: 20,000 Unicode/line-policy comparisons, exact budget, early stop, empty and missing candidates")
    let base = UnsafeMutableRawPointer.allocate(byteCount: 128, alignment: 16)
    defer { base.deallocate() }
    base.initializeMemory(as: UInt8.self, repeating: 0, count: 128)
    typealias Plane = RegionPixelWindow.Plane
    func invalid(_ p: Plane, stride: Int = 16) {
      precondition(!p.visit(base: base, stride: stride, width: p.width, height: p.height) { _ in fatalError("invalid layout read memory") })
    }
    invalid(.init(width: 4, height: 4, bytesPerPixel: 4, x: -1..<2, y: 0..<2))
    invalid(.init(width: 4, height: 4, bytesPerPixel: 4, x: 0..<5, y: 0..<2))
    invalid(.init(width: 4, height: 4, bytesPerPixel: 4, x: 0..<2, y: -1..<2))
    invalid(.init(width: 4, height: 4, bytesPerPixel: 4, x: 0..<2, y: 0..<5))
    invalid(.init(width: 4, height: 4, bytesPerPixel: 4, x: 0..<0, y: 0..<2))
    invalid(.init(width: 4, height: 4, bytesPerPixel: 4, x: 0..<2, y: 0..<0))
    invalid(.init(width: 4, height: 4, bytesPerPixel: Int.max, x: 0..<2, y: 0..<2))
    invalid(.init(width: Int.max, height: 4, bytesPerPixel: 4, x: 0..<2, y: 0..<2))
    invalid(.init(width: 4, height: Int.max, bytesPerPixel: 4, x: 0..<2, y: 0..<2))
    invalid(.init(width: 8192, height: 8192, bytesPerPixel: 4, x: 0..<8192, y: 0..<8192), stride: 32768)
    invalid(.init(width: 4, height: 4, bytesPerPixel: 4, x: 0..<2, y: 0..<2), stride: 15)
    var bytes = 0
    let valid = Plane(width: 4, height: 4, bytesPerPixel: 4, x: 1..<3, y: 1..<3)
    precondition(valid.visit(base: base, stride: 16, width: 4, height: 4) { bytes += $0.count } && bytes == 16)
    print("PASS 11W pixel plane: 11 rejected layouts before pointer access, valid partial rows unchanged")
  }
}
