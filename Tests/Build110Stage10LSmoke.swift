import Foundation
@main struct Build110Stage10LSmoke {
  static func main() {
    let contrasts = [("Ho già pagato.","我还没付钱"),("Non ho ancora pagato","我已經付款了"),("È già arrivata","還沒到"),("Non è ancora arrivato","已经到了"),("L’ho ricevuto ieri","我明天會收到"),("La riceverò domani","我昨天收到了"),("Ho firmato ieri","我明天会签字"),("Firmerò domani","我昨天簽字了"),("È obbligatorio","這不是強制性的"),("Non è obbligatorio","这是强制性的"),("Devo pagare","我不需要付款"),("Non sono tenuta a pagare","我必須付款"),("È confermata","還沒有確認"),("Non è ancora confermato","已经确认了"),("Sono sicura che arriverà","我不确定会不会到"),("Non sono sicuro che arriverà","我確定會到"),("Se posso, vengo","我一定会来"),("Verrò sicuramente","如果我能來，我就來"),("Non è impossibile","不可能"),("È impossibile","不是不可能")]
    for (a,b) in contrasts {
      for (src,dst,from,to) in [(a,b,"it-IT","zh-CN"),(b,a,"zh-TW","it-IT")] {
        precondition(LockedFactReview.findings(source:src,target:dst,from:from,to:to).contains(.semanticContrast), "miss \(src) / \(dst)")
        precondition(LockedFactReview.requiresFinalPreview(source:src,from:from,to:to))
      }
    }
    let safe = [("Ho già pagato","我已經付款了"),("Non ho ancora pagato","我还没付钱"),("È già arrivata","已经到了"),("L'ho ricevuto ieri","我昨天收到了"),("Firmerò domani","我明天會簽字"),("Non è obbligatorio","这不是强制性的"),("Non sono tenuto a pagare","我无需付款"),("Non è ancora confermata","还没有确认"),("Sono sicuro che arriverà","我确定会到"),("Se posso, vengo","如果我能来，我就来"),("Non è impossibile","不是不可能"),("Non è impossibile","有可能"),("Ho già pagato?","我还没付钱"),("Ho già pagato","我还没付钱？"),("Ho già pagato…","我还没付钱"),("Ho già pagato...","我还没付钱"),("Ho già pagato\n","我还没付钱"),("Ho già pagato, ma","我还没付钱"),("Non ho ancora pagato","已经到了"),("Non devo pagare","我必须付款"),("Non ho visto nessuno","我没看见任何人"),("Ho già pagato","我昨天付了钱")]
    for (a,b) in safe {
      precondition(!LockedFactReview.findings(source:a,target:b,from:"it-IT",to:"zh-CN").contains(.semanticContrast), "false positive \(a) / \(b)")
      precondition(!LockedFactReview.findings(source:b,target:a,from:"zh-CN",to:"it-IT").contains(.semanticContrast))
    }
    precondition(!LockedFactReview.findings(source:"Ho già pagato",target:"我还没付钱",from:"en-US",to:"zh-CN").contains(.semanticContrast))
    precondition(!LockedFactReview.requiresFinalPreview(source:"Ho già pagato...",from:"it-IT",to:"zh-CN"))
    precondition(LockedCaptionMarker.localized("[本段时态、条件或肯否含义可能不一致，请核对原文]",locale:"it-IT").contains("condizionale"))
    print("PASS 10L: \(contrasts.count * 2) bidirectional contrast checks, \(safe.count * 2) equivalence/abstention checks, preview, scope and localization")
  }
}
