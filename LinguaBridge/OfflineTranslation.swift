import NaturalLanguage
import SwiftUI
import Translation
import UIKit

// A structured task-group race would still wait for an uncooperative system
// child. Bound the caller independently, while retaining slots until the actual
// system call returns. At most two outstanding probes across all feature views.
@MainActor final class ApplePackProbeGate<Value: Sendable> {
  struct Direction: Equatable {
    let from: Locale.Language
    let to: Locale.Language
  }
  private struct Pending {
    let reply: CheckedContinuation<Value, Error>
    let deadline: ContinuousClock.Instant
    let timer: Task<Void, Never>
  }
  private struct Probe {
    let direction: Direction?
    let joinUntil: ContinuousClock.Instant
    let task: Task<Void, Never>
    var waiters: [UUID: Pending]
  }
  private var running: [UUID: Probe] = [:]
  private let timeout: Duration
  private let capacity: Int
  private let maxWaiters = 16
  init(timeout: Duration = .seconds(15), capacity: Int = 2) {
    self.timeout = timeout; self.capacity = max(1, capacity)
  }
  private func timeoutError() -> AppError { AppError(message: "Apple 语言包状态检查超时，请稍后重试。") }

  // Only an unfinished probe in the same direction may be shared. New callers
  // have independent deadlines but cannot indefinitely extend the join window.
  func check(direction: Direction? = nil, _ operation: @escaping @MainActor () async -> Value) async throws -> Value {
    try Task.checkCancellation()
    let id = UUID(), clock = ContinuousClock(), deadline = clock.now.advanced(by: timeout)
    let result: Value = try await withTaskCancellationHandler(operation: {
      try await withCheckedThrowingContinuation { reply in
        guard !Task.isCancelled else { reply.resume(throwing: CancellationError()); return }
        let now = clock.now
        guard now < deadline else { reply.resume(throwing: timeoutError()); return }
        let shared = running.first { _, probe in
          direction != nil && probe.direction == direction && now < probe.joinUntil &&
            !probe.waiters.isEmpty && !probe.task.isCancelled
        }
        guard shared.map({ $0.value.waiters.count < maxWaiters }) ?? (running.count < capacity) else {
          reply.resume(throwing: AppError(message: "Apple 语言包检查仍在等待系统响应，请稍后重试。"))
          return
        }
        let timer = Task { [weak self] in
          do { try await clock.sleep(until: deadline) } catch { return }
          guard !Task.isCancelled, let self else { return }
          self.abandon(id, error: self.timeoutError())
        }
        let waiter = Pending(reply: reply, deadline: deadline, timer: timer)
        if let shared {
          running[shared.key]?.waiters[id] = waiter
          return
        }
        let probeID = UUID()
        let task = Task { [self] in
          // Only the departure of the last waiter cancels the shared task.
          guard !Task.isCancelled else { running.removeValue(forKey: probeID); return }
          let value = await operation()
          // Drop the entry before releasing any waiter. Results, including
          // .installed, never authorize a later, non-overlapping request.
          guard let probe = running.removeValue(forKey: probeID) else { return }
          for pending in probe.waiters.values {
            pending.timer.cancel()
            if clock.now >= pending.deadline { pending.reply.resume(throwing: timeoutError()) }
            else { pending.reply.resume(returning: value) }
          }
        }
        running[probeID] = Probe(direction: direction, joinUntil: deadline, task: task, waiters: [id: waiter])
      }
    }, onCancel: { Task { @MainActor [weak self] in self?.abandon(id, error: CancellationError()) } })
    try Task.checkCancellation()
    return result
  }
  private func abandon(_ id: UUID, error: Error) {
    guard let probeID = running.first(where: { $0.value.waiters[id] != nil })?.key,
          let waiter = running[probeID]?.waiters.removeValue(forKey: id) else { return }
    waiter.timer.cancel()
    if running[probeID]?.waiters.isEmpty == true {
      running[probeID]?.task.cancel() // Keep the slot occupied until the actual call exits.
    }
    waiter.reply.resume(throwing: error)
  }
}

