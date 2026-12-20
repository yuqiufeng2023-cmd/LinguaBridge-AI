import Foundation
@main struct Build110Stage13BSmoke {
  static func main() {
    typealias H = [(String, Double)]
    let fixtures: [(String,H,Bool?)] = [
      ("嗯。",[("zh-Hans",0.91),("ja",0.04)],false),
      ("對！",[("zh-Hant",0.89),("it",0.05)],false),
      ("好",[("zh",0.85)],false), ("不",[],nil),
      ("是",[("zh",0.84)],nil), ("行",[("zh",0.90),("ja",0.65)],nil),
      ("嗯",[("ja",0.95),("zh",0.04)],nil), ("王",[("zh",0.99)],nil),
      ("Va bene!",[("it",0.69),("es",0.25)],true),
      ("D’ACCORDO.",[("it",0.70),("fr",0.25)],true),
      ("non  lo\tso",[("it",0.68),("es",0.26)],true),
      ("Mi scusi",[("it",0.67),("en",0.15)],true),
      ("non ancora",[("it",0.68),("es",0.20)],true),
      ("un attimo",[("it",0.64),("en",0.1)],nil),
      ("ho capito",[("it",0.69),("es",0.55)],nil),
      ("per favore",[("pt",0.81),("it",0.12)],nil),
      ("ci vediamo",[],nil), ("No!",[("it",0.99)],true), ("No!",[("it",0.65),("en",0.25)],nil),
      ("OK",[("it",0.98)],nil), ("okay",[("it",0.99)],nil),
      ("2026",[("it",0.99)],nil), ("Mario",[("it",0.60)],nil),
      ("今天去 Prato 办手续",[("zh",0.95),("it",0.01)],false),
      ("Va bene 你好",[("it",0.95),("zh",0.02)],nil),
      ("你好 안녕",[("zh",0.99)],nil), ("你好 Mario Rossi",[("it",0.98)],nil),
      ("嗯",[("zh",.nan)],nil), ("va bene",[("it",1.01)],nil),
      ("SÌ",[("it",0.64),("es",0.20)],true), ("grazie",[("it",0.54)],nil)
    ]
    for (text,h,expected) in fixtures {
      precondition(LockedDirectionPolicy.direction(text,first:"zh-CN",second:"it-IT",hypotheses:h) == expected, text)
      precondition(LockedDirectionPolicy.direction(text,first:"it-IT",second:"zh-TW",hypotheses:h.reversed()) == expected.map{ !$0 }, "reverse: \(text)")
    }
    precondition(LockedDirectionPolicy.direction("嗯",first:"zh",second:"en",hypotheses:[("zh",0.99)]) == nil)
    precondition(LockedDirectionPolicy.direction("va bene",first:"en",second:"it",hypotheses:[("it",0.68)]) == nil)
    precondition(LockedDirectionPolicy.direction("no",first:"it",second:"en",hypotheses:[("it",0.99)]) == false)
    for (a,b) in [("Italian","Simplified Chinese"),("Traditional Chinese","Italian")] {
      let guide=TranslationAPI.spokenPairGuidance(from:a,to:b)
      precondition(guide.contains("brief replies") && guide.contains("both languages"))
    }
    precondition(TranslationAPI.spokenPairGuidance(from:"English",to:"Italian").isEmpty)
    print("PASS 13B: \(fixtures.count*2) bidirectional routing checks, 3 other-pair checks, 3 guidance checks")
  }
}
