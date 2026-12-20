import Foundation
@main struct Build110Stage10KSmoke {
  static func main() {
    let yes = [
      ("Nome: Mario Rossi", "姓名：Marco Rossi"),
      ("Nome e cognome: Anna D’Angelo", "姓名：Anna D'Angeli"),
      ("Città: Prato", "城市：Pistoia"),
      ("Comune: Firenze", "市鎮：Fiesole"),
      ("Via Roma 23", "地址：Via Milano 23"),
      ("Piazza San Marco 2", "Piazza San Luca 2"),
      ("Viale dei Mille 4/A", "街道：Via dei Mille 4/A"),
      ("Nome: Mario Rossi", "姓名：…"),
      ("Città: Prato", "城市"),
      ("Via Roma 23", "地址："),
    ]
    for (a,b) in yes {
      precondition(LockedFactReview.findings(source:a,target:b,from:"it-IT",to:"zh-CN").contains(.properName), "\(a) / \(b)")
      precondition(LockedFactReview.requiresFinalPreview(source:a,from:"it-IT",to:"zh-CN"))
    }
    for (a,b) in yes.prefix(7) {
      precondition(LockedFactReview.findings(source:b,target:a,from:"zh-TW",to:"it-IT").contains(.properName), "reverse \(a) / \(b)")
    }
    let no = [
      ("Nome: Mario Rossi", "姓名：Rossi MARIO"),
      ("Nome: Anna D’Angelo", "姓名：Anna D'Angelo"),
      ("Città: Roma", "城市：罗马"),
      ("Nome: Mario Rossi", "马里奥·罗西"),
      ("Nome: Mario Rossi", "城市：Milano"),
      ("Via Roma 23", "罗马街23号"),
      ("Via Roma 23", "地址：Via Roma 24"),
      ("Via Roma 23", "地址：via Roma 23"),
      ("Via Roma 23, Prato", "地址：Via Milano 23"),
      ("Nome: Mario Rossi?", "姓名"),
      ("Nome: Mario Rossi", "姓名？"),
      ("Nome: Mario Rossi parla oggi", "姓名"),
      ("Nome: Mario di", "姓名"),
      ("Città: 北京", "城市"),
      ("Vado in Via Roma 23", "地址"),
      ("Nome: Mario Rossi\nCittà: Prato", "姓名"),
      ("Nome: Mario Rossi", "姓名：Mario Rossi。")
    ]
    for (a,b) in no {
      precondition(!LockedFactReview.findings(source:a,target:b,from:"it-IT",to:"zh-CN").contains(.properName), "unexpected \(a) / \(b)")
    }
    precondition(LockedFactReview.findings(source:"姓名：Mario Rossi",target:"Nome:",from:"zh-CN",to:"it-IT").contains(.properName))
    precondition(!LockedFactReview.findings(source:"Nome: Mario Rossi",target:"姓名",from:"en-US",to:"zh-CN").contains(.properName))
    precondition(!LockedFactReview.findings(source:"Nome: "+String(repeating:"A",count:257),target:"姓名",from:"it-IT",to:"zh-CN").contains(.properName))
    precondition(LockedCaptionMarker.localized("[本段人名或地名可能不一致或遗漏，请核对原文]",locale:"it-IT").contains("nome proprio"))
    print("PASS 10K: \(yes.count) positive, 7 reversed, \(no.count) abstention, reverse omission, bounds, locale and preview checks")
  }
}
