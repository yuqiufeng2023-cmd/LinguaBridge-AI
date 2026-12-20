import SwiftUI
import UIKit

enum InterpreterTheme: String, CaseIterable, Identifiable {
  case blue = "经典蓝"
  case teal = "翡翠绿"
  case violet = "暮光紫"
  case graphite = "深空灰"
  case sunset = "暖阳橙"
  var id: String { rawValue }
  var colors: [Color] {
    switch self {
    case .blue:
      return [
        Color(red: 0.035, green: 0.20, blue: 0.48), Color(red: 0.06, green: 0.43, blue: 0.76),
        Color(red: 0.54, green: 0.76, blue: 0.91),
      ]
    case .teal:
      return [
        Color(red: 0.02, green: 0.23, blue: 0.22), Color(red: 0.04, green: 0.45, blue: 0.42),
        Color(red: 0.40, green: 0.70, blue: 0.64),
      ]
    case .violet:
      return [
        Color(red: 0.17, green: 0.10, blue: 0.37), Color(red: 0.38, green: 0.23, blue: 0.59),
        Color(red: 0.62, green: 0.54, blue: 0.79),
      ]
    case .graphite:
      return [
        Color(red: 0.09, green: 0.11, blue: 0.16), Color(red: 0.22, green: 0.26, blue: 0.32),
        Color(red: 0.42, green: 0.46, blue: 0.52),
      ]
    case .sunset:
      return [
        Color(red: 0.43, green: 0.14, blue: 0.08), Color(red: 0.72, green: 0.32, blue: 0.14),
        Color(red: 0.92, green: 0.63, blue: 0.39),
      ]
    }
  }
  var ink: Color { colors[0] }
  var accent: Color { colors[1] }
}

private struct CompareSlot: Identifiable, Equatable {
  let id = UUID()
  var providerID: UUID
  var model = ""
  var useApple = false
}
private struct CompareRunContext: Equatable {
  let source: String
  let fromID: String
  let toID: String
  let slots: [CompareSlot]
  let providers: [Provider]
  let writable: Bool
  let prompt: String
  let preferences: TranslationPreferences.Snapshot
  let credentialRevision: UUID
}
private struct CompareResult: Identifiable {
  let id: UUID
  let label: String
  let text: String
  let seconds: Double
  let success: Bool
  var credentialFingerprint: Data? = nil
  var credentialProvider: Provider? = nil
}
private struct CompareJob {
  let id: UUID
  let provider: Provider
  let key: String
  @MainActor func run(text: String, from: String, to: String, settings: CloudTextSettings,
    isCurrent: @escaping @MainActor @Sendable () -> Bool,
    currentKey: @escaping @MainActor @Sendable () -> String?, fingerprint: Data) async -> CompareResult {
    let start = ContinuousClock.now
    let label = "\(provider.name) · \(provider.model)"
    do {
      let output = try await AuthorizedCloudTranslation(provider: provider, key: key, settings: settings).translate(
        text, from: from, to: to, isCurrent: isCurrent, currentKey: currentKey)
      return .init(id: id, label: label, text: output, seconds: Self.elapsed(start), success: true,
        credentialFingerprint: fingerprint, credentialProvider: provider)
    } catch {
      return .init(
        id: id, label: label, text: error.localizedDescription,
        seconds: Self.elapsed(start), success: false)
    }
  }
  static func elapsed(_ start: ContinuousClock.Instant) -> Double {
    let duration = start.duration(to: .now).components
    return max(0, Double(duration.seconds) + Double(duration.attoseconds) / 1e18)
  }
}

