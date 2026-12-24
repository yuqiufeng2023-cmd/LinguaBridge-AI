import AppIntents
import AVFoundation
import Combine
import Compression
import PDFKit
import CoreTransferable
import NaturalLanguage
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// PhotosPicker file import avoids unbounded Data transfer before our own
// admission checks. No fallback to DataRepresentation on provider failure.
private struct ImportedOCRPhoto: Transferable {
  let image: UIImage
  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(importedContentType: .image) { received in
      ImportedOCRPhoto(image: try await ImageOCR.importedPhoto(received.file, limit: OCRPhotoImport.photoLimit))
    }
  }
}
private struct ImportedOCRScreenshot: Transferable {
  let image: UIImage
  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(importedContentType: .image) { received in
      ImportedOCRScreenshot(image: try await ImageOCR.importedPhoto(received.file, limit: OCRPhotoImport.screenshotLimit))
    }
  }
}
extension ImageOCR {
  @MainActor private static let providerWait = OCRProviderWait()
  @MainActor static func photo(_ item: PhotosPickerItem, screenshot: Bool = false) async throws -> UIImage {
    try await providerWait.run {
      let image: UIImage?
      if screenshot { image = try await item.loadTransferable(type: ImportedOCRScreenshot.self)?.image }
      else { image = try await item.loadTransferable(type: ImportedOCRPhoto.self)?.image }
      try Task.checkCancellation()
      guard let image else { throw OCRPhotoImport.Failure.invalid }
      return image
    }
  }
}

// Recognition applies to text, not raw microphone audio. Locked auto direction
// returns nil for ambiguous text; the separate typed-input helper uses a fallback.
enum TextDirection {
  // Language identification operates on confirmed text, not ASR confidence.
  // Unknown/mixed/short ambiguous text is kept for review rather than guessed.
  static func automaticDirection(_ text: String, first: String, second: String) -> Bool? {
    let sample = text.precomposedStringWithCanonicalMapping
    guard sample.count <= 500, sample.utf8.count <= 8192 else { return nil }
    let recognizer = NLLanguageRecognizer(); recognizer.processString(sample)
    let hypotheses = recognizer.languageHypotheses(withMaximum: 8).map { ($0.key.rawValue, $0.value) }
    return LockedDirectionPolicy.direction(sample, first: first, second: second, hypotheses: hypotheses)
  }
  static func up(_ text: String, local: Language, remote: Language, fallback: Bool) -> Bool {
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(text)
    func code(_ id: String) -> String {
      id.hasPrefix("zh") ? "zh" : String(id.split(separator: "-").first ?? "")
    }
    guard let detected = recognizer.dominantLanguage else { return fallback }
    let lang = code(detected.rawValue)
    let a = code(local.id)
    let b = code(remote.id)
    guard a != b, lang == a || lang == b else { return fallback }
    let confidence = recognizer.languageHypotheses(withMaximum: 3)[detected] ?? 0
    guard confidence >= 0.65 else { return fallback }
    return lang == a
  }
}

// Conservative text-only warning; short or ambiguous same-script text is not blocked.
extension TextDirection {
  static func likelyMismatch(_ text: String, expected: String) -> Bool {
    let sample = String(text.prefix(500))
    if LiveLanguageSanity.probableMismatch(sample, locale: expected) { return true }
    guard sample.unicodeScalars.filter({ CharacterSet.letters.contains($0) }).count >= 18 else { return false }
    func code(_ id: String) -> String { String(id.split(separator: "-").first ?? "") }
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(sample)
    let ranked = recognizer.languageHypotheses(withMaximum: 2).sorted { $0.value > $1.value }
    guard let best = ranked.first, best.value >= 0.90,
      best.value - (ranked.dropFirst().first?.value ?? 0) >= 0.30 else { return false }
    return code(best.key.rawValue) != code(expected)
  }
}

// Native marked-text state is not exposed by SwiftUI TextEditor.
@MainActor struct InterpreterInput: UIViewRepresentable {
  let value: String
  let fontSize: Double
  let label: String
  var onSubmit: (() -> Void)? = nil
  let changed: (String, Bool) -> Void
  @MainActor final class InputView: UITextView {
    var report: (() -> Void)?
    private var didFocus = false
    override func didMoveToWindow() {
      super.didMoveToWindow()
      if window != nil && !didFocus {
        didFocus = true
        DispatchQueue.main.async { [weak self] in
          guard let self, self.window != nil else { return }
          self.becomeFirstResponder()
        }
      }
    }
    override func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
      super.setMarkedText(markedText, selectedRange: selectedRange); report?()
    }
    override func unmarkText() { super.unmarkText(); report?() }
  }
  @MainActor final class Coordinator: NSObject, UITextViewDelegate {
    var parent: InterpreterInput
    var updating = false
    init(_ parent: InterpreterInput) { self.parent = parent }
    func publish(_ view: UITextView) {
      guard !updating else { return }
      parent.changed(view.text ?? "", view.markedTextRange != nil)
    }
    func textViewDidChange(_ textView: UITextView) { publish(textView) }
    // Return confirms and translates immediately; it never inserts a
    // newline. Marked (composing) text keeps the system confirm behavior.
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange,
                  replacementText text: String) -> Bool {
      if text == "\n", textView.markedTextRange == nil, let onSubmit = parent.onSubmit {
        publish(textView)
        onSubmit()
        return false
      }
      return true
    }
    func textViewDidChangeSelection(_ textView: UITextView) { publish(textView) }
  }
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeUIView(context: Context) -> InputView {
    let view = InputView()
    view.backgroundColor = .clear; view.textColor = .label
    view.font = .systemFont(ofSize: CGFloat(fontSize)); view.text = value
    view.accessibilityLabel = label; view.delegate = context.coordinator
    if onSubmit != nil { view.returnKeyType = .send }
    let coordinator = context.coordinator
    view.report = { [weak view, weak coordinator] in if let view { coordinator?.publish(view) } }
    return view
  }
  func updateUIView(_ view: InputView, context: Context) {
    let coordinator = context.coordinator; coordinator.parent = self
    coordinator.updating = true; defer { coordinator.updating = false }
    if view.markedTextRange == nil && view.text != value { view.text = value }
    view.font = .systemFont(ofSize: CGFloat(fontSize)); view.accessibilityLabel = label
  }
  static func dismantleUIView(_ view: InputView, coordinator: Coordinator) {
    view.report = nil; view.delegate = nil; view.resignFirstResponder()
  }
}

@MainActor struct InterpreterAutoSubmit: ViewModifier {
  let key: DraftAutoKey
  let fire: (DraftAutoKey) -> Void
  func body(content: Content) -> some View {
    content.task(id: key) { @MainActor in
      guard key.enabled, key.active, !key.composing, key.snapshot.hasText else { return }
      do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
      guard !Task.isCancelled else { return }
      fire(key)
    }
  }
}

// Separate manual and automatic inbox slots; no cloud transfer here.
enum ScreenshotInbox {
  static let notification = Notification.Name("LinguaBridge.ScreenshotPending")
  private static let manual = ScreenshotInboxStorage(file: FileManager.default.temporaryDirectory.appendingPathComponent("LinguaBridgePendingScreenshot.v04"))
  private static let automatic = ScreenshotInboxStorage(file: FileManager.default.temporaryDirectory.appendingPathComponent("LinguaBridgeAutomaticScreenshot.v110"))
  static var hasImage: Bool { manual.hasImage }
  static var hasAutomaticImage: Bool { automatic.hasImage }
  private static func slot(_ auto: Bool) -> ScreenshotInboxStorage { auto ? automatic : manual }
  static func put(_ data: Data, automatic: Bool = false) throws {
    guard !data.isEmpty, data.count <= OCRPhotoImport.screenshotLimit, ImageOCR.validEncodedImage(data) else {
      throw AppError(message: "请选择有效的图片（不超过25 MB）")
    }
    try slot(automatic).put(data)
  }
  static func peek(automatic: Bool = false) throws -> ScreenshotInboxStorage.Ticket? { try slot(automatic).peek() }
  static func acknowledge(_ ticket: ScreenshotInboxStorage.Ticket, automatic: Bool = false) throws -> Bool { try slot(automatic).acknowledge(ticket) }
  static func isCurrent(_ ticket: ScreenshotInboxStorage.Ticket, automatic: Bool = false) -> Bool { slot(automatic).isCurrent(ticket) }
  static func matchesContents(_ ticket: ScreenshotInboxStorage.Ticket, automatic: Bool = false) throws -> Bool { try slot(automatic).matchesContents(ticket) }
  static func claimAutomaticAttempt(_ ticket: ScreenshotInboxStorage.Ticket) -> Bool { automatic.claimAutomaticAttempt(ticket) }
  static func markConfirmedAttempt(_ ticket: ScreenshotInboxStorage.Ticket) -> Bool { automatic.markConfirmedAttempt(ticket) }
}

struct ImportScreenshotIntent: AppIntent {
  static var title: LocalizedStringResource = "导入截图翻译"
  static var description = IntentDescription("接收快捷指令中的截图，打开本机 OCR 翻译页面。")
  static var openAppWhenRun: Bool = true
  @Parameter(title: "截图图片", supportedContentTypes: [.image]) var screenshot:
    IntentFile
  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    try ScreenshotInbox.put(screenshot.data)
    NotificationCenter.default.post(name: ScreenshotInbox.notification, object: nil)
    return .result(dialog: "截图已送达，识别及翻译结果请在 App 内查看。")
  }
}

// New action is explicit about automatic OCR and paid translation. The old manual action is unchanged.
struct TranslateScreenScreenshotIntent: AppIntent {
  static var title: LocalizedStringResource = "自动翻译整屏截图"
  static var description = IntentDescription("打开屏幕翻译，按已设置的翻译引擎自动识别并翻译截图；文字可能发送到服务商并产生费用。")
  static var openAppWhenRun: Bool = true
  @Parameter(title: "截图图片", supportedContentTypes: [.image]) var screenshot: IntentFile
  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    try ScreenshotInbox.put(screenshot.data, automatic: true)
    NotificationCenter.default.post(name: ScreenshotInbox.notification, object: nil)
    return .result(dialog: "截图已送达，自动翻译需满足 App 内授权，结果请在 App 内查看。")
  }
}

// These shortcuts discover the import actions; they do not capture a screen
// themselves. A back-tap shortcut still needs the system Take Screenshot action.
struct LinguaBridgeScreenshotShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(intent: ImportScreenshotIntent(), phrases: ["在\(.applicationName)导入截图"], shortTitle: "导入截图", systemImageName: "photo.on.rectangle")
    AppShortcut(intent: TranslateScreenScreenshotIntent(), phrases: ["用\(.applicationName)翻译截图"], shortTitle: "翻译截图", systemImageName: "character.bubble")
  }
}

// Photo page language resolution: explicit picker choices win over the
// legacy local/remote pair; "auto" defers to text detection. The pure
// resolver lives in PositionedTranslation.swift for host-side tests.
enum PhotoLanguagePolicy {
  static func resolvePhotoLanguages(sourceID: String, targetID: String, local: Language, remote: Language,
                                    detectedUp: Bool, autoDirection: Bool) -> (from: Language, to: Language, auto: Bool) {
    let resolved = PhotoLanguageResolver.resolve(sourceID: sourceID, targetID: targetID,
      localID: local.id, remoteID: remote.id, up: detectedUp, autoDirection: autoDirection,
      allIDs: Language.all.map(\.id))
    let from = Language.all.first { $0.id == resolved.fromID } ?? remote
    let to = Language.all.first { $0.id == resolved.toID } ?? local
    return (from, to, resolved.auto)
  }
  static func visionLanguages(for languages: [Language], preferred: Language? = nil) -> [String] {
    ImageOCRLanguagePolicy.visionLanguages(forIDs: languages.map(\.id), preferredID: preferred?.id)
  }
}

