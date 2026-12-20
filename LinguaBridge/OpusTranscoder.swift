import AVFoundation
import COpus
import Foundation

// Decodes an Ogg Opus file (.opus/.ogg/.oga) to M4A via the vendored
// opusfile (COpus: libopus 1.6.1 + libogg 1.3.6 + opusfile 0.12, HTTP
// excluded), streaming in bounded chunks so long files never load fully
// into memory. opusfile always outputs 48 kHz PCM and already trims
// preskip and end padding, so the glue must not trim again or subtitle
// timing would shift. Pure decisions (sniffing, error classification,
// progress clamping) live in OpusImportPolicy for portable tests.
enum OpusTranscoder {
  /// Cheap sniff: Ogg capture pattern + OpusHead in the first page.
  /// Extension alone is never proof (matches MediaImportPolicy's stance).
  static func isOggOpus(_ url: URL) -> Bool {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
    defer { try? handle.close() }
    guard let data = try? handle.read(upToCount: 64) else { return false }
    return OpusImportPolicy.isOggOpus(header: data)
  }

  /// Transcode `input` (.opus/.ogg) to `output` (.m4a, AAC 48 kHz).
  /// `progress` is called with 0...1 on an unspecified queue.
  /// On cancellation or failure the partial output file is removed.
  static func transcodeToM4A(
    input: URL,
    output: URL,
    progress: @escaping @Sendable (Double) -> Void
  ) async throws {
    // opusfile file I/O is synchronous C work: run it on a GCD worker,
    // mirroring MediaTranslationView.copyCoordinated's pattern. The C
    // pointers never leave the worker; only the result crosses back.
    let cancellation = MediaCopyCancellation()
    return try await withTaskCancellationHandler(operation: {
      try Task.checkCancellation()
      return try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
        DispatchQueue.global(qos: .userInitiated).async {
          let result = Result { try run(input: input, output: output, progress: progress, cancellation: cancellation) }
          if case .failure = result { try? FileManager.default.removeItem(at: output) }
          reply.resume(with: result)
        }
      }
    }, onCancel: { cancellation.cancel() })
  }

  // MARK: - Worker (nonisolated, synchronous; owns all C pointers)

  private static func run(
    input: URL,
    output: URL,
    progress: @escaping @Sendable (Double) -> Void,
    cancellation: MediaCopyCancellation
  ) throws {
    var openError: Int32 = 0
    guard let file = op_open_file(input.path, &openError) else {
      throw AppError(message: OpusImportPolicy.classify(code: openError).message)
    }
    defer { op_free(file) }

    guard let head = op_head(file, 0) else {
      throw AppError(message: OpusImportPolicy.Failure.badHeader.message)
    }
    let channels = Int(head.pointee.channel_count)
    guard channels == 1 || channels == 2 else {
      // WhatsApp voice notes are mono; stereo covers music clips.
      // Multichannel/ambisonics downmix is deliberately out of scope.
      throw AppError(message: OpusImportPolicy.Failure.unsupportedChannels.message)
    }
    let totalSamples = op_pcm_total(file, -1) // may be -1 when unknown
    if totalSamples > Int64(MediaSubtitle.maximumDurationMS) * 48 {
      throw AppError(message: "Opus 文件时长超过 7 天上限，请分割后导入")
    }

    let writer = try AVAssetWriter(outputURL: output, fileType: .m4a)
    let settings: [String: Any] = [
      AVFormatIDKey: kAudioFormatMPEG4AAC,
      AVSampleRateKey: 48_000,
      AVNumberOfChannelsKey: channels,
      AVEncoderBitRateKey: channels == 1 ? 64_000 : 128_000,
    ]
    let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
    writerInput.expectsMediaDataInRealTime = false
    guard writer.canAdd(writerInput) else {
      throw AppError(message: OpusImportPolicy.Failure.writerFailed.message)
    }
    writer.add(writerInput)
    guard writer.startWriting() else {
      throw AppError(message: OpusImportPolicy.Failure.writerFailed.message)
    }
    writer.startSession(atSourceTime: .zero)
    defer { if writer.status == .writing { writer.cancelWriting() } }
    let format = try makeFormatDescription(channels: channels)

    // 120 ms of 48 kHz audio per read: bounded memory at any file length.
    // op_read's buffer size counts interleaved values across channels.
    let chunkFrames = 5760
    var pcm = [Int16](repeating: 0, count: chunkFrames * 2)
    var decoded: Int64 = 0
    var holeCount = 0
    var reportedProgress = 0.0
    var presentationTime = CMTime.zero

    while true {
      try cancellation.check()
      var linkIndex: Int32 = 0
      let frames = pcm.withUnsafeMutableBufferPointer { buffer in
        op_read(file, buffer.baseAddress, Int32(chunkFrames * channels), &linkIndex)
      }
      if frames == OpusImportPolicy.opHole {
        holeCount += 1
        if holeCount > 100 {
          throw AppError(message: OpusImportPolicy.Failure.corruptStream.message)
        }
        continue
      }
      if frames < 0 {
        throw AppError(message: OpusImportPolicy.classify(code: frames).message)
      }
      if frames == 0 { break }

      // Chained streams may change channel count between links; keep the
      // first link's layout and reject a change instead of mangling audio.
      if let linkHead = op_head(file, linkIndex), Int(linkHead.pointee.channel_count) != channels {
        throw AppError(message: OpusImportPolicy.Failure.unsupportedChannels.message)
      }

      let sampleBuffer = try makeSampleBuffer(
        pcm: pcm, frames: Int(frames), channels: channels, format: format, presentationTime: presentationTime)
      while !writerInput.isReadyForMoreMediaData {
        try cancellation.check()
        if writer.status == .failed {
          throw AppError(message: OpusImportPolicy.Failure.writerFailed.message)
        }
        Thread.sleep(forTimeInterval: 0.005)
      }
      guard writerInput.append(sampleBuffer) else {
        throw AppError(message: OpusImportPolicy.Failure.writerFailed.message)
      }
      presentationTime = CMTimeAdd(
        presentationTime, CMTime(value: CMTimeValue(frames), timescale: 48_000))
      decoded += Int64(frames)
      reportedProgress = OpusImportPolicy.monotonicProgress(
        decoded: decoded, total: totalSamples, previous: reportedProgress)
      progress(reportedProgress)
    }
    guard decoded > 0 else {
      throw AppError(message: OpusImportPolicy.Failure.corruptStream.message)
    }

    writerInput.markAsFinished()
    let finished = DispatchSemaphore(value: 0)
    writer.finishWriting { finished.signal() }
    finished.wait()
    guard writer.status == .completed else {
      throw AppError(message: OpusImportPolicy.Failure.writerFailed.message)
    }
    progress(1)
  }

  private static func makeFormatDescription(channels: Int) throws -> CMFormatDescription {
    var format: CMFormatDescription?
    var asbd = AudioStreamBasicDescription(
      mSampleRate: 48_000,
      mFormatID: kAudioFormatLinearPCM,
      mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
      mBytesPerPacket: UInt32(channels * 2),
      mFramesPerPacket: 1,
      mBytesPerFrame: UInt32(channels * 2),
      mChannelsPerFrame: UInt32(channels),
      mBitsPerChannel: 16,
      mReserved: 0)
    guard CMAudioFormatDescriptionCreate(
      allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
      magicCookieSize: 0, magicCookie: nil, extensions: nil,
      formatDescriptionOut: &format) == noErr, let format else {
      throw AppError(message: OpusImportPolicy.Failure.writerFailed.message)
    }
    return format
  }

  private static func makeSampleBuffer(
    pcm: [Int16], frames: Int, channels: Int, format: CMFormatDescription, presentationTime: CMTime
  ) throws -> CMSampleBuffer {
    var blockBuffer: CMBlockBuffer?
    let byteCount = frames * channels * 2
    guard CMBlockBufferCreateWithMemoryBlock(
      allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
      blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
      offsetToData: 0, dataLength: byteCount, flags: 0,
      blockBufferOut: &blockBuffer) == noErr, let blockBuffer else {
      throw AppError(message: OpusImportPolicy.Failure.writerFailed.message)
    }
    let copyStatus = pcm.withUnsafeBytes { raw in
      CMBlockBufferReplaceDataBytes(
        with: raw.baseAddress!, blockBuffer: blockBuffer, offsetIntoDestination: 0, dataLength: byteCount)
    }
    guard copyStatus == kCMBlockBufferNoErr else {
      throw AppError(message: OpusImportPolicy.Failure.writerFailed.message)
    }
    var sampleBuffer: CMSampleBuffer?
    var timing = CMSampleTimingInfo(
      duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: presentationTime,
      decodeTimeStamp: .invalid)
    var sampleSize = channels * 2
    guard CMSampleBufferCreate(
      allocator: kCFAllocatorDefault, dataBuffer: blockBuffer, dataReady: true,
      makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
      sampleCount: frames, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
      sampleSizeEntryCount: 1, sampleSizeArray: &sampleSize,
      sampleBufferOut: &sampleBuffer) == noErr, let sampleBuffer else {
      throw AppError(message: OpusImportPolicy.Failure.writerFailed.message)
    }
    return sampleBuffer
  }
}
