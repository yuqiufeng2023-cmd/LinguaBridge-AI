import Foundation

#if MOCK_CRYPTO
// Linux test adapter only. Use system OpenSSL for real SHA-256, with the
// small synthetic fixture bytes collected here for its one-shot interface.
// The production extension uses CryptoKit directly, without this copy.
import ReplayOpenSSL
public struct SHA256 {
  private var bytes = Data()
  public init() {}
  public mutating func update(bufferPointer: UnsafeRawBufferPointer) {
    bytes.append(contentsOf: bufferPointer)
  }
  public func finalize() -> [UInt8] { Self.hash(data: bytes) }
  public static func hash(data: Data) -> [UInt8] {
    var digest = [UInt8](repeating: 0, count: 32)
    data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
      precondition(ReplayOpenSSL.SHA256(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, &digest) != nil)
    }
    return digest
  }
}
#else
import CryptoKit
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
// The only clock and App Group substitutions are scoped to SampleHandler.
enum ReplayClock { static var now: Double = 100 }
extension SampleHandler {
  struct Date { var timeIntervalSince1970: Double { ReplayClock.now } }
  struct ProcessInfo {
    static let processInfo = Self()
    var systemUptime: Double { ReplayClock.now }
  }
  struct FileManager {
    static let `default` = Self()
    func containerURL(forSecurityApplicationGroupIdentifier: String) -> URL? {
      URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    }
  }
}
class RPBroadcastSampleHandler {
  var failed = false
  var failureMessage: String?
  func broadcastStarted(withSetupInfo: [String: NSObject]?) {}
  func broadcastPaused() {}
  func broadcastResumed() {}
  func broadcastFinished() {}
  func processSampleBuffer(_ sample: CMSampleBuffer, with: RPSampleBufferType) {}
  func finishBroadcastWithError(_ error: NSError) { failed = true; failureMessage = error.localizedDescription }
}
enum RPSampleBufferType { case video, audioApp }
struct CMSampleBuffer { let pts: Double; let buffer: CVPixelBuffer }
func CMSampleBufferGetPresentationTimeStamp(_ s: CMSampleBuffer) -> Double { s.pts }
func CMTimeGetSeconds(_ time: Double) -> Double { time }
func CMSampleBufferGetImageBuffer(_ s: CMSampleBuffer) -> CVPixelBuffer? { s.buffer }
typealias CFString = String
let RPVideoSampleOrientationKey = "orientation"
func CMGetAttachment(_ s: CMSampleBuffer, key: CFString, attachmentModeOut: Int?) -> Any? { NSNumber(value: 1) }
enum CGImagePropertyOrientation: UInt32 { case up = 1 }
#if os(Linux)
func autoreleasepool(_ body: () -> Void) { body() }
struct CGAffineTransform {
  init(translationX: CGFloat, y: CGFloat) {}
  init(scaleX: CGFloat, y: CGFloat) {}
}
#endif
// Match only the CoreImage/Vision surface used by the real handler.
// Keep context identity observable rather than stripping the production code.
final class CIContext {
  static var creations = 0
  static var clears = 0
  enum Option: Hashable { case cacheIntermediates }
  init(options: [Option: Bool]) {
    precondition(options[.cacheIntermediates] == false)
    Self.creations += 1
  }
  func clearCaches() { Self.clears += 1 }
}
struct CIImage {
  let cvPixelBuffer: CVPixelBuffer
  var extent: CGRect { CGRect(x: 0, y: 0, width: cvPixelBuffer.width, height: cvPixelBuffer.height) }
  func oriented(_ value: CGImagePropertyOrientation) -> Self { self }
  func cropped(to rect: CGRect) -> Self { self }
  func transformed(by transform: CGAffineTransform) -> Self { self }
}