// Shared dashed crop frame: the screen-translation calibration preview and
// the photo page region selector draw the same frame over their image.
@MainActor struct CropFrameOverlay: View {
  let normalizedRect: CGRect
  let size: CGSize
  var body: some View {
    Rectangle().strokeBorder(.orange, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
      .frame(width: size.width * normalizedRect.width, height: size.height * normalizedRect.height)
      .offset(x: size.width * normalizedRect.minX, y: size.height * normalizedRect.minY)
      .allowsHitTesting(false)
  }
}

// Drag inside the frame to move it, drag a corner handle to resize it, or
// drag outside to draw a new region. Geometry stays normalized so it
// survives display resizing; this replaces slider-based crop adjustment.
@MainActor struct DragCropFrameView<Background: View>: View {
  @Binding var normalizedRect: CGRect
  var aspectRatio: CGFloat = 9.0 / 16.0
  var maxHeight: CGFloat = 420
  @ViewBuilder var background: () -> Background
  private enum Corner { case topLeading, topTrailing, bottomLeading, bottomTrailing }
  @State private var dragAnchor: CGPoint?
  @State private var dragOrigin: CGRect?
  @State private var dragCorner: Corner?
  var body: some View {
    GeometryReader { geo in
      let w = max(1, geo.size.width), h = max(1, geo.size.height)
      ZStack(alignment: .topLeading) {
        background().frame(width: w, height: h).clipped()
        CropFrameOverlay(normalizedRect: normalizedRect, size: CGSize(width: w, height: h))
        ForEach(0..<4, id: \.self) { index in
          let point = cornerPoint(index)
          Circle().fill(Color.orange).frame(width: 22, height: 22)
            .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
            .position(x: point.x * w, y: point.y * h)
            .allowsHitTesting(false)
        }
      }.frame(width: w, height: h)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
          .onChanged { value in
            let point = CGPoint(x: min(max(value.location.x / w, 0), 1),
                                y: min(max(value.location.y / h, 0), 1))
            if dragAnchor == nil {
              dragAnchor = point
              dragOrigin = normalizedRect
              dragCorner = nearestCorner(to: point, width: w, height: h)
            }
            guard let anchor = dragAnchor, let origin = dragOrigin else { return }
            if let corner = dragCorner {
              normalizedRect = Self.resized(origin, corner: corner, to: point)
            } else if origin.contains(anchor) {
              normalizedRect = PhotoCropGeometry.moved(origin, dx: Double(point.x - anchor.x), dy: Double(point.y - anchor.y))
            } else {
              normalizedRect = PhotoCropGeometry.rect(from: anchor, to: point)
            }
          }
          .onEnded { _ in dragAnchor = nil; dragOrigin = nil; dragCorner = nil })
    }.aspectRatio(aspectRatio, contentMode: .fit)
      .frame(maxHeight: maxHeight)
      .accessibilityLabel("框选识别区域，拖动框内移动，拖动四角缩放")
  }
  private func cornerPoint(_ index: Int) -> CGPoint {
    switch index {
    case 0: return CGPoint(x: normalizedRect.minX, y: normalizedRect.minY)
    case 1: return CGPoint(x: normalizedRect.maxX, y: normalizedRect.minY)
    case 2: return CGPoint(x: normalizedRect.minX, y: normalizedRect.maxY)
    default: return CGPoint(x: normalizedRect.maxX, y: normalizedRect.maxY)
    }
  }
  private func nearestCorner(to point: CGPoint, width: CGFloat, height: CGFloat) -> Corner? {
    let corners: [(Corner, CGPoint)] = [
      (.topLeading, cornerPoint(0)), (.topTrailing, cornerPoint(1)),
      (.bottomLeading, cornerPoint(2)), (.bottomTrailing, cornerPoint(3)),
    ]
    var best: (Corner, CGFloat)?
    for (corner, cornerPoint) in corners {
      let distance = hypot((point.x - cornerPoint.x) * width, (point.y - cornerPoint.y) * height)
      if distance <= 36, best == nil || distance < best!.1 { best = (corner, distance) }
    }
    return best?.0
  }
  private static func resized(_ origin: CGRect, corner: Corner, to point: CGPoint) -> CGRect {
    let minimum: CGFloat = 0.05
    var minX = origin.minX, maxX = origin.maxX, minY = origin.minY, maxY = origin.maxY
    switch corner {
    case .topLeading: minX = min(point.x, maxX - minimum); minY = min(point.y, maxY - minimum)
    case .topTrailing: maxX = max(point.x, minX + minimum); minY = min(point.y, maxY - minimum)
    case .bottomLeading: minX = min(point.x, maxX - minimum); maxY = max(point.y, minY + minimum)
    case .bottomTrailing: maxX = max(point.x, minX + minimum); maxY = max(point.y, minY + minimum)
    }
    return PhotoCropGeometry.clampedNormalized(
      CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
  }
}

@MainActor struct RegionSelectionView: View {
  let image: UIImage
  @Binding var normalizedRect: CGRect
  var body: some View {
    DragCropFrameView(normalizedRect: $normalizedRect,
                      aspectRatio: image.size.width / max(1, image.size.height)) {
      Image(uiImage: image).resizable().scaledToFill()
    }
  }
}

@MainActor struct ScreenshotView: View {
  @EnvironmentObject private var store: Store
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scenePhase
  @AppStorage("autoTextDirection") private var autoDirection = true
  // Empty means "not chosen yet": fall back to the legacy language pair.
  @AppStorage("photoSourceID") private var photoSourceID = ""
  @AppStorage("photoTargetID") private var photoTargetID = ""
  // This page's own engine choice; selecting here must not drag other
  // pages along by changing the global active provider.
  @AppStorage("photoPageEngineV1") private var photoEngineID = ""
  @AppStorage("photoLocalFirstV1") private var photoLocalFirst = false
  @StateObject private var appleTranslator = AppleFeatureTranslator()
  @AppStorage("translationPrompt") private var screenshotPrompt = ""
  @AppStorage(TranslationPreferences.sceneKey) private var screenshotScene = "general"
  @AppStorage(TranslationPreferences.glossaryKey) private var screenshotGlossary = ""
  @AppStorage("fontSize") private var fontSize = 23.0
  @State private var photo: PhotosPickerItem?
  @State private var showCamera = false
  @State private var showAlbumPicker = false
  @State private var showLiveCamera = false
  @State private var showOffline = false
  @State private var showHistory = false
  @State private var showSettings = false
  @State private var showShortcutGuide = false
  @State private var image: UIImage?
  @State private var source = ""
  @State private var lines: [PositionedLine] = []
  @State private var translations: [Int: String] = [:]
  @State private var showOverlay = false
  @State private var shareOverlay = false
  // The photo entry opens the (non-live) camera directly, once per entry.
  @State private var cameraOpenedThisEntry = false
  @State private var result = ""
  @State private var error = ""
  @State private var up = false
  @State private var busy = false
  @State private var task: Task<Void, Never>?
  @State private var requestID = UUID()
  @State private var activeTranslationID: UUID?
  @State private var attemptedInbox: ScreenshotInboxStorage.Identity?
  @State private var regionMode = false
  @State private var regionRect = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
  // Set only by in-app imports after OCR; carries the OCR request id so a
  // newer operation or cancellation suppresses the automatic translation.
  @State private var autoTranslateToken: UUID?
  let local: Language
  let remote: Language
  var embedded = false
  // Set when hosted by the mode-selection page: the leading toolbar button
  // returns to that list instead of dismissing the whole sheet.
  var onBack: (() -> Void)?
  @Binding var visible: Bool
  init(local: Language, remote: Language, embedded: Bool = false, visible: Binding<Bool> = .constant(true),
       onBack: (() -> Void)? = nil) {
    self.local = local; self.remote = remote; self.embedded = embedded; self._visible = visible
    self.onBack = onBack
  }
  private var available: Bool { visible && scenePhase != .background }
  private var inboxReady: Bool { available && scenePhase == .active && !busy && photo == nil && !showCamera && !showLiveCamera && !showOffline && !showHistory && !showSettings && !showShortcutGuide && !shareOverlay && !regionMode }
  private var languagePair: [String] { [local.id, remote.id] }
  private var cloudSettings: CloudTextSettings {
    .init(prompt: screenshotPrompt, style: "", scene: screenshotScene,
      glossary: screenshotGlossary, credentialRevision: store.credentialRevision)
  }
  private var photoProvider: Provider {
    if let id = UUID(uuidString: photoEngineID),
       let provider = store.providers.first(where: { $0.id == id }) { return provider }
    return store.current
  }
  private func translationContext(positioned: Bool) -> ScreenshotRequestContext {
    .init(snapshot: .init(input: source, sourceID: from.id, targetID: to.id), provider: photoProvider,
      positioned: positioned, cloudSettings: cloudSettings)
  }
  private func acceptsTranslation(_ context: ScreenshotRequestContext, id: UUID) -> Bool {
    requestID == id && activeTranslationID == id && !Task.isCancelled && store.configurationWritable &&
      context.permits(current: translationContext(positioned: context.positioned), available: available)
  }
  private func invalidateTranslation() {
    if activeTranslationID != nil { cancel() }
    result = ""; translations = [:]
  }
  private var resolvedLanguages: (from: Language, to: Language, auto: Bool) {
    PhotoLanguagePolicy.resolvePhotoLanguages(sourceID: photoSourceID, targetID: photoTargetID,
      local: local, remote: remote, detectedUp: up, autoDirection: autoDirection)
  }
  var from: Language { resolvedLanguages.from }
  var to: Language { resolvedLanguages.to }
  private var sameLanguage: Bool { from.id == to.id }
  private var explicitSource: Language? { Language.all.first { $0.id == photoSourceID } }
  private var sourceSelection: Binding<String> {
    Binding(get: { photoSourceID.isEmpty ? (autoDirection ? PhotoLanguageResolver.autoID : from.id) : photoSourceID },
            set: { photoSourceID = $0; autoDirection = $0 == PhotoLanguageResolver.autoID })
  }
  private var targetSelection: Binding<String> {
    Binding(get: { photoTargetID.isEmpty ? to.id : photoTargetID }, set: { photoTargetID = $0 })
  }
  private var autoDirectionBinding: Binding<Bool> {
    Binding(get: { resolvedLanguages.auto },
            set: { autoDirection = $0; photoSourceID = $0 ? PhotoLanguageResolver.autoID : from.id })
  }
  private func swapLanguages() {
    let currentFrom = from, currentTo = to
    photoSourceID = currentTo.id
    photoTargetID = currentFrom.id
    autoDirection = false
    up = currentTo.id == local.id
  }
  @ViewBuilder private var photoBottomBar: some View {
        // Photo page bottom row only: album / shutter / live / original-
        // translation toggle. Everything else lives in the top-right menu.
        HStack(alignment: .center, spacing: 28) {
          PhotosPicker(selection: $photo, matching: .images) {
            VStack(spacing: 4) {
              Image(systemName: "photo.on.rectangle").font(.title2)
              Text("相册").font(.caption)
            }
          }.disabled(busy).accessibilityLabel("相册")
          Spacer()
          Button { showCamera = true } label: {
            VStack(spacing: 4) {
              ZStack {
                Circle().strokeBorder(Color.primary, lineWidth: 3).frame(width: 64, height: 64)
                Circle().fill(Color.primary).frame(width: 52, height: 52)
              }
              Text("快门").font(.caption)
            }
          }.disabled(busy).accessibilityLabel("拍照")
          Spacer()
          HStack(spacing: 18) {
            Button { showLiveCamera = true } label: {
              VStack(spacing: 4) {
                Image(systemName: "viewfinder").font(.title3)
                Text("实时").font(.caption2)
              }
            }.disabled(busy).accessibilityLabel("实时相机")
            Button { showOverlay.toggle() } label: {
              VStack(spacing: 4) {
                Image(systemName: showOverlay ? "character.bubble.fill" : "character.bubble").font(.title3)
                Text(showOverlay ? "译文" : "原文").font(.caption2)
              }
            }.disabled(busy || translations.isEmpty)
              .accessibilityLabel("切换原文译文显示，当前显示\(showOverlay ? "译文" : "原文")")
          }
        }.padding(.horizontal, 24).padding(.vertical, 10)
  }
  private var photoContent: some View { AnyView(photoContentInner) }
  @ViewBuilder private var photoContentInner: some View {
      VStack(spacing: 0) {
        ZStack {
          Color.black.opacity(0.04)
          if let image {
            // Pinch to zoom in place; translated text overlays the original
            // position and stays selectable for manual copy.
            ZoomedScreenshotCanvas(image: image, lines: lines,
                                   translations: showOverlay ? translations : [:])
          } else if !result.isEmpty && translations.isEmpty {
            ScrollView {
              Text(result).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding()
            }
          } else {
            Text(busy ? "正在识别并翻译…" : "拍照或从相册选图，自动识别并原位覆盖翻译。")
              .font(.subheadline).foregroundStyle(.secondary).padding()
          }
          if busy {
            VStack(spacing: 10) {
              ProgressView("处理中…")
              Button("取消", role: .destructive) {
                cancel(); error = "已取消，保留已经完成的识别原文。若已发送云端请求，仍可能计费。"
              }
            }.padding(16).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
          }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        if image != nil, !result.isEmpty, translations.isEmpty, !busy {
          HStack(spacing: 12) {
            Text(result).textSelection(.enabled).lineLimit(3)
            Spacer()
            Button { UIPasteboard.general.string = result } label: {
              Image(systemName: "doc.on.doc")
            }.accessibilityLabel("复制译文")
          }.padding(.horizontal).padding(.vertical, 8)
        }
        photoBottomBar
      }
  }
  var body: some View { AnyView(screenshotBody) }
  @ViewBuilder private var screenshotBody: some View {
    NavigationStack {
      photoContent
    }.navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .background { AppleFeatureTranslationHost(translator: appleTranslator) }
        .fullScreenCover(isPresented: $showLiveCamera) {
          LiveCameraScanner(from: from, to: to, provider: photoProvider, localFirst: photoLocalFirst) { text in
            cancel(); image = nil; lines = []; translations = [:]; result = ""; source = text; detect(force: true)
            autoTranslateToken = requestID
          }.environmentObject(store)
        }
        .sheet(isPresented: $showOffline) {
          OfflineTranslationView(initial: source, fromID: from.id, toID: to.id).environmentObject(store)
        }
        .fullScreenCover(isPresented: $showCamera) {
          PhotoCameraView(showOverlay: $showOverlay, overlayAvailable: !translations.isEmpty,
            onCapture: { img in
              showCamera = false
              if available { startCameraOCR(img) }
            },
            onAlbum: {
              showCamera = false
              DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showAlbumPicker = true }
            },
            onLive: {
              showCamera = false
              DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showLiveCamera = true }
            },
            onCancel: { showCamera = false })
        }
        .photosPicker(isPresented: $showAlbumPicker, selection: $photo, matching: .images)
        .sheet(isPresented: $showHistory) { HistoryView().environmentObject(store) }
        .sheet(isPresented: $showSettings) { SettingsView(fontSize: $fontSize).environmentObject(store) }
        .sheet(isPresented: $showShortcutGuide) {
          NavigationStack {
            ShortcutGuideView().toolbar {
              ToolbarItem(placement: .confirmationAction) { Button("完成") { showShortcutGuide = false } }
            }
          }
        }
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            if let onBack {
              Button { cancel(); onBack() } label: { Label("模式", systemImage: "chevron.left") }
            } else if !embedded {
              Button { cancel(); dismiss() } label: { Image(systemName: "xmark") }
                .accessibilityLabel("关闭")
            }
          }
          ToolbarItem(placement: .primaryAction) {
            Menu {
              Button { showHistory = true } label: { Label("历史记录", systemImage: "clock") }
              Button { showSettings = true } label: { Label("设置", systemImage: "gearshape") }
              Menu {
                // Apple AI appears once, separately from Apple offline
                // (the local-first toggle below); the provider list excludes
                // the Apple AI preset so it is never duplicated.
                Button {
                  if let id = store.activateAppleFoundationModels() { photoEngineID = id.uuidString }
                } label: {
                  Label("苹果AI（免费·端侧）",
                        systemImage: photoProvider.isAppleFoundationModels ? "checkmark.circle.fill" : "sparkles")
                }
                ForEach(store.providers.filter { !$0.isAppleFoundationModels }) { provider in
                  Button { photoEngineID = provider.id.uuidString } label: {
                    Label("\(provider.name) · \(provider.model.isEmpty ? "未配置模型" : provider.model)",
                          systemImage: photoProvider.id == provider.id ? "checkmark.circle.fill" : "circle")
                  }.disabled(provider.model.isEmpty || provider.textModelIssue != nil)
                }
                Button { showSettings = true } label: { Label("管理 / 添加引擎", systemImage: "slider.horizontal.3") }
              } label: { Label("选择翻译引擎", systemImage: "cpu") }.disabled(busy)
              Toggle(isOn: $photoLocalFirst) { Label("先用 Apple 离线翻译", systemImage: "iphone") }
              if image != nil, !translations.isEmpty {
                Button("分享译文覆盖图") { shareOverlay = true }
              }
              Button { showOffline = true } label: { Label("Apple 离线翻译文字", systemImage: "iphone") }
                .disabled(busy || sameLanguage || source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
              Divider()
              Button("读取快捷指令送来的图片") { receive(explicit: true) }.disabled(busy)
              if ScreenshotInbox.hasImage {
                Button("放弃待导入截图", role: .destructive) {
                  do { if let ticket = try ScreenshotInbox.peek() { _ = try ScreenshotInbox.acknowledge(ticket); attemptedInbox = nil } }
                  catch { self.error = error.localizedDescription }
                }.disabled(busy)
              }
              Button { showShortcutGuide = true } label: { Label("截图翻译快捷指令", systemImage: "bolt") }
              Button("清除图片和译文", role: .destructive) {
                cancel()
                regionMode = false
                image = nil
                source = ""
                result = ""
                lines = []
                translations = [:]
                showOverlay = false
              }
            } label: {
              Image(systemName: "ellipsis.circle")
            }.accessibilityLabel("更多")
          }
        }
        .sheet(isPresented: $shareOverlay) {
          if let image { OverlayShareView(image: image, lines: lines, translations: translations) }
        }
        .onAppear { if visible { receive(); openCameraOnEntry() } }
        .onChange(of: visible) { _, value in
          if value { receive(); openCameraOnEntry() }
          else { cameraOpenedThisEntry = false; cancel() }
        }
        .onReceive(NotificationCenter.default.publisher(for: ScreenshotInbox.notification).receive(on: DispatchQueue.main)) { _ in if visible && !busy { receive() } }
        .onChange(of: inboxReady) { _, ready in if ready { receive() } }
        .onChange(of: photo) { _, item in
          guard let item = item else { return }
          guard available else { photo = nil; return }
          activeTranslationID = nil
          requestID = UUID()
          task?.cancel()
          task = nil
          let id = UUID()
          requestID = id
          busy = true
          result = ""
          task = Task {
            defer {
              if requestID == id {
                busy = false
                photo = nil
                task = nil
              }
            }
            do {
              let img = try await ImageOCR.photo(item)
              guard available, requestID == id, !Task.isCancelled else { return }
              try await recognize(img, id: id, inAppImport: true)
            } catch {
              if available, requestID == id, !Task.isCancelled { self.error = error.localizedDescription }
            }
          }
        }
        .onDisappear { cancel() }
        .onChange(of: scenePhase) { _, phase in
          if phase == .background { cancel() }
          else if phase == .active && visible { receive() }
        }
        .onChange(of: languagePair) { _, _ in cancel(); result = ""; translations = [:]; detect() }
        .onChange(of: photoEngineID) { _, _ in cancel(); result = ""; translations = [:] }
        .onChange(of: source) { _, _ in invalidateTranslation() }
        .onChange(of: up) { _, _ in invalidateTranslation() }
        .onChange(of: cloudSettings) { _, _ in invalidateTranslation() }
        .onChange(of: store.configurationWritable) { _, writable in if !writable { invalidateTranslation() } }
        .onChange(of: photoSourceID) { _, _ in invalidateTranslation(); detect() }
        .onChange(of: photoTargetID) { _, _ in invalidateTranslation() }
        // Runs after the invalidation handlers above, once OCR state settled:
        // in-app imports translate automatically through the normal entry.
        .onChange(of: autoTranslateToken) { _, _ in attemptAutoTranslate() }
        .onChange(of: busy) { _, _ in attemptAutoTranslate() }
        .alert("提示", isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } }))
      {
        Button("好", role: .cancel) { error = "" }
      } message: {
        Text(error)
      }
    }
  // OCR sets the token while busy is still true; the attempt must also
  // run when busy clears, otherwise album/camera imports never translate.
  private func attemptAutoTranslate() {
    guard let token = autoTranslateToken, token == requestID, store.configurationWritable else { return }
    guard PhotoAutoTranslatePolicy.shouldAutoTranslate(inAppImport: true,
      sourceEmpty: source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      busy: busy, sameLanguage: sameLanguage) else { return }
    autoTranslateToken = nil
    let canPosition = !lines.isEmpty && lines.count <= PositionedTranslation.maxLines
      && source == lines.map(\.text).joined(separator: "\n")
    translate(positioned: canPosition)
  }
  // Direct camera on entry (not live mode), once per entry and only when
  // there is no image or pending shortcut screenshot to show instead.
  private func openCameraOnEntry() {
    guard visible, scenePhase == .active, image == nil, !busy, !showCamera, !showLiveCamera,
      !ScreenshotInbox.hasImage, !cameraOpenedThisEntry else { return }
    cameraOpenedThisEntry = true
    showCamera = true
  }
  func detect(force: Bool = false) {
    // An explicit source choice is never overridden by detection; the
    // explicit "重新判断语言" action first returns the source to automatic.
    if force { photoSourceID = PhotoLanguageResolver.autoID; autoDirection = true }
    guard resolvedLanguages.auto else { return }
    up = TextDirection.up(source, local: local, remote: remote, fallback: up)
  }
  func cancel() {
    activeTranslationID = nil
    autoTranslateToken = nil
    requestID = UUID()
    task?.cancel()
    task = nil
    busy = false
    photo = nil
  }
  func startCameraOCR(_ image: UIImage) {
    guard available, !busy else { return }
    let id = UUID(); requestID = id; busy = true; result = ""
    task = Task {
      defer { if requestID == id { busy = false; task = nil } }
      do { try await recognize(image, id: id, inAppImport: true) }
      catch { if available, requestID == id, !Task.isCancelled { self.error = error.localizedDescription } }
    }
  }
  func confirmRegion() {
    guard available, !busy, let image else { return }
    let id = UUID(); requestID = id; busy = true; result = ""
    let rect = regionRect
    task = Task {
      defer { if requestID == id { busy = false; task = nil } }
      do { try await recognizeRegion(image, normalized: rect, id: id) }
      catch { if available, requestID == id, !Task.isCancelled { self.error = error.localizedDescription } }
    }
  }
  func recognizeRegion(_ img: UIImage, normalized: CGRect, id: UUID) async throws {
    guard let cg = img.cgImage else { throw AppError(message: "无法读取图片，请重新导入。") }
    let bounds = PhotoCropGeometry.pixelRect(normalized: normalized,
      imageSize: CGSize(width: cg.width, height: cg.height))
    guard bounds.width >= 1, bounds.height >= 1, let cropped = cg.cropping(to: bounds) else {
      throw AppError(message: "框选区域无效，请调整框选范围后重试。")
    }
    let cropImage = UIImage(cgImage: cropped, scale: 1, orientation: .up)
    let detected: [PositionedLine]
    do {
      detected = try await ImageOCR.positioned(cropImage,
        languages: PhotoLanguagePolicy.visionLanguages(for: Language.all, preferred: explicitSource))
    } catch {
      // Keep the previous full-image text; only the empty-region outcome
      // gets the region-specific guidance.
      if (error as? AppError)?.message == "未识别到文字" {
        throw AppError(message: "框选区域内未识别到文字，请调整框选范围后重试。")
      }
      throw error
    }
    guard available, requestID == id, !Task.isCancelled else { return }
    let effective = CGRect(x: bounds.minX / CGFloat(cg.width), y: bounds.minY / CGFloat(cg.height),
      width: bounds.width / CGFloat(cg.width), height: bounds.height / CGFloat(cg.height))
    translations = [:]
    lines = PhotoCropGeometry.remap(detected, in: effective)
    source = lines.map(\.text).joined(separator: "\n")
    regionMode = false
    detect()
    autoTranslateToken = id
  }
  func receive(explicit: Bool = false) {
    // An explicit import leaves region selection; automatic inbox delivery
    // waits until the user finishes framing the current image.
    if explicit { regionMode = false }
    guard !regionMode else { return }
    guard available, scenePhase == .active, !busy, photo == nil,
      !showCamera, !showLiveCamera, !showOffline, !showHistory, !showSettings,
      !showShortcutGuide, !shareOverlay else { return }
    let ticket: ScreenshotInboxStorage.Ticket
    do {
      guard let next = try ScreenshotInbox.peek() else { if explicit { error = "没有待导入截图，请先运行快捷指令。" }; return }
      guard explicit || attemptedInbox != next.identity else { return }
      ticket = next; attemptedInbox = next.identity
    } catch { if explicit { self.error = error.localizedDescription }; return }
    let data = ticket.data
    let id = UUID()
    requestID = id
    busy = true
    result = ""
    task = Task {
      defer {
        if requestID == id {
          busy = false
          task = nil
        }
      }
      do {
        guard let img = await ImageOCR.downsample(data) else {
          throw AppError(message: "截图读取失败，请重新通过快捷指令导入截图。")
        }
        guard available, requestID == id, !Task.isCancelled else { return }
        try await recognize(img, id: id)
        guard available, requestID == id, !Task.isCancelled else { return }
        guard try ScreenshotInbox.acknowledge(ticket) else { throw AppError(message: "截图已失效，请重新导入") }
      } catch {
        if available, requestID == id, !Task.isCancelled { self.error = error.localizedDescription }
      }
    }
  }
  func recognize(_ img: UIImage, id: UUID, inAppImport: Bool = false) async throws {
    let normalized = try await ImageOCR.upright(img)
    try Task.checkCancellation()
    guard available, requestID == id else { return }
    // Keep the last complete image/text pair until the new OCR actually succeeds.
    // Widened multilingual candidates; an explicit source language ranks first.
    let detected = try await ImageOCR.positioned(normalized,
      languages: PhotoLanguagePolicy.visionLanguages(for: Language.all, preferred: explicitSource))
    guard available, requestID == id, !Task.isCancelled else { return }
    image = normalized
    regionMode = false
    translations = [:]
    lines = detected
    source = detected.map(\.text).joined(separator: "\n")
    detect()
    // In-app imports translate automatically; inbox imports keep waiting
    // for the existing in-app authorization flow.
    if inAppImport { autoTranslateToken = id }
  }
  func translate(positioned: Bool = false) {
    guard available, !busy else { return }
    guard store.configurationWritable else { error = "翻译配置不可用，请检查设置。"; return }
    let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    guard !sameLanguage else { error = "源语言与目标语言相同，请更换目标语言后再翻译。"; return }
    if positioned {
      guard !lines.isEmpty, lines.count <= PositionedTranslation.maxLines,
        source == lines.map(\.text).joined(separator: "\n") else {
        error = "识别文字已改变，请使用普通翻译。"; return
      }
    }
    let context = translationContext(positioned: positioned)
    let p = context.provider
    let src = from
    let dst = to
    let id = UUID()
    requestID = id
    activeTranslationID = id
    busy = true
    result = ""
    translations = [:]
    let captured = lines
    task = Task {
      defer {
        if requestID == id {
          activeTranslationID = nil
          busy = false
          task = nil
        }
      }
      do {
        guard acceptsTranslation(context, id: id) else { return }
        // Local first when the page toggle is on: Apple on-device
        // translation per OCR line (so the overlay still works), and
        // only fall through to the selected engine if local fails.
        // Apple AI model not ready: automatically downgrade to Apple
        // offline (in-place per line) instead of repeating the prompt.
        let appleFallback = p.appleAIUnavailable
        if photoLocalFirst || appleFallback {
          do {
            try await appleTranslator.requireInstalled(from: src.id, to: dst.id)
            let t: String
            if positioned {
              var mapped: [Int: String] = [:]
              for line in captured {
                guard acceptsTranslation(context, id: id) else { return }
                mapped[line.id] = try await appleTranslator.translate(line.text, from: src.id, to: dst.id)
              }
              guard acceptsTranslation(context, id: id),
                source == captured.map(\.text).joined(separator: "\n") else { return }
              translations = mapped
              showOverlay = true
              t = captured.compactMap { mapped[$0.id] }.joined(separator: "\n")
            } else {
              t = try await appleTranslator.translate(text, from: src.id, to: dst.id)
              guard acceptsTranslation(context, id: id) else { return }
            }
            result = t
            store.record(
              .init(original: text, translated: t, from: src.name, to: dst.name,
                model: "Apple 离线翻译", kind: .photo))
            return
          } catch is CancellationError {
            return
          } catch {
            guard acceptsTranslation(context, id: id) else { return }
            // Apple AI unavailable and offline also failed: surface the
            // offline error once, do not fall through to the model prompt.
            if appleFallback { throw error }
            // Local unavailable (pack missing etc.): use the engine.
          }
        }
        let key = p.isAppleFoundationModels ? "" : try KeyStore.requireAvailableKey(p)
        let api = TranslationAPI(provider: p, key: key)
        let raw = try await api.translate(
          positioned ? PositionedTranslation.payload(captured) : text, from: src.english,
          to: dst.english, custom: context.cloudSettings?.prompt ?? "", positioned: positioned,
          preferenceSnapshot: context.cloudSettings?.preferences, authorizePart: {
            acceptsTranslation(context, id: id) && (p.isAppleFoundationModels || KeyStore.matches(key, provider: p))
          })
        guard acceptsTranslation(context, id: id) else { return }
        guard p.isAppleFoundationModels || KeyStore.matches(key, provider: p) else { throw AppError(message: "密钥已变化或无法读取，旧译文未采用。") }
        let t: String
        if positioned {
          guard source == captured.map(\.text).joined(separator: "\n") else { return }
          let mapped = try PositionedTranslation.parse(raw, lines: captured)
          translations = mapped
          showOverlay = true
          t = captured.compactMap { mapped[$0.id] }.joined(separator: "\n")
        } else {
          t = raw
        }
        result = t
        store.record(
          .init(original: text, translated: t, from: src.name, to: dst.name, model: p.model, kind: .photo))
      } catch { if acceptsTranslation(context, id: id) { self.error = error.localizedDescription } }
    }
  }
}


