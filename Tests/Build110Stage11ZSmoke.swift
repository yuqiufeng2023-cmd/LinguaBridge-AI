import Foundation
@main struct LayoutBoundarySmoke {
 static func main() {
  let layouts = ["L'acqua è pronta", "L'acqua\nè pronta", " L'acqua\r\nè\tpronta ", "L'acqua\u{00a0}è pronta"]
  var producer = RegionFrameStability()
  var consumer = RegionSubtitleGate(strictRevision: true)
  for (i,text) in layouts.enumerated() {
   precondition(RegionFrameStability.normalized(text) == layouts[0])
   precondition(RegionSubtitleGate.normalized(text) == layouts[0])
   precondition(RegionFeedbackLease.key(text) == layouts[0])
   precondition(RegionDynamicAppleText.source(text) == layouts[0])
   let result = producer.observe(text:text,time:Double(i+1),pts:Double(i+1))
   precondition((result != nil) == (i > 0)); consumer.observe(text)
  }
  let request = consumer.nextRequest()!
  precondition(consumer.finish(request,output:"水准备好了"))
  consumer.observe(layouts[1]); precondition(consumer.nextRequest() == nil)
  for (a,b) in [("a b","ab"),("1 234","1234"),("No?","No"),("a-b","ab"),("a\nb","b\na")] {
   precondition(RegionFrameStability.normalized(a) != RegionFrameStability.normalized(b))
   precondition(RegionSubtitleGate.normalized(a) != RegionSubtitleGate.normalized(b))
  }
  let expansion = String(repeating:"\u{1D15E}",count:1024)
  precondition(expansion.utf8.count == 4096 && expansion.precomposedStringWithCanonicalMapping.utf8.count > 4096)
  precondition(RegionFrameStability.normalized(expansion).isEmpty)
  precondition(RegionSubtitleGate.normalized(expansion).isEmpty)
  let small = "a " + String(repeating:"\u{1D15E}",count:100)
  precondition(RegionDynamicAppleText.source(small) == nil)
  let exact = String(repeating:"\u{1D15E}",count:512)
  precondition(RegionFrameStability.normalized(exact).utf8.count == 4096)
  precondition(RegionSubtitleGate.normalized(exact).utf8.count == 4096)
  precondition(producer.observe(text:expansion,time:5,pts:5) == nil && producer.cueID == nil)
  consumer.observe(expansion); precondition(consumer.nextRequest() == nil && consumer.translation.isEmpty)
  for n in 0...2100 {
   let raw = "a " + String(repeating:"\u{1D15E}",count:n)
   let expected = raw.utf8.count <= 4096 && raw.precomposedStringWithCanonicalMapping.utf8.count <= 4096
   let a = RegionFrameStability.normalized(raw), b = RegionSubtitleGate.normalized(raw)
   precondition(a == b && (!a.isEmpty) == expected && a.utf8.count <= 4096)
  }
  print("PASS 11Z: layout equivalence, semantic distinctions, 2101 Unicode expansion cases, exact budget and cue invalidation")
 }
}
