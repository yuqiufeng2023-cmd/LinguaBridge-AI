import Foundation

@main struct Build110Stage12BSmoke {
  static func main() throws {
    for seed in 0..<20_000 {
      let input = Array(0..<(seed % 65))
      let expected = input.compactMap { $0.isMultiple(of: 3) ? nil : $0 + seed }
      var calls = 0
      let output = try OCRPostprocess.compactMap(input, check: {}) { value in
        calls += 1
        return value.isMultiple(of: 3) ? nil : value + seed
      }
      precondition(output == expected && calls == input.count)
      // Cancel before any extraction, during extraction, and at final commit.
      let cancellationAt = seed % (input.count + 2)
      var checks = 0; var processed = 0
      do {
        let _: [Int] = try OCRPostprocess.compactMap(input, check: {
          defer { checks += 1 }
          if checks == cancellationAt { throw CancellationError() }
        }) { value in processed += 1; return value }
        preconditionFailure("partial result escaped cancellation")
      } catch is CancellationError {
        precondition(processed == min(input.count, max(0, cancellationAt - 1)))
      }
    }
    let rows = [(0,"a"),(1,""),(2,"c")]
    let kept = try OCRPostprocess.compactMap(rows, check: {}) { (index, text) -> Int? in
      text.isEmpty ? nil : index
    }
    precondition(kept == [0,2])
    print("PASS Stage 12B: 20,000 ordered compactMap comparisons, 20,000 cancellation boundaries, positioned indices preserved")
  }
}
