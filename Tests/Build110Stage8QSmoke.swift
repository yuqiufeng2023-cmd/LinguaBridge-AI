import Foundation
@main struct Stage8QSmoke {
  static func main() throws {
    var anchor = LiveVideoResumeContext<String>()
    let a = MediaSubtitleCue(startMS: 1000, endMS: 3000, original:"ciao", translated:"你好")
    let b = MediaSubtitleCue(startMS: 3500, endMS: 5000, original:"grazie", translated:"谢谢")
    let c = MediaSubtitleCue(startMS: 6000, endMS: 7000, original:"bene", translated:"好")
    anchor.remember(scope:"A", position: 4500, cues:[a,b,c])
    precondition(anchor.previous(scope:"A", position:4500) == a)
    anchor.remember(scope:"A", position:5000, cues:[a,b,c])
    precondition(anchor.previous(scope:"A", position:5000) == b)
    precondition(anchor.previous(scope:"B", position:5000) == nil)
    precondition(anchor.previous(scope:"A", position:5000) == nil)
    anchor.remember(scope:"A", position:5000, cues:[a,b,c])
    precondition(anchor.previous(scope:"A", position:5001) == nil)
    precondition(anchor.previous(scope:"A", position:5000) == nil)
    anchor.remember(scope:"A", position:10000, cues:[a,b,c])
    precondition(anchor.previous(scope:"A", position:10000) == c)
    anchor.remember(scope:"A", position:10001, cues:[a,b,c])
    precondition(anchor.previous(scope:"A", position:10001) == nil)
    anchor.remember(scope:"A", position:6000, cues:[])
    precondition(anchor.previous(scope:"A", position:6000) == nil)
    var invalid = a; invalid.translated = " "
    anchor.remember(scope:"A", position:3000, cues:[invalid])
    precondition(anchor.previous(scope:"A", position:3000) == nil)
    invalid.translated = String(repeating:"x",count:128001)
    anchor.remember(scope:"A", position:3000, cues:[invalid])
    precondition(anchor.previous(scope:"A", position:3000) == nil)
    anchor.remember(scope:"A", position:5000, cues:[a,b,c]); anchor.clear()
    precondition(anchor.previous(scope:"A", position:5000) == nil)
    // Same exact prior context permits the already completed translation to be reused.
    let next = MediaSubtitleCue(startMS:5200,endMS:5500,original:"prego",translated:"")
    anchor.remember(scope:"A",position:5000,cues:[a,b,c])
    let previous = LiveVideoTranslationCache.context(previous:anchor.previous(scope:"A",position:5000),next:next)
    let key = LiveVideoTranslationCache.Key(text:next.original,previousSource:previous?.original ?? "",previousTranslation:previous?.translated ?? "")
    var cache = LiveVideoSessionCache<String>(); let first = cache.begin("A")
    cache.put(key,"不客气",run:first); cache.endRun()
    let second = cache.begin("A"); precondition(cache.get(key,run:second) == "不客气")
    let total = 86_400_001
    var cursor = 0, count = 0
    while let window = LiveVideoWindow.next(at:cursor,total:total) {
      let end = window.endMS, start = window.startMS
      for delta in 0...3 {
        let observed = max(start,end-delta)
        precondition(window.resumePosition(observed:observed,reachedNativeEnd:false) == observed)
        let expected = delta <= 2 ? end : observed
        precondition(window.resumePosition(observed:observed,reachedNativeEnd:true) == expected || observed == start && end-start <= 2)
      }
      precondition(window.resumePosition(observed:start-1,reachedNativeEnd:false) == start)
      precondition(window.resumePosition(observed:end+1,reachedNativeEnd:false) == end)
      cursor = end; count += 1
    }
    precondition(count == 7201 && cursor == total)
    print("PASS Stage 8Q: exact automatic resume context, scope/seek invalidation, played-only bounded anchor, cache reuse, \(count) simulated 24h windows with native completion vs manual pause boundaries")
  }
}