private enum ApplePackState: Sendable { case installed, supported, unsupported, unknown }
@MainActor private enum ApplePackProbe {
  static let gate = ApplePackProbeGate<ApplePackState>()
  static func status(from: Locale.Language, to: Locale.Language, fresh: Bool = false) async throws -> ApplePackState {
    try await gate.check(direction: fresh ? nil : .init(from: from, to: to)) {
      switch await LanguageAvailability().status(from: from, to: to) {
      case .installed: return .installed
      case .supported: return .supported
      case .unsupported: return .unsupported
      @unknown default: return .unknown
      }
    }
  }
}

// Apple language-pack download list. No original-text / paste / test
// area: pick a source language, then select a pack from the list and
// download it. An unavailable pack never falls back to a cloud API.
// `initial` is kept for call-site compatibility and ignored.
@MainActor struct OfflineTranslationView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @State private var fromID: String
  @State private var selectedTargetID: String
  @State private var statuses: [String: ApplePackState] = [:]
  @State private var message = ""
  @State private var job: OfflineTranslationJob?
  init(initial: String, fromID: String, toID: String) {
    _ = initial
    let target = Language.all.contains { $0.id == toID } ? toID : "zh-CN"
    let source = Language.all.contains { $0.id == fromID && $0.id != target } ? fromID : (target == "zh-CN" ? "it-IT" : "zh-CN")
    _fromID = State(initialValue: source)
    _selectedTargetID = State(initialValue: target)
  }
  private var from: Language { Language.all.first { $0.id == fromID } ?? Language.all[1] }
  private var targets: [Language] { Language.all.filter { $0.id != fromID } }
  var body: some View {
    NavigationStack {
      List {
        Section {
          Picker("原文语言", selection: $fromID) {
            ForEach(Language.all) { Text($0.name).tag($0.id) }
          }.disabled(job != nil)
        }
        Section("可下载语言包") {
          ForEach(targets) { target in
            packRow(target)
          }
        }
        if !message.isEmpty {
          Section { Text(message).font(.footnote).foregroundStyle(.secondary) }
        }
      }.navigationTitle("下载语言包").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { cancel(); dismiss() } } }
        .onChange(of: fromID) { _, value in
          if selectedTargetID == value {
            selectedTargetID = targets.first?.id ?? "zh-CN"
          }
          message = ""
        }
        .onChange(of: phase) { _, value in if value == .background { cancel() } }
        .task(id: fromID) { await refreshStatuses(sourceID: fromID) }
        .onDisappear { cancel() }
        .background {
          if let job { OfflineTranslationWorker(job: job, isCurrent: {
            self.job?.id == job.id
          }) { id, outcome in
            guard self.job?.id == id else { return }
            self.job = nil
            switch outcome {
            case .success:
              statuses[job.targetID] = .installed
              message = "语言包已准备好。"
            case .failure(let error):
              if !(error is CancellationError) {
                message = (error as? AppError)?.message ?? "语言包下载失败，请检查网络后重试。"
              }
            }
          }.id(job.id).frame(width: 1, height: 1).accessibilityHidden(true) }
        }
    }
  }
  @ViewBuilder private func packRow(_ target: Language) -> some View {
    let status = statuses[target.id]
    let downloading = job?.targetID == target.id
    HStack(spacing: 12) {
      Button { selectedTargetID = target.id } label: {
        HStack(spacing: 12) {
          Image(systemName: selectedTargetID == target.id ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(selectedTargetID == target.id ? Color.accentColor : Color.secondary)
          VStack(alignment: .leading, spacing: 2) {
            Text("\(from.name) ↔ \(target.name)").foregroundStyle(.primary)
            Text(statusText(status, downloading: downloading))
              .font(.caption).foregroundStyle(.secondary)
          }
        }
      }.buttonStyle(.plain).disabled(job != nil)
      Spacer()
      if downloading {
        ProgressView()
        Button("取消", role: .cancel) { cancel() }.buttonStyle(.borderless)
      } else if status == .installed {
        Image(systemName: "checkmark.icloud.fill").foregroundStyle(.green)
          .accessibilityLabel("已下载")
      } else {
        Button {
          selectedTargetID = target.id
          beginDownload(targetID: target.id)
        } label: {
          Image(systemName: "arrow.down.circle.fill").font(.title2)
        }.buttonStyle(.plain)
          .disabled(job != nil || status == .unsupported)
          .accessibilityLabel("下载\(target.name)语言包")
      }
    }.padding(.vertical, 2)
  }
  private func statusText(_ status: ApplePackState?, downloading: Bool) -> String {
    if downloading { return "正在下载…" }
    switch status {
    case .installed: return "已下载，可离线翻译"
    case .supported: return "可下载"
    case .unsupported: return "Apple 暂不支持"
    case .unknown: return "状态未知，可下载"
    case nil: return "正在检查…"
    }
  }
  private func refreshStatuses(sourceID: String) async {
    statuses = [:]
    for target in Language.all where target.id != sourceID {
      if Task.isCancelled || fromID != sourceID { return }
      let pair = OfflineTranslationJob(text: "", sourceID: sourceID, targetID: target.id, install: true)
      let status = try? await ApplePackProbe.status(from: pair.source, to: pair.target)
      if Task.isCancelled || fromID != sourceID { return }
      statuses[target.id] = status ?? .unknown
    }
  }
  private func beginDownload(targetID: String) {
    guard phase == .active, job == nil, fromID != targetID else { return }
    message = ""
    job = .init(text: "", sourceID: fromID, targetID: targetID, install: true)
  }
  private func cancel() { job = nil }
}

