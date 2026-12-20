import Foundation
@main struct Build110Stage13FSmoke {
  static func main() {
    typealias F = LockedFactReview.Finding
    // Original contrastive cases: same source, plausible correct and incorrect translations.
    let cases: [(String,String,String,F)] = [
      ("Costa 35,80 euro.","价格是35.80欧元。","价格是53.80欧元。",.amount),
      ("17/12/2026","2026年12月17日","2026年12月18日",.date),
      ("Via Roma 23","罗马街23号","罗马街32号",.houseNumber),
      ("Nome: Mario Rossi","姓名：Mario Rossi","姓名：Marco Rossi",.properName),
      ("telefono: 0574 123456","电话：0574123456","电话：574123456",.phone),
      ("2 kg","2000克","200克",.measurement),
      ("Non ho capito","我没听懂","我明白了",.polarity),
      ("Non sono tenuto a pagare","我不必付款","我必须付款",.semanticContrast),
      ("Non è necessario prenotare","不必预约","必须预约",.semanticContrast),
      ("Vorrei posticipare l'appuntamento","我想把预约时间延后","我想把预约时间提前",.semanticContrast),
      ("Ho già ricevuto il rimborso","我已经收到退款了","我还没收到退款",.semanticContrast),
      ("Devo pagare","我必须付款","我不必付款",.semanticContrast),
      ("È necessario prenotare","必须预约","不必預約",.semanticContrast),
      ("Vorrei anticipare l'appuntamento","我想把预约时间提前","我想把預約時間延後",.semanticContrast)
    ]
    var checked = 0
    for (a,good,bad,expected) in cases {
      for zh in ["zh-CN","zh-TW"] {
        for (src,dst,from,to) in [(a,good,"it-IT",zh),(good,a,zh,"it-IT")] {
          precondition(LockedFactReview.findings(source:src,target:dst,from:from,to:to).isEmpty,"false positive \(src) / \(dst)")
          precondition(LockedFactReview.requiresFinalPreview(source:src,from:from,to:to)); checked += 1
        }
        for (src,dst,from,to) in [(a,bad,"it-IT",zh),(bad,a,zh,"it-IT")] {
          precondition(LockedFactReview.findings(source:src,target:dst,from:from,to:to).contains(expected),"miss \(src) / \(dst)")
          precondition(LockedFactReview.requiresFinalPreview(source:src,from:from,to:to)); checked += 1
        }
      }
    }
    let ambiguous = [("Non ho capito","我明白了"),("Ho già ricevuto il rimborso","我还没收到退款"),("Posso","我不能"),("È necessario prenotare","禁止预约")]
    var abstentions = 0
    for (a,b) in ambiguous {
      for (src,dst,from,to) in [(a,b,"it-IT","zh-CN"),(b,a,"zh-TW","it-IT")] {
        for suffix in ["...","…","⋯","。。",".。","?","？","\n","\r"] {
          let unfinished = src + suffix
          precondition(LockedFactReview.findings(source:unfinished,target:dst,from:from,to:to).isDisjoint(with:[.polarity,.semanticContrast]))
          precondition(LockedFactReview.findings(source:dst,target:unfinished,from:to,to:from).isDisjoint(with:[.polarity,.semanticContrast]))
          precondition(!LockedFactReview.requiresFinalPreview(source:unfinished,from:from,to:to)); abstentions += 2
        }
        for suffix in [".","。","!","！"] {
          precondition(!LockedFactReview.findings(source:src+suffix,target:dst,from:from,to:to).isDisjoint(with:[.polarity,.semanticContrast]))
          precondition(LockedFactReview.requiresFinalPreview(source:src+suffix,from:from,to:to))
        }
      }
    }
    print("PASS 13F: \(checked) contrastive and equivalent comparisons, \(abstentions) unfinished/question abstentions, 32 complete punctuation checks")
  }
}
