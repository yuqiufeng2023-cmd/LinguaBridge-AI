import Foundation

@main struct BackupSmoke {
  static func main() throws {
    let p = Provider(
      name: "OpenAI", base: "https://api.openai.com/v1", model: "test", mode: .responses)
    let prefs = BackupPreferences(
      theme: "经典蓝", fontSize: 23, speechRate: 0.5, speechPitch: 1, autoTextDirection: true,
      flipRemote: true)
    let b = ConfigurationBackup(
      providers: [p], favorites: [p.id.uuidString: ["test"]], phrases: SavedPhrase.starter,
      preferences: prefs)
    let data = try b.encoded()
    let decoded = try ConfigurationBackup.decode(data)
    precondition(decoded.providers == [p] && decoded.preferences == prefs)
    precondition(!String(decoding: data, as: UTF8.self).contains("API Key"))
    var modern = b
    modern.preferences.appearance = "system"
    modern.preferences.textSource = "auto"
    modern.preferences.textTarget = "it-IT"
    modern.preferences.textStyle = "formal"
    let modernRoundTrip = try ConfigurationBackup.decode(modern.encoded())
    precondition(modernRoundTrip.preferences == modern.preferences)
    modern.preferences.appearance = "invalid"
    precondition((try? modern.encoded()) == nil)
    var legacy = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    legacy["preferences"] = ["theme": "经典蓝"]
    let recovered = try ConfigurationBackup.decode(JSONSerialization.data(withJSONObject: legacy))
    precondition(recovered.preferences == prefs)
    legacy["preferences"] = ["fontSize": 100]
    precondition(
      (try? ConfigurationBackup.decode(JSONSerialization.data(withJSONObject: legacy))) == nil)
    print("PASS: missing preference defaults and invalid preference rejection")
    let (new, stars) = try b.mergedProviders(existing: [], existingFavorites: [:])
    precondition(new.count == 1 && new[0].id != p.id && stars[new[0].id.uuidString] == ["test"])
    let (same, mergedStars) = try b.mergedProviders(
      existing: [p], existingFavorites: [p.id.uuidString: ["old"]])
    precondition(same == [p] && mergedStars[p.id.uuidString] == ["old", "test"])
    var collision = p
    collision.base = "https://example.com/v1"
    let (two, _) = try b.mergedProviders(existing: [collision], existingFavorites: [:])
    precondition(two.count == 2 && two[0] == collision && two[1].id != collision.id)
    var invalid = b
    invalid.providers[0].base = "http://example.com"
    precondition((try? invalid.encoded()) == nil)
    invalid = b
    invalid.providers.append(p)
    precondition((try? invalid.encoded()) == nil)
    invalid = b
    invalid.preferences.fontSize = 100
    precondition((try? invalid.encoded()) == nil)
    invalid = b
    invalid.version = 2
    precondition((try? invalid.encoded()) == nil)
    invalid = b
    invalid.favorites[UUID().uuidString] = ["test"]
    precondition((try? invalid.encoded()) == nil)
    precondition(b.mergedPhrases(existing: SavedPhrase.starter) == SavedPhrase.starter)
    precondition((try? ConfigurationBackup.decode(Data(repeating: 0, count: 2_000_001))) == nil)
    func delay(
      _ enabled: Bool = true, _ ready: Bool = true, _ finishing: Bool = false, _ attempts: Int = 0,
      _ remaining: Double = 100, _ error: Error = URLError(.networkConnectionLost)
    ) -> Double? {
      LiveRetryPolicy.delay(
        enabled: enabled, ready: ready, finishing: finishing, attempts: attempts,
        remaining: remaining, error: error)
    }
    precondition(delay() == 2 && delay(true, true, false, 1) == 4)
    precondition(
      delay(false) == nil && delay(true, false) == nil && delay(true, true, true) == nil
        && delay(true, true, false, 2) == nil)
    precondition(
      delay(true, true, false, 0, 10) == nil
        && delay(true, true, false, 0, 100, URLError(.serverCertificateUntrusted)) == nil)
    precondition(
      LiveRetryPolicy.delay(
        enabled: true, ready: false, finishing: false, attempts: 1, remaining: 100,
        error: URLError(.timedOut), reconnecting: true) == 4)
    precondition(
      LiveRetryPolicy.delay(
        enabled: true, ready: false, finishing: false, attempts: 2, remaining: 100,
        error: URLError(.timedOut), reconnecting: true) == nil)
    precondition(
      LiveRetryPolicy.delay(
        enabled: true, ready: false, finishing: false, attempts: 1, remaining: 100,
        error: URLError(.serverCertificateUntrusted), reconnecting: true) == nil)
    let retired = Provider(
      name: "DeepSeek", base: "https://api.deepseek.com/v1", model: "deepseek-v4-flash", mode: .chat
    )
    let oldBackup = ConfigurationBackup(
      providers: [retired],
      favorites: [
        retired.id.uuidString: ["deepseek-reasoner", "deepseek-v4-flash", "deepseek-v4-pro"]
      ], phrases: [], preferences: prefs)
    let (migrated, migratedStars) = try oldBackup.mergedProviders(
      existing: [], existingFavorites: [:])
    precondition(
      migrated[0].model == "deepseek-flash"
        && migratedStars[migrated[0].id.uuidString] == ["deepseek-flash", "deepseek-v4-pro"])
    let (existing, merged) = try oldBackup.mergedProviders(
      existing: [retired.migratingRetiredModel()],
      existingFavorites: [retired.id.uuidString: ["deepseek-chat"]])
    precondition(
      existing.count == 1 && merged[retired.id.uuidString] == ["deepseek-flash", "deepseek-v4-pro"])
    // History payload: round-trip with starred flags and cues; old backups
    // without the field decode with history == nil.
    let historyEntry = BackupHistoryEntry(
      id: UUID(), date: Date(timeIntervalSinceReferenceDate: 12345), original: "Ciao",
      translated: "你好", from: "意大利语", to: "中文", model: "实时视频声音翻译",
      starred: true, kind: "video",
      cues: [BackupHistoryCue(startMS: 0, endMS: 1500, original: "Ciao", translated: "你好")])
    var withHistory = b
    withHistory.history = [historyEntry]
    let historyRoundTrip = try ConfigurationBackup.decode(withHistory.encoded())
    precondition(historyRoundTrip.history == [historyEntry])
    precondition(decoded.history == nil)
    var legacyNoHistory = try JSONSerialization.jsonObject(with: withHistory.encoded()) as! [String: Any]
    legacyNoHistory.removeValue(forKey: "history")
    let legacyDecoded = try ConfigurationBackup.decode(
      JSONSerialization.data(withJSONObject: legacyNoHistory))
    precondition(legacyDecoded.history == nil && legacyDecoded.providers == [p])
    // A secret inside history text or cues rejects export and import.
    var secretHistory = withHistory
    secretHistory.history = [
      BackupHistoryEntry(
        id: UUID(), date: Date(), original: "key sk-1234567890abcdefghij", translated: "x",
        from: "it", to: "zh", model: "m", starred: nil, kind: "text", cues: nil)
    ]
    precondition((try? secretHistory.encoded()) == nil)
    var secretCue = withHistory
    secretCue.history?[0].cues = [
      BackupHistoryCue(startMS: 0, endMS: 10, original: "sk-1234567890abcdefghij", translated: "x")
    ]
    precondition((try? secretCue.encoded()) == nil)
    // Invalid history (duplicate ids, bad cue timeline) is rejected.
    var dupHistory = withHistory
    dupHistory.history = [historyEntry, historyEntry]
    precondition((try? dupHistory.encoded()) == nil)
    var badCueHistory = withHistory
    badCueHistory.history?[0].cues = [
      BackupHistoryCue(startMS: 100, endMS: 100, original: "x", translated: "y")
    ]
    precondition((try? badCueHistory.encoded()) == nil)
    print("PASS: history backup round-trip, legacy absence, secret scan and validation")
    print("PASS: 2 DeepSeek backup migration checks.")
    print("Backup round-trip, merge, validation and retry policy: passed (18 assertion groups)")
  }
}