private struct OfflineTranslationJob {
  let id = UUID()
  let text: String
  let sourceID: String
  let targetID: String
  let install: Bool
  let deadline: ContinuousClock.Instant
  init(text: String, sourceID: String, targetID: String, install: Bool,
       deadline: ContinuousClock.Instant = ContinuousClock().now.advanced(by: .seconds(90))) {
    self.text = install ? "" : text
    self.sourceID = sourceID; self.targetID = targetID
    self.install = install; self.deadline = deadline
  }
  func matches(input: String, from: String, to: String) -> Bool {
    from == sourceID && to == targetID && (install || input == text)
  }
  var source: Locale.Language { .init(identifier: sourceID == "zh-CN" ? "zh-Hans" : (sourceID == "zh-TW" ? "zh-Hant" : sourceID)) }
  var target: Locale.Language { .init(identifier: targetID == "zh-CN" ? "zh-Hans" : (targetID == "zh-TW" ? "zh-Hant" : targetID)) }
}

// Removing a SwiftUI worker or timing out its caller need not stop an in-flight
// system call. Hold its slot until translate actually returns. No queue, escaped
// TranslationSession, retained text, or automatic fallback to a network provider.
@MainActor final class AppleTranslationCallGate {
  static let shared = AppleTranslationCallGate()
  private var running = Set<UUID>()

  func translate(id: UUID, deadline: ContinuousClock.Instant,
                 isCurrent: @MainActor () -> Bool,
                 operation: @MainActor () async throws -> String) async throws -> String {
    let response = try await perform(id: id, deadline: deadline, isCurrent: isCurrent, operation: operation)
    let value = response.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { throw AppError(message: "Apple 未返回译文。") }
    return value
  }

  // Explicit pack preparation shares native call capacity with translation.
  // No fixed download duration: the user may cancel the view, but a slot is
  // retained until the actual system call exits.
  func prepare(id: UUID, isCurrent: @MainActor () -> Bool,
               operation: @MainActor () async throws -> Void) async throws {
    try await perform(id: id, deadline: nil, isCurrent: isCurrent, operation: operation)
  }

  private func perform<Value>(id: UUID, deadline: ContinuousClock.Instant?,
                              isCurrent: @MainActor () -> Bool,
                              operation: @MainActor () async throws -> Value) async throws -> Value {
    try validate(deadline, isCurrent: isCurrent)
    guard running.count < 2, running.insert(id).inserted else {
      throw AppError(message: "Apple 离线翻译仍在等待系统响应，请稍后重试。")
    }
    defer { running.remove(id) }
    let response = try await operation()
    try validate(deadline, isCurrent: isCurrent)
    return response
  }

  private func validate(_ deadline: ContinuousClock.Instant?, isCurrent: @MainActor () -> Bool) throws {
    try Task.checkCancellation()
    guard isCurrent() else { throw CancellationError() }
    if let deadline, ContinuousClock().now >= deadline {
      throw AppError(message: "Apple 离线翻译超时，请检查语言包后重试。")
    }
  }
}

