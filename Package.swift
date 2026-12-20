// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "LinguaBridgeCoreChecks", targets: [
  .target(name: "SegmentQueueCore", path: "LinguaBridge", exclude: [
    "API.swift", "MediaSubtitle.swift", "MediaTranslationView.swift", "LiveVideoAudio.swift", "Backup.swift", "BackupView.swift", "Extras.swift", "LinguaBridgeApp.swift",
    "Live.swift", "LiveProtocol.swift", "PhraseTools.swift", "PolishViews.swift",
    "PositionedTranslation.swift", "RegionLiveVideo.swift", "RegionCaptureChannel.swift", "RegionCaptureView.swift", "RegionNativeCaptureProbe.swift", "RegionPiPPreview.swift", "RegionCapture.entitlements", "ScreenshotTools.swift", "Settings.swift", "Speech.swift",
    "HistoryTools.swift", "OfflineTranslation.swift", "LiveCameraScanner.swift", "Info.plist", "Info-SCK-Experimental.plist", "PrivacyInfo.xcprivacy", "ThirdPartyNotices.txt", "Assets.xcassets"
  ], sources: ["SegmentQueue.swift"]),
  .testTarget(name: "SegmentQueueTests", dependencies: ["SegmentQueueCore"], path: "PortableTests")
])
