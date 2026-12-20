import Foundation
@propertyWrapper struct Published<Value> { var wrappedValue: Value }
protocol ObservableObject {}
struct Language { let id: String; let name: String; let english: String }
enum TextDirection {
 static var mismatchText: String? = nil
 static func automaticDirection(_ text: String, first: String, second: String) -> Bool? {
   if text == "你好世界" { return false }; if text == "Buona giornata" { return true }; return nil
 }
 static func likelyMismatch(_ text: String, expected: String) -> Bool { text == mismatchText }
}
typealias AVAudioFrameCount = UInt32
struct AVAudioTime { var isSampleTimeValid: Bool = true; var sampleTime: Int64 = 0 }
enum AVAudioCommonFormat { case pcmFormatFloat32, pcmFormatInt16 }
class AVAudioFormat: NSObject {
 let sampleRate: Double; let channelCount: UInt32; let commonFormat: AVAudioCommonFormat
 override func isEqual(_ object: Any?) -> Bool {
   guard let other = object as? AVAudioFormat else { return false }
   return sampleRate == other.sampleRate && channelCount == other.channelCount
 }
 init?(commonFormat: AVAudioCommonFormat, sampleRate: Double, channels: UInt32, interleaved: Bool) { self.sampleRate = sampleRate; self.channelCount = channels; self.commonFormat = commonFormat }
}
class AVAudioPCMBuffer {
 let format: AVAudioFormat
 var frameLength: AVAudioFrameCount = 0
 var stride: Int { 1 }
 var testTag: Int16 = 0
 private var pcm: UnsafeMutablePointer<Int16>?
 private var channels: UnsafeMutablePointer<UnsafeMutablePointer<Int16>>?
 func fillTestPCM(_ count: UInt32, tag: Int16) {
   if let pcm { pcm.deallocate() }; if let channels { channels.deallocate() }
   let data = UnsafeMutablePointer<Int16>.allocate(capacity: Int(count))
   data.initialize(repeating: tag, count: Int(count))
   let pointers = UnsafeMutablePointer<UnsafeMutablePointer<Int16>>.allocate(capacity: 1)
   pointers.initialize(to: data); pcm = data; channels = pointers; frameLength = count
 }
 private var floatPCM: UnsafeMutablePointer<Float>?
 private var floatChannels: UnsafeMutablePointer<UnsafeMutablePointer<Float>>?
 func fillTestFloatPCM(_ values: [Float]) {
   floatPCM?.deallocate(); floatChannels?.deallocate()
   let data = UnsafeMutablePointer<Float>.allocate(capacity: values.count)
   for (index, value) in values.enumerated() { data.advanced(by: index).initialize(to: value) }
   let pointers = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: 1)
   pointers.initialize(to: data); floatPCM = data; floatChannels = pointers; frameLength = UInt32(values.count)
 }
 deinit { pcm?.deallocate(); channels?.deallocate(); floatPCM?.deallocate(); floatChannels?.deallocate() }
 var int16ChannelData: UnsafePointer<UnsafeMutablePointer<Int16>>? { channels.map { UnsafePointer($0) } }
 var floatChannelData: UnsafePointer<UnsafeMutablePointer<Float>>? { floatChannels.map { UnsafePointer($0) } }
 init?(pcmFormat: AVAudioFormat, frameCapacity: AVAudioFrameCount) {
   self.format = pcmFormat
   if pcmFormat.commonFormat == .pcmFormatFloat32 {
     fillTestFloatPCM(Array(repeating: 0, count: Int(frameCapacity))); frameLength = 0
   }
 }
}
enum AVAudioConverterInputStatus { case noDataNow, haveData, endOfStream }
enum AVAudioConverterOutputStatus { case error, haveData, inputRanDry, endOfStream }
class AVAudioConverter {
 static var simulatePCM = false
 private let ratio: Double
 var scripted: [(AVAudioConverterOutputStatus, AVAudioFrameCount)] = []
 var requested: [AVAudioConverterInputStatus] = []
 init?(from: AVAudioFormat, to: AVAudioFormat) { ratio = to.sampleRate / from.sampleRate }
 func convert(to: AVAudioPCMBuffer, error: inout NSError?, _ input: (UInt32, UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioPCMBuffer?) -> AVAudioConverterOutputStatus {
   var flag = AVAudioConverterInputStatus.noDataNow
   let source = input(2048, &flag); requested.append(flag)
   if Self.simulatePCM && scripted.isEmpty {
     if let source { to.fillTestPCM(UInt32(Double(source.frameLength) * ratio), tag: source.testTag); return .haveData }
     return flag == .endOfStream ? .endOfStream : .inputRanDry
   }
   guard !scripted.isEmpty else { return .haveData }
   let next = scripted.removeFirst(); to.frameLength = next.1; return next.0
 }
}
class AVAudioNode {}
class AVAudioInputNode: AVAudioNode {
 func outputFormat(forBus: Int) -> AVAudioFormat { AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false)! }
 var testTap: ((AVAudioPCMBuffer, AVAudioTime)->Void)?
 var testInstalls = 0, testRemovals = 0
 func installTap(onBus: Int, bufferSize: UInt32, format: AVAudioFormat?, block: @escaping (AVAudioPCMBuffer, AVAudioTime)->Void) {
   precondition(testTap == nil, "two taps on same input"); testTap = block; testInstalls += 1
 }
 func removeTap(onBus: Int) { testTap = nil; testRemovals += 1 }
 var isVoiceProcessingEnabled = false
 static var failVoiceProcessing = false
 func setVoiceProcessingEnabled(_ enabled: Bool) throws {
   if Self.failVoiceProcessing { throw NSError(domain: "MockVoiceProcessing", code: 1) }
   isVoiceProcessingEnabled = enabled
 }
}
enum AVAudioPlayerNodeCompletionCallbackType { case dataPlayedBack }
class AVAudioPlayerNode: AVAudioNode {
 var isPlaying: Bool = false
 var testCompletions: [(AVAudioPlayerNodeCompletionCallbackType)->Void] = []
 func stop() { isPlaying = false; testCompletions.removeAll() }; func play() { isPlaying = true }
 func scheduleBuffer(_ buffer: AVAudioPCMBuffer, completionCallbackType: AVAudioPlayerNodeCompletionCallbackType, completionHandler: @escaping (AVAudioPlayerNodeCompletionCallbackType)->Void) { testCompletions.append(completionHandler) }
}
class AVAudioEngine {
 var inputNode = AVAudioInputNode(); var mainMixerNode = AVAudioNode(); var isRunning = false
 func prepare() {}; func start() throws { isRunning = true }; func stop() { isRunning = false }
 func attach(_ node: AVAudioNode) {}
 func connect(_ a: AVAudioNode, to b: AVAudioNode, format: AVAudioFormat?) {}
}
class AVAudioApplication {
 static var granted = false
 static var deferPermission = false
 static var pendingPermission: ((Bool)->Void)?
 static func requestRecordPermission(_ callback: @escaping (Bool)->Void) {
   if deferPermission { pendingPermission = callback } else { callback(granted) }
 }
}
class AVAudioSession {
 enum Category { case playAndRecord, playback }
 enum Mode { case voiceChat, measurement, `default`, spokenAudio }
 enum CategoryOptions { case allowBluetooth, allowBluetoothHFP, defaultToSpeaker, duckOthers }
 struct SetActiveOptions: OptionSet { let rawValue: Int; static let notifyOthersOnDeactivation = Self(rawValue: 1) }
 enum Port { case headphones, bluetoothHFP, bluetoothA2DP, bluetoothLE, usbAudio, builtInSpeaker, builtInReceiver }
 struct PortDescription { var portType: Port }
 struct RouteDescription { var outputs: [PortDescription] }
 static var outputPorts: [Port] = []
 var currentRoute: RouteDescription { .init(outputs: Self.outputPorts.map { PortDescription(portType: $0) }) }
 static var changes: [Bool] = []
 static func sharedInstance() -> AVAudioSession { AVAudioSession() }
 static let routeChangeNotification = Notification.Name("Mock.route")
 static let interruptionNotification = Notification.Name("Mock.interruption")
 static let mediaServicesWereResetNotification = Notification.Name("Mock.mediaReset")
 enum RouteChangeReason: UInt { case oldDeviceUnavailable = 1, noSuitableRouteForCategory = 2 }
 enum InterruptionType: UInt { case began = 1 }
 func setMode(_ mode: Mode) throws {}
 func setCategory(_ category: Category, mode: Mode, options: [CategoryOptions]) throws {}
 func setActive(_ active: Bool, options: SetActiveOptions = []) throws { Self.changes.append(active) }
}
