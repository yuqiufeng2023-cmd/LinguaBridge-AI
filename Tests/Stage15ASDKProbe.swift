// Compile-only SDK contract; never linked into the app and never executed.
import SwiftUI
import Translation
import AVFoundation
import Speech
import VisionKit
import ReplayKit
import AppIntents
import AVKit

@MainActor struct Stage15ATranslationProbe: View {
  var body: some View {
    Text("SDK probe").translationTask(TranslationSession.Configuration(source: Locale.Language(identifier: "it"), target: Locale.Language(identifier: "zh-Hans"))) { session in
      _ = try? await session.prepareTranslation()
      _ = try? await session.translate("ciao").targetText
    }
  }
}
@MainActor func stage15ABaseline(_ exporter: AVAssetExportSession, url: URL) async throws {
  _ = await LanguageAvailability().status(from: Locale.Language(identifier: "it"), to: Locale.Language(identifier: "zh-Hans"))
  _ = await AVAudioApplication.requestRecordPermission()
  _ = SFSpeechRecognizer(locale: Locale(identifier: "it-IT"))?.isAvailable
  _ = DataScannerViewController.isSupported
  _ = AVPictureInPictureController.isPictureInPictureSupported()
  _ = RPSystemBroadcastPickerView(frame: .zero)
  try await exporter.export(to: url, as: .m4a)
  #if compiler(>=6.2)
  if #available(iOS 26.0, *) {
    let session = TranslationSession(installedSource: Locale.Language(identifier: "it"), target: Locale.Language(identifier: "zh-Hans"))
    _ = try await session.translate("ciao").targetText
    _ = AVAudioSession.CategoryOptions.allowBluetoothHFP
  } else {
    _ = AVAudioSession.CategoryOptions.allowBluetooth
  }
  #else
  _ = AVAudioSession.CategoryOptions.allowBluetooth
  #endif
}
