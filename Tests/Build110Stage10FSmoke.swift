import Foundation

@main struct Build110Stage10FSmoke {
  static func main() {
    typealias F = LockedFactReview.Finding
    let cases: [(String, String, Set<F>)] = [
      ("Costa trentacinque euro.", "价格是35欧元。", []),
      ("Costa trentacinque euro.", "价格是53欧元。", [.amount]),
      ("ventuno euro", "二十一欧元", []),
      ("ventotto euro", "二十九欧元", [.amount]),
      ("ventitré euro", "二十三歐元", []),
      ("un euro", "一欧元", []),
      ("due euro", "兩歐元", []),
      ("zero euro", "〇欧元", []),
      ("novantanove euro", "九十九欧元", []),
      ("dieci euro", "一十欧元", []),
      ("cento venti euro", "20欧元", []),
      ("trenta e cinque euro", "35欧元", []),
      ("trentacinque euro e venti centesimi", "35.20欧元", []),
      ("venti euro e 30 euro", "20欧元", [.amountCount]),
      ("12 euro e trenta euro", "12欧元和三十欧元", []),
      ("12 euro e trenta euro", "12欧元和三十一欧元", [.amount]),
      ("12 euro", "12欧元以及30欧元", [.amountCount]),
      ("12 e 30 euro", "12欧元和30欧元", []),
      ("12 euro e cento euro", "12欧元", [.amountCount]),
      ("12 euro", "12欧元和一百欧元", [.amountCount]),
      ("12 euro", "价格待定", []),
      ("Costa 12 euro, forse 20 euro", "12欧元", []),
      ("12 euro e 12 euro", "12欧元", [.amountCount]),
      ("12 euro e 30 euro", "30欧元和12欧元", []),
      ("Via Roma 23", "罗马街23号", []),
      ("Via Roma 23", "罗马街32号", [.houseNumber]),
      ("Viale Montegrappa 12/A", "Montegrappa大道12/A号", []),
      ("civico 12/A", "门牌号12/B", [.houseNumber]),
      ("civico 12/A", "門牌號12A", []),
      ("numero civico: 23", "门牌号：３２", [.houseNumber]),
      ("civico 12", "房间13号", []),
      ("Via Roma 12-14", "罗马街13号", []),
      ("Via 4 Novembre 23", "11月4日街32号", []),
      ("Via Roma 23, Prato", "罗马街32号，普拉托", []),
      ("Via Roma 23", "米兰街23号", []), // cannot verify street names
      ("passaporto: AB0012345", "护照号码：ab0012345", []),
      ("passaporto: AB0012345", "护照号：AB012345", [.identifier]),
      ("numero di passaporto: AB0012345", "護照號碼：AB0012346", [.identifier]),
      ("carta d'identità: CA12345AB", "身份证号码：CA12345AC", [.identifier]),
      ("codice fiscale: RSSMRA80A01H501U", "税号：RSSMRA80A01H502U", [.identifier]),
      ("codice fiscale: 01234567890", "税号：01234567891", []),
      ("passaporto: AB0012345", "身份证号码：AB0012346", []),
      ("passaporto: AB 0012345", "护照号码：AB0012346", []),
      ("passaporto: AB0012345", "护照号码：无", []),
      ("Mi chiamo Mario Rossi", "我叫马里奥·罗西", []),
      ("tel. 0574123456", "电话：574123456", [.phone]),
      ("17/12/2026", "2026年12月18日", [.date])
    ]
    for (a,b,expected) in cases {
      for zh in ["zh-CN", "zh-TW"] {
        let actual = LockedFactReview.findings(source:a,target:b,from:"it-IT",to:zh)
        precondition(actual == expected, "\(a) / \(b): \(actual) != \(expected)")
        let reversed = LockedFactReview.findings(source:b,target:a,from:zh,to:"it-IT")
        precondition(reversed == expected, "reverse: \(a) / \(b): \(reversed) != \(expected)")
      }
    }
    for (text,locale,to) in [("trentacinque euro","it-IT","zh-CN"),("三十五欧元","zh-CN","it-IT"),("Via Roma 23","it-IT","zh-CN"),("门牌号12","zh-CN","it-IT"),("passaporto: AB0012345","it-IT","zh-CN")] {
      precondition(LockedFactReview.requiresFinalPreview(source:text,from:locale,to:to), text)
    }
    precondition(!LockedFactReview.requiresFinalPreview(source:"cento venti euro",from:"it-IT",to:"zh-CN"))
    precondition(!LockedFactReview.requiresFinalPreview(source:"Via Roma 23",from:"it-IT",to:"en-US"))
    precondition(LockedFactReview.findings(source:String(repeating:"a",count:8193)+"23 euro",target:"32欧元",from:"it-IT",to:"zh-CN").isEmpty)
    print("PASS 10F: \(cases.count) fixture pairs / \(cases.count * 4) bidirectional simplified/traditional checks; preview, bounds and abstention")
  }
}
