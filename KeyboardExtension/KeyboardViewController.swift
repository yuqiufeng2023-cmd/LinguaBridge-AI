import UIKit

// LinguaBridge tool keyboard: translate the text already in the host app's
// input field and optionally replace it in place. This is not a typing
// keyboard; the only network activity is a translation request the user
// explicitly starts with the 翻译 button, sent to the provider the user
// configured in the main app.
@MainActor
final class KeyboardViewController: UIInputViewController {
  private let client = KeyboardTranslationClient()
  private var generation = GenerationGuard()
  private var currentTask: Task<Void, Never>?

  private var config: KeyboardProviderConfig?
  private var source = KeyboardLanguage.named(KeyboardCore.defaultSourceID)
  private var target = KeyboardLanguage.named(KeyboardCore.defaultTargetID)

  private var capture: ContextCapture = .empty
  private var pending: (translation: String, binding: ReplacementBinding, authorizationGeneration: Int?)?
  private var previousFullAccess: Bool?
  private var applyingReplacement = false

  private let fullAccessContainer = UIStackView()
  private let guidanceContainer = UIStackView()
  private let sourceButton = UIButton(type: .system)
  private let targetButton = UIButton(type: .system)
  private let contextLabel = UILabel()
  private let translationLabel = UILabel()
  private let statusLabel = UILabel()
  private let translateButton = UIButton(type: .system)
  private let replaceButton = UIButton(type: .system)
  private let copyButton = UIButton(type: .system)

  override func viewDidLoad() {
    super.viewDidLoad()
    buildFullAccessUI()
    buildGuidanceUI()
    let height = view.heightAnchor.constraint(equalToConstant: 280)
    height.priority = UILayoutPriority(999)
    height.isActive = true
    registerAuthorizationObserver()
  }

  deinit {
    CFNotificationCenterRemoveEveryObserver(
      CFNotificationCenterGetDarwinNotifyCenter(),
      Unmanaged.passUnretained(self).toOpaque())
  }

  // The host posts a Darwin notification after writing the
  // authorization manifest (publish or revoke). On receipt the
  // keyboard re-reads the manifest and drops anything produced under
  // a superseded authorization, without waiting for the next appear.
  private func registerAuthorizationObserver() {
    let center = CFNotificationCenterGetDarwinNotifyCenter()
    CFNotificationCenterAddObserver(
      center, Unmanaged.passUnretained(self).toOpaque(),
      { _, observer, _, _, _ in
        guard let observer else { return }
        let controller = Unmanaged<KeyboardViewController>.fromOpaque(observer)
          .takeUnretainedValue()
        Task { @MainActor in controller.authorizationDidChange() }
      },
      KeyboardCore.authorizationChangedNotification as CFString, nil,
      .deliverImmediately)
  }

  private func authorizationDidChange() {
    guard hasFullAccess else { return }
    loadSharedConfiguration()
    refreshContext()
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    refreshAccessState()
    if hasFullAccess {
      loadSharedConfiguration()
      refreshContext()
    }
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    // Leaving the keyboard cancels any in-flight request and drops the
    // pending translation; nothing may be written back afterwards.
    invalidateTranslation()
  }

  override func textDidChange(_ textInput: UITextInput?) {
    super.textDidChange(textInput)
    if applyingReplacement {
      applyingReplacement = false
      refreshContext()
      return
    }
    refreshContext()
  }

  override func selectionDidChange(_ textInput: UITextInput?) {
    super.selectionDidChange(textInput)
    refreshContext()
  }

  // MARK: - UI construction

  private func buildFullAccessUI() {
    fullAccessContainer.axis = .vertical
    fullAccessContainer.spacing = 8
    fullAccessContainer.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(fullAccessContainer)
    NSLayoutConstraint.activate([
      fullAccessContainer.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
      fullAccessContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
      fullAccessContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
      fullAccessContainer.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -8),
    ])