// Custom photo camera (design bottom row: album / shutter / live +
// original-translation toggle on the same screen). Replaces the system
// UIImagePickerController for the photo-translation entry, whose own UI
// cannot show those controls. Capture hands the still image back for
// OCR + automatic in-place translation; nothing is uploaded here.
@MainActor final class PhotoCameraController: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
  let session = AVCaptureSession()
  private let output = AVCapturePhotoOutput()
  private var configured = false
  var onCapture: ((UIImage) -> Void)?
  func start() {
    guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
    if !configured {
      session.beginConfiguration()
      session.sessionPreset = .photo
      if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
         let input = try? AVCaptureDeviceInput(device: device),
         session.canAddInput(input) {
        session.addInput(input)
      }
      if session.canAddOutput(output) { session.addOutput(output) }
      session.commitConfiguration()
      configured = true
    }
    if !session.isRunning {
      let session = session
      DispatchQueue.global(qos: .userInitiated).async { session.startRunning() }
    }
  }
  func stop() {
    if session.isRunning {
      let session = session
      DispatchQueue.global(qos: .userInitiated).async { session.stopRunning() }
    }
  }
  func capture() {
    guard session.isRunning else { return }
    output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
  }
  nonisolated func photoOutput(_ output: AVCapturePhotoOutput,
                               didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
    guard error == nil, let data = photo.fileDataRepresentation(),
          let image = UIImage(data: data) else { return }
    Task { @MainActor [weak self] in self?.onCapture?(image) }
  }
}