// One padded packed BGRA buffer or two padded NV12 planes. Detect a leaked
// read lock, attempted write lock or lock held while Vision runs.
typealias OSType = UInt32
let kCVPixelFormatType_32BGRA: OSType = 0x42475241
let kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange: OSType = 0x34323076
let kCVPixelFormatType_420YpCbCr8BiPlanarFullRange: OSType = 0x34323066
let kCVReturnSuccess: Int32 = 0
enum CVPixelBufferLockFlags { case readOnly }
final class CVPixelBuffer {
  let format: OSType
  let bytes: UnsafeMutableRawPointer
  var width = 64, height = 32
  var locked = false, failLock = false, missingBase = false
  var locks = 0
  var stride: Int { format == kCVPixelFormatType_32BGRA ? 272 : 80 }
  init(_ format: OSType) {
    self.format = format
    bytes = .allocate(byteCount: 272 * 48, alignment: 16)
    bytes.initializeMemory(as: UInt8.self, repeating: 0, count: 272 * 48)
  }
  func set(_ offset: Int, _ value: UInt8) { bytes.storeBytes(of: value, toByteOffset: offset, as: UInt8.self) }
  deinit { bytes.deallocate() }
}
func CVPixelBufferGetDataSize(_ p: CVPixelBuffer) -> Int { 272 * 48 }
func CVPixelBufferGetWidth(_ p: CVPixelBuffer) -> Int { p.width }
func CVPixelBufferGetHeight(_ p: CVPixelBuffer) -> Int { p.height }
func CVPixelBufferGetPixelFormatType(_ p: CVPixelBuffer) -> OSType { p.format }
func CVPixelBufferIsPlanar(_ p: CVPixelBuffer) -> Bool { p.format != kCVPixelFormatType_32BGRA }
func CVPixelBufferGetPlaneCount(_ p: CVPixelBuffer) -> Int { CVPixelBufferIsPlanar(p) ? 2 : 0 }
func CVPixelBufferGetBytesPerRow(_ p: CVPixelBuffer) -> Int { p.stride }
func CVPixelBufferGetBaseAddress(_ p: CVPixelBuffer) -> UnsafeMutableRawPointer? {
  precondition(p.locked && !CVPixelBufferIsPlanar(p))
  return p.missingBase ? nil : p.bytes
}
func CVPixelBufferGetWidthOfPlane(_ p: CVPixelBuffer, _ i: Int) -> Int { 64 >> i }
func CVPixelBufferGetHeightOfPlane(_ p: CVPixelBuffer, _ i: Int) -> Int { 32 >> i }
func CVPixelBufferGetBytesPerRowOfPlane(_ p: CVPixelBuffer, _ i: Int) -> Int { p.stride }
func CVPixelBufferGetBaseAddressOfPlane(_ p: CVPixelBuffer, _ i: Int) -> UnsafeMutableRawPointer? {
  precondition(p.locked && CVPixelBufferIsPlanar(p) && (0...1).contains(i))
  return p.missingBase && i == 1 ? nil : p.bytes.advanced(by: 32 * p.stride * i)
}
func CVPixelBufferLockBaseAddress(_ p: CVPixelBuffer, _ flags: CVPixelBufferLockFlags) -> Int32 {
  precondition(!p.locked)
  if p.failLock { return -1 }
  p.locked = true; p.locks += 1
  return kCVReturnSuccess
}
@discardableResult func CVPixelBufferUnlockBaseAddress(_ p: CVPixelBuffer, _ flags: CVPixelBufferLockFlags) -> Int32 {
  precondition(p.locked)
  p.locked = false
  return kCVReturnSuccess
}

struct Candidate { let string: String }
struct Observation {
  let text: String
  func topCandidates(_ count: Int) -> [Candidate] { [Candidate(string: text)] }
}
class VNRecognizeTextRequest {
  var recognitionLevel = RegionOCRLanguagePlan.Level.fast
  var usesLanguageCorrection = false, automaticallyDetectsLanguage = false
  var recognitionLanguages = [String]()
  var results: [Observation]?
  func supportedRecognitionLanguages() throws -> [String] {
    recognitionLevel == .fast ? ["it-IT", "zh-CN"] : ["it-IT", "zh-CN", "fr-FR"]
  }
}
struct VNImageRequestHandler {
  static var calls = 0
  static var text: String? = "Buongiorno"
  let ciImage: CIImage
  let orientation: CGImagePropertyOrientation
  enum Option: Hashable { case ciContext }
  let options: [Option: Any]
  func perform(_ requests: [VNRecognizeTextRequest]) throws {
    precondition(!ciImage.cvPixelBuffer.locked && requests.count == 1)
    if let context = options[.ciContext] { precondition(context is CIContext) }
    Self.calls += 1
    guard let text = Self.text else { throw CocoaError(.fileReadUnknown) }
    requests[0].results = [Observation(text: text)]
  }
}

