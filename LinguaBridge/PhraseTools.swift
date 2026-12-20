import Foundation

struct SavedPhrase: Codable, Identifiable, Equatable, Sendable {
  var id = UUID()
  var title: String
  var original: String
  var translated: String
  var from: String
  var to: String
  static let starter: [SavedPhrase] = [
    .init(
      title: "日常问候", original: "你好，谢谢！", translated: "Buongiorno, grazie!", from: "zh-CN",
      to: "it-IT"),
    .init(
      title: "询问价格", original: "请问这个多少钱？", translated: "Quanto costa questo, per favore?",
      from: "zh-CN", to: "it-IT"),
    .init(
      title: "请说慢一点", original: "您可以说慢一点吗？", translated: "Può parlare più lentamente, per favore?",
      from: "zh-CN", to: "it-IT"),
    .init(
      title: "请再说一遍", original: "您可以再说一遍吗？", translated: "Può ripetere, per favore?", from: "zh-CN",
      to: "it-IT"),
    .init(
      title: "预约时间", original: "可以约在十一点以后吗？",
      translated: "Possiamo fissare un appuntamento dopo le undici?", from: "zh-CN", to: "it-IT"),
  ]
  var valid: Bool {
    [title, original, translated, from, to].allSatisfy {
      !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    } && from != to && title.count <= 100 && original.count <= 2000 && translated.count <= 2000
      && from.utf8.count <= 20 && to.utf8.count <= 20
  }
  static func filtered(_ entries: [SavedPhrase], query: String) -> [SavedPhrase] {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return entries.filter {
      q.isEmpty
        || [$0.title, $0.original, $0.translated].contains {
          $0.localizedCaseInsensitiveContains(q)
        }
    }
  }
}

// Build a candidate without mutating the committed list. The editor must
// receive the real persistence result before dismissing its draft.
enum PhraseBookMutation {
  enum Failure: Error, Equatable {
    case invalid, full, conflict, persistence
    var message: String {
      switch self {
      case .invalid: return "短语内容无效，请检查原文、译文及语言。"
      case .full: return "短语已达 300 条上限，请先清理后重试。"
      case .conflict: return "该短语已被其他操作修改或删除，请保留草稿并核对列表。"
      case .persistence: return "短语未保存，草稿已保留；请检查配置、解锁设备或储存空间后重试。"
      }
    }
  }
  static func save(_ draft: SavedPhrase, expected: SavedPhrase?, current: [SavedPhrase],
                   persist: ([SavedPhrase]) -> Bool) -> Result<Void, Failure> {
    guard draft.valid else { return .failure(.invalid) }
    var next = current
    if let index = current.firstIndex(where: { $0.id == draft.id }) {
      guard expected == current[index] else { return .failure(.conflict) }
      next[index] = draft
    } else {
      guard expected == nil else { return .failure(.conflict) }
      guard current.count < 300 else { return .failure(.full) }
      next.insert(draft, at: 0)
    }
    return persist(next) ? .success(()) : .failure(.persistence)
  }
  static func delete(_ expected: SavedPhrase, current: [SavedPhrase],
                     persist: ([SavedPhrase]) -> Bool) -> Result<Void, Failure> {
    guard let index = current.firstIndex(where: { $0.id == expected.id }),
          current[index] == expected else { return .failure(.conflict) }
    var next = current
    next.remove(at: index)
    return persist(next) ? .success(()) : .failure(.persistence)
  }
}