    let languageRow = UIStackView()
    languageRow.axis = .horizontal
    languageRow.spacing = 8
    languageRow.alignment = .center
    configureMenuButton(sourceButton)
    configureMenuButton(targetButton)
    let swapButton = UIButton(type: .system)
    swapButton.setTitle("⇄", for: .normal)
    swapButton.titleLabel?.font = .systemFont(ofSize: 17)
    swapButton.accessibilityLabel = "交换源语言与目标语言"
    swapButton.addTarget(self, action: #selector(swapLanguages), for: .touchUpInside)
    let nextButton = makeNextKeyboardButton()
    languageRow.addArrangedSubview(sourceButton)
    languageRow.addArrangedSubview(swapButton)
    languageRow.addArrangedSubview(targetButton)
    languageRow.addArrangedSubview(UIView())
    languageRow.addArrangedSubview(nextButton)
    fullAccessContainer.addArrangedSubview(languageRow)

    contextLabel.numberOfLines = 2
    contextLabel.font = .systemFont(ofSize: 14)
    contextLabel.textColor = .secondaryLabel
    contextLabel.text = "原文预览"
    fullAccessContainer.addArrangedSubview(contextLabel)

    translateButton.setTitle("翻译", for: .normal)
    translateButton.titleLabel?.font = .boldSystemFont(ofSize: 16)
    translateButton.addTarget(self, action: #selector(translateTapped), for: .touchUpInside)
    fullAccessContainer.addArrangedSubview(translateButton)

    translationLabel.numberOfLines = 3
    translationLabel.font = .systemFont(ofSize: 15)
    translationLabel.text = "译文将显示在这里"
    fullAccessContainer.addArrangedSubview(translationLabel)

    let actionRow = UIStackView()
    actionRow.axis = .horizontal
    actionRow.spacing = 16
    actionRow.distribution = .fillEqually
    replaceButton.setTitle("替换", for: .normal)
    replaceButton.addTarget(self, action: #selector(replaceTapped), for: .touchUpInside)
    copyButton.setTitle("复制译文", for: .normal)
    copyButton.addTarget(self, action: #selector(copyTapped), for: .touchUpInside)
    actionRow.addArrangedSubview(replaceButton)
    actionRow.addArrangedSubview(copyButton)
    fullAccessContainer.addArrangedSubview(actionRow)

    statusLabel.numberOfLines = 2
    statusLabel.font = .systemFont(ofSize: 13)
    statusLabel.textColor = .secondaryLabel
    fullAccessContainer.addArrangedSubview(statusLabel)

    let engineNote = UILabel()
    engineNote.numberOfLines = 2
    engineNote.font = .systemFont(ofSize: 12)
    engineNote.textColor = .tertiaryLabel
    engineNote.text = "键盘通过您在主 App 设置的云端服务商翻译。Apple 离线翻译在键盘中待真机验证，需要离线翻译时请打开主 App。"
    fullAccessContainer.addArrangedSubview(engineNote)
    updateActionStates()
  }

  private func buildGuidanceUI() {
    guidanceContainer.axis = .vertical
    guidanceContainer.spacing = 10
    guidanceContainer.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(guidanceContainer)
    NSLayoutConstraint.activate([
      guidanceContainer.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
      guidanceContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      guidanceContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
      guidanceContainer.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -8),
    ])
    let title = UILabel()
    title.font = .boldSystemFont(ofSize: 16)
    title.text = "需要开启“完全访问”"
    guidanceContainer.addArrangedSubview(title)
    let body = UILabel()
    body.numberOfLines = 0
    body.font = .systemFont(ofSize: 14)
    body.textColor = .secondaryLabel
    body.text = "LinguaBridge 键盘需要联网把您选中的文字发送到您在主 App 中设置的翻译服务商，并读取共享的服务商配置与密钥。未开启完全访问时，键盘不会联网，也不会读取任何配置。\n\n开启路径：系统“设置”→“通用”→“键盘”→“键盘”→“LinguaBridge 键盘”→ 打开“完全访问”。"
    guidanceContainer.addArrangedSubview(body)
    let openButton = UIButton(type: .system)
    openButton.setTitle("打开主 App", for: .normal)
    openButton.titleLabel?.font = .boldSystemFont(ofSize: 15)
    openButton.addTarget(self, action: #selector(openHostApp), for: .touchUpInside)
    guidanceContainer.addArrangedSubview(openButton)
    let nextRow = UIStackView()
    nextRow.axis = .horizontal
    nextRow.addArrangedSubview(UIView())
    nextRow.addArrangedSubview(makeNextKeyboardButton())
    guidanceContainer.addArrangedSubview(nextRow)
  }

  private func makeNextKeyboardButton() -> UIButton {
    let button = UIButton(type: .system)
    button.setTitle("下一键盘", for: .normal)
    button.titleLabel?.font = .systemFont(ofSize: 14)
    button.addTarget(self, action: #selector(nextKeyboardTapped), for: .touchUpInside)
    return button
  }

  private func configureMenuButton(_ button: UIButton) {
    button.titleLabel?.font = .systemFont(ofSize: 14)
    button.showsMenuAsPrimaryAction = true
  }

  private func refreshLanguageMenus() {
    sourceButton.setTitle("源：\(source.name)", for: .normal)
    targetButton.setTitle("目标：\(target.name)", for: .normal)
    sourceButton.menu = UIMenu(children: KeyboardLanguage.all.map { language in
      UIAction(title: language.name, state: language.id == source.id ? .on : .off) { [weak self] _ in
        Task { @MainActor in self?.selectSource(language) }
      }
    })
    targetButton.menu = UIMenu(children: KeyboardLanguage.all.map { language in
      UIAction(title: language.name, state: language.id == target.id ? .on : .off) { [weak self] _ in
        Task { @MainActor in self?.selectTarget(language) }
      }
    })
  }

  // MARK: - State

  private func refreshAccessState() {
    fullAccessContainer.isHidden = !hasFullAccess
    guidanceContainer.isHidden = hasFullAccess
    if let previousFullAccess, previousFullAccess != hasFullAccess {
      // A Full Access change invalidates everything in flight.
      invalidateTranslation()
    }
    previousFullAccess = hasFullAccess
  }

  // Reads the latest shared authorization. Sends and result use must
  // go through this fresh read, never through the cached `config`
  // alone, so a host-side revocation takes effect immediately even
  // while the keyboard stays on screen.
  private func freshAuthorization() -> KeyboardAuthorizationDecision {
    KeyboardAuthorizationStore.decision(cached: config)
  }

  private func pendingResultIsCurrent() -> Bool {
    guard let pending else { return false }
    return KeyboardAuthorizationStore.resultIsCurrent(
      resultGeneration: pending.authorizationGeneration,
      resultFingerprint: pending.binding.providerFingerprint)
  }

  private func loadSharedConfiguration() {
    let defaults = UserDefaults(suiteName: KeyboardCore.appGroup)
    source = KeyboardLanguage.named(defaults?.string(forKey: KeyboardCore.sourceIDKey) ?? KeyboardCore.defaultSourceID)
    target = KeyboardLanguage.named(defaults?.string(forKey: KeyboardCore.targetIDKey) ?? KeyboardCore.defaultTargetID)
    refreshLanguageMenus()
    let previousFingerprint = KeyboardCore.providerFingerprint(config: config)
    switch freshAuthorization() {
    case .authorized(let decoded):
      config = decoded
      if decoded.appleOffline == true {
        statusLabel.text = "主 App 当前为 Apple 离线翻译。Apple 离线在键盘中待真机验证，键盘不会改用云端发送；请打开主 App 使用离线翻译，或在主 App 中切换为云端服务商。"
      } else {
        statusLabel.text = "服务商：\(decoded.name)"
      }
    case .revoked:
      config = nil
      statusLabel.text = "主 App 配置当前不可用，键盘授权已被撤销。请打开 LinguaBridge 主 App 处理配置问题后重试。"
    case .missing, .mismatch:
      config = nil
      statusLabel.text = "未找到可用的共享配置，请先打开 LinguaBridge 主 App 完成一次设置。"
    }
    if KeyboardCore.providerFingerprint(config: config) != previousFingerprint {
      // A configuration reload invalidates translations made under the
      // previous provider configuration.
      invalidateTranslation()
    }
    updateActionStates()
  }

  private func snapshot() -> ContextSnapshot {
    let proxy = textDocumentProxy
    return ContextSnapshot(
      documentID: proxy.documentIdentifier.uuidString,
      selectedText: proxy.selectedText,
      beforeInput: proxy.documentContextBeforeInput ?? "")
  }

  private func refreshContext() {
    guard hasFullAccess else { return }
    let refreshed = KeyboardCore.captureContext(
      snapshot: snapshot(), sourceID: source.id, targetID: target.id,
      providerFingerprint: KeyboardCore.providerFingerprint(config: config),
      fullAccess: hasFullAccess, generation: generation.current)
    if !sameContext(refreshed, capture) {
      capture = refreshed
      invalidateTranslation()
    }
    switch capture {
    case .ready(let captured):
      contextLabel.text = "原文：\(captured.text)"
    case .tooLongSelection(let count):
      contextLabel.text = "选区共 \(count) 字，超过键盘 \(KeyboardCore.contextLimit) 字上限"
      statusLabel.text = "选区过长，键盘不会翻译或替换。请缩短选区，或打开 LinguaBridge 主 App 处理长文本。"
    case .empty:
      contextLabel.text = "请先在输入框中输入或选中文字"
    }
    updateActionStates()
  }

  // Two captures describe the same context when the text and every
  // bound digest agree; the generation is deliberately excluded because
  // it changes on every invalidation.
  private func sameContext(_ a: ContextCapture, _ b: ContextCapture) -> Bool {
    switch (a, b) {
    case (.empty, .empty):
      return true
    case (.tooLongSelection(let x), .tooLongSelection(let y)):
      return x == y
    case (.ready(let x), .ready(let y)):
      return x.text == y.text
        && x.binding.documentID == y.binding.documentID
        && x.binding.fromSelection == y.binding.fromSelection
        && x.binding.selectionDigest == y.binding.selectionDigest
        && x.binding.beforeDigest == y.binding.beforeDigest
        && x.binding.sourceID == y.binding.sourceID
        && x.binding.targetID == y.binding.targetID
        && x.binding.providerFingerprint == y.binding.providerFingerprint
        && x.binding.fullAccess == y.binding.fullAccess
    default:
      return false
    }
  }

  private func invalidateTranslation() {
    generation.invalidate()
    currentTask?.cancel()
    currentTask = nil
    pending = nil
    translationLabel.text = "译文将显示在这里"
  }

  private func updateActionStates() {
    var ready = false
    if case .ready = capture { ready = true }
    let cloudAvailable = config.map {
      KeyboardCore.engineAvailability(config: $0) == .cloud
    } ?? false
    translateButton.isEnabled = hasFullAccess && config != nil && ready && cloudAvailable
    let resultCurrent = pending != nil && pendingResultIsCurrent()
    replaceButton.isEnabled = resultCurrent
    copyButton.isEnabled = resultCurrent
  }

  private func persistLanguages() {
    let defaults = UserDefaults(suiteName: KeyboardCore.appGroup)
    defaults?.set(source.id, forKey: KeyboardCore.sourceIDKey)
    defaults?.set(target.id, forKey: KeyboardCore.targetIDKey)
  }

  // MARK: - Actions

  @objc private func nextKeyboardTapped() {
    advanceToNextInputMode()
  }

  @objc private func openHostApp() {
    guard let url = URL(string: "linguabridge://") else { return }
    extensionContext?.open(url, completionHandler: nil)
  }

  private func selectSource(_ language: KeyboardLanguage) {
    source = language
    if target.id == source.id {
      target = KeyboardLanguage.named(source.id == KeyboardCore.defaultTargetID ? KeyboardCore.defaultSourceID : KeyboardCore.defaultTargetID)
    }
    persistLanguages()
    refreshLanguageMenus()
    invalidateTranslation()
    updateActionStates()
  }

  private func selectTarget(_ language: KeyboardLanguage) {
    target = language
    if source.id == target.id {
      source = KeyboardLanguage.named(target.id == KeyboardCore.defaultSourceID ? KeyboardCore.defaultTargetID : KeyboardCore.defaultSourceID)
    }
    persistLanguages()
    refreshLanguageMenus()
    invalidateTranslation()
    updateActionStates()
  }

  @objc private func swapLanguages() {
    let previousSource = source
    source = target
    target = previousSource
    persistLanguages()
    refreshLanguageMenus()
    invalidateTranslation()
    updateActionStates()
  }

  @objc private func translateTapped() {
    guard hasFullAccess else { return }
    refreshContext()
    // Send-time fresh read: a revocation or republish that happened
    // while the keyboard was on screen must win over the cached config.
    let decision = KeyboardAuthorizationStore.decision(cached: config)
    let config: KeyboardProviderConfig
    switch decision {
    case .authorized(let fresh):
      config = fresh
      self.config = fresh
    case .revoked:
      self.config = nil
      invalidateTranslation()
      statusLabel.text = "主 App 配置当前不可用，键盘授权已被撤销，已拒绝发送。请打开 LinguaBridge 主 App 处理配置问题后重试。"
      updateActionStates()
      return
    case .missing, .mismatch:
      self.config = nil
      invalidateTranslation()
      statusLabel.text = "未找到可用的共享配置，请先打开 LinguaBridge 主 App 完成一次设置。"
      updateActionStates()
      return
    }
    guard case .ready = capture else {
      if case .tooLongSelection(let count) = capture {
        statusLabel.text = "选区共 \(count) 字，超过键盘 \(KeyboardCore.contextLimit) 字上限。请缩短选区，或打开 LinguaBridge 主 App 处理长文本。"
      } else {
        statusLabel.text = "请先在输入框中输入或选中文字"
      }
      return
    }
    let token = generation.next()
    // Re-capture under the request's generation so the binding carries
    // the exact token that must still be current at replace time.
    let bound = KeyboardCore.captureContext(
      snapshot: snapshot(), sourceID: source.id, targetID: target.id,
      providerFingerprint: KeyboardCore.providerFingerprint(config: config),
      fullAccess: hasFullAccess, generation: token)
    guard case .ready(let captured) = bound else {
      statusLabel.text = "原文已变化，请重新翻译。"
      return
    }
    capture = bound
    let requestGeneration = config.authGeneration
    let from = source
    let to = target
    currentTask?.cancel()
    translateButton.isEnabled = false
    statusLabel.text = "正在翻译…"
    currentTask = Task { [weak self] in
      guard let self else { return }
      do {
        let result = try await client.translate(
          config: config, text: captured.text, from: from, to: to)
        guard generation.accepts(token) else { return }
        // The authorization may have been revoked or republished while
        // the request was in flight; a stale result is dropped, never
        // offered for replacement or copying.
        guard KeyboardAuthorizationStore.resultIsCurrent(
          resultGeneration: requestGeneration,
          resultFingerprint: captured.binding.providerFingerprint)
        else {
          invalidateTranslation()
          statusLabel.text = "主 App 配置已变化，刚才的译文已失效，请重新翻译。"
          updateActionStates()
          return
        }
        pending = (translation: result, binding: captured.binding, authorizationGeneration: requestGeneration)
        translationLabel.text = result
        statusLabel.text = "翻译完成，可点“替换”写回输入框，或“复制译文”。"
      } catch is CancellationError {
        guard generation.accepts(token) else { return }
        statusLabel.text = "翻译已取消。"
      } catch let error as KeyboardClientError {
        guard generation.accepts(token) else { return }
        statusLabel.text = error.chineseMessage
      } catch {
        guard generation.accepts(token) else { return }
        statusLabel.text = "翻译失败，请稍后手动重试。"
      }
      if generation.accepts(token) { updateActionStates() }
    }
  }

  @objc private func replaceTapped() {
    guard let pending else { return }
    // The authorization under which this result was produced must
    // still be the latest shared authorization.
    guard hasFullAccess, pendingResultIsCurrent() else {
      invalidateTranslation()
      statusLabel.text = "主 App 配置已变化，译文已失效，已取消替换，请重新翻译。"
      updateActionStates()
      return
    }
    // Re-validate the full binding against the live input field. Any
    // drift refuses the replacement; there is no suffix fallback.
    guard let plan = KeyboardCore.replacementPlan(
      binding: pending.binding, current: snapshot(), sourceID: source.id,
      targetID: target.id,
      providerFingerprint: KeyboardCore.providerFingerprint(config: config),
      fullAccess: hasFullAccess, generation: generation.current,
      translation: pending.translation)
    else {
      invalidateTranslation()
      statusLabel.text = "原文或上下文已变化，已取消替换，请重新翻译。"
      updateActionStates()
      return
    }
    let proxy = textDocumentProxy
    applyingReplacement = true
    switch plan {
    case .replaceSelection(let translation):
      proxy.deleteBackward()
      proxy.insertText(translation)
    case .deleteBeforeCursor(let count, let translation):
      for _ in 0..<count { proxy.deleteBackward() }
      proxy.insertText(translation)
    }
    statusLabel.text = "已替换为译文。"
    translationLabel.text = pending.translation
    self.pending = nil
    updateActionStates()
  }

  @objc private func copyTapped() {
    guard let pending else { return }
    // Copying is a use of the result: it requires Full Access and an
    // authorization that is still current, exactly like replacement.
    guard hasFullAccess, pendingResultIsCurrent() else {
      invalidateTranslation()
      statusLabel.text = "主 App 配置已变化，译文已失效，已取消复制，请重新翻译。"
      updateActionStates()
      return
    }
    UIPasteboard.general.string = pending.translation
    statusLabel.text = "译文已复制。"
  }
}