@MainActor struct PhotoCameraPreview: UIViewRepresentable {
  let session: AVCaptureSession
  func makeUIView(context: Context) -> UIView {
    let view = UIView()
    let layer = AVCaptureVideoPreviewLayer(session: session)
    layer.videoGravity = .resizeAspectFill
    view.layer.addSublayer(layer)
    context.coordinator.layer = layer
    return view
  }
  func updateUIView(_ uiView: UIView, context: Context) {
    context.coordinator.layer?.frame = uiView.bounds
  }
  func makeCoordinator() -> Coordinator { Coordinator() }
  @MainActor final class Coordinator { var layer: AVCaptureVideoPreviewLayer? }
}

@MainActor struct PhotoCameraView: View {
  @Environment(\.scenePhase) private var phase
  @Environment(\.openURL) private var openURL
  @StateObject private var camera = PhotoCameraController()
  @State private var status: AVAuthorizationStatus = .notDetermined
  @Binding var showOverlay: Bool
  let overlayAvailable: Bool
  let onCapture: (UIImage) -> Void
  let onAlbum: () -> Void
  let onLive: () -> Void
  let onCancel: () -> Void
  // Directly presentable (e.g. home camera button -> fullScreenCover)
  // without first hosting the photo page form.
  init(showOverlay: Binding<Bool> = .constant(false), overlayAvailable: Bool = false,
       onCapture: @escaping (UIImage) -> Void, onAlbum: @escaping () -> Void = {},
       onLive: @escaping () -> Void = {}, onCancel: @escaping () -> Void = {}) {
    self._showOverlay = showOverlay
    self.overlayAvailable = overlayAvailable
    self.onCapture = onCapture
    self.onAlbum = onAlbum
    self.onLive = onLive
    self.onCancel = onCancel
  }
  var body: some View {
    ZStack(alignment: .bottom) {
      Color.black.ignoresSafeArea()
      if status == .authorized {
        PhotoCameraPreview(session: camera.session).ignoresSafeArea()
      } else {
        VStack(spacing: 14) {
          Text(status == .denied || status == .restricted ? "相机权限未开启" : "正在检查相机权限")
            .foregroundStyle(.white).font(.headline)
          if status == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
            Button("前往系统设置") { openURL(url) }
          }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      // Design bottom row, on the camera screen itself.
      HStack(alignment: .center, spacing: 28) {
        Button { camera.stop(); onAlbum() } label: {
          VStack(spacing: 4) {
            Image(systemName: "photo.on.rectangle").font(.title2)
            Text("相册").font(.caption)
          }
        }.accessibilityLabel("相册")
        Spacer()
        Button { camera.capture() } label: {
          ZStack {
            Circle().strokeBorder(Color.white, lineWidth: 3).frame(width: 68, height: 68)
            Circle().fill(Color.white).frame(width: 54, height: 54)
          }
        }.disabled(status != .authorized).accessibilityLabel("拍照")
        Spacer()
        HStack(spacing: 18) {
          Button { camera.stop(); onLive() } label: {
            VStack(spacing: 4) {
              Image(systemName: "viewfinder").font(.title3)
              Text("实时").font(.caption2)
            }
          }.accessibilityLabel("实时翻译")
          Button { showOverlay.toggle() } label: {
            VStack(spacing: 4) {
              Image(systemName: showOverlay ? "character.bubble.fill" : "character.bubble").font(.title3)
              Text(showOverlay ? "译文" : "原文").font(.caption2)
            }
          }.disabled(!overlayAvailable)
            .accessibilityLabel("切换原文译文显示，当前显示\(showOverlay ? "译文" : "原文")")
        }
      }.foregroundStyle(.white).padding(.horizontal, 24).padding(.bottom, 28)
      VStack {
        HStack {
          Button { camera.stop(); onCancel() } label: {
            Image(systemName: "xmark.circle.fill").font(.title2)
          }.accessibilityLabel("取消")
          Spacer()
        }.foregroundStyle(.white).padding(20)
        Spacer()
      }
    }
    .onAppear {
      camera.onCapture = onCapture
      status = AVCaptureDevice.authorizationStatus(for: .video)
      if status == .authorized { camera.start() }
    }
    .onDisappear { camera.stop() }
    .onChange(of: phase) { _, value in
      if value == .active, status == .authorized { camera.start() }
      if value == .background { camera.stop() }
    }
    .task {
      guard status == .notDetermined else { return }
      _ = await AVCaptureDevice.requestAccess(for: .video)
      status = AVCaptureDevice.authorizationStatus(for: .video)
      if status == .authorized { camera.start() }
    }
  }
}

struct ShortcutGuideView: View {
  var body: some View {
    List {
      Section("在快捷指令 App 创建") {
        if let url = URL(string: "shortcuts://create-shortcut") { Link("打开快捷指令 · 新建", destination: url) }
        Text("1. 新建快捷指令，命名为截图翻译。")
        Text("2. 添加系统操作：截屏（Take Screenshot）。")
        Text("3. 搜索 AI 随身翻译，选择“自动翻译整屏截图”，将截屏作为图片参数。原来的“导入截图翻译”仍需手动确认。")
        Text("4. 运行一次并完成系统授权。自动动作会按已选择的屏幕翻译设置提交 OCR 文字；可能产生费用。")
      }
      Section("备用方案") {
        Text("如果快捷指令没有显示导入操作，可以手动截图保存到相册，再在 App 内选择截图。也可在快捷指令中使用打开 URL 操作进入截图页（不会自动导入图片）。")
        Text("linguabridge://screenshot").textSelection(.enabled)
        Button("复制打开地址") { UIPasteboard.general.string = "linguabridge://screenshot" }
      }
      Section("限制") {
        Text("新建入口仅打开系统快捷指令编辑器，不能静默安装整套快捷指令。自动动作仍需要系统截屏步骤和权限。翻译结果在本 App 内显示；跨应用覆盖、自动返回原 App 尚未实现。")
      }
    }.navigationTitle("截图快捷指令")
  }
}

@MainActor struct UsageView: View {
  @State private var items: [UsageReceipt] = []
  @State private var storageWarning = false
  @State private var loading = false
  @State private var loadID = UUID()
  @State private var loadTask: Task<Void, Never>?
  @State private var selected = ""
  @State private var inputRate = ""
  @State private var outputRate = ""
  @State private var confirm = false
  func load(clear: Bool = false) {
    loadTask?.cancel()
    let id = UUID(); loadID = id; loading = true
    loadTask = Task {
      if clear { _ = await UsageLedger.shared.clear() }
      let snapshot = await UsageLedger.shared.snapshot()
      guard loadID == id, !Task.isCancelled else { return }
      items = snapshot.items; storageWarning = snapshot.hasError
      if !groups.contains(where: { groupKey($0) == selected }) { selected = "" }
      loading = false; loadTask = nil
    }
  }
  func groupKey(_ r: UsageReceipt) -> String { r.providerID.uuidString + "|" + r.model }
  var filtered: [UsageReceipt] {
    selected.isEmpty ? items : items.filter { groupKey($0) == selected }
  }
  var groups: [UsageReceipt] {
    var seen = Set<String>()
    return items.filter { seen.insert(groupKey($0)).inserted }
  }
  var estimate: Double? {
    guard !selected.isEmpty, let a = Double(inputRate.replacingOccurrences(of: ",", with: ".")),
      let b = Double(outputRate.replacingOccurrences(of: ",", with: ".")), a.isFinite, b.isFinite,
      a >= 0, b >= 0
    else { return nil }
    return UsageReceipt.aggregateEstimate(filtered, inputRate: a, outputRate: b)
  }
  var body: some View {
    Form {
      Section("普通翻译 API · 最近最多 2000 个响应") {
        if storageWarning { Text("统计文件读取或写入失败，数据可能不完整。").foregroundStyle(.red) }
        Picker("模型", selection: $selected) {
          Text("全部模型").tag("")
          ForEach(groups) { r in Text("\(r.provider) · \(r.model)").tag(groupKey(r)) }
        }
        LabeledContent("HTTP 成功响应", value: "\(filtered.count)")
        LabeledContent(
          "有完整 Token 数据", value: "\(filtered.filter{$0.input != nil && $0.output != nil}.count)")
        LabeledContent("已知输入 Token", value: "\(filtered.compactMap(\.input).reduce(0,+))")
        LabeledContent("已知输出 Token", value: "\(filtered.compactMap(\.output).reduce(0,+))")
      }
      Section("手动费用估算 · 美元 / 百万 Token") {
        Text("先选择单个模型，再输入服务商实际费率。未返回 Token 的请求不计入金额；按统一输入/输出单价粗略估算，未区分缓存读写费率；不含实时音频、额外收费及未记录的请求。不是实际账单。").font(
          .caption
        ).foregroundColor(.secondary)
        TextField("输入单价 USD", text: $inputRate).keyboardType(.decimalPad)
        TextField("输出单价 USD", text: $outputRate).keyboardType(.decimalPad)
        if let estimate = estimate {
          LabeledContent("估计金额", value: String(format: "$%.6f", estimate))
        } else {
          Text("请选择单个模型并填写有效单价；无完整数据或金额超限时无法估算").foregroundColor(.secondary)
        }
      }
      Section("最近响应") {
        ForEach(filtered.prefix(30)) { r in
          VStack(alignment: .leading) {
            Text("\(r.provider) · \(r.model)").font(.subheadline)
            Text(
              "\(r.date.formatted()) · 输入 \(r.input.map{String($0)} ?? "未知") / 输出 \(r.output.map{String($0)} ?? "未知")"
            ).font(.caption).foregroundColor(.secondary)
          }
        }
      }
      Section {
        if loading { ProgressView("正在读取统计…") }
        Button("刷新") { load() }.disabled(loading)
        Button("清除本机用量记录", role: .destructive) { confirm = true }.disabled(loading)
      }
    }.navigationTitle("API 用量")
      .onAppear { load() }
      .onDisappear { loadID = UUID(); loadTask?.cancel(); loadTask = nil; loading = false }
      .onChange(of: selected) { _, _ in
      inputRate = ""
      outputRate = ""
    }.confirmationDialog("删除本机统计记录？", isPresented: $confirm) {
      Button("清除", role: .destructive) {
        load(clear: true)
      }
    }
  }
}

// Draw an overlay on a copy of the screenshot, not on another application's screen.
@MainActor struct PositionedPreview: View {
  let image: UIImage
  let lines: [PositionedLine]
  let translations: [Int: String]
  var body: some View {
    GeometryReader { geo in
      let ratio = min(
        geo.size.width / max(1, image.size.width), geo.size.height / max(1, image.size.height))
      let w = image.size.width * ratio
      let h = image.size.height * ratio
      ZStack(alignment: .topLeading) {
        Image(uiImage: image).resizable().frame(width: w, height: h)
        ForEach(lines) { line in
          if let text = translations[line.id] {
            let width = max(1, CGFloat(line.width) * w)
            let height = max(1, CGFloat(line.height) * h)
            Text(text).font(.system(size: max(4, height * 0.85), weight: .medium)).foregroundColor(
              .black
            ).lineLimit(1).minimumScaleFactor(0.15).textSelection(.enabled)
              .frame(width: width, height: height).background(Color.white.opacity(0.96)).clipped()
              .position(x: CGFloat(line.x) * w + width / 2, y: CGFloat(line.y) * h + height / 2)
          }
        }
      }.frame(width: w, height: h).clipped().frame(maxWidth: .infinity, maxHeight: .infinity)
    }.aspectRatio(image.size.width / max(1, image.size.height), contentMode: .fit)
      .accessibilityLabel("截图及位置对应译文")
  }
}
@MainActor struct OverlayShareView: View {
  @Environment(\.dismiss) private var dismiss
  let image: UIImage
  let lines: [PositionedLine]
  let translations: [Int: String]
  @State private var renderedPNG: Data?
  @State private var renderFinished = false
  var body: some View { AnyView(screenshotBody) }
  @ViewBuilder private var screenshotBody: some View {
    NavigationStack {
      VStack {
        ZoomedScreenshotCanvas(image: image, lines: lines, translations: translations).padding()
        if let data = renderedPNG {
          ShareLink(
            item: ExportedScreenshot(data: data),
            preview: SharePreview("翻译截图", image: Image(uiImage: UIImage(data: data) ?? image))
          ) { Label("分享 PNG", systemImage: "square.and.arrow.up") }.buttonStyle(.borderedProminent)
        }
        Text("图片可能包含私人聊天内容，分享前请检查。较长译文会缩小显示，完整译文请查看文字结果。 ").font(.caption).foregroundColor(
          .secondary
        ).padding()
        if !renderFinished { ProgressView("正在生成图片") }
        else if renderedPNG == nil { Text("图片生成失败").foregroundStyle(.secondary) }
      }.task {
        guard !renderFinished else { return }
        renderedPNG = render()
        renderFinished = true
      }.navigationTitle("译文覆盖图").toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
      }
    }
  }
  func render() -> Data? {
    let renderer = ImageRenderer(
      content: PositionedPreview(image: image, lines: lines, translations: translations).frame(
        width: image.size.width, height: image.size.height))
    renderer.scale = 1
    return renderer.uiImage?.pngData()
  }
}
struct ExportedScreenshot: Transferable {
  let data: Data
  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .png) { $0.data }
  }
}


