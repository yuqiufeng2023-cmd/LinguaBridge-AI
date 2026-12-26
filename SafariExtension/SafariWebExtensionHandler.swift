import Foundation
import SafariServices

// Native side of the Safari web extension. JS never sees the API key:
// content/background send {type:"translate", texts:[...]} here, this
// handler reads the shared provider config + mirrored Keychain credential
// (same store the keyboard extension uses) and calls the provider.
// Settings (source/target language) live in the App Group defaults under
// safari* keys, shared with the main app; popup writes go through here.
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
  private let client = KeyboardTranslationClient()

  func beginRequest(with context: NSExtensionContext) {
    let item = context.inputItems.first as? NSExtensionItem
    let message = item?.userInfo?[SFExtensionMessageKey] as? [String: Any] ?? [:]
    let type = message["type"] as? String ?? ""
    Task {
      let reply: [String: Any]
      switch type {
      case "getConfig": reply = configReply()
      case "setConfig": reply = setConfig(message)
      case "translate": reply = await translate(message)
      default: reply = ["ok": false, "error": "未知请求"]
      }
      let response = NSExtensionItem()
      response.userInfo = [SFExtensionMessageKey: reply]
      context.completeRequest(returningItems: [response], completionHandler: nil)
    }
  }

  private var shared: UserDefaults? {
    UserDefaults(suiteName: KeyboardCore.appGroup)
  }

  private var providerConfig: KeyboardProviderConfig? {
    // Plugin may pick its own engine (safariProviderJSON); empty = follow
    // the main app engine published for the keyboard.
    (shared?.string(forKey: "safariProviderJSON")
      ?? shared?.string(forKey: KeyboardCore.providerJSONKey))
      .flatMap(KeyboardProviderConfig.decode)
  }

  private func configReply() -> [String: Any] {
    let provider = providerConfig
      .flatMap(KeyboardProviderConfig.decode)
    return [
      "ok": true,
      "sourceID": shared?.string(forKey: "safariSourceID") ?? "auto",
      "targetID": shared?.string(forKey: "safariTargetID") ?? "zh-CN",
      "providerName": provider?.name ?? "",
      "providerModel": provider?.model ?? "",
      "providerReady": provider != nil,
    ]
  }

  private func setConfig(_ message: [String: Any]) -> [String: Any] {
    if let source = message["sourceID"] as? String {
      shared?.set(source, forKey: "safariSourceID")
    }
    if let target = message["targetID"] as? String {
      shared?.set(target, forKey: "safariTargetID")
    }
    return configReply()
  }

  private func translate(_ message: [String: Any]) async -> [String: Any] {
    let texts = (message["texts"] as? [String] ?? [])
      .map { String($0.prefix(2000)) }
      .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    guard !texts.isEmpty, texts.count <= 20 else {
      return ["ok": false, "error": "没有可翻译的文字"]
    }
    guard let config = providerConfig
    else {
      return ["ok": false, "error": "未找到引擎配置，请先打开 LinguaBridge 主 App 设置引擎"]
    }
    let sourceID = message["sourceID"] as? String
      ?? shared?.string(forKey: "safariSourceID") ?? "auto"
    let targetID = message["targetID"] as? String
      ?? shared?.string(forKey: "safariTargetID") ?? "zh-CN"
    // "auto": let the model detect; instruction uses English names, so an
    // auto source is passed as the other side of the zh<->it pair only
    // when target is one of them, else English.
    let from = sourceID == "auto"
      ? KeyboardLanguage(id: "auto", name: "自动", english: "the detected source language")
      : KeyboardLanguage.named(sourceID)
    let to = KeyboardLanguage.named(targetID)
    var translations: [String] = []
    do {
      for text in texts {
        translations.append(
          try await client.translate(config: config, text: text, from: from, to: to))
      }
      return ["ok": true, "translations": translations]
    } catch let error as KeyboardClientError {
      return ["ok": false, "error": error.chineseMessage]
    } catch {
      return ["ok": false, "error": "翻译失败，请重试"]
    }
  }
}