@MainActor private struct OfflineTranslationWorker: View {
  let job: OfflineTranslationJob
  let isCurrent: @MainActor () -> Bool
  let complete: (UUID, Result<String, Error>) -> Void
  @State private var delivered = false
  @State private var inFlight = false
  var body: some View {
    Color.clear.translationTask(.init(source: job.source, target: job.target)) { session in
      guard !delivered, !inFlight, isCurrent() else { return }
      inFlight = true
      defer { inFlight = false }
      do {
        try Task.checkCancellation()
        if job.install {
          try await AppleTranslationCallGate.shared.prepare(id: job.id, isCurrent: isCurrent) {
            try await session.prepareTranslation()
          }
          let status = try await ApplePackProbe.status(from: job.source, to: job.target, fresh: true)
          try Task.checkCancellation()
          guard isCurrent() else { throw CancellationError() }
          switch status {
          case .installed: finish(.success(""))
          case .supported: finish(.failure(AppError(message: "语言包尚未确认安装完成，可能仍在下载。请稍后重新检查。")))
          case .unsupported: finish(.failure(AppError(message: "Apple 暂不支持这个离线语言组合。")))
          case .unknown: finish(.failure(AppError(message: "暂时无法确认语言包安装状态，请稍后重新检查。")))
          }
        } else {
          // Translate first: LanguageAvailability can transiently report
          // .supported for an installed pack, which previously produced a
          // false "not downloaded" prompt before any attempt. Only a real
          // failure plus a supported-but-not-installed status means the
          // pack is actually missing.
          do {
            let value = try await AppleTranslationCallGate.shared.translate(
              id: job.id, deadline: job.deadline, isCurrent: isCurrent
            ) {
              try await session.translate(job.text).targetText
            }
            finish(.success(value))
          } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            let status = try? await ApplePackProbe.status(from: job.source, to: job.target, fresh: true)
            if status == .supported {
              throw AppError(message: "语言包尚未下载，请先点击下载或检查语言包。")
            }
            if status == .unsupported {
              throw AppError(message: "Apple 暂不支持这个离线语言组合。")
            }
            throw error
          }
        }
      } catch { if !Task.isCancelled { finish(.failure(error)) } }
    }
  }
  private func finish(_ result: Result<String, Error>) {
    guard !delivered else { return }; delivered = true; complete(job.id, result)
  }
}

// Each request is owned by a visible SwiftUI translationTask, never by an
// escaped TranslationSession. Requests are serialized and cancellation is ID-scoped.
@MainActor final class AppleFeatureTranslator: ObservableObject {
  @Published fileprivate var request: OfflineTranslationJob?
  private var continuation: CheckedContinuation<String, Error>?
  private var watchdog: Task<Void, Never>?
  private let requestTimeout: Duration
  init(requestTimeout: Duration = .seconds(90)) { self.requestTimeout = requestTimeout }

  func requireInstalled(from: String, to: String) async throws {
    guard from != to, from != "auto" else { throw AppError(message: "请指定不同的原文和目标语言") }
    // No status pre-gate: an installed pack can transiently probe as
    // not-downloaded. translate() attempts first and only reports a
    // missing pack after a real failure.
  }

