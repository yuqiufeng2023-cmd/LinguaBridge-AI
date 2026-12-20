import Foundation

@main struct Build110Stage10JSmoke {
  static func main() {
    let yes: [(String,String,String,String)] = [
      ("Costa 35,80 euro.","价格是……","it-IT","zh-CN"),
      ("三十五欧元","Il prezzo è…","zh-CN","it-IT"),
      ("12欧元和30欧元","EUR","zh-TW","it-IT"),
      ("telefono: +39 3331234567","電話號碼：","it-IT","zh-TW"),
      ("电话号码：0574123456","Il numero di telefono è:","zh-CN","it-IT"),
      ("17/12/2026","日期是","it-IT","zh-CN"),
      ("2026年12月17日","La data è","zh-CN","it-IT"),
      ("Via Roma 23","門牌號","it-IT","zh-TW"),
      ("门牌号：23","numero civico","zh-CN","it-IT"),
      ("codice fiscale: RSSMRA85T10A562S","税号","it-IT","zh-CN"),
      ("护照号码：AB0012345","numero di passaporto","zh-CN","it-IT"),
      ("carta d'identità: AB0012345","身份證號碼","it-IT","zh-TW"),
      ("15:30","時間是","it-IT","zh-TW"),
      ("下午3点30分","alle…","zh-CN","it-IT"),
      ("35 euro","欧元","it-IT","zh-CN"),
      ("35欧元","€","zh-CN","it-IT")]
    for (a,b,f,t) in yes {
      let x = LockedFactReview.findings(source:a,target:b,from:f,to:t)
      precondition(x == [.missingValue], "\(a) / \(b): \(x)")
      precondition(!LockedFactReview.findings(source:b,target:a,from:t,to:f).contains(.missingValue), "direction \(a)")
      precondition(LockedFactReview.requiresFinalPreview(source:a,from:f,to:t), "preview \(a)")
    }
    let no: [(String,String,String,String)] = [
      ("35 euro?","价格","it-IT","zh-CN"),
      ("35 euro","价格？","it-IT","zh-CN"),
      ("35 euro","三十五块","it-IT","zh-CN"),
      ("35 euro","价格不贵","it-IT","zh-CN"),
      ("35 euro","35美元","it-IT","zh-CN"),
      ("centomila euro","价格","it-IT","zh-CN"),
      ("1/2 euro","价格","it-IT","zh-CN"),
      ("telefono: 123","电话","it-IT","zh-CN"),
      ("29/02/2025","日期","it-IT","zh-CN"),
      ("15:60","时间","it-IT","zh-CN"),
      ("passaporto: AB0012345","身份证号码","it-IT","zh-CN"),
      ("12 euro e 30 euro","12欧元","it-IT","zh-CN"),
      ("35 euro","价格","en-US","zh-CN"),
      (String(repeating:"a",count:8193)+"35 euro","价格","it-IT","zh-CN")]
    for (a,b,f,t) in no {
      precondition(!LockedFactReview.findings(source:a,target:b,from:f,to:t).contains(.missingValue), "unexpected \(a) / \(b)")
    }
    precondition(LockedCaptionMarker.localized("[本段译文可能遗漏明确数值，请核对原文]",locale:"it-IT").contains("omissione"))
    print("PASS 10J: \(yes.count) directional omission pairs, reversed abstention, final-preview guards, \(no.count) abstention cases and localized warning")
  }
}
