import Foundation
@main struct Build110Stage10HSmoke {
  static func main() {
    let cases: [(String,String,Bool)] = [
      ("trentacinque virgola cinque euro", "35.50欧元", false),
      ("trentacinque virgola cinque euro", "35.05欧元", true),
      ("trentacinque virgola zero cinque euro", "三十五点零五欧元", false),
      ("trentacinque virgola zero cinque euro", "三十五點五歐元", true),
      ("centoventi virgola venticinque euro", "120.25欧元", false),
      ("mille duecento virgola due cinque euro", "1200.25欧元", false),
      ("zero virgola zero uno euro", "0.01欧元", false),
      ("35 virgola 05 euro", "35.05欧元", false),
      ("35 virgola 50 euro", "35.05欧元", true),
      ("35 virgola 123 euro", "123欧元", false),
      ("35 virgola cento euro", "100欧元", false),
      ("35 virgola cinque sei sette euro", "35.56欧元", false),
      ("120,25 euro", "一百二十点二五欧元", false),
      ("120,25 euro", "一百二十點五二歐元", true),
      ("120,25 euro", "一百二十点二五六欧元", false),
      ("Costa 35 virgola zero cinque euro.", "价格是35.05欧元。", false),
      ("35 virgola 05 euro", "35欧元", true),
      ("35,05 euro", "三十五点零五欧元", false)
    ]
    for (a,b,wrong) in cases { for zh in ["zh-CN","zh-TW"] {
      let expected: Set<LockedFactReview.Finding> = wrong ? [.amount] : []
      precondition(LockedFactReview.findings(source:a,target:b,from:"it-IT",to:zh) == expected, a + " / " + b)
      precondition(LockedFactReview.findings(source:b,target:a,from:zh,to:"it-IT") == expected, "reverse " + a + " / " + b)
    }}
    precondition(LockedFactReview.requiresFinalPreview(source: "trentacinque virgola zero cinque euro", from:"it-IT",to:"zh-CN"))
    precondition(LockedFactReview.requiresFinalPreview(source: "三十五點零五歐元", from:"zh-TW",to:"it-IT"))
    typealias P = TranslationPreferences
    func prompt(_ text: String, _ scene: P.Scene = .publicServices, _ glossary: String = "", _ from: String = "Italian", _ to: String = "Simplified Chinese") -> String {
      P.prompt(base:"",text:text,scene:scene,glossary:glossary,from:from,to:to)
    }
    precondition(prompt("Devo rinnovare il PERMESSO DI SOGGIORNO").contains("居留许可"))
    precondition(prompt("permesso di soggiorno", .publicServices, "", "Italian", "Traditional Chinese").contains("居留許可"))
    precondition(prompt("我要办理居留許可", .publicServices, "", "Traditional Chinese", "Italian").contains("permesso di soggiorno"))
    precondition(!prompt("permesso di soggiorno", .general).contains("居留许可"))
    precondition(!prompt("xquestura").contains("警察局"))
    precondition(!prompt("questura2").contains("警察局"))
    precondition(!prompt("questurale").contains("警察局"))
    precondition(prompt("alla questura.").contains("警察局"))
    precondition(prompt("carta d’identità").contains("身份证"))
    precondition(prompt("permesso di soggiorno", .publicServices, "居留证 => permesso di soggiorno").contains("居留证"))
    precondition(!prompt("permesso di soggiorno", .publicServices, "居留证 => permesso di soggiorno").contains("居留许可"))
    precondition(!prompt("permesso di soggiorno", .publicServices, "居留证 => permesso di soggiorno\n居留卡 => permesso di soggiorno").contains("Glossary reference"))
    precondition(!prompt("permesso di soggiorno", .publicServices, "permesso di soggiorno => 居留证\npermesso di soggiorno => 居留卡").contains("Glossary reference"))
    precondition(!prompt("questura", .publicServices, "", "Italian", "English").contains("警察局"))
    precondition(prompt("pronto soccorso", .medical).contains("急诊科"))
    precondition(prompt("bonifico bancario", .banking).contains("银行转账"))
    precondition(prompt("non fa niente", .conversation).contains("没关系"))
    precondition(!prompt("non fa niente", .medical).contains("没关系"))
    precondition(prompt("via Roma", .general, "罗马街 => via Roma").contains("罗马街"))
    let defaults = UserDefaults(suiteName: "Stage10H-\(UUID())")!
    defaults.set("publicServices",forKey:P.sceneKey); defaults.set("居留证 => permesso di soggiorno",forKey:P.glossaryKey)
    let old = P.Snapshot(defaults: defaults)
    defaults.set("banking",forKey:P.sceneKey); defaults.removeObject(forKey:P.glossaryKey)
    precondition(old.configured(base:"",text:"permesso di soggiorno",from:"Italian",to:"Simplified Chinese").contains("居留证"))
    precondition(!P.Snapshot(defaults:defaults).configured(base:"",text:"permesso di soggiorno",from:"Italian",to:"Simplified Chinese").contains("居留证"))
    print("PASS 10H: \(cases.count) decimal pairs / \(cases.count * 4) bidirectional checks; scene routing, word boundaries, custom priority, conflicts, snapshot")
  }
}