@main struct ReplaySmoke {
  static func main() throws {
    let known = SHA256.hash(data: Data("abc".utf8)).map { String(format: "%02x", $0) }.joined()
    precondition(known == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let channel = RegionCaptureChannel(directory: directory)
    for mode in ["ordinary", "dynamic", "cloud", "unknownFormat", "oversize", "disabled", "accurate", "frame", "status", "fixture"] {
      let dynamic = mode == "dynamic" || mode == "cloud"
      let diagnostic = dynamic || ["frame", "status", "fixture"].contains(mode)
      var config = RegionCaptureConfig(id: UUID(), armedAt: ReplayClock.now,
        x: 0.25, y: 0.25, width: 0.5, height: 0.5, landscape: true,
        language: mode == "fixture" ? "it" : (mode == "accurate" ? "fr-FR" : "it-IT"))
      config.diagnosticsOnly = diagnostic ? true : nil
      config.ocrDiagnostic = diagnostic && mode != "frame" ? true : nil
      config.fixtureDiagnostic = mode == "fixture" ? true : nil
      config.appleDynamicDiagnostic = dynamic ? true : nil
      config.appleDynamicTarget = dynamic ? "zh-CN" : nil
      config.cloudDynamicDiagnostic = mode == "cloud" ? true : nil
      config.contentDeduplication = !diagnostic || dynamic ? (mode == "disabled" ? nil : true) : nil
      try channel.arm(config)
      let handler = SampleHandler()
      handler.broadcastStarted(withSetupInfo: nil)
      precondition(!handler.failed)
      let format = mode == "cloud" ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange :
        (dynamic ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange : kCVPixelFormatType_32BGRA)
      let buffer = CVPixelBuffer(mode == "unknownFormat" ? 0 : format)
      // Only metadata is oversized. These cases must not even lock the plane.
      if mode == "oversize" { buffer.width = 4096; buffer.height = 2160 }
      VNImageRequestHandler.text = "Buongiorno"
      VNImageRequestHandler.calls = 0
      let initialContexts = CIContext.creations
      let initialClears = CIContext.clears

      @discardableResult func frame(_ count: Int, after delay: Double = 0.5,
                                    duplicate: Bool = false, line: UInt = #line) -> RegionCaptureSnapshot {
        ReplayClock.now += delay
        let pts = ReplayClock.now - (duplicate ? delay : 0)
        handler.processSampleBuffer(.init(pts: pts, buffer: buffer), with: .video)
        precondition(!handler.failed && !buffer.locked && VNImageRequestHandler.calls == count,
          "\(mode) expected \(count) Vision calls, got \(VNImageRequestHandler.calls)", line: line)
        return channel.latest(for: config, now: ReplayClock.now)!
      }
      if !dynamic && mode != "ordinary" {
        for i in 1...4 {
          let value = frame(mode == "frame" ? 0 : i, after: mode == "accurate" ? 1 : 0.5)
          precondition(value.time == ReplayClock.now && buffer.locks == 0)
          if diagnostic { precondition(value.text.isEmpty && value.diagnosticFrame == true) }
        }
        ReplayClock.now += 0.125
        handler.broadcastFinished()
        precondition(CIContext.creations - initialContexts == (mode == "frame" ? 0 : 1))
        precondition(CIContext.clears - initialClears == CIContext.creations - initialContexts)
        continue
      }

      let first = frame(1)
      precondition(buffer.locks == 0 && first.previousMatchingTime == nil && (!dynamic || first.text.isEmpty))
      let stable = frame(2)
      precondition(buffer.locks == 1)
      precondition(stable.text == "Buongiorno" && stable.previousMatchingTime == first.time)
      precondition(frame(2, duplicate: true) == stable && buffer.locks == 1)
      // Change pixels outside the crop and row padding only. The new PTS
      // does not refresh the mailbox, and the next frame forces Vision.
      buffer.set(0, 1)
      buffer.set(12 * buffer.stride + buffer.stride - 1, 1)
      precondition(frame(2, after: 0.0625) == stable)
      let fresh = frame(3)
      precondition(fresh.previousMatchingTime == stable.time && fresh.cueID == stable.cueID)
      // A single changed BGRA or interleaved Cr byte must break the match.
      let pixel = dynamic ? (32 + 6) * buffer.stride + 25 : 12 * buffer.stride + 24 * 4
      buffer.set(pixel, 1)
      VNImageRequestHandler.text = "Grazie mille"
      precondition(frame(4).previousMatchingTime == nil)
      let changed = frame(5)
      precondition(changed.text == "Grazie mille" && changed.cueID != stable.cueID)
      buffer.failLock = true
      precondition(frame(6).time == ReplayClock.now)
      buffer.failLock = false
      // Failure after a successful lock must still release the buffer.
      buffer.missingBase = true
      precondition(frame(7).time == ReplayClock.now)
      buffer.missingBase = false
      frame(8)
      buffer.set(pixel, 2)
      VNImageRequestHandler.text = nil
      precondition(frame(9).state == .unavailable)
      VNImageRequestHandler.text = "Grazie mille"
      precondition(frame(10).previousMatchingTime == nil)
      let beforePause = frame(11)
      ReplayClock.now += 0.0625
      handler.broadcastPaused()
      ReplayClock.now += 0.0625
      handler.broadcastResumed()
      let resumed = frame(12)
      precondition(resumed.previousMatchingTime == nil && resumed.segmentID != beforePause.segmentID)
      frame(13)
      let digest = RegionFeedbackLease.nativeDigest(sessionID: config.id, text: "Grazie mille")!
      try channel.publishFeedback(.init(sessionID: config.id, rendererID: UUID(),
        created: ReplayClock.now, digest: digest), for: config)
      let calls = VNImageRequestHandler.calls
      ReplayClock.now += 0.5
      handler.processSampleBuffer(.init(pts: ReplayClock.now, buffer: buffer), with: .video)
      precondition(channel.latest(for: config, now: ReplayClock.now)?.state == .overlayDetected)
      precondition(!handler.failed && !buffer.locked && VNImageRequestHandler.calls == calls)
      VNImageRequestHandler.text = ""
      precondition(frame(14).text.isEmpty)
      VNImageRequestHandler.text = "Buona sera"
      precondition(frame(15).previousMatchingTime == nil)
      let restored = frame(16)
      precondition(restored.previousMatchingTime != nil)
      // Enter a long gap, then invalidate PTS and check that the next
      // identical image requires two real observations again.
      precondition(frame(17, after: 1.0).time == ReplayClock.now)
      ReplayClock.now += 0.5
      handler.processSampleBuffer(.init(pts: .nan, buffer: buffer), with: .video)
      precondition(channel.latest(for: config, now: ReplayClock.now)?.state == .unavailable)
      precondition(frame(18).previousMatchingTime == nil)
      frame(19)
      try channel.stop()
      ReplayClock.now += 0.5
      handler.processSampleBuffer(.init(pts: ReplayClock.now, buffer: buffer), with: .video)
      precondition(handler.failed && !buffer.locked)
      precondition(CIContext.creations - initialContexts == 1 && CIContext.clears - initialClears == 1)
    }
    try channel.stop()
    // Actual handler + mailbox under contention; framework calls are mocked.
    // No video callback is supplied after pause. The second bounded attempt
    // must publish when the lock becomes available.
    let config = RegionCaptureConfig(id: UUID(), armedAt: ReplayClock.now,
      x: 0.25, y: 0.25, width: 0.5, height: 0.5, landscape: true, language: "it-IT")
    try channel.arm(config)
    let path = directory.appendingPathComponent(RegionCaptureChannel.lockFilename).path
    func hold() -> Int32 {
      let fd = path.withCString { open($0, O_RDWR | O_CLOEXEC) }
      precondition(fd >= 0 && flock(fd, LOCK_EX) == 0)
      return fd
    }
    let claimLock = hold()
    let blockedStart = SampleHandler()
    blockedStart.broadcastStarted(withSetupInfo: nil)
    precondition(blockedStart.failed && blockedStart.failureMessage?.contains("暂时被占用") == true)
    _ = close(claimLock)
    precondition(channel.latest(for: config, now: ReplayClock.now) == nil)
    let pausedHandler = SampleHandler()
    pausedHandler.broadcastStarted(withSetupInfo: nil)
    precondition(!pausedHandler.failed)
    let pauseLock = hold()
    let released = DispatchSemaphore(value: 0)
    DispatchQueue.global().asyncAfter(deadline: .now()+0.7) {
      _ = close(pauseLock); released.signal()
    }
    ReplayClock.now += 0.1
    pausedHandler.broadcastPaused()
    precondition(released.wait(timeout: .now()+2) == .success)
    precondition(!pausedHandler.failed && channel.latest(for: config, now: ReplayClock.now)?.state == .paused)
    ReplayClock.now += 0.1
    pausedHandler.broadcastResumed()
    precondition(channel.latest(for: config, now: ReplayClock.now)?.state == .running)
    let terminalLock = hold()
    let terminalReleased = DispatchSemaphore(value: 0)
    DispatchQueue.global().asyncAfter(deadline: .now()+0.35) {
      _ = close(terminalLock); terminalReleased.signal()
    }
    ReplayClock.now += 0.1
    pausedHandler.broadcastFinished()
    precondition(terminalReleased.wait(timeout: .now()+2) == .success)
    precondition(!pausedHandler.failed && channel.latest(for: config, now: ReplayClock.now)?.state == .stopped)
    // An already-ended handler cannot write running evidence again.
    ReplayClock.now += 0.1
    pausedHandler.broadcastResumed()
    precondition(channel.latest(for: config, now: ReplayClock.now)?.state == .stopped)
    try channel.stop()
    print("PASS 11U mock ReplayKit: real handler and mailbox, 10 cases, BGRA/NV12, unknown/oversize fallback, duplicate PTS, one skip, pixel change, lock/Vision failure, pause, feedback and revocation")
  }
}
#endif
