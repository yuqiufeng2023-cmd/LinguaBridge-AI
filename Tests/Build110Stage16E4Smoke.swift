import Foundation
@main struct Build110Stage16E4Smoke {
  static func main() throws {
    var count = 0
    func check(_ ok: Bool) { precondition(ok, "assertion \(count + 1)"); count += 1 }
    let openAI = Provider(name: "OpenAI", base: "https://api.openai.com/v1", model: "gpt-4.1-mini", mode: .responses)
    let gemini = Provider(name: "Gemini", base: "https://generativelanguage.googleapis.com/v1beta", model: "gemini-4-hydrogen", mode: .gemini)
    let deepSeek = Provider(name: "DeepSeek", base: "https://api.deepseek.com/v1", model: "deepseek-v4-flash", mode: .chat)
    let local = Provider(name: "local", base: "https://192.168.1.1/v1", model: "local-model", mode: .localChat)
    var nonText = openAI; nonText.id = UUID(); nonText.model = "gpt-realtime-translate"
    var empty = gemini; empty.id = UUID(); empty.model = ""
    let insecure = Provider(name: "insecure", base: "http://example.invalid/v1", model: "text", mode: .chat)
    let all = [openAI, gemini, deepSeek, local, nonText, empty, insecure]
    let eligible = [openAI, gemini, deepSeek]
    let missing = UUID().uuidString
    let ids = [FeatureTranslationEngine.appleID, FeatureTranslationEngine.currentID, missing, "invalid"] + all.map { $0.id.uuidString }
    for first in ids { for second in ids { for follow in [true, false] {
      let id = RegionEngineLink.selection(region: first, independent: second, followsRegion: follow)
      check(id == (follow ? first : second))
      let engine = try? FeatureTranslationEngine.resolve(id, providers: all, current: gemini)
      let expected: FeatureTranslationEngine? = id == FeatureTranslationEngine.appleID ? .apple : id.isEmpty ? .cloud(gemini) : all.first { $0.id.uuidString == id }.map { .cloud($0) }
      check(engine == expected)
      for dynamicFollow in [true, false] {
        let expectedProvider: Provider?
        if dynamicFollow {
          if case .cloud(let p)? = expected, eligible.contains(p) { expectedProvider = p } else { expectedProvider = nil }
        } else { expectedProvider = eligible.first { $0.id.uuidString == second } }
        check(RegionEngineLink.dynamicProvider(followsRegion: dynamicFollow, inherited: engine, independentID: second, providers: all) == expectedProvider)
        check(RegionEngineLink.allowsDynamicApple(followsRegion: dynamicFollow, inherited: engine) == (!dynamicFollow || engine == .apple))
      }
    }}}
    var edited = openAI; edited.model = "new-model"
    check(RegionEngineLink.dynamicProvider(followsRegion: true, inherited: .cloud(openAI), independentID: gemini.id.uuidString, providers: [edited, gemini]) == nil)
    check(RegionEngineLink.dynamicProvider(followsRegion: true, inherited: .cloud(openAI), independentID: gemini.id.uuidString, providers: [gemini]) == nil)
    check(RegionEngineLink.dynamicProvider(followsRegion: true, inherited: .apple, independentID: gemini.id.uuidString, providers: all) == nil)
    check(!RegionEngineLink.allowsDynamicApple(followsRegion: true, inherited: nil))
    let languages = ["auto", "zh-CN", "it-IT", "en-US", "zh-TW", "fr-FR", "de-DE", "es-ES", "pt-PT", "ja-JP", "ko-KR", "ar-SA", "ur-PK", "ru-RU", "", "it"]
    for source in languages { for target in languages {
      let pair = RegionDynamicApplePair.resolve(source: source, target: target)
      let expected = ["it-IT", "en-US", "fr-FR", "de-DE", "es-ES", "pt-PT"].contains(source) && ["zh-CN", "zh-TW"].contains(target)
      check((pair != nil) == expected)
      if let pair {
        check(pair.source.rawValue == source && pair.target.rawValue == target)
        let ticket = RegionDynamicPackTicket(pair: pair)
        check(ticket.permits(current: ticket, selected: pair, foregroundReady: true))
        check(!ticket.permits(current: ticket, selected: nil, foregroundReady: true))
        check(!ticket.permits(current: ticket, selected: pair, foregroundReady: false))
        check(!ticket.permits(current: .init(pair: pair), selected: pair, foregroundReady: true))
        let key = "fixture-not-real-key"
        let consent = try RegionDynamicCloudAuthorization(sessionID: UUID(), sourceID: source, targetID: target, provider: openAI, key: key)
        check(consent.matches(sessionID: consent.sessionID, sourceID: source, targetID: target, provider: openAI, key: key))
        check(!consent.matches(sessionID: consent.sessionID, sourceID: source, targetID: target == "zh-CN" ? "zh-TW" : "zh-CN", provider: openAI, key: key))
        check(!consent.matches(sessionID: consent.sessionID, sourceID: source, targetID: target, provider: edited, key: key))
        check(!consent.matches(sessionID: consent.sessionID, sourceID: source, targetID: target, provider: openAI, key: "other-key"))
      }
    }}
    print("PASS Stage 16E4: \(count) engine selection, dynamic eligibility, language and consent assertions")
  }
}