  func translate(_ text: String, from: String, to: String) async throws -> String {
    try Task.checkCancellation()
    guard request == nil, continuation == nil else { throw AppError(message: "Apple 翻译仍在处理上一请求") }
    guard from != to, from != "auto", !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      text.utf8.count <= 64_000 else { throw AppError(message: "Apple 翻译需要明确且不同的语言，原文不能为空或超过64 KB") }
    let clock = ContinuousClock()
    let expires = clock.now.advanced(by: requestTimeout)
    let next = OfflineTranslationJob(text: text, sourceID: from, targetID: to, install: false, deadline: expires)
    // iOS 26+: translate directly with an installed-language session.
    // The hidden SwiftUI translationTask host could fail to fire while
    // typing (busy forever, no result); a ready direct session cannot.
    // Not-ready pairs fall through to the host, which can prompt for
    // the language-pack download.
    if #available(iOS 26.0, *) {
      let session = TranslationSession(installedSource: next.source, target: next.target)
      if await session.isReady {
        return try await AppleTranslationCallGate.shared.translate(
          id: next.id, deadline: expires, isCurrent: { true }
        ) { try await session.translate(text).targetText }
      }
    }
    let value = try await withTaskCancellationHandler(operation: {
      try await withCheckedThrowingContinuation { (reply: CheckedContinuation<String, Error>) in
        if Task.isCancelled { reply.resume(throwing: CancellationError()); return }
        continuation = reply; request = next
        let id = next.id
        watchdog = Task { [weak self] in
          do { try await clock.sleep(until: expires) } catch { return }
          guard !Task.isCancelled else { return }
          self?.finish(id, .failure(AppError(message: "Apple 离线翻译超时，请检查语言包后重试")))
        }
      }
    }, onCancel: { Task { @MainActor [weak self] in self?.finish(next.id, .failure(CancellationError())) } })
    try Task.checkCancellation()
    return value
  }
  fileprivate func finish(_ id: UUID, _ result: Result<String, Error>) {
    guard let active = request, active.id == id, let reply = continuation else { return }
    let expired = ContinuousClock().now >= active.deadline
    watchdog?.cancel(); watchdog = nil
    continuation = nil; request = nil
    // A delayed success must not outrun the monotonic deadline merely because
    // the main actor was busy when the watchdog became runnable.
    if expired, case .success = result {
      reply.resume(throwing: AppError(message: "Apple 离线翻译超时，请检查语言包后重试"))
    } else { reply.resume(with: result) }
  }
  func cancel() {
    if let id = request?.id { finish(id, .failure(CancellationError())) }
  }
}

@MainActor struct AppleFeatureTranslationHost: View {
  @ObservedObject var translator: AppleFeatureTranslator
  var body: some View {
    Color.clear.overlay {
      if let request = translator.request {
        OfflineTranslationWorker(job: request, isCurrent: { translator.request?.id == request.id }) {
          id, result in translator.finish(id, result)
        }
          .id(request.id)
      }
    }.frame(width: 1, height: 1).accessibilityHidden(true).allowsHitTesting(false)
      .onDisappear { translator.cancel() }
  }
}

@MainActor struct FeatureEnginePicker: View {
  let providers: [Provider]
  @Binding var selection: String
  var body: some View {
    Picker("翻译引擎", selection: $selection) {
      Text("跟随全局翻译引擎").tag(FeatureTranslationEngine.currentID)
      Text("Apple 离线翻译").tag(FeatureTranslationEngine.appleID)
      Text("苹果AI（免费·端侧）").tag(FeatureTranslationEngine.appleFoundationModelsID)
      ForEach(providers) { Text("\($0.name) · \($0.model)").tag($0.id.uuidString) }
      if selection != FeatureTranslationEngine.appleID && selection != FeatureTranslationEngine.appleFoundationModelsID && selection != FeatureTranslationEngine.currentID &&
        !providers.contains(where: { $0.id.uuidString == selection }) {
        Text("已选引擎不可用，请重新选择").tag(selection)
      }
    }
  }
}

// Shared automatic source-language detection for every page, backed by
// NLLanguageRecognizer constrained to the app's supported languages.
// Detection is a heuristic: callers must keep a manual override and treat
// nil (below the confidence threshold) as "ask the user", never as a guess.
enum AutoLanguageDetection {
  struct Hypothesis: Equatable {
    let languageID: String
    let confidence: Double
  }
  struct Result: Equatable {
    let languageID: String
    let confidence: Double
    let hypotheses: [Hypothesis]
    var language: Language? { Language.all.first { $0.id == languageID } }
  }
  // Matches the threshold the text page already used for auto detection.
  static let defaultMinimumConfidence = 0.75
  static let defaultSampleLimit = 1_000

