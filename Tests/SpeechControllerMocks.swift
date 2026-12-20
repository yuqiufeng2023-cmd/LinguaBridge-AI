import Foundation
// Platform-only mocks. The recognizer callback is explicitly driven by fixtures.
let AVAudioSessionRouteChangeReasonKey = "mock.route.reason"
let AVAudioSessionInterruptionTypeKey = "mock.interruption.type"
extension Notification.Name { static let AVAudioEngineConfigurationChange = Notification.Name("mock.engine") }
final class AnyCancellable { func cancel() {} }
struct MockNotificationPublisher {
  func receive(on: DispatchQueue) -> Self { self }
  func sink(_ callback: @escaping (Notification) -> Void) -> AnyCancellable { AnyCancellable() }
}
extension NotificationCenter {
  func publisher(for name: Notification.Name, object: AnyObject? = nil) -> MockNotificationPublisher { MockNotificationPublisher() }
}
protocol AVSpeechSynthesizerDelegate: AnyObject {}
class AVSpeechSynthesisVoice {}
class AVSpeechUtterance {
  var voice: AVSpeechSynthesisVoice?; var rate: Float = 0; var pitchMultiplier: Float = 0
  init(string: String) {}
}
class AVSpeechSynthesizer {
  enum Boundary { case immediate }
  weak var delegate: AVSpeechSynthesizerDelegate?
  func stopSpeaking(at: Boundary) {}
  func speak(_ u: AVSpeechUtterance) {}
}
enum SpeechVoices { static func selected(locale: String) -> AVSpeechSynthesisVoice? { nil } }
class SFSpeechAudioBufferRecognitionRequest {
  enum Hint { case dictation }
  var requiresOnDeviceRecognition = false, shouldReportPartialResults = false, addsPunctuation = false
  var taskHint: Hint = .dictation
  var contextualStrings: [String] = []
  var endCalls = 0
  var appended: [UInt32] = []
  func append(_ buffer: AVAudioPCMBuffer) { appended.append(buffer.frameLength) }
  func endAudio() { endCalls += 1 }
}
class SFSpeechRecognitionTask { func cancel() {} }
struct MockSegment {
  let substring: String; let confidence: Float; let alternativeSubstrings: [String]
  init(_ substring: String, confidence: Float = 0, alternatives: [String] = []) {
    self.substring = substring; self.confidence = confidence; self.alternativeSubstrings = alternatives
  }
}
struct MockTranscription { let formattedString: String; var segments: [MockSegment] = [] }
struct SFSpeechRecognitionResult {
  let bestTranscription: MockTranscription; let transcriptions: [MockTranscription]; let isFinal: Bool
  init(_ value: String, final: Bool = false, segments: [MockSegment] = [], alternatives: [MockTranscription] = []) {
    bestTranscription = .init(formattedString: value, segments: segments)
    transcriptions = [bestTranscription] + alternatives
    isFinal = final
  }
}
class SFSpeechRecognizer {
  enum Authorization { case authorized }
  static func requestAuthorization(_ callback: @escaping (Authorization) -> Void) { callback(.authorized) }
  static var localRecognitionSupported = true
  let isAvailable = true
  var supportsOnDeviceRecognition: Bool { Self.localRecognitionSupported }
  init?(locale: Locale) {}
  var callback: ((SFSpeechRecognitionResult?, Error?) -> Void)?
  func recognitionTask(with request: SFSpeechAudioBufferRecognitionRequest, resultHandler: @escaping (SFSpeechRecognitionResult?, Error?) -> Void) -> SFSpeechRecognitionTask {
    callback = resultHandler; return SFSpeechRecognitionTask()
  }
  func emit(_ result: SFSpeechRecognitionResult?, _ error: Error? = nil) { callback?(result, error) }
}
