import Foundation
@main struct Build110Stage13ASmoke {
  static func main() {
    let groups: [[(String,String)]] = [
      [("Devo pagare", "我必须付款"), ("Non sono tenuta a pagare", "我不需要付款"), ("Mi è vietato pagare", "我被禁止付款")],
      [("L’ordine è stato annullato", "订单已经取消了"), ("L'ordine non è stato annullato", "訂單未取消")],
      [("Vorrei anticipare l'appuntamento", "我想把预约时间提前"), ("Vorrei posticipare l’appuntamento", "我想把預約時間推遲")],
      [("Vorrei annullare l’appuntamento", "我想取消预约"), ("Vorrei spostare l'appuntamento", "我想改約")],
      [("Ho già ricevuto il rimborso", "我已經收到退款了"), ("Non ho ancora ricevuto il rimborso", "我还没收到退款")],
      [("È necessario prenotare", "必須預約"), ("Non è necessario prenotare", "无需预约"), ("È vietato prenotare", "禁止預約")]
    ]
    var contrasts = 0, equivalent = 0, abstentions = 0
    for group in groups {
      for (i, a) in group.enumerated() {
        for (j, b) in group.enumerated() {
          for locale in ["zh-CN", "zh-TW"] {
            for (s,t,f,d) in [(a.0,b.1,"it-IT",locale),(b.1,a.0,locale,"it-IT")] {
              let found = LockedFactReview.findings(source:s,target:t,from:f,to:d)
              precondition(found.contains(.semanticContrast) == (i != j), "\(s) / \(t) \(found)")
              precondition(LockedFactReview.requiresFinalPreview(source:s,from:f,to:d))
              if i == j { equivalent += 1 } else { contrasts += 1 }
            }
          }
        }
      }
    }
    let safe = [("È necessario prenotare?","禁止预约"),("È necessario prenotare...","禁止预约"),("È necessario prenotare, ma","禁止预约"),("È necessario prenotare\n","禁止预约"),("Non devo pagare","我被禁止付款"),("Vorrei spostare l'appuntamento","我想把预约时间提前"),("Vorrei anticipare l'appuntamento","我想把预约时间提前"),("Ho già ricevuto il rimborso","我昨天收到退款了"),("L'ordine è stato annullato","我想取消预约")]
    for (a,b) in safe {
      for (s,t,f,d) in [(a,b,"it-IT","zh-CN"),(b,a,"zh-CN","it-IT")] {
        precondition(!LockedFactReview.findings(source:s,target:t,from:f,to:d).contains(.semanticContrast), "false positive \(s) / \(t)")
        abstentions += 1
      }
    }
    precondition(!LockedFactReview.requiresFinalPreview(source:"È necessario prenotare?",from:"it-IT",to:"zh-CN"))
    precondition(!LockedFactReview.findings(source:"È necessario prenotare",target:"禁止预约",from:"en-US",to:"zh-CN").contains(.semanticContrast))
    for zh in ["Chinese","Simplified Chinese","Traditional Chinese"] {
      for (a,b) in [(zh,"Italian"),("Italian",zh)] {
        let guidance = TranslationAPI.spokenPairGuidance(from:a,to:b)
        precondition(guidance.contains("prohibition") && guidance.contains("postponing") && guidance.contains("short acknowledgement"))
      }
    }
    precondition(TranslationAPI.spokenPairGuidance(from:"English",to:"Italian").isEmpty)
    precondition(TranslationAPI.spokenPairGuidance(from:"Chinese",to:"English").isEmpty)
    print("PASS 13A: \(contrasts) contrasts, \(equivalent) equivalent, \(abstentions) abstentions, preview and guidance scope")
  }
}
