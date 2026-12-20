import Foundation

@main struct Build110Stage10GSmoke {
  static func main() {
    typealias F = LockedFactReview.Finding
    let cases: [(String,String,Set<F>)] = [
      ("cento euro","一百欧元",[]),
      ("centoventi euro","一百二十欧元",[]),
      ("centoventi euro","一百二十一欧元",[.amount]),
      ("centottanta euro","一百八十欧元",[]),
      ("centotto euro","108欧元",[]),
      ("duecentotrentatré euro","两百三十三欧元",[]),
      ("mille euro","一千欧元",[]),
      ("mille duecento euro","1200欧元",[]),
      ("millecento euro","一千一百欧元",[]),
      ("duemilacinque euro","两千零五欧元",[]),
      ("diecimila euro","一萬歐元",[]),
      ("ventiduemila euro","二万二千欧元",[]),
      ("novantanovemilanovecentonovantanove euro","九万九千九百九十九欧元",[]),
      ("centomila euro","10000欧元",[]),
      ("cento venti euro","20欧元",[]),
      ("centoventi euro","一百二欧元",[]),
      ("centodue euro","一百零二欧元",[]),
      ("centodue euro","一百零三欧元",[.amount]),
      ("milledieci euro","一千零一十欧元",[]),
      ("milledieci euro","一千一欧元",[]),
      ("35 euro e 20 centesimi","35.20欧元",[]),
      ("35 euro e 20 centesimi","35.02欧元",[.amount]),
      ("trentacinque euro e venti centesimi","三十五欧元二十欧分",[]),
      ("trentacinque euro e un centesimo","35.01欧元",[]),
      ("120 euro e cinque centesimi","一百二十欧元五欧分",[]),
      ("35 euro e cento centesimi","35欧元",[]),
      ("35 euro e mezzo centesimo","35.50欧元",[]),
      ("35,20 euro","35欧元和20欧分",[]),
      ("1,5 kg","1500克",[]),
      ("1,5 kg","150克",[.measurement]),
      ("2 chilometri","2000米",[]),
      ("2 chilometri","200米",[.measurement]),
      ("12 cm","120毫米",[]),
      ("2 litri","2000毫升",[]),
      ("2 ore","120分鐘",[]),
      ("2 ore","20分钟",[.measurement]),
      ("30 secondi","0.5分钟",[]),
      ("2 kg","2公里",[]),
      ("circa 2 kg","1公斤",[]),
      ("2-3 kg","2公斤",[]),
      ("99999999 km","99999999公里",[]),
      ("alle 15:30","下午3点30分",[]),
      ("alle 15:30","下午3点35分",[.clock]),
      ("15:30","上午3点30分",[.clock]),
      ("15:30","3点30分",[]),
      ("03:30","下午3点30分",[]),
      ("15:60","下午3点30分",[]),
      ("18:30","18點30分",[]),
      ("non posso","我可以",[.polarity]),
      ("posso","我不能",[.polarity]),
      ("non ho capito","我沒聽懂",[]),
      ("non ho capito","我明白了",[.polarity]),
      ("è vietato","允許",[.polarity]),
      ("sono d’accordo","我不同意",[.polarity]),
      ("non è possibile","我不同意",[]),
      ("posso?","我不能",[]),
      ("non posso non andare","我可以",[]),
      ("no","是",[])
    ]
    for (a,b,expected) in cases {
      for zh in ["zh-CN","zh-TW"] {
        let x = LockedFactReview.findings(source:a,target:b,from:"it-IT",to:zh)
        precondition(x == expected, "\(a) / \(b): \(x) != \(expected)")
        let y = LockedFactReview.findings(source:b,target:a,from:zh,to:"it-IT")
        precondition(y == expected, "reverse \(a) / \(b): \(y) != \(expected)")
      }
    }
    for (s,locale,to) in [("mille euro","it-IT","zh-CN"),("两千欧元","zh-CN","it-IT"),("2 kg","it-IT","zh-CN"),("下午3点30分","zh-TW","it-IT"),("non posso","it-IT","zh-CN")] {
      precondition(LockedFactReview.requiresFinalPreview(source:s,from:locale,to:to),s)
    }
    precondition(!LockedFactReview.requiresFinalPreview(source:"non posso?",from:"it-IT",to:"zh-CN"))
    precondition(!LockedFactReview.requiresFinalPreview(source:"2 kg",from:"it-IT",to:"en-US"))
    print("PASS 10G: \(cases.count) fixture pairs / \(cases.count * 4) bidirectional checks; preview and abstention")
  }
}
