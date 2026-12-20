import AppIntents
import Combine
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
    func textViewDidChangeSelection(_ textView: UITextView) { publish(textView) }
  }
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeUIView(context: Context) -> InputView {
    let view = InputView()
    view.backgroundColor = .clear; view.textColor = .label
    view.font = .systemFont(ofSize: CGFloat(fontSize)); view.text = value
    view.accessibilityLabel = label; view.delegate = context.coordinator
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

// Drag to draw a new region, or drag inside the frame to move it. Geometry
// stays normalized via PhotoCropGeometry so it survives display resizing.
@MainActor struct RegionSelectionView: View {
  let image: UIImage
  @Binding var normalizedRect: CGRect
  @State private var dragAnchor: CGPoint?
  @State private var dragOrigin: CGRect?
  var body: some View {
    GeometryReader { geo in
      let ratio = min(geo.size.width / max(1, image.size.width), geo.size.height / max(1, image.size.height))
      let w = image.size.width * ratio
      let h = image.size.height * ratio
      ZStack(alignment: .topLeading) {
        Image(uiImage: image).resizable().frame(width: w, height: h)
        CropFrameOverlay(normalizedRect: normalizedRect, size: CGSize(width: w, height: h))
      }.frame(width: w, height: h)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
          .onChanged { value in
            let point = CGPoint(x: min(max(value.location.x / max(1, w), 0), 1),
                                y: min(max(value.location.y / max(1, h), 0), 1))
            if dragAnchor == nil {
              dragAnchor = point
              dragOrigin = normalizedRect.contains(point) ? normalizedRect : nil
            }
            guard let anchor = dragAnchor else { return }
            if let origin = dragOrigin {
              normalizedRect = PhotoCropGeometry.moved(origin, dx: Double(point.x - anchor.x), dy: Double(point.y - anchor.y))
            } else {
              normalizedRect = PhotoCropGeometry.rect(from: anchor, to: point)
            }
          }
          .onEnded { _ in dragAnchor = nil; dragOrigin = nil })
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }.aspectRatio(image.size.width / max(1, image.size.height), contentMode: .fit)
      .accessibilityLabel("框选识别区域")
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
  @AppStorage("translationPrompt") private var screenshotPrompt = ""
  @AppStorage(TranslationPreferences.sceneKey) private var screenshotScene = "general"
  @AppStorage(TranslationPreferences.glossaryKey) private var screenshotGlossary = ""
  @State private var photo: PhotosPickerItem?
  @State private var showCamera = false
  @State private var showLiveCamera = false
  @State private var showOffline = false
  @State private var image: UIImage?
  @State private var source = ""
  @State private var lines: [PositionedLine] = []
  @State private var translations: [Int: String] = [:]
  @State private var showOverlay = true
  @State private var shareOverlay = false
  @State private var fullPreview = false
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
  @Binding var visible: Bool
  init(local: Language, remote: Language, embedded: Bool = false, visible: Binding<Bool> = .constant(true)) {
    self.local = local; self.remote = remote; self.embedded = embedded; self._visible = visible
  }
  private var available: Bool { visible && scenePhase != .background }
  private var inboxReady: Bool { available && scenePhase == .active && !busy && photo == nil && !showCamera && !showLiveCamera && !showOffline && !shareOverlay && !fullPreview && !regionMode }
  private var languagePair: [String] { [local.id, remote.id] }
  private var cloudSettings: CloudTextSettings {
    .init(prompt: screenshotPrompt, style: "", scene: screenshotScene,
      glossary: screenshotGlossary, credentialRevision: store.credentialRevision)
  }
  private func translationContext(positioned: Bool) -> ScreenshotRequestContext {
    .init(snapshot: .init(input: source, sourceID: from.id, targetID: to.id), provider: store.current,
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
  var body: some View {
    NavigationStack {
      Form {
        Section("拍照 / 相册 / 截图") {
          Button { showCamera = true } label: { Label("拍照识别", systemImage: "camera") }.disabled(busy)
          Button { showLiveCamera = true } label: { Label("实时相机翻译", systemImage: "viewfinder") }.disabled(busy)
          PhotosPicker(selection: $photo, matching: .images) {
            Label("从相册选择截图", systemImage: "photo.on.rectangle")
          }.disabled(busy)
          Button("读取快捷指令送来的图片") {
            receive(explicit: true)
          }.disabled(busy)
          if ScreenshotInbox.hasImage {
            Button("放弃待导入截图", role: .destructive) {
              do { if let ticket = try ScreenshotInbox.peek() { _ = try ScreenshotInbox.acknowledge(ticket); attemptedInbox = nil } }
              catch { self.error = error.localizedDescription }
            }.disabled(busy)
          }
          if let image = image {
            if regionMode {
              RegionSelectionView(image: image, normalizedRect: $regionRect).frame(maxHeight: 420)
              Text("在图片上拖动绘制识别框，或拖动框内移动位置；确认后仅识别框内文字并自动翻译。").font(.caption)
                .foregroundColor(.secondary)
              Button { confirmRegion() } label: { Label("识别框内文字", systemImage: "viewfinder") }.disabled(busy)
              Button("取消框选", role: .cancel) { regionMode = false }.disabled(busy)
            } else {
              if !translations.isEmpty { Toggle("显示位置对应译文", isOn: $showOverlay) }
              PositionedPreview(
                image: image, lines: lines, translations: showOverlay ? translations : [:]
              ).frame(maxHeight: 420)
              Button { regionMode = true } label: { Label("框选区域识别", systemImage: "rectangle.dashed") }.disabled(busy)
              Button { fullPreview = true } label: { Label("全屏查看 / 放大图片", systemImage: "arrow.up.left.and.arrow.down.right") }
                .fullScreenCover(isPresented: $fullPreview) {
                  ZoomedScreenshotView(image: image, lines: lines, translations: showOverlay ? translations : [:])
                }
              if !translations.isEmpty {
                Button("分享译文覆盖图") { shareOverlay = true }.sheet(isPresented: $shareOverlay) {
                  OverlayShareView(image: image, lines: lines, translations: translations)
                }
              }
            }
          }
          Text("图片在手机上识别；只有你确认后的文字会发送到 AI 服务商。不会在 WhatsApp 上直接覆盖译文。").font(.caption)
            .foregroundColor(.secondary)
        }
        Section("识别文字（可编辑）") {
          TextEditor(text: $source).frame(minHeight: 130).disabled(busy)
          PasteButton(payloadType: String.self) { values in
            guard let value = values.first, !value.isEmpty else { return }
            source = value; result = ""; translations = [:]; detect()
          }.disabled(busy)
          Toggle("自动判断语言方向", isOn: autoDirectionBinding).disabled(busy)
          Button("重新判断语言") { detect(force: true) }.disabled(busy || source.isEmpty)
          Picker("源语言", selection: sourceSelection) {
            Text("自动检测").tag(PhotoLanguageResolver.autoID)
            ForEach(Language.all) { Text($0.name).tag($0.id) }
          }.disabled(busy)
          Picker("目标语言", selection: targetSelection) {
            ForEach(Language.all) { Text($0.name).tag($0.id) }
          }.disabled(busy)
          Button { swapLanguages() } label: { Label("互换源/目标语言", systemImage: "arrow.left.arrow.right") }.disabled(busy)
          if sameLanguage {
            Text("源语言与目标语言相同，请更换目标语言后再翻译。").font(.caption).foregroundStyle(.red)
          }
          Text("\(store.current.name) · \(store.current.model)").font(.caption).foregroundColor(
            .secondary)
          Button {
            translate()
          } label: {
            Label("翻译整张截图的文字", systemImage: "character.bubble")
          }.disabled(busy || sameLanguage || source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          Button { showOffline = true } label: { Label("Apple 离线翻译文字", systemImage: "iphone") }
            .disabled(busy || sameLanguage || source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          Button {
            translate(positioned: true)
          } label: {
            Label("按原位置翻译（实验）", systemImage: "rectangle.on.rectangle")
          }.disabled(
            busy || sameLanguage || lines.isEmpty || lines.count > PositionedTranslation.maxLines
              || source != lines.map(\.text).joined(separator: "\n"))
          Text("位置翻译最多40个识别区域；修改识别文字后请使用普通翻译。覆盖图仅在本 App 内显示，可分享图片。").font(.caption).foregroundColor(
            .secondary)
        }
        if busy {
          Section {
            ProgressView("处理中…")
            Button("取消", role: .destructive) { cancel(); error = "已取消，保留已经完成的识别原文。若已发送云端请求，仍可能计费。" }
          }
        }
        if !result.isEmpty {
          Section("译文") {
            Text(result).textSelection(.enabled)
            Button("复制译文") { UIPasteboard.general.string = result }
            ShareLink(item: result) { Label("分享译文", systemImage: "square.and.arrow.up") }
          }
        }
        Section {
          NavigationLink("设置背面轻点两下截图翻译") { ShortcutGuideView() }
          Button("清除截图和译文", role: .destructive) {
            cancel()
            regionMode = false
            image = nil
            source = ""
            result = ""
            lines = []
            translations = [:]
          }
        }
      }.navigationTitle("拍照翻译").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showLiveCamera) {
          LiveCameraScanner(from: from, to: to) { text in
            cancel(); image = nil; lines = []; translations = [:]; result = ""; source = text; detect(force: true)
          }.environmentObject(store)
        }
        .sheet(isPresented: $showOffline) {
          OfflineTranslationView(initial: source, fromID: from.id, toID: to.id).environmentObject(store)
        }
        .sheet(isPresented: $showCamera) {
          CameraView { img in
            showCamera = false
            if available, let img { startCameraOCR(img) }
          }
        }
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            if !embedded { Button("完成") { cancel(); dismiss() } }
          }
        }
        .onAppear { if visible { receive() } }
        .onChange(of: visible) { _, value in if value { receive() } else { cancel() } }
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
        .onChange(of: store.current) { _, _ in cancel(); result = ""; translations = [:] }
        .onChange(of: source) { _, _ in invalidateTranslation() }
        .onChange(of: up) { _, _ in invalidateTranslation() }
        .onChange(of: cloudSettings) { _, _ in invalidateTranslation() }
        .onChange(of: store.configurationWritable) { _, writable in if !writable { invalidateTranslation() } }
        .onChange(of: photoSourceID) { _, _ in invalidateTranslation(); detect() }
        .onChange(of: photoTargetID) { _, _ in invalidateTranslation() }
        // Runs after the invalidation handlers above, once OCR state settled:
        // in-app imports translate automatically through the normal entry.
        .onChange(of: autoTranslateToken) { _, token in
          guard let token, token == requestID, store.configurationWritable else { return }
          guard PhotoAutoTranslatePolicy.shouldAutoTranslate(inAppImport: true,
            sourceEmpty: source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            busy: busy, sameLanguage: sameLanguage) else { return }
          translate()
        }
        .alert("提示", isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } }))
      {
        Button("好", role: .cancel) { error = "" }
      } message: {
        Text(error)
      }
    }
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
      !showCamera, !showLiveCamera, !showOffline, !shareOverlay, !fullPreview else { return }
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
        let key = try KeyStore.requireAvailableKey(p)
        let api = TranslationAPI(provider: p, key: key)
        let raw = try await api.translate(
          positioned ? PositionedTranslation.payload(captured) : text, from: src.english,
          to: dst.english, custom: context.cloudSettings?.prompt ?? "", positioned: positioned,
          preferenceSnapshot: context.cloudSettings?.preferences, authorizePart: {
            acceptsTranslation(context, id: id) && KeyStore.matches(key, provider: p)
          })
        guard acceptsTranslation(context, id: id) else { return }
        guard KeyStore.matches(key, provider: p) else { throw AppError(message: "密钥已变化或无法读取，旧译文未采用。") }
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
      Section("绑定背面轻点") { Text("设置 → 辅助功能 → 触控 → 轻点背面 → 轻点两下 → 截图翻译。") }
      Section("备用方案") {
        Text("如果快捷指令没有显示导入操作，可以手动截图保存到相册，再在 App 内选择截图。也可在快捷指令中使用打开 URL 操作进入截图页（不会自动导入图片）。")
        Text("linguabridge://screenshot").textSelection(.enabled)
        Button("复制打开地址") { UIPasteboard.general.string = "linguabridge://screenshot" }
      }
      Section("限制") {
        Text("新建入口仅打开系统快捷指令编辑器，不能静默安装整套快捷指令或设置背面轻点。自动动作仍需要系统截屏步骤和权限。翻译结果在本 App 内显示；跨应用覆盖、自动返回原 App 尚未实现。")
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
            ).lineLimit(1).minimumScaleFactor(0.15)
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
  var body: some View {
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
  var body: some View {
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


// A unified screen page, separate from the existing photo translation tab.
@MainActor struct ScreenTranslationView: View {
  enum Mode: String, CaseIterable, Identifiable {
    case region, full, shortcut
    var id: String { rawValue }
    var label: String { switch self { case .region: return "区域翻译（截图测试）"; case .full: return "全屏截图翻译"; case .shortcut: return "快捷指令翻译" } }
  }
  @EnvironmentObject private var store: Store
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @StateObject private var appleTranslator = AppleFeatureTranslator()
  @AppStorage("regionEngineV110") private var regionEngine = ""
  @AppStorage("fullScreenEngineV110") private var fullEngine = ""
  @AppStorage("shortcutEngineV110") private var shortcutEngine = ""
  @State private var showPacks = false
  @State private var showLiveRegion = false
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
  private var sourceSelection: Binding<String> {
    switch mode { case .region: return $regionFromID; case .full: return $fullFromID; case .shortcut: return $shortcutFromID }
  }
  private var targetSelection: Binding<String> {
    switch mode { case .region: return $regionToID; case .full: return $fullToID; case .shortcut: return $shortcutToID }
  }
  private var fromID: String { sourceSelection.wrappedValue }
  private var toID: String { targetSelection.wrappedValue }
  @AppStorage("screenPositionedV110") private var positioned = true
  @AppStorage("translationPrompt") private var translationPrompt = ""
  @AppStorage(TranslationPreferences.sceneKey) private var translationScene = "general"
  @AppStorage(TranslationPreferences.glossaryKey) private var translationGlossary = ""
  @AppStorage("screenShortcutAutomaticV110") private var automaticAllowed = false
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
  @State private var showPreview = false
  @State private var pendingAutomatic: ScreenshotInboxStorage.Ticket?
  @State private var resultRoute: ScreenResultRoute?
  @State private var inboxActive = false
  private var inboxReady: Bool { inboxActive && phase == .active && !busy && !showPacks && !showCaptureRegion && !showLiveRegion && !showPreview }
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
  var body: some View {
    NavigationStack {
      Form {
        Section("翻译模式") {
          ForEach(Mode.allCases) { choice in
            Button { mode = choice } label: {
              HStack { Text(choice.label); Spacer(); if mode == choice { Image(systemName: "checkmark.circle.fill") } }
            }.disabled(busy)
          }
        }
        Section("语言和引擎") {
          Picker("原文语言", selection: sourceSelection) {
            Text("自动检测").tag("auto")
            ForEach(Language.all.filter { $0.id != toID }) { Text($0.name).tag($0.id) }
          }.disabled(busy)
          Picker("目标语言", selection: targetSelection) { ForEach(Language.all.filter { $0.id != fromID }) { Text($0.name).tag($0.id) } }.disabled(busy)
          FeatureEnginePicker(providers: store.providers, selection: engineSelection).disabled(busy)
          if engineSelection.wrappedValue == FeatureTranslationEngine.appleID {
            Text("Apple 离线翻译：请明确选择原文语言；先下载语言包，不会自动切换云端。") .font(.caption).foregroundStyle(.secondary)
            Button("检查 / 下载 Apple 语言包") { showPacks = true }.disabled(busy || source == nil)
          }
        }
        if mode == .region {
          Section("跨应用 OCR · 采集实验") {
            Button("系统屏幕广播与前台翻译测试") { showCaptureRegion = true }.disabled(busy)
            Text("需要配置 App Group；暂不支持悬浮字幕或后台翻译。").font(.caption).foregroundStyle(.secondary)
          }
          Section("实时区域 OCR · App 内实验") {
            Button("选择视频并测试持续字幕识别") { showLiveRegion = true }.disabled(busy)
            Text("复用下方识别框与独立引擎。当前仅本 App 内可播放的视频画面，不是跨应用翻译。")
              .font(.caption).foregroundStyle(.secondary)
          }
          Section("识别区域 · 截图校准") {
            Text("先选择实际截图，调整识别框，然后仅翻译框内文字。当前不是跨 App 实时采集。") .font(.caption).foregroundStyle(.secondary)
            PhotosPicker(selection: $regionPhoto, matching: .images) { Label("选择截图校准区域", systemImage: "viewfinder") }.disabled(busy)
            if let regionPicture {
              GeometryReader { geo in
                let scale = min(geo.size.width / max(1, regionPicture.size.width), geo.size.height / max(1, regionPicture.size.height))
                let w = regionPicture.size.width * scale, h = regionPicture.size.height * scale
                ZStack(alignment: .topLeading) {
                  Image(uiImage: regionPicture).resizable().frame(width: w, height: h)
                  CropFrameOverlay(normalizedRect: CGRect(x: crop.x, y: crop.y, width: crop.width, height: crop.height),
                    size: CGSize(width: w, height: h))
                }.frame(width: w, height: h).frame(maxWidth: .infinity, maxHeight: .infinity)
              }.frame(height: 330).accessibilityLabel("截图与识别框预览")
            }
            Group {
              Text("区域宽度 \(Int(crop.width * 100))%") ; Slider(value: $cropWidth.boundedPreference(in: 0.05...1, fallback: 0.90), in: 0.05...1)
              Text("区域高度 \(Int(crop.height * 100))%") ; Slider(value: $cropHeight.boundedPreference(in: 0.05...1, fallback: 0.16), in: 0.05...1)
              Text("左右位置") ; Slider(value: $cropX.boundedPreference(in: 0...1, fallback: 0.5), in: 0...1)
              Text("上下位置") ; Slider(value: $cropY.boundedPreference(in: 0...1, fallback: 0.82), in: 0...1)
              Button("恢复底部字幕识别区域") { cropWidth = 0.90; cropHeight = 0.16; cropX = 0.5; cropY = 0.82 }
            }.disabled(busy)
            Button("翻译框内文字") { if let regionPicture { start(regionImage: regionPicture) } }.disabled(busy || regionPicture == nil)
            if !regionOriginal.text.isEmpty {
              Text("最近一次识别原文（可能与当前截图或区域不同）").font(.caption)
              Text(regionOriginal.text).textSelection(.enabled)
              ShareLink(item: regionOriginal.text)
              Button("清除保留原文", role: .destructive) { regionOriginal.clear() }.disabled(busy)
            }
            if currentResult && !regionResult.isEmpty { Text(regionResult).textSelection(.enabled); ShareLink(item: regionResult) }
            if busy { ProgressView(cancelling ? "正在取消并等待任务退出…" : status); Button("取消", role: .destructive) { cancel() }.disabled(cancelling) }
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
          }
          Section("区域字幕 · 设计预览") {
            Text("跨 App 持续获取屏幕和画中画显示尚未实现。此处仅调整字幕样式；上方可测试截图区域翻译。") .foregroundStyle(.secondary).font(.caption)
            GeometryReader { geo in
              ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 12).fill(Color.gray.opacity(0.18))
                VStack { Spacer(); Text("Ci vediamo domani mattina.").font(.caption).padding(5).overlay(Rectangle().stroke(.orange, style: StrokeStyle(lineWidth: 1, dash: [4,4]))); Spacer().frame(height: geo.size.height * 0.22) }
                Text("我们明天早上见。") .font(.system(size: safeSubtitleSize)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.5)
                  .frame(width: geo.size.width * safeSubtitleWidth, height: max(25, geo.size.height * safeSubtitleHeight)).background(Color.black.opacity(safeSubtitleOpacity), in: RoundedRectangle(cornerRadius: 5)).padding(.bottom, 4)
              }
            }.frame(height: 180)
            Text("字幕字号 \(Int(safeSubtitleSize))"); Slider(value: $subtitleSize.boundedPreference(in: 10...36, fallback: 20.0), in: 10...36, step: 1)
            Text("字幕窗口宽度 \(Int(safeSubtitleWidth * 100))%"); Slider(value: $subtitleWidth.boundedPreference(in: 0.5...1, fallback: 0.94), in: 0.5...1)
            Text("字幕窗口高度 \(Int(safeSubtitleHeight * 100))%"); Slider(value: $subtitleHeight.boundedPreference(in: 0.13...0.35, fallback: 0.13), in: 0.13...0.35)
            Text("背景不透明度 \(Int(safeSubtitleOpacity * 100))%"); Slider(value: $subtitleOpacity.boundedPreference(in: 0.1...1, fallback: 0.8), in: 0.1...1)
            Text("目标：底部横向长条，字幕居中。系统画中画的实际大小和位置必须由 iPhone 真机验证。") .font(.caption).foregroundStyle(.secondary)
          }
        } else {
          Section(mode == .full ? "全屏截图" : "快捷指令") {
            Toggle("按原文字位置覆盖译文", isOn: $positioned).disabled(busy)
            if mode == .shortcut {
              Toggle("允许快捷指令直接翻译截图（可能收费）", isOn: $automaticAllowed).disabled(busy)
              NavigationLink("添加 / 设置快捷指令") { ShortcutGuideView() }
              if pendingAutomatic != nil {
                Button("确认翻译收到的截图") { if let ticket = pendingAutomatic { confirmPending(ticket) } }.disabled(busy)
                Button("放弃待翻译截图", role: .destructive) { discardPending() }.disabled(busy)
              }
              Button("检查待导入截图") { receive() }.disabled(busy || pendingAutomatic != nil)
            } else {
              PhotosPicker(selection: $photo, matching: .images) { Label("选择整屏截图并翻译", systemImage: "photo.on.rectangle") }.disabled(busy)
              Text("选择截图后自动识别及翻译。当前必须先截图，结果在 App 内查看；不是跨应用悬浮按钮。") .font(.caption).foregroundStyle(.secondary)
            }
            if let image {
              PositionedPreview(image: image, lines: lines, translations: currentResult ? translations : [:]).frame(maxHeight: 420)
              Button("全屏预览") { showPreview = true }.disabled(busy)
                .fullScreenCover(isPresented: $showPreview) { ZoomedScreenshotView(image: image, lines: lines, translations: currentResult ? translations : [:]) }
            }
            if !recognizedOriginal.text.isEmpty {
              Text("最近一次识别原文（可能与当前截图或区域不同）").font(.caption)
              Text(recognizedOriginal.text).textSelection(.enabled)
              ShareLink(item: recognizedOriginal.text)
              Button("清除保留原文", role: .destructive) { recognizedOriginal.clear() }.disabled(busy)
            }
            if currentResult && !result.isEmpty { Text(result).textSelection(.enabled); ShareLink(item: result) }
            if busy { ProgressView(cancelling ? "正在取消并等待任务退出…" : status); Button("取消", role: .destructive) { cancel() }.disabled(cancelling) }
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
          }
        }
      }.background { AppleFeatureTranslationHost(translator: appleTranslator) }
        .sheet(isPresented: $showCaptureRegion) {
          RegionCaptureView(crop: crop).environmentObject(store)
        }
        .sheet(isPresented: $showLiveRegion) {
          RegionLiveVideoView(crop: crop, fromID: fromID, toID: toID, engineID: regionEngine).environmentObject(store)
        }
        .sheet(isPresented: $showPacks) { OfflineTranslationView(initial: "", fromID: fromID, toID: toID).environmentObject(store) }
        .navigationTitle("屏幕翻译").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { inboxActive = false; cancel(); dismiss() } } }
        .onAppear { inboxActive = true; receive() }
        .onReceive(NotificationCenter.default.publisher(for: ScreenshotInbox.notification).receive(on: DispatchQueue.main)) { _ in receive() }
        .onChange(of: photo) { _, item in
          guard let item, !busy else { return }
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
        .onChange(of: automaticAllowed) { _, allowed in if !allowed && busy && activeAutomaticAttempt { cancel() } }
        .onChange(of: phase) { _, value in if value != .active { cancel() } else { receive() } }
    }.onDisappear { inboxActive = false; cancel(); pendingAutomatic = nil }
  }
  private func receive() {
    guard inboxReady else { return }
    do {
      guard let ticket = try ScreenshotInbox.peek(automatic: true) else { pendingAutomatic = nil; return }
      guard pendingAutomatic?.identity != ticket.identity else { return }
      mode = .shortcut; pendingAutomatic = ticket
      if automaticAllowed && ScreenshotInbox.claimAutomaticAttempt(ticket) { start(data: ticket.data, ticket: ticket, automaticAttempt: true) }
      else { error = "收到待翻译截图，请确认翻译。失败或取消的自动任务不会自行重试。" }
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
      defer { task = nil; regionPhoto = nil; cancelling = false; activeRoute = nil }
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
      guard from != nil else { error = "Apple 离线翻译请先选择明确的原文语言"; photo = nil; return }
      key = ""
    case .cloud(let provider):
      guard store.configurationWritable else { error = "配置尚未恢复，请先在设置中重新读取配置。"; photo = nil; return }
      guard let available = KeyStore.availableKey(provider) else { error = "无法读取密钥，请解锁设备后重试"; photo = nil; return }
      key = available
      guard TranslationAPI.canAuthenticate(provider, key: key), !provider.model.isEmpty, provider.textModelIssue == nil else { error = "请先配置翻译引擎和密钥"; photo = nil; return }
    }
    let capturedRoute = route
    let id = UUID()
    guard TranslationRunLease.shared.begin(.screen, id: id) else { error = "上次屏幕翻译仍在退出，请稍后重试。"; photo = nil; return }
    operation = id; activeRoute = capturedRoute; activeAutomaticAttempt = automaticAttempt
    cancelling = false; cloudInFlight = false; error = ""; status = "正在识别截图"
    resultRoute = nil
    if regionImage != nil { regionResult = "" } else { result = ""; image = nil; lines = []; translations = [:] }
    task = Task {
      defer {
        TranslationRunLease.shared.finish(.screen, id: id)
        task = nil; photo = nil; cancelling = false; cloudInFlight = false; activeRoute = nil; activeAutomaticAttempt = false
      }
      do {
        if case .apple = engine, let from { try await appleTranslator.requireInstalled(from: from.id, to: target.id) }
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
        let detected = try await ImageOCR.positioned(normalized, languages: [from?.id, target.id].compactMap { $0 })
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
          guard let from else { throw AppError(message: "请指定原文语言") }
          if positioned {
            guard detected.count <= PositionedTranslation.maxLines else { throw AppError(message: "位置翻译最多40行，请关闭位置覆盖后重试") }
            var rows = [Int:String]()
            for line in detected {
              guard accepts(capturedRoute, key: key, id: id) else { return }
              rows[line.id] = try await appleTranslator.translate(line.text, from: from.id, to: target.id)
            }
            mapped = rows; output = detected.compactMap { rows[$0.id] }.joined(separator: "\n")
          } else {
            mapped = [:]; output = try await appleTranslator.translate(original, from: from.id, to: target.id)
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
        if regionImage != nil { regionResult = output } else { translations = mapped; result = output }
        store.record(.init(original: original, translated: output, from: from?.name ?? "自动检测", to: target.name, model: engine.modelName, kind: .screenshot))
      } catch { if operation == id && !Task.isCancelled && inboxActive && phase == .active { self.error = error.localizedDescription } }
    }
  }
}
