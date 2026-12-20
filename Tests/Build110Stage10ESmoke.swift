import Foundation

@main struct Build110Stage10ESmoke {
  static func main() {
    typealias F = LockedFactReview.Finding
    let cases: [(String, String, Set<F>)] = [
      ("Costa 35,80 euro.", "价格是35.80欧元。", []),
      ("Costa 35,80 euro.", "价格是53.80欧元。", [.amount]),
      ("€ 1.234,50", "1,234.50欧元", []),
      ("-12,5 euro", "－１２．５０欧元", []),
      ("-12,5 euro", "12.50欧元", [.amount]),
      ("0,00 euro", "-0欧元", []),
      ("12 euro e 30 euro", "30欧元和12欧元", []),
      ("12 euro e 12 euro", "12欧元和30欧元", [.amount]),
      ("EUR 12,00", "12欧元", []),
      ("€ 12 euro", "12欧元", []),
      ("-€12,50", "-12.5欧元", []),
      ("-€12,50", "12.5欧元", [.amount]),
      ("1 234 euro", "1234欧元", []), // unsupported spaced grouping: abstain
      ("€ 1 234", "1234欧元", []),
      ("1/2 euro", "0.5欧元", []),
      ("1,234 euro", "1.23欧元", []), // unsupported three decimal places
      ("12.34 euro", "12.34欧元", []), // invalid Italian grouping; abstain
      ("35 euro", "三十五欧元", []), // number words not parsed
      ("35 euro", "35美元", []), // currency conversion/omission not checked
      ("12 euro e 30 euro", "12欧元", [.amountCount]), // 10F: complete labelled list
      ("telefono: +39 333 123 4567", "电话：+393331234567", []),
      ("telefono: 0039 333 123 4567", "电话号码是+39 333-123-4567", []),
      ("telefono: +39 333 123 4567", "电话：+39 333 123 4568", [.phone]),
      ("telefono: +39 333 123 4567", "电话：3331234567", []),
      ("telefono: 0574 123456", "电话：574123456", [.phone]),
      ("telefono: 123", "电话：124", []),
      ("tel. 3331234567", "电话：3331234568", [.phone]),
      ("17/12/2026", "2026年12月17日", []),
      ("17/12/2026", "2026年12月18日", [.date]),
      ("29/02/2024", "2024年2月29日", []),
      ("29/02/2025", "2025年3月1日", []), // invalid calendar date
      ("17/12/2026 e 35 euro", "2026年12月18日和36欧元", [.date, .amount]),
      ("Via Roma 23", "罗马街32号", [.houseNumber]), // 10F: simple complete address
      ("Buongiorno", "你好", [])
    ]
    for _ in 0..<100 {
      for (a,b,expected) in cases {
        let actual = LockedFactReview.findings(source:a,target:b,from:"it-IT",to:"zh-CN")
        precondition(actual == expected, "\(a) / \(b): \(actual) != \(expected)")
        let reversed = LockedFactReview.findings(source:b,target:a,from:"zh-TW",to:"it-IT")
        precondition(reversed == expected, "reverse: \(a) / \(b): \(reversed) != \(expected)")
      }
    }
    precondition(LockedFactReview.findings(source:"35 euro",target:"36欧元",from:"en-US",to:"zh-CN").isEmpty)
    precondition(LockedFactReview.findings(source:String(repeating:"a",count:8193)+"35 euro",target:"36欧元",from:"it-IT",to:"zh-CN").isEmpty)
    precondition(LockedFactReview.requiresFinalPreview(source:"35 euro",from:"it-IT",to:"zh-CN"))
    precondition(LockedFactReview.requiresFinalPreview(source:"电话：3331234567",from:"zh-CN",to:"it-IT"))
    precondition(LockedFactReview.requiresFinalPreview(source:"17/12/2026",from:"it-IT",to:"zh-CN"))
    precondition(!LockedFactReview.requiresFinalPreview(source:"Buongiorno",from:"it-IT",to:"zh-CN"))
    print("PASS 10E: \(cases.count * 200) bidirectional fixture comparisons; bounds, preview admission and abstention")
  }
}