// One coordinate space for image and overlays. Rendering/export remains at original scale.
@MainActor struct ZoomedScreenshotCanvas: View {
  let image: UIImage
  let lines: [PositionedLine]
  let translations: [Int: String]
  @State private var zoom: CGFloat = 1
  @GestureState private var pinch: CGFloat = 1
  private var effectiveZoom: CGFloat { min(6, max(1, zoom * pinch)) }
  var body: some View {
    GeometryReader { geo in
      let ratio = min(geo.size.width / max(1, image.size.width), geo.size.height / max(1, image.size.height))
      let width = max(1, image.size.width * ratio * effectiveZoom)
      let height = max(1, image.size.height * ratio * effectiveZoom)
      ScrollView([.horizontal, .vertical]) {
        PositionedPreview(image: image, lines: lines, translations: translations)
          .frame(width: width, height: height)
          .frame(minWidth: geo.size.width, minHeight: geo.size.height)
          .contentShape(Rectangle())
          .onTapGesture(count: 2) { withAnimation(.easeInOut(duration: 0.18)) { zoom = zoom > 1 ? 1 : 2.5 } }
      }.simultaneousGesture(MagnifyGesture()
        .updating($pinch) { value, state, _ in state = value.magnification }
        .onEnded { value in zoom = min(6, max(1, zoom * value.magnification)) })
      .accessibilityLabel("可缩放图片与位置译文")
    }
  }
}
@MainActor struct ZoomedScreenshotView: View {
  @Environment(\.dismiss) private var dismiss
  let image: UIImage
  let lines: [PositionedLine]
  let translations: [Int: String]
  @State private var overlay = true
  var body: some View { AnyView(screenshotBody) }
  @ViewBuilder private var screenshotBody: some View {
    NavigationStack {
      VStack {
        if !translations.isEmpty { Toggle("显示译文", isOn: $overlay).padding(.horizontal) }
        ZoomedScreenshotCanvas(image: image, lines: lines, translations: overlay ? translations : [:])
        Text("双指缩放、拖动浏览，双击放大或恢复。缩放不会重新翻译。").font(.caption).foregroundStyle(.secondary).padding()
      }.navigationTitle("图片预览").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
    }
  }
}


// Per-page independent engine picker: no "follow global" row, Apple AI
// appears exactly once and separately from Apple offline, and the provider
// list excludes the Apple AI preset so it is never duplicated.
@MainActor struct IndependentEnginePicker: View {
  let providers: [Provider]
  @Binding var selection: String
  var body: some View {
    Picker("翻译引擎", selection: $selection) {
      Text("Apple 离线翻译").tag(FeatureTranslationEngine.appleID)
      Text("苹果AI（免费·端侧）").tag(FeatureTranslationEngine.appleFoundationModelsID)
      ForEach(providers.filter { !$0.isAppleFoundationModels }) {
        Text("\($0.name) · \($0.model)").tag($0.id.uuidString)
      }
      if selection != FeatureTranslationEngine.appleID,
         selection != FeatureTranslationEngine.appleFoundationModelsID,
         !providers.contains(where: { $0.id.uuidString == selection && !$0.isAppleFoundationModels }) {
        Text("已选引擎不可用，请重新选择").tag(selection)
      }
    }
  }
}

