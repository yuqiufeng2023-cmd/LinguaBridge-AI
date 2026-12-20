import Foundation

@main struct Stage8RSmoke {
  enum Failure: Error { case timeout, recognition }
  static func main() async throws {
    for _ in 0..<500 {
      let completion = MediaRecognitionCompletion<Int>()
      // Concurrent completion attempts: final results, errors and timer.
      DispatchQueue.concurrentPerform(iterations: 8) { i in
        if i % 2 == 0 { completion.finish(.success(i)) }
        else { completion.finish(.failure(Failure.timeout)) }
      }
      var iterator = completion.stream.makeAsyncIterator()
      let first = await iterator.next(); precondition(first != nil)
      let second = await iterator.next(); precondition(second == nil)
      precondition(!completion.finish(.success(99)))
    }
    let failed = MediaRecognitionCompletion<Int>()
    precondition(failed.finish(.failure(Failure.recognition)))
    precondition(!failed.finish(.success(1)))
    var f = failed.stream.makeAsyncIterator()
    if case .failure(let error)? = await f.next() { precondition(error is Failure) }
    else { fatalError("failure was swallowed") }
    let success = MediaRecognitionCompletion<Int>()
    precondition(success.finish(.success(42)))
    precondition(!success.finish(.failure(Failure.timeout)))
    var s = success.stream.makeAsyncIterator()
    if case .success(42)? = await s.next() {} else { fatalError("success was overwritten") }
    let cancelled = MediaRecognitionCompletion<Int>()
    let consumer = Task {
      for await _ in cancelled.stream { try Task.checkCancellation() }
      try Task.checkCancellation()
    }
    consumer.cancel()
    do { try await consumer.value; fatalError("cancellation ignored") } catch is CancellationError {}
    // A late callback remains isolated to the old completion, not the next request.
    cancelled.finish(.success(1))
    let next = MediaRecognitionCompletion<Int>()
    next.finish(.success(2))
    var n = next.stream.makeAsyncIterator()
    if case .success(2)? = await n.next() {} else { fatalError("stale result") }
    print("PASS Stage 8R: 4,000 concurrent terminal attempts, one result per request, error/success ordering, cancellation and new-request isolation")
  }
}
