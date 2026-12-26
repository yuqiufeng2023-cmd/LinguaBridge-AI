import Foundation
import SafariServices

// Native side of the Safari web extension. JS never sees the API key:
// content/background send {type:"translate", texts:[...]} here, this
// handler reads the shared provider config + mirrored Keychain credential
// (same store the keyboard extension uses) and calls the provider.
// Settings (source/target language, auto-translate, selected engine)
// live in the App Group defaults under safari* keys, shared with the
// main app; popup/panel writes go through here. The main app publishes
// an engine catalog (configs without key material) so the plugin can
// switch engines in-page; the native client re-verifies the selected
// config against the authorization manifest before every send.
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

  // Engine options published by the main app (id/name/model/ready only).
  private var providerOptions: [[String: Any]] {
    guard let text = shared?.string(forKey: "safariProviderOptionsJSON"),
      let data = text.data(using: .utf8),
      let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
    else { return [] }
    return list
  }

  private func configReply() -> [String: Any] {
    let provider = providerConfig
    // Ready means a config is published AND its mirrored credential is
    // actually readable from this extension (re-signing can strip the
    // shared keychain group, which previously looked like "no engine").
    var ready = false
    var status = shared?.string(forKey: "safariEngineStatus") ?? ""
    if let provider {
      if case .key = KeyboardKeyReader.selection(for: provider) {
        ready = true
        status = "ready"
      } else if status.isEmpty || status == "ready" {
        status = "missingKey"
      }
    } else if status.isEmpty {
      status = "unpublished"
    }
    return [
      "ok": true,
      "sourceID": shared?.string(forKey: "safariSourceID") ?? "auto",
      "targetID": shared?.string(forKey: "safariTargetID") ?? "zh-CN",
      "autoTranslate": shared?.bool(forKey: "safariAutoTranslate") ?? false,
      "providerID": shared?.string(forKey: "safariProviderID") ?? "",
      "providers": providerOptions,
      "providerName": provider?.name
        ?? shared?.string(forKey: "safariEngineName") ?? "",
      "providerModel": provider?.model
        ?? shared?.string(forKey: "safariEngineModel") ?? "",
      "providerReady": ready,
      "providerStatus": status,
    ]
  }

  private func setConfig(_ message: [String: Any]) -> [String: Any] {
    if let source = message["sourceID"] as? String {
      shared?.set(source, forKey: "safariSourceID")
    }
    if let target = message["targetID"] as? String {
      shared?.set(target, forKey: "safariTargetID")
    }
    if let auto = message["autoTranslate"] as? Bool {
      shared?.set(auto, forKey: "safariAutoTranslate")
    }
    if let providerID = message["providerID"] as? String {
      selectProvider(providerID)
    }
    return configReply()
  }

  // Switch the plugin engine from popup/panel. The catalog entry (if the
  // engine has a verified mirror) becomes the published config at once;
  // otherwise the choice is recorded and takes effect after the main app
  // next publishes (it owns mirroring and the manifest).
  private func selectProvider(_ providerID: String) {
    shared?.set(providerID, forKey: "safariProviderID")
    if providerID.isEmpty {
      // Follow main engine: drop the separate config so the published
      // main-engine config applies; main app republishes on next open.
      shared?.removeObject(forKey: "safariProviderJSON")
      return
    }
    guard let text = shared?.string(forKey: "safariProviderCatalogJSON"),
      let data = text.data(using: .utf8),
      let catalog = try? JSONDecoder().decode(
        [KeyboardProviderConfig].self, from: data),
      let entry = catalog.first(where: { $0.providerID == providerID }),
      let entryData = try? JSONEncoder().encode(entry),
      let entryJSON = String(data: entryData, encoding: .utf8)
    else {
      shared?.removeObject(forKey: "safariProviderJSON")
      shared?.set("missingKey", forKey: "safariEngineStatus")
      if let option = providerOptions.first(where: {
        ($0["id"] as? String) == providerID
      }) {
        shared?.set(option["name"] as? String ?? "", forKey: "safariEngineName")
        shared?.set(option["model"] as? String ?? "", forKey: "safariEngineModel")
      }
      return
    }
    shared?.set(entryJSON, forKey: "safariProviderJSON")
    shared?.set("ready", forKey: "safariEngineStatus")
    shared?.set(entry.name, forKey: "safariEngineName")
    shared?.set(entry.model, forKey: "safariEngineModel")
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
      return [
        "ok": false,
        "error": "引擎还没同步到插件：打开 LinguaBridge 主 App 一次（或设置→浏览器插件选引擎）后重试",
      ]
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
          try await client.translate(
            config: config, text: text, from: from, to: to, safari: true))
      }
      return ["ok": true, "translations": translations]
    } catch let error as KeyboardClientError {
      return ["ok": false, "error": error.chineseMessage]
    } catch {
      return ["ok": false, "error": "翻译失败，请重试"]
    }
  }
}