// Unified mode-selection page: region / screen / file (photo entry lives
// on the translation home and opens the camera directly).
@MainActor struct ScreenTranslationView: View {
  // Internal capture routes; the user first picks one of the pages below,
  // then chooses engine and options on that page before starting. Screen
  // page covers screenshot + shortcut.
  enum Mode: String, CaseIterable, Identifiable {
    case region, full, shortcut
    var id: String { rawValue }
    var label: String { switch self { case .region: return "区域翻译"; case .full: return "全屏截图翻译"; case .shortcut: return "快捷指令翻译" } }
  }
  enum Page: String, CaseIterable, Identifiable {
    case photo, region, screen, file
    var id: String { rawValue }
    var title: String { switch self { case .photo: return "拍照翻译"; case .region: return "区域翻译"; case .screen: return "屏幕翻译"; case .file: return "文件翻译" } }
    var subtitle: String {
      switch self {
      case .photo: return "拍照或从相册选图，识别文字后翻译"
      case .region: return "框选区域持续识别，字幕与画中画设置都在这里"
      case .screen: return "整屏截图或快捷指令截图，译文原位覆盖"
      case .file: return "PDF、txt、md、docx 等文件提取文字后翻译"
      }
    }
    var icon: String { switch self { case .photo: return "camera.fill"; case .region: return "crop"; case .screen: return "iphone"; case .file: return "doc.text" } }
  }
  @State private var page: Page?
  @EnvironmentObject private var store: Store
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @StateObject private var appleTranslator = AppleFeatureTranslator()
  @AppStorage("regionEngineV110") private var regionEngine = ""
  @AppStorage("fullScreenEngineV110") private var fullEngine = ""
  @AppStorage("shortcutEngineV110") private var shortcutEngine = ""
  @State private var showPacks = false
  @State private var showHistory = false
  @State private var activeLeaseID: UUID?
  @State private var showCaptureRegion = false
  private var engineSelection: Binding<String> {
    switch mode { case .region: return $regionEngine; case .full: return $fullEngine; case .shortcut: return $shortcutEngine }
  }
  @AppStorage("screenTranslationModeV110") private var mode = Mode.full
  @AppStorage("screenSourceV110") private var fullFromID = "auto"
  @AppStorage("screenTargetV110") private var fullToID = "zh-CN"
  @AppStorage("regionSourceV110") private var regionFromID = "it-IT"
  @AppStorage("regionTargetV110") private var regionToID = "zh-CN"
  @AppStorage("shortcutSourceV110") private var shortcutFromID = "auto"
  @AppStorage("shortcutTargetV110") private var shortcutToID = "zh-CN"
  @AppStorage("fileEngineV110") private var fileEngine = ""
  @AppStorage("fileSourceV110") private var fileFromID = "auto"
  @AppStorage("fileTargetV110") private var fileToID = "zh-CN"
  // All subtitle settings live on the region page: screen subtitle bar
  // (above) plus the cross-app PiP caption style (same keys as the PiP page).
  @AppStorage(RegionPiPCaptionStyle.sizeKey) private var pipSubtitleSize = RegionPiPCaptionStyle.Size.automatic.rawValue
  @AppStorage(RegionPiPCaptionStyle.themeKey) private var pipSubtitleTheme = RegionPiPCaptionStyle.Theme.whiteOnBlack.rawValue
  private var sourceSelection: Binding<String> {
    switch mode { case .region: return $regionFromID; case .full: return $fullFromID; case .shortcut: return $shortcutFromID }
  }
  private var targetSelection: Binding<String> {
    switch mode { case .region: return $regionToID; case .full: return $fullToID; case .shortcut: return $shortcutToID }
  }
  private var fromID: String { sourceSelection.wrappedValue }
  private var toID: String { targetSelection.wrappedValue }
  private var activeEngineSelection: Binding<String> { page == .file ? $fileEngine : engineSelection }
  private var activeSourceSelection: Binding<String> { page == .file ? $fileFromID : sourceSelection }
  private var activeTargetSelection: Binding<String> { page == .file ? $fileToID : targetSelection }
  private var activeFromID: String { activeSourceSelection.wrappedValue }
  private var activeToID: String { activeTargetSelection.wrappedValue }
  @AppStorage("screenPositionedV110") private var positioned = true
  @AppStorage("translationPrompt") private var translationPrompt = ""
  @AppStorage(TranslationPreferences.sceneKey) private var translationScene = "general"
  @AppStorage(TranslationPreferences.glossaryKey) private var translationGlossary = ""
  @AppStorage("screenShortcutAutomaticV110") private var automaticAllowed = true
  @AppStorage("screenSubtitleSizeV110") private var subtitleSize = 20.0
  @AppStorage("screenSubtitleWidthV110") private var subtitleWidth = 0.94
  @AppStorage("screenSubtitleHeightV110") private var subtitleHeight = 0.13
  @AppStorage("screenSubtitleOpacityV110") private var subtitleOpacity = 0.8
  @AppStorage("screenCropWidthV110") private var cropWidth = 0.90
  @AppStorage("screenCropHeightV110") private var cropHeight = 0.16
  @AppStorage("screenCropXV110") private var cropX = 0.5
  @AppStorage("screenCropYV110") private var cropY = 0.82
  private var safeSubtitleSize: Double { SafeNumericPreference.bounded(subtitleSize, in: 10...36, fallback: 20.0) }
  private var safeSubtitleWidth: Double { SafeNumericPreference.bounded(subtitleWidth, in: 0.5...1, fallback: 0.94) }
  private var safeSubtitleHeight: Double { SafeNumericPreference.bounded(subtitleHeight, in: 0.13...0.35, fallback: 0.13) }
  private var safeSubtitleOpacity: Double { SafeNumericPreference.bounded(subtitleOpacity, in: 0.1...1, fallback: 0.8) }
  @State private var regionPhoto: PhotosPickerItem?
  @State private var regionPicture: UIImage?
  @State private var regionResult = ""
  @State private var recognizedOriginal = RetainedOCROriginal()
  @State private var regionOriginal = RetainedOCROriginal()
  @State private var photo: PhotosPickerItem?
  @State private var image: UIImage?
  @State private var lines = [PositionedLine]()
  @State private var translations = [Int:String]()
  @State private var result = ""
  @State private var status = ""
  @State private var error = ""
  @State private var task: Task<Void,Never>?
  @State private var operation = UUID()
  @State private var cancelling = false
  @State private var cloudInFlight = false
  @State private var activeRoute: ScreenResultRoute?
  @State private var activeAutomaticAttempt = false
  @State private var showTranslationOverlay = false
  @State private var fileName = ""
  @State private var fileOriginal = ""
  @State private var fileResult = ""
  @State private var fileStatus = ""
  @State private var fileError = ""
  @State private var fileTask: Task<Void, Never>?
  @State private var fileOperation = UUID()
  @State private var pendingAutomatic: ScreenshotInboxStorage.Ticket?
  @State private var resultRoute: ScreenResultRoute?
  @State private var inboxActive = false
  private var inboxReady: Bool { inboxActive && phase == .active && !busy && fileTask == nil && !showPacks && !showCaptureRegion && !showHistory }
  private var route: ScreenResultRoute {
    let selection = engineSelection.wrappedValue
    let engine = try? FeatureTranslationEngine.resolve(selection, providers: store.providers, current: store.current)
    let settings: CloudTextSettings? = engine == .apple ? nil : .init(prompt: translationPrompt, style: "", scene: translationScene,
      glossary: translationGlossary, credentialRevision: store.credentialRevision)
    return .init(mode: mode.rawValue, sourceID: fromID, targetID: toID, selection: selection,
      engine: engine, positioned: mode != .region && positioned, crop: mode == .region ? crop : nil,
      custom: settings?.prompt ?? "", cloudSettings: settings, configurationAvailable: engine == .apple || store.configurationWritable)
  }
  private var currentResult: Bool { resultRoute == route && route.configurationAvailable }
  private func acceptsRoute(_ captured: ScreenResultRoute, id: UUID) -> Bool {
    operation == id && !Task.isCancelled && captured.permits(current: route, available: inboxActive && phase == .active)
  }
  private func accepts(_ captured: ScreenResultRoute, key: String, id: UUID) -> Bool {
    guard acceptsRoute(captured, id: id) else { return false }
    if case .cloud(let p)? = captured.engine { return store.configurationWritable && KeyStore.matches(key, provider: p) }
    return true
  }
  private var busy: Bool { task != nil }
  private var crop: ScreenCropRegion { .init(width: cropWidth, height: cropHeight, horizontal: cropX, vertical: cropY) }
  private var target: Language { Language.all.first { $0.id == toID } ?? Language.all[0] }
  private var source: Language? { Language.all.first { $0.id == fromID } }
  private var cropRectBinding: Binding<CGRect> {
    Binding(get: { CGRect(x: crop.x, y: crop.y, width: crop.width, height: crop.height) },
            set: { rect in
              let clamped = PhotoCropGeometry.clampedNormalized(rect)
              cropWidth = max(0.05, Double(clamped.width))
              cropHeight = max(0.05, Double(clamped.height))
              cropX = cropWidth >= 0.999 ? 0.5 : min(1, max(0, Double(clamped.minX) / (1 - cropWidth)))
              cropY = cropHeight >= 0.999 ? 0.5 : min(1, max(0, Double(clamped.minY) / (1 - cropHeight)))
            })
  }
  // Photo page language pair mirrors the tab host's stored pair; the photo
  // page itself lets the user override source/target per photo.
  @AppStorage("localLanguage") private var localLanguageID = "zh-CN"
  @AppStorage("remoteLanguage") private var remoteLanguageID = "it-IT"
  private var photoLocal: Language { Language.all.first { $0.id == localLanguageID } ?? Language.all[0] }
  private var photoRemote: Language { Language.all.first { $0.id == remoteLanguageID } ?? Language.all[1] }
  private func openPage(_ choice: Page) {
    normalizeIndependentEngines()
    page = choice
    switch choice {
    case .photo: break
    case .region: mode = .region
    case .screen:
      if mode == .region { mode = .full }
      // Screen translation source is always automatic; shortcut results
      // overlay in place when the user jumps back into the app.
      fullFromID = "auto"; shortcutFromID = "auto"; positioned = true; automaticAllowed = true
    case .file: break
    }
  }
  // Snapshot any legacy "follow global" (empty) or duplicated Apple AI
  // provider selection into this page's own independent selection.
  private func normalizedEngine(_ selection: String) -> String {
    if selection == FeatureTranslationEngine.appleID
        || selection == FeatureTranslationEngine.appleFoundationModelsID { return selection }
    if let provider = store.providers.first(where: { $0.id.uuidString == selection }) {
      return provider.isAppleFoundationModels
        ? FeatureTranslationEngine.appleFoundationModelsID : selection
    }
    return store.current.isAppleFoundationModels
      ? FeatureTranslationEngine.appleFoundationModelsID : store.current.id.uuidString
  }
  private func normalizeIndependentEngines() {
    regionEngine = normalizedEngine(regionEngine)
    fullEngine = normalizedEngine(fullEngine)
    shortcutEngine = normalizedEngine(shortcutEngine)
    fileEngine = normalizedEngine(fileEngine)
  }
  @ViewBuilder private var modeSelection: some View {
    List {
      Section {
        ForEach([Page.region, Page.screen, Page.file]) { choice in
          Button { openPage(choice) } label: {
            HStack(spacing: 14) {
              Image(systemName: choice.icon).font(.title)
                .frame(width: 52, height: 52)
                .background(Color.indigo.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
              VStack(alignment: .leading, spacing: 3) {
                Text(choice.title).font(.title3).fontWeight(.semibold).foregroundStyle(.primary)
                Text(choice.subtitle).font(.subheadline).foregroundStyle(.secondary)
              }
              Spacer()
              Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }.padding(.vertical, 6)
          }
        }
      } footer: {
        Text("先选模式，进入后在各页选择语言、翻译引擎和选项，再启动。")
      }
    }
  }
  @ViewBuilder private var languageEngineSection: some View {
    Section("语言和引擎") {
      if page == .screen {
        LabeledContent("原文语言", value: "自动检测")
      } else {
        Picker("原文语言", selection: activeSourceSelection) {
          Text("自动检测").tag("auto")
          ForEach(Language.all.filter { $0.id != activeToID }) { Text($0.name).tag($0.id) }
        }.disabled(busy || fileTask != nil)
      }
      Picker("目标语言", selection: activeTargetSelection) {
        ForEach(Language.all.filter { $0.id != activeFromID }) { Text($0.name).tag($0.id) }
      }.disabled(busy || fileTask != nil)
      IndependentEnginePicker(providers: store.providers, selection: activeEngineSelection)
        .disabled(busy || fileTask != nil)
      if activeEngineSelection.wrappedValue == FeatureTranslationEngine.appleID {
        Text("Apple 离线翻译：自动检测原文语言后使用已下载语言包，不会自动切换云端。").font(.caption).foregroundStyle(.secondary)
        Button("检查 / 下载 Apple 语言包") { showPacks = true }
          .disabled(busy || fileTask != nil)
      }
    }
  }
  var body: some View {
    // The photo page carries its own NavigationStack, so it replaces the
    // screen pages instead of nesting inside their stack. Returning via
    // its leading "模式" button restores this view (and re-checks the
    // automatic-screenshot inbox on appear).
    Group {
      if page == .photo {
        ScreenshotView(local: photoLocal, remote: photoRemote, embedded: true,
                       onBack: { page = nil }).environmentObject(store)
      } else {
        screenBody
      }
    }.onDisappear {
      // Whole-sheet dismissal from the photo page; screenBody's own
      // onDisappear already handled the other pages.
      if page == .photo { inboxActive = false; cancel(); cancelFileTranslation(); pendingAutomatic = nil }
    }
  }
  private var screenBody: some View {
    NavigationStack {
      Group {
        if page == nil {
          modeSelection
        } else {
      Form {
        languageEngineSection
        if page == .region {
          Section("识别区域") {
            Text("拖动框内移动位置，拖动四角缩放；也可先选一张实际截图校准，然后仅翻译框内文字。")
              .font(.caption).foregroundStyle(.secondary)
            PhotosPicker(selection: $regionPhoto, matching: .images) {
              Label(regionPicture == nil ? "选择截图校准区域" : "换一张截图", systemImage: "viewfinder")
            }.disabled(busy)
            if let regionPicture {
              DragCropFrameView(normalizedRect: cropRectBinding,
                                aspectRatio: regionPicture.size.width / max(1, regionPicture.size.height)) {
                Image(uiImage: regionPicture).resizable().scaledToFill()
              }.disabled(busy)
            } else {
              DragCropFrameView(normalizedRect: cropRectBinding, aspectRatio: 9.0 / 16.0, maxHeight: 360) {
                ZStack {
                  RoundedRectangle(cornerRadius: 12).fill(Color.gray.opacity(0.16))
                  VStack(spacing: 6) {
                    Image(systemName: "iphone").font(.largeTitle).foregroundStyle(.secondary)
                    Text("屏幕示意 · 框内为识别区域").font(.caption).foregroundStyle(.secondary)
                  }
                }
              }.disabled(busy)
            }
            HStack {
              Text("区域 \(Int(crop.width * 100))% × \(Int(crop.height * 100))%").font(.caption).foregroundStyle(.secondary)
              Spacer()
              Button("恢复底部字幕区域") { cropWidth = 0.90; cropHeight = 0.16; cropX = 0.5; cropY = 0.82 }
                .font(.caption).disabled(busy)
            }
            Button { if let regionPicture { start(regionImage: regionPicture) } } label: {
              Label("翻译框内文字", systemImage: "character.bubble")
            }.disabled(busy || regionPicture == nil)
            if !regionOriginal.text.isEmpty {
              DisclosureGroup("识别原文") {
                Text(regionOriginal.text).textSelection(.enabled)
                Button("清除保留原文", role: .destructive) { regionOriginal.clear() }.disabled(busy)
              }
            }
            if currentResult && !regionResult.isEmpty {
              Text(regionResult).textSelection(.enabled)
            }
            if busy { ProgressView(cancelling ? "正在取消并等待任务退出…" : status); Button("取消", role: .destructive) { cancel() }.disabled(cancelling) }
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
          }
          Section("字幕设置") {
            GeometryReader { geo in
              ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 12).fill(Color.gray.opacity(0.18))
                VStack { Spacer(); Text("Ci vediamo domani mattina.").font(.caption).padding(5).overlay(Rectangle().stroke(.orange, style: StrokeStyle(lineWidth: 1, dash: [4,4]))); Spacer().frame(height: geo.size.height * 0.22) }
                Text("我们明天早上见。").font(.system(size: safeSubtitleSize)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.5)
                  .frame(width: geo.size.width * safeSubtitleWidth, height: max(25, geo.size.height * safeSubtitleHeight)).background(Color.black.opacity(safeSubtitleOpacity), in: RoundedRectangle(cornerRadius: 5)).padding(.bottom, 4)
              }
            }.frame(height: 180)
            Text("字幕字号 \(Int(safeSubtitleSize))"); Slider(value: $subtitleSize.boundedPreference(in: 10...36, fallback: 20.0), in: 10...36, step: 1)
            Text("字幕窗口宽度 \(Int(safeSubtitleWidth * 100))%"); Slider(value: $subtitleWidth.boundedPreference(in: 0.5...1, fallback: 0.94), in: 0.5...1)
            Text("字幕窗口高度 \(Int(safeSubtitleHeight * 100))%"); Slider(value: $subtitleHeight.boundedPreference(in: 0.13...0.35, fallback: 0.13), in: 0.13...0.35)
            Text("背景不透明度 \(Int(safeSubtitleOpacity * 100))%"); Slider(value: $subtitleOpacity.boundedPreference(in: 0.1...1, fallback: 0.8), in: 0.1...1)
            Picker("画中画字幕字号上限", selection: $pipSubtitleSize) {
              ForEach(RegionPiPCaptionStyle.Size.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
            }
            Picker("画中画字幕配色", selection: $pipSubtitleTheme) {
              ForEach(RegionPiPCaptionStyle.Theme.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
            }
            Button("恢复默认字幕设置") {
              subtitleSize = 20; subtitleWidth = 0.94; subtitleHeight = 0.13; subtitleOpacity = 0.8
              pipSubtitleSize = RegionPiPCaptionStyle.Size.automatic.rawValue
              pipSubtitleTheme = RegionPiPCaptionStyle.Theme.whiteOnBlack.rawValue
            }
            Text("字幕设置全部在此页调整并自动保存；系统画中画的实际大小和位置以真机为准。")
              .font(.caption).foregroundStyle(.secondary)
          }
        } else if page == .file {
          fileSection
          Section {
            Button { showHistory = true } label: { Label("历史记录", systemImage: "clock") }
          }
        } else {
          Section("屏幕翻译") {
            Picker("截图来源", selection: Binding(
              get: { mode == .shortcut ? Mode.shortcut : Mode.full },
              set: { choice in
                // Re-tapping 快捷指令 clears any stale/fake last task and
                // starts a fresh one from the pending screenshot.
                if choice == .shortcut && mode == .shortcut { receive(forceNew: true) }
                else { mode = choice; if choice == .shortcut { receive() } }
              })) {
              Text("选择截图").tag(Mode.full)
              Text("快捷指令").tag(Mode.shortcut)
            }.pickerStyle(.segmented)
            Toggle("译文原位覆盖", isOn: $positioned).disabled(busy)
            if mode == .shortcut {
              if let url = URL(string: "shortcuts://create-shortcut") {
                Link(destination: url) { Label("一键添加快捷指令", systemImage: "bolt.fill") }
              }
              Text("添加后运行快捷指令截屏翻译，跳回本页自动识别，译文原位覆盖；长按译文可手动选字复制。")
                .font(.caption).foregroundStyle(.secondary)
              if pendingAutomatic != nil {
                Button("放弃待翻译截图", role: .destructive) { discardPending() }.disabled(busy)
              }
            } else {
              PhotosPicker(selection: $photo, matching: .images) {
                Label("选择整屏截图并翻译", systemImage: "photo.on.rectangle")
              }
              Text("选好上方引擎后选择截图，自动识别原文语言并翻译；译文直接覆盖在原文字位置。")
                .font(.caption).foregroundStyle(.secondary)
            }
            if let image {
              ZoomedScreenshotCanvas(image: image, lines: lines,
                                     translations: currentResult && showTranslationOverlay ? translations : [:])
                .frame(height: 460)
              Picker("显示", selection: $showTranslationOverlay) {
                Text("原文").tag(false)
                Text("译文").tag(true)
              }.pickerStyle(.segmented)
              Text("双指缩放、拖动浏览；长按译文可手动选字复制。").font(.caption).foregroundStyle(.secondary)
            }
            if currentResult && !result.isEmpty && translations.isEmpty {
              Text(result).textSelection(.enabled)
            }
            if !recognizedOriginal.text.isEmpty {
              DisclosureGroup("识别原文") {
                Text(recognizedOriginal.text).textSelection(.enabled)
                Button("清除保留原文", role: .destructive) { recognizedOriginal.clear() }.disabled(busy)
              }
            }
            if busy { ProgressView(cancelling ? "正在取消并等待任务退出…" : status); Button("取消", role: .destructive) { cancel() }.disabled(cancelling) }
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
          }
        }
      }
        }
      }.background { AppleFeatureTranslationHost(translator: appleTranslator) }
        .sheet(isPresented: $showCaptureRegion) {
          RegionCaptureView(crop: crop).environmentObject(store)
        }
        .sheet(isPresented: $showHistory) { HistoryView().environmentObject(store) }
        .sheet(isPresented: $showPacks) {
          OfflineTranslationView(initial: "",
            fromID: Language.all.contains { $0.id == activeFromID } ? activeFromID
              : (activeToID == "zh-CN" ? "it-IT" : "zh-CN"),
            toID: activeToID).environmentObject(store)
        }
        .navigationTitle(page == .file ? "" : (page?.title ?? "区域翻译")).navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
          if page == .region {
            Button { showCaptureRegion = true } label: {
              Label("开始区域翻译", systemImage: "crop")
                .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 12)
            }.buttonStyle(.borderedProminent).disabled(busy)
              .padding(.horizontal, 16).padding(.vertical, 8).background(.bar)
          }
        }
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            if page != nil {
              Button { page = nil } label: { Label("模式", systemImage: "chevron.left") }
                .disabled(busy || fileTask != nil)
            }
          }
        }
        .onAppear { inboxActive = true; normalizeIndependentEngines(); automaticAllowed = true; receive() }
        .onReceive(NotificationCenter.default.publisher(for: ScreenshotInbox.notification).receive(on: DispatchQueue.main)) { _ in receive() }
        .onChange(of: photo) { _, item in
          guard let item else { return }
          if busy { clearStaleScreenTask() }
          start(item: item)
        }
        .onChange(of: inboxReady) { _, ready in if ready { receive() } }
        .onChange(of: crop) { _, _ in regionResult = "" }
        .onChange(of: regionPhoto) { _, item in
          guard let item, !busy else { return }
          loadRegion(item)
        }
        .onChange(of: route) { _, current in
          if resultRoute != current { resultRoute = nil; result = ""; regionResult = ""; translations = [:] }
          // receive() may have selected shortcut mode and started a request in
          // the same render cycle. Do not cancel that newly captured route.
          if busy && activeRoute != current { cancel() }
        }
        .onChange(of: phase) { _, value in if value != .active { cancel(); cancelFileTranslation() } else { receive() } }
    }.onDisappear {
      // Switching to the photo page also removes this view; keep the
      // pending automatic screenshot and inbox state for the return trip
      // instead of treating it as dismissal (which would make receive()
      // yank the user back to the screen page on return).
      if page != .photo { inboxActive = false; cancel(); cancelFileTranslation(); pendingAutomatic = nil }
    }
  }
  @ViewBuilder private var fileSection: some View {
    Section {
      Text("支持 PDF、txt、md、docx、rtf：先提取可读文字，选好上方语言和引擎后点开始翻译。扫描版 PDF 等没有文字层的文件无法提取，会明确提示。")
        .font(.caption).foregroundStyle(.secondary)
      Button {
        DocumentPickerPresenter.present(types: [.item, .data, .content]) { importFile($0) }
      } label: {
        Label(fileName.isEmpty ? "选择文件" : "换一个文件", systemImage: "doc.badge.plus")
      }.disabled(fileTask != nil)
      if !fileName.isEmpty { Text(fileName).font(.subheadline) }
      if !fileStatus.isEmpty { Text(fileStatus).font(.caption).foregroundStyle(.secondary) }
      if !fileError.isEmpty { Text(fileError).font(.caption).foregroundStyle(.red) }
      if fileTask != nil {
        ProgressView("处理中…")
        Button("取消", role: .destructive) { cancelFileTranslation() }
      } else {
        Button { translateFile() } label: {
          Label("开始文件翻译", systemImage: "character.bubble")
        }.disabled(fileOriginal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      if !fileOriginal.isEmpty {
        DisclosureGroup("提取的原文（\(fileOriginal.count) 字）") {
          Text(fileOriginal).textSelection(.enabled).font(.callout)
        }
      }
      if !fileResult.isEmpty {
        Text("译文").font(.headline)
        Text(fileResult).textSelection(.enabled)
        ShareLink(item: fileResult) { Label("分享译文", systemImage: "square.and.arrow.up") }
      }
    }
  }
  private func importFile(_ url: URL) {
    guard fileTask == nil else { return }
    let ext = url.pathExtension.lowercased()
    guard FileTextExtractor.supportedExtensions.contains(ext) else {
      fileError = "不支持 .\(ext.isEmpty ? "未知" : ext) 格式。文件翻译仅支持 PDF、txt、md、docx、rtf 中可提取的文字。"
      return
    }
    // Start security-scoped access synchronously, before any task hop: the
    // grant from the file importer may not survive being first touched
    // later from a background task. The extraction task owns stopping it,
    // even when cancelled, so the pairing always closes exactly once.
    let access = url.startAccessingSecurityScopedResource()
    fileError = ""; fileResult = ""; fileOriginal = ""; fileName = url.lastPathComponent
    fileStatus = "正在提取文字…"
    let id = UUID(); fileOperation = id
    fileTask = Task {
      defer {
        if access { url.stopAccessingSecurityScopedResource() }
        if fileOperation == id { fileTask = nil }
      }
      do {
        let text = try await FileTextExtractor.extract(url)
        guard fileOperation == id, !Task.isCancelled else { return }
        fileOriginal = text
        fileStatus = "已提取 \(text.count) 字，确认语言和引擎后点开始文件翻译。"
      } catch {
        guard fileOperation == id, !Task.isCancelled else { return }
        fileStatus = ""
        fileError = (error as? AppError)?.message ?? "无法提取该文件的文字，请换一个文件重试。"
      }
    }
  }
  private func cancelFileTranslation() {
    fileOperation = UUID()
    if fileTask != nil { fileStatus = "已取消；已发送的云端请求仍可能计费。" }
    fileTask?.cancel()
    // Release the slot immediately. The cancelled task's defer only clears
    // fileTask when its operation id is still current, and the id was just
    // replaced above, so without this the slot stayed non-nil forever and
    // every file button stayed disabled. A newer task is safe: the stale
    // defer's id check cannot clear it, and its result guards already
    // reject the replaced operation id.
    fileTask = nil
    appleTranslator.cancel()
  }
  private func translateFile() {
    guard fileTask == nil, phase == .active else { return }
    let text = fileOriginal.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    guard fileFromID != fileToID else { fileError = "请选择不同的目标语言"; return }
    let engine: FeatureTranslationEngine
    do { engine = try FeatureTranslationEngine.resolve(fileEngine, providers: store.providers, current: store.current) }
    catch { fileError = error.localizedDescription; return }
    let sourceLanguage = Language.all.first { $0.id == fileFromID }
      ?? AutoLanguageDetection.language(for: text,
           candidateIDs: Language.all.map(\.id).filter { $0 != fileToID })
      ?? Language.all.first { $0.id == (fileToID == "zh-CN" ? "it-IT" : "zh-CN") }
    let targetLanguage = Language.all.first { $0.id == fileToID } ?? Language.all[0]
    let key: String
    switch engine {
    case .apple:
      key = ""  // Auto source is detected from the file text below.
    case .cloud(let provider):
      guard store.configurationWritable else { fileError = "配置尚未恢复，请先在设置中重新读取配置。"; return }
      guard let available = KeyStore.availableKey(provider) else { fileError = "无法读取密钥，请解锁设备后重试"; return }
      key = available
      guard TranslationAPI.canAuthenticate(provider, key: key), !provider.model.isEmpty, provider.textModelIssue == nil else {
        fileError = "请先配置翻译引擎和密钥"; return
      }
    }
    let settings = CloudTextSettings(prompt: translationPrompt, style: "", scene: translationScene,
      glossary: translationGlossary, credentialRevision: store.credentialRevision)
    let chunks = FileTextExtractor.chunks(text, limit: 2500)
    let fromName = sourceLanguage?.english ?? "the automatically detected source language"
    let snapshot = (engine: fileEngine, from: fileFromID, to: fileToID, name: fileName)
    let id = UUID(); fileOperation = id
    fileError = ""; fileResult = ""
    fileTask = Task {
      defer { if fileOperation == id { fileTask = nil } }
      let stillCurrent: @MainActor @Sendable () -> Bool = {
        fileOperation == id && !Task.isCancelled && phase == .active && page == .file &&
          fileEngine == snapshot.engine && fileFromID == snapshot.from && fileToID == snapshot.to &&
          fileName == snapshot.name
      }
      do {
        if case .apple = engine, let sourceLanguage {
          try await appleTranslator.requireInstalled(from: sourceLanguage.id, to: targetLanguage.id)
        }
        var outputs: [String] = []
        for (index, chunk) in chunks.enumerated() {
          guard stillCurrent() else { return }
          fileStatus = "正在翻译第 \(index + 1)/\(chunks.count) 段…"
          let output: String
          switch engine {
          case .apple:
            guard let sourceLanguage else { throw AppError(message: "请指定原文语言") }
            output = try await appleTranslator.translate(chunk, from: sourceLanguage.id, to: targetLanguage.id)
          case .cloud(let provider):
            let request = AuthorizedCloudTranslation(provider: provider, key: key, settings: settings)
            output = try await request.translate(chunk, from: fromName, to: targetLanguage.english,
              isCurrent: { stillCurrent() }, currentKey: { KeyStore.availableKey(provider) })
          }
          guard stillCurrent() else { return }
          outputs.append(output)
          fileResult = outputs.joined(separator: "\n\n")
        }
        fileStatus = "翻译完成，共 \(chunks.count) 段。"
        store.record(.init(original: String(text.prefix(20000)), translated: String(fileResult.prefix(20000)),
          from: sourceLanguage?.name ?? "自动检测", to: targetLanguage.name, model: engine.modelName, kind: .text))
      } catch {
        guard fileOperation == id, !Task.isCancelled else { return }
        fileStatus = ""
        fileError = (error as? AppError)?.message ?? error.localizedDescription
      }
    }
  }
  // Clear a stale/fake "last task" so re-tapping starts a brand-new one:
  // cancel the old work, release its lease, and drop its pending state.
  // The old task's guards (operation id) keep it from touching new state.
  private func clearStaleScreenTask() {
    operation = UUID()
    task?.cancel(); task = nil
    if let activeLeaseID { TranslationRunLease.shared.finish(.screen, id: activeLeaseID) }
    activeLeaseID = nil
    appleTranslator.cancel()
    cancelling = false; cloudInFlight = false; activeRoute = nil; activeAutomaticAttempt = false
    pendingAutomatic = nil; error = ""; status = ""
    result = ""; translations = [:]; resultRoute = nil; showTranslationOverlay = false
  }
  private func receive(forceNew: Bool = false) {
    if forceNew { clearStaleScreenTask() }
    guard inboxReady else { return }
    do {
      guard let ticket = try ScreenshotInbox.peek(automatic: true) else { pendingAutomatic = nil; return }
      guard forceNew || pendingAutomatic?.identity != ticket.identity else { return }
      // No allow-switch: a shortcut screenshot jumps back here and is
      // translated automatically with in-place overlay (source auto).
      mode = .shortcut; page = .screen; positioned = true; automaticAllowed = true
      fullFromID = "auto"; shortcutFromID = "auto"
      pendingAutomatic = ticket
      if ScreenshotInbox.claimAutomaticAttempt(ticket) || forceNew {
        if forceNew { _ = ScreenshotInbox.markConfirmedAttempt(ticket) }
        start(data: ticket.data, ticket: ticket, automaticAttempt: true)
      } else {
        error = "收到待翻译截图。再次点按“快捷指令”可清除上次任务并重新翻译。"
      }
    } catch { self.error = error.localizedDescription }
  }
  private func confirmPending(_ ticket: ScreenshotInboxStorage.Ticket) {
    guard inboxReady else { return }
    guard ScreenshotInbox.markConfirmedAttempt(ticket) else { pendingAutomatic = nil; error = "无法确认待翻译截图，请重新检查或导入。"; return }
    start(data: ticket.data, ticket: ticket)
  }
  private func discardPending() {
    guard !busy, let ticket = pendingAutomatic else { return }
    do { _ = try ScreenshotInbox.acknowledge(ticket, automatic: true); pendingAutomatic = nil; error = "" }
    catch { self.error = error.localizedDescription }
  }
  private func cancel() {
    operation = UUID()
    if busy {
      cancelling = true
      error = cloudInFlight ? TranslationRunLease.cancellationNotice : "已取消，等待任务退出。"
    }
    task?.cancel(); appleTranslator.cancel(); photo = nil; regionPhoto = nil
  }
  private func loadRegion(_ item: PhotosPickerItem) {
    guard !busy else { return }
    let id = UUID(); operation = id; activeRoute = route; cancelling = false; error = ""; regionResult = ""; regionPicture = nil; status = "正在读取截图"
    task = Task {
      defer { if operation == id { task = nil; regionPhoto = nil; cancelling = false; activeRoute = nil } }
      do {
        let picture = try await ImageOCR.photo(item, screenshot: true)
        let normalized = try await ImageOCR.upright(picture)
        guard operation == id, !Task.isCancelled else { return }
        regionPicture = normalized
      } catch { if operation == id && !Task.isCancelled { self.error = "无法读取截图；如有上次原文则保留" } }
    }
  }
  private func start(data: Data? = nil, ticket: ScreenshotInboxStorage.Ticket? = nil, item: PhotosPickerItem? = nil, regionImage: UIImage? = nil, automaticAttempt: Bool = false) {
    guard !busy, inboxActive, phase == .active else { error = "请等待上次任务退出并返回前台后重试。"; photo = nil; return }
    guard fromID != toID, ticket == nil || mode == .shortcut else { error = "请选择不同的目标语言及正确的截图模式"; photo = nil; return }
    let from = self.source, target = self.target, positioned = regionImage == nil && self.positioned
    let selectedCrop = crop
    let engine: FeatureTranslationEngine
    do { engine = try FeatureTranslationEngine.resolve(engineSelection.wrappedValue, providers: store.providers, current: store.current) }
    catch { self.error = error.localizedDescription; photo = nil; return }
    let key: String
    switch engine {
    case .apple:
      key = ""  // Auto source is detected from OCR text below.
    case .cloud(let provider):
      guard store.configurationWritable else { error = "配置尚未恢复，请先在设置中重新读取配置。"; photo = nil; return }
      guard let available = KeyStore.availableKey(provider) else { error = "无法读取密钥，请解锁设备后重试"; photo = nil; return }
      key = available
      guard TranslationAPI.canAuthenticate(provider, key: key), !provider.model.isEmpty, provider.textModelIssue == nil else { error = "请先配置翻译引擎和密钥"; photo = nil; return }
    }
    let capturedRoute = route
    let id = UUID()
    guard TranslationRunLease.shared.begin(.screen, id: id) else { error = "上次屏幕翻译仍在退出，请稍后重试。"; photo = nil; return }
    operation = id; activeLeaseID = id; activeRoute = capturedRoute; activeAutomaticAttempt = automaticAttempt
    cancelling = false; cloudInFlight = false; error = ""; status = "正在识别截图"
    resultRoute = nil
    if regionImage != nil { regionResult = "" } else { result = ""; image = nil; lines = []; translations = [:] }
    task = Task {
      defer {
        TranslationRunLease.shared.finish(.screen, id: id)
        if operation == id {
          task = nil; photo = nil; cancelling = false; cloudInFlight = false
          activeRoute = nil; activeAutomaticAttempt = false; activeLeaseID = nil
        }
      }
      do {
        let normalized: UIImage
        if let regionImage {
          guard let cg = regionImage.cgImage, let bounds = selectedCrop.pixelBounds(width: cg.width, height: cg.height),
                let cropped = cg.cropping(to: bounds) else { throw AppError(message: "无法裁剪识别区域") }
          normalized = UIImage(cgImage: cropped, scale: 1, orientation: .up)
        } else {
          let picture: UIImage
          if let data {
            guard data.count <= OCRPhotoImport.screenshotLimit, let decoded = await ImageOCR.downsample(data) else { throw AppError(message: "截图无效或超过25 MB") }
            picture = decoded
          } else if let item { picture = try await ImageOCR.photo(item, screenshot: true) }
          else { throw OCRPhotoImport.Failure.invalid }
          normalized = try await ImageOCR.upright(picture)
        }
        guard accepts(capturedRoute, key: key, id: id) else { return }
        let detected = try await ImageOCR.positioned(normalized,
          languages: from == nil
            ? PhotoLanguagePolicy.visionLanguages(for: Language.all, preferred: target)
            : [from?.id, target.id].compactMap { $0 })
        guard acceptsRoute(capturedRoute, id: id) else { return }
        let original = detected.map(\.text).joined(separator: "\n")
        if regionImage != nil {
          guard regionOriginal.record(original) else { throw AppError(message: "没有识别到文字；保留上次原文") }
        } else {
          image = normalized; lines = detected
          guard recognizedOriginal.record(original) else { throw AppError(message: "没有识别到文字；保留上次原文") }
        }
        guard accepts(capturedRoute, key: key, id: id) else {
          throw AppError(message: "翻译授权已变化，识别原文已保留。", code: .credential)
        }
        let resolvedFrom = from
          ?? AutoLanguageDetection.language(for: original,
               candidateIDs: Language.all.map(\.id).filter { $0 != target.id })
          ?? Language.all.first { $0.id == (target.id == "zh-CN" ? "it-IT" : "zh-CN") }
          ?? target
        if case .apple = engine {
          try await appleTranslator.requireInstalled(from: resolvedFrom.id, to: target.id)
        }
        let actualFrom = from?.english ?? "the automatically detected source language"
        if positioned && detected.count > PositionedTranslation.maxLines { throw AppError(message: "位置翻译最多40行，请关闭位置覆盖后重试") }
        let payload = positioned && engine != .apple ? try PositionedTranslation.payload(detected) : original
        guard phase == .active else { throw AppError(message: "请返回前台后手动确认翻译") }
        // The persisted attempt marker prevents silent replay. Keep the image
        // until a valid result is ready; cancellation requires explicit retry.
        if let ticket, try !ScreenshotInbox.matchesContents(ticket, automatic: true) {
          pendingAutomatic = nil; throw AppError(message: "待翻译截图已过期或变化，请重新导入")
        }
        guard !automaticAttempt || automaticAllowed else { return }
        status = "正在翻译截图"
        let mapped: [Int:String]
        let output: String
        switch engine {
        case .apple:
          if positioned {
            guard detected.count <= PositionedTranslation.maxLines else { throw AppError(message: "位置翻译最多40行，请关闭位置覆盖后重试") }
            var rows = [Int:String]()
            for line in detected {
              guard accepts(capturedRoute, key: key, id: id) else { return }
              rows[line.id] = try await appleTranslator.translate(line.text, from: resolvedFrom.id, to: target.id)
            }
            mapped = rows; output = detected.compactMap { rows[$0.id] }.joined(separator: "\n")
          } else {
            mapped = [:]; output = try await appleTranslator.translate(original, from: resolvedFrom.id, to: target.id)
          }
        case .cloud(let provider):
          guard let settings = capturedRoute.cloudSettings else { throw AppError(message: "翻译配置不可用") }
          let request = AuthorizedCloudTranslation(provider: provider, key: key, settings: settings)
          let isCurrent: @MainActor @Sendable () -> Bool = {
            acceptsRoute(capturedRoute, id: id) && (!automaticAttempt || automaticAllowed) &&
              (ticket.map { ScreenshotInbox.isCurrent($0, automatic: true) } ?? true)
          }
          cloudInFlight = true
          if positioned {
            guard detected.count <= PositionedTranslation.maxLines else { throw AppError(message: "位置翻译最多40行，请关闭位置覆盖后重试") }
            let raw = try await request.translate(payload, from: actualFrom, to: target.english, positioned: true,
              isCurrent: isCurrent, currentKey: { KeyStore.availableKey(provider) })
            mapped = try PositionedTranslation.parse(raw, lines: detected)
            output = detected.compactMap { mapped[$0.id] }.joined(separator: "\n")
          } else {
            mapped = [:]; output = try await request.translate(original, from: actualFrom, to: target.english,
              isCurrent: isCurrent, currentKey: { KeyStore.availableKey(provider) })
          }
        }
        guard accepts(capturedRoute, key: key, id: id), !automaticAttempt || automaticAllowed else { return }
        if let ticket {
          guard try ScreenshotInbox.acknowledge(ticket, automatic: true) else {
            pendingAutomatic = nil; throw AppError(message: "待翻译截图已过期或变化；已发送请求可能计费，请重新导入。")
          }
          pendingAutomatic = nil
        }
        resultRoute = capturedRoute
        if regionImage != nil { regionResult = output } else { translations = mapped; result = output; showTranslationOverlay = true }
        store.record(.init(original: original, translated: output, from: resolvedFrom.name, to: target.name, model: engine.modelName, kind: .screenshot))
      } catch { if operation == id && !Task.isCancelled && inboxActive && phase == .active { self.error = error.localizedDescription } }
    }
  }
}

// MARK: - File translation text extraction (PDF / txt / md / docx / rtf)
// Only extractable text is translated; anything else fails with a clear
// message instead of a silent empty result. No third-party dependency:
// PDFKit for PDF, a minimal ZIP reader + Compression for docx.
enum FileTextExtractor {
  static let supportedExtensions: Set<String> = ["pdf", "txt", "text", "md", "markdown", "docx", "rtf"]
  static let maxFileBytes = 20 * 1024 * 1024
  static let maxCharacters = 120_000

  // The caller owns security-scoped access: it must call
  // startAccessingSecurityScopedResource() before this and stop it after
  // the await returns. Extraction itself runs off the main actor, except
  // RTF parsing: NSAttributedString document parsing is main-thread only,
  // so only the bounded file bytes are read in the background and the
  // parse hops back to the main actor.
  static func extract(_ url: URL) async throws -> String {
    let ext = url.pathExtension.lowercased()
    guard supportedExtensions.contains(ext) else {
      throw AppError(message: "不支持 .\(ext.isEmpty ? "未知" : ext) 格式。文件翻译仅支持 PDF、txt、md、docx、rtf 中可提取的文字。")
    }
    let raw: String
    if ext == "rtf" {
      let data = try await offMain { try boundedData(url) }
      try Task.checkCancellation()
      raw = try await MainActor.run { try rtfText(data) }
    } else {
      raw = try await offMain { try extractSync(url, ext: ext) }
    }
    try Task.checkCancellation()
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else {
      throw AppError(message: ext == "pdf"
        ? "这个 PDF 没有可提取的文字层（可能是扫描件），无法直接翻译；可先截图后用屏幕翻译。"
        : "这个文件没有可提取的文字，无法翻译。")
    }
    guard text.count <= maxCharacters else {
      throw AppError(message: "提取文字超过 \(maxCharacters) 字，请拆分文件后分段翻译。")
    }
    return text
  }

  // Run synchronous extraction off the main actor while still propagating
  // cancellation into the worker (a plain Task.detached would ignore it).
  private static func offMain<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    let worker = Task.detached(priority: .userInitiated) { try work() }
    return try await withTaskCancellationHandler {
      try await worker.value
    } onCancel: {
      worker.cancel()
    }
  }

  private static func checkFileSize(_ url: URL) throws {
    if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxFileBytes {
      throw AppError(message: "文件超过 20 MB，请拆分后重试。")
    }
  }

  private static func boundedData(_ url: URL) throws -> Data {
    try checkFileSize(url)
    let data = try Data(contentsOf: url)
    guard data.count <= maxFileBytes else {
      throw AppError(message: "文件超过 20 MB，请拆分后重试。")
    }
    return data
  }

  private static func extractSync(_ url: URL, ext: String) throws -> String {
    try Task.checkCancellation()
    switch ext {
    case "pdf":
      try checkFileSize(url)
      return try pdfText(url)
    case "docx":
      return try docxText(try boundedData(url))
    default:
      let data = try boundedData(url)
      guard let decoded = String(data: data, encoding: .utf8)
        ?? String(data: data, encoding: .utf16)
        ?? String(data: data, encoding: .isoLatin1) else {
        throw AppError(message: "无法按文本读取这个文件，请确认它是 UTF-8 文本。")
      }
      return decoded
    }
  }

  @MainActor private static func rtfText(_ data: Data) throws -> String {
    guard let attributed = try? NSAttributedString(data: data,
      options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) else {
      throw AppError(message: "无法解析这个 RTF 文件，请换一个文件重试。")
    }
    return attributed.string
  }

  private static func pdfText(_ url: URL) throws -> String {
    guard let document = PDFDocument(url: url) else {
      throw AppError(message: "无法打开这个 PDF，请确认文件未损坏或未加密。")
    }
    guard document.pageCount <= 500 else {
      throw AppError(message: "PDF 超过 500 页，请拆分后重试。")
    }
    var pages: [String] = []
    for index in 0..<document.pageCount {
      try Task.checkCancellation()
      if let pageText = document.page(at: index)?.string,
         !pageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        pages.append(pageText)
      }
    }
    return pages.joined(separator: "\n\n")
  }

  // Split on paragraph boundaries so each request stays bounded.
  static func chunks(_ text: String, limit: Int) -> [String] {
    var result: [String] = []
    var current = ""
    for paragraph in text.components(separatedBy: "\n") {
      if current.count + paragraph.count + 1 > limit, !current.isEmpty {
        result.append(current); current = ""
      }
      if paragraph.count > limit {
        if !current.isEmpty { result.append(current); current = "" }
        var rest = paragraph
        while rest.count > limit {
          result.append(String(rest.prefix(limit)))
          rest = String(rest.dropFirst(limit))
        }
        current = rest
      } else {
        current = current.isEmpty ? paragraph : current + "\n" + paragraph
      }
    }
    if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append(current) }
    return result.isEmpty ? [text] : result
  }

  private static func docxText(_ data: Data) throws -> String {
    let xml = try zipEntry(named: "word/document.xml", in: data)
    guard let markup = String(data: xml, encoding: .utf8) else {
      throw AppError(message: "无法解析这个 docx 文件，请确认文件未损坏。")
    }
    return xmlText(markup)
  }

  private static func xmlText(_ markup: String) -> String {
    guard let regex = try? NSRegularExpression(pattern: "<[^>]+>|[^<]+") else { return "" }
    var output = ""
    var insideText = false
    let range = NSRange(markup.startIndex..., in: markup)
    regex.enumerateMatches(in: markup, range: range) { match, _, _ in
      guard let match, let matchRange = Range(match.range, in: markup) else { return }
      let token = String(markup[matchRange])
      if token.hasPrefix("<") {
        if token.hasPrefix("<w:t>") || token.hasPrefix("<w:t ") { insideText = true }
        else if token.hasPrefix("</w:t>") { insideText = false }
        else if token.hasPrefix("</w:p>") { output += "\n" }
        else if token.hasPrefix("<w:tab") { output += "\t" }
        else if token.hasPrefix("<w:br") { output += "\n" }
      } else if insideText {
        output += decodeEntities(token)
      }
    }
    return output
  }

  private static func decodeEntities(_ text: String) -> String {
    var result = text
      .replacingOccurrences(of: "&lt;", with: "<")
      .replacingOccurrences(of: "&gt;", with: ">")
      .replacingOccurrences(of: "&quot;", with: "\"")
      .replacingOccurrences(of: "&apos;", with: "'")
    if let regex = try? NSRegularExpression(pattern: "&#(x?[0-9a-fA-F]+);") {
      let range = NSRange(result.startIndex..., in: result)
      for match in regex.matches(in: result, range: range).reversed() {
        guard let whole = Range(match.range, in: result),
              let codeRange = Range(match.range(at: 1), in: result) else { continue }
        let code = String(result[codeRange])
        let value = code.hasPrefix("x") ? UInt32(code.dropFirst(), radix: 16) : UInt32(code)
        if let value, let scalar = Unicode.Scalar(value) {
          result.replaceSubrange(whole, with: String(scalar))
        }
      }
    }
    return result.replacingOccurrences(of: "&amp;", with: "&")
  }

  // Minimal read-only ZIP access for one entry (stored or deflate).
  private static func zipEntry(named name: String, in data: Data) throws -> Data {
    let bytes = [UInt8](data)
    func u16(_ offset: Int) -> Int? {
      guard offset >= 0, offset + 2 <= bytes.count else { return nil }
      return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
    }
    func u32(_ offset: Int) -> Int? {
      guard offset >= 0, offset + 4 <= bytes.count else { return nil }
      return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
        | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 3]) << 24
    }
    let failure = AppError(message: "无法解析这个 docx 文件，请确认文件未损坏。")
    // End of central directory record, searched from the tail.
    var eocd: Int?
    let tailStart = max(0, bytes.count - 65_557)
    if bytes.count >= 22 {
      for offset in stride(from: bytes.count - 22, through: tailStart, by: -1)
      where u32(offset) == 0x0605_4b50 { eocd = offset; break }
    }
    guard let eocd, let count = u16(eocd + 10), var cursor = u32(eocd + 16) else { throw failure }
    for _ in 0..<count {
      guard u32(cursor) == 0x0201_4b50,
            let method = u16(cursor + 10),
            let compressedSize = u32(cursor + 20),
            let uncompressedSize = u32(cursor + 24),
            let nameLength = u16(cursor + 28),
            let extraLength = u16(cursor + 30),
            let commentLength = u16(cursor + 32),
            let localOffset = u32(cursor + 42),
            cursor + 46 + nameLength <= bytes.count else { throw failure }
      let entryName = String(bytes: bytes[(cursor + 46)..<(cursor + 46 + nameLength)], encoding: .utf8)
      if entryName == name {
        guard u32(localOffset) == 0x0403_4b50,
              let localNameLength = u16(localOffset + 26),
              let localExtraLength = u16(localOffset + 28) else { throw failure }
        let start = localOffset + 30 + localNameLength + localExtraLength
        guard start >= 0, compressedSize >= 0, uncompressedSize >= 0,
              uncompressedSize <= 32 * 1024 * 1024,
              start + compressedSize <= bytes.count else { throw failure }
        if uncompressedSize == 0 { return Data() }
        let payload = Array(bytes[start..<(start + compressedSize)])
        switch method {
        case 0:
          return Data(payload)
        case 8:
          var destination = [UInt8](repeating: 0, count: uncompressedSize)
          let written = payload.withUnsafeBufferPointer { source in
            destination.withUnsafeMutableBufferPointer { target in
              compression_decode_buffer(target.baseAddress!, uncompressedSize,
                source.baseAddress!, compressedSize, nil, COMPRESSION_ZLIB)
            }
          }
          guard written == uncompressedSize else { throw failure }
          return Data(destination)
        default:
          throw AppError(message: "这个 docx 使用了不支持的压缩方式，无法提取文字。")
        }
      }
      cursor += 46 + nameLength + extraLength + commentLength
    }
    throw AppError(message: "这个 docx 里没有可提取的正文（word/document.xml 缺失）。")
  }
}