@MainActor struct CompareView: View {
  @EnvironmentObject private var store: Store
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scenePhase
  @State private var source: String
  @State private var slots: [CompareSlot] = []
  @State private var results: [CompareResult] = []
  @State private var busy = false
  @State private var cancelling = false
  @AppStorage("translationPrompt") private var translationPrompt = ""
  @AppStorage(TranslationPreferences.sceneKey) private var translationScene = "general"
  @AppStorage(TranslationPreferences.glossaryKey) private var translationGlossary = ""
  @State private var task: Task<Void, Never>?
  @State private var runID = UUID()
  @State private var submitted = ""
  @State private var submittedContext: CompareRunContext?
  @State private var authenticatedProviders: Set<UUID> = []
  @StateObject private var appleTranslator = AppleFeatureTranslator()
  @State private var validationMessage = ""
  let from: Language
  let to: Language
  let apply: (String, String) -> Bool
  init(initial: String, from: Language, to: Language, apply: @escaping (String, String) -> Bool) {
    _source = State(initialValue: initial)
    self.from = from
    self.to = to
    self.apply = apply
  }
  private var comparisonContext: CompareRunContext {
    .init(source: source, fromID: from.id, toID: to.id, slots: slots, providers: store.providers, writable: store.configurationWritable,
      prompt: String(translationPrompt.prefix(2000)), preferences: .init(scene: translationScene, glossary: translationGlossary),
      credentialRevision: store.credentialRevision)
  }
  private var validationIssue: String? {
    guard store.configurationWritable else { return "配置尚未恢复，请先在设置中重新读取配置。" }
    guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "请输入原文。" }
    guard AppleTextRoutePolicy.validComparison(slotCount: slots.count, appleCount: slots.filter(\.useApple).count) else {
      return "请选择2–3个模型，其中最多一个 Apple 离线模型。"
    }
    for slot in slots {
      if slot.useApple {
        if let issue = AppleTextRoutePolicy.issue(text: source, from: from.id, to: to.id) { return issue }
        continue
      }
      guard var p = store.providers.first(where: { $0.id == slot.providerID }) else { return "所选服务商不存在。" }
      if !slot.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        p.model = slot.model.trimmingCharacters(in: .whitespacesAndNewlines)
      }
      guard !p.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "请配置模型 ID。" }
      if let issue = p.textModelIssue { return issue }
      guard authenticatedProviders.contains(p.id) else { return "所选服务商认证不可用，请检查密钥。" }
    }
    return nil
  }
  var valid: Bool { validationIssue == nil }
  var body: some View {
    NavigationStack {
      Form {
        Section("\(from.name) → \(to.name)") {
          TextEditor(text: $source).frame(minHeight: 110).disabled(busy)
        }
        Section("选择 2–3 个模型") {
          ForEach($slots) { $slot in
            VStack(alignment: .leading, spacing: 9) {
              Toggle("Apple 离线翻译", isOn: $slot.useApple)
                .disabled(!slot.useApple && slots.contains(where: { $0.useApple }))
              if slot.useApple {
                Text("使用已安装语言包；不发送原文给第三方 API。") .font(.caption).foregroundStyle(.secondary)
              } else {
              Picker("服务商", selection: $slot.providerID) {
                ForEach(store.providers) { p in Text(p.name).tag(p.id) }
              }.onChange(of: slot.providerID) { _, _ in slot.model = "" }
              TextField("Model ID（留空使用服务商默认）", text: $slot.model)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
              if let p = store.providers.first(where: { $0.id == slot.providerID }) {
                Text("当前：\(slot.model.isEmpty ? p.model : slot.model)").font(.caption)
                  .foregroundColor(.secondary)
              }
              }
            }.padding(.vertical, 3)
          }.onDelete { offsets in
            if slots.count - offsets.count >= 2 { slots.remove(atOffsets: offsets) }
          }
          if slots.count < 3 {
            Button("添加第三个模型") { slots.append(.init(providerID: store.current.id)) }
          }
        }.disabled(busy)
        Section {
          Button {
            start()
          } label: {
            Label("同时翻译", systemImage: "arrow.triangle.branch")
          }.disabled(!valid || busy)
          if busy {
            ProgressView(cancelling ? "正在取消并等待请求退出…" : "正在等待各模型返回…")
            Button("取消请求", role: .destructive) { cancel() }.disabled(cancelling)
          }
          if !busy, let issue = validationIssue { Text(issue).font(.caption).foregroundStyle(.orange) }
          if !validationMessage.isEmpty { Text(validationMessage).font(.caption).foregroundStyle(.orange) }
          Text("仅云端选项会向所选服务商发送原文，各请求独立计费，长文会分段产生多次请求。Apple 选项使用设备语言包。耗时是请求到完整译文的实际时间，不能代表普遍质量。请勿提交敏感文字给不信任的接口。")
            .font(.caption).foregroundColor(.secondary)
        }
        if submittedContext == comparisonContext && !results.isEmpty {
          Section("结果（按返回顺序）") {
            ForEach(results) { r in
              VStack(alignment: .leading, spacing: 8) {
                Text(r.label).font(.subheadline.bold())
                Text(String(format: "%.2f 秒", r.seconds)).font(.caption).foregroundColor(.secondary)
                Text(r.text).textSelection(.enabled).foregroundColor(r.success ? .primary : .red)
                if r.success {
                  HStack {
                    Button("复制") { UIPasteboard.general.string = r.text }.buttonStyle(.borderless)
                    Spacer()
                    Button("采用此译文") {
                      guard scenePhase == .active, submittedContext == comparisonContext else {
                        invalidateResults(); validationMessage = "对比设置已变化，请重新翻译。"; return
                      }
                      if let provider = r.credentialProvider,
                         !KeyStore.matchesFingerprint(r.credentialFingerprint, provider: provider) {
                        invalidateResults(); validationMessage = "密钥已变化，请重新翻译。"; return
                      }
                      guard apply(submitted, r.text) else {
                        validationMessage = "原页面的文字、语言或任务状态已变化，无法采用此译文。可以复制译文，或返回后重新对比。"
                        return
                      }
                      cancel()
                      dismiss()
                    }.buttonStyle(.borderless)
                  }
                }
              }.padding(.vertical, 5)
            }
          }
        }
      }.background { AppleFeatureTranslationHost(translator: appleTranslator) }.navigationTitle("多模型对比").navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("完成") {
              cancel()
              dismiss()
            }
          }
        }
        .onAppear {
          refreshAuthentication()
          if slots.isEmpty {
            let p = store.current
            let second =
              store.providers.first(where: {
                $0.id != p.id && TranslationAPI.canAuthenticate($0, key: KeyStore.availableKey($0))
              }) ?? p
            slots = [.init(providerID: p.id), .init(providerID: second.id)]
          }
        }
        .onDisappear { cancel() }
        .onChange(of: scenePhase) { _, phase in
          if phase != .active { invalidateResults() }
          else { refreshAuthentication() }
        }
        .onChange(of: store.credentialRevision) { _, _ in invalidateResults(); refreshAuthentication() }
        .onChange(of: translationPrompt) { _, _ in invalidateResults() }
        .onChange(of: translationScene) { _, _ in invalidateResults() }
        .onChange(of: translationGlossary) { _, _ in invalidateResults() }
        .onChange(of: store.providers) { _, _ in invalidateResults(); refreshAuthentication() }
        .onChange(of: store.configurationWritable) { _, _ in invalidateResults(); refreshAuthentication() }
        .onChange(of: source) { _, _ in invalidateResults() }
        .onChange(of: slots) { _, _ in invalidateResults() }
    }
  }
  func cancel() {
    runID = UUID()
    if busy { cancelling = true; validationMessage = TranslationRunLease.cancellationNotice }
    task?.cancel()
    appleTranslator.cancel()
    // Keep busy until the task group actually drains; no overlapping paid rerun.
  }
  private func invalidateResults() {
    cancel()
    results = []; submitted = ""; submittedContext = nil
    if !busy { validationMessage = "" }
  }
  private func refreshAuthentication() {
    authenticatedProviders = Set(store.providers.filter { TranslationAPI.canAuthenticate($0, key: KeyStore.availableKey($0)) }.map(\.id))
  }
  func start() {
    refreshAuthentication()
    guard valid, !busy, scenePhase == .active else { return }
    let captured = comparisonContext
    validationMessage = ""
    let appleSlots = slots.filter(\.useApple)
    let jobs = slots.filter { !$0.useApple }.compactMap { slot -> CompareJob? in
      guard var p = store.providers.first(where: { $0.id == slot.providerID }) else { return nil }
      if !slot.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        p.model = slot.model.trimmingCharacters(in: .whitespacesAndNewlines)
      }
      guard let key = KeyStore.availableKey(p), TranslationAPI.canAuthenticate(p, key: key), p.textModelIssue == nil else { return nil }
      return .init(id: slot.id, provider: p, key: key)
    }
    guard jobs.count + appleSlots.count == slots.count else { validationMessage = "模型或认证不可用，请检查设置。"; return }
    let id = UUID()
    guard TranslationRunLease.shared.begin(.comparison, id: id) else {
      validationMessage = "上次对比仍在退出，请稍后重试。"; return
    }
    let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
    submitted = text
    submittedContext = captured
    let src = from.english
    let dst = to.english
    let settings = CloudTextSettings(prompt: captured.prompt, style: "", scene: captured.preferences.scene.rawValue,
      glossary: captured.preferences.glossary, credentialRevision: captured.credentialRevision)
    runID = id
    results = []
    busy = true; cancelling = false
    task = Task {
      defer { TranslationRunLease.shared.finish(.comparison, id: id); busy = false; cancelling = false; task = nil }
      await withTaskGroup(of: CompareResult.self) { group in
        for job in jobs {
          group.addTask { @MainActor in
            await job.run(text: text, from: src, to: dst, settings: settings, isCurrent: {
              runID == id && scenePhase == .active && captured == comparisonContext
            }, currentKey: { KeyStore.availableKey(job.provider) }, fingerprint: KeyStore.fingerprint(job.key))
          }
        }
        if let appleSlot = appleSlots.first {
          let slotID = appleSlot.id
          group.addTask { @MainActor in
            let start = ContinuousClock.now
            do {
              try Task.checkCancellation()
              let value = try await appleTranslator.translate(text, from: captured.fromID, to: captured.toID)
              return CompareResult(id: slotID, label: "Apple 离线翻译", text: value, seconds: CompareJob.elapsed(start), success: true)
            } catch {
              return CompareResult(id: slotID, label: "Apple 离线翻译", text: error.localizedDescription, seconds: CompareJob.elapsed(start), success: false)
            }
          }
        }
        for await result in group {
          guard !Task.isCancelled, runID == id else {
            group.cancelAll()
            break
          }
          guard captured == comparisonContext, scenePhase == .active else {
            group.cancelAll(); invalidateResults(); break
          }
          if let provider = result.credentialProvider,
             !KeyStore.matchesFingerprint(result.credentialFingerprint, provider: provider) {
            group.cancelAll(); invalidateResults(); break
          }
          results.append(result)
        }
      }
    }
  }
}