  // Ranked hypotheses within `candidateIDs`, without any threshold. Use for
  // UI hints; use detect() when a single committed answer is needed.
  static func hypotheses(
    _ text: String, candidateIDs: [String] = Language.all.map(\.id),
    sampleLimit: Int = defaultSampleLimit, maximum: Int = 3
  ) -> [Hypothesis] {
    let sample = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(max(1, sampleLimit)))
    guard sample.count >= 2, sample.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) })
    else { return [] }
    let candidates = candidateIDs.isEmpty ? Language.all.map(\.id) : candidateIDs
    let recognizer = NLLanguageRecognizer()
    recognizer.languageConstraints = candidates.map(naturalLanguage(forID:))
    recognizer.processString(sample)
    var bestByID: [String: Double] = [:]
    for (language, confidence) in recognizer.languageHypotheses(withMaximum: max(1, maximum)) {
      guard let id = languageID(for: language, candidates: candidates) else { continue }
      bestByID[id] = max(bestByID[id] ?? 0, confidence)
    }
    return bestByID
      .map { Hypothesis(languageID: $0.key, confidence: $0.value) }
      .sorted { $0.confidence > $1.confidence }
  }

  // Single committed detection, or nil when the top hypothesis is below
  // `minimumConfidence` (short, mixed or ambiguous text).
  static func detect(
    _ text: String, candidateIDs: [String] = Language.all.map(\.id),
    minimumConfidence: Double = defaultMinimumConfidence,
    sampleLimit: Int = defaultSampleLimit
  ) -> Result? {
    let ranked = hypotheses(text, candidateIDs: candidateIDs, sampleLimit: sampleLimit)
    guard let top = ranked.first,
      top.confidence >= min(max(minimumConfidence, 0), 1) else { return nil }
    return Result(languageID: top.languageID, confidence: top.confidence, hypotheses: ranked)
  }

  static func language(
    for text: String, candidateIDs: [String] = Language.all.map(\.id),
    minimumConfidence: Double = defaultMinimumConfidence
  ) -> Language? {
    detect(text, candidateIDs: candidateIDs, minimumConfidence: minimumConfidence)?.language
  }

  // Resolve a page's source selection: an explicit ID passes through, while
  // "auto"/"" is detected from the text and falls back only if the caller
  // supplied a fallback. Nil means the page must ask the user to choose.
  static func resolvedSourceID(
    _ selectedID: String, text: String,
    candidateIDs: [String] = Language.all.map(\.id),
    minimumConfidence: Double = defaultMinimumConfidence,
    fallbackID: String? = nil
  ) -> String? {
    let selected = selectedID.trimmingCharacters(in: .whitespacesAndNewlines)
    if !selected.isEmpty, selected.lowercased() != "auto" { return selected }
    return detect(text, candidateIDs: candidateIDs, minimumConfidence: minimumConfidence)?.languageID
      ?? fallbackID
  }

  private static func naturalLanguage(forID id: String) -> NLLanguage {
    switch id {
    case "zh-CN": return .simplifiedChinese
    case "zh-TW": return .traditionalChinese
    default: return NLLanguage(rawValue: id.split(separator: "-").first.map(String.init) ?? id)
    }
  }
  private static func languageID(for language: NLLanguage, candidates: [String]) -> String? {
    switch language {
    case .simplifiedChinese: return candidates.contains("zh-CN") ? "zh-CN" : nil
    case .traditionalChinese: return candidates.contains("zh-TW") ? "zh-TW" : nil
    default:
      let base = language.rawValue.split(separator: "-").first.map(String.init) ?? language.rawValue
      return candidates.first { $0.split(separator: "-").first.map(String.init) == base }
    }
  }
}

// Runtime orientation control. Info.plist declares portrait + landscape so
// the video page may rotate; every other page must stay portrait, which
// only code can enforce: the app delegate returns mask(allowLandscape:)
// based on the visible page, and the video page calls request(...) on
// appear/disappear. Declaring landscape in the plist alone would let all
// pages rotate.
enum InterfaceOrientationPolicy {
  static let portraitMask: UIInterfaceOrientationMask = .portrait
  static let videoMask: UIInterfaceOrientationMask = [.portrait, .landscapeLeft, .landscapeRight]
  static func mask(allowLandscape: Bool) -> UIInterfaceOrientationMask {
    allowLandscape ? videoMask : portraitMask
  }
  @MainActor static func request(allowLandscape: Bool) {
    let mask = mask(allowLandscape: allowLandscape)
    for scene in UIApplication.shared.connectedScenes {
      guard let windowScene = scene as? UIWindowScene else { continue }
      windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
      windowScene.windows.first { $0.isKeyWindow }?.rootViewController?
        .setNeedsUpdateOfSupportedInterfaceOrientations()
    }
  }
}
