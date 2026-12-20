import Foundation
@main struct Build110Stage2Smoke {
  static func main() throws {
    let a = MediaSubtitleCue(startMS: 100, endMS: 200, original: "Ciao", translated: "你好")
    let b = MediaSubtitleCue(startMS: 200, endMS: 300, original: "Grazie", translated: "谢谢")
    let c = MediaSubtitleCue(startMS: 500, endMS: 650, original: " Arrivederci ", translated: "再见")
    let cues = [a,b,c]
    try MediaSubtitle.validate(cues, durationMS: 1000, requireTranslation: true)
    for ms in -1...1000 {
      let expected = cues.first { $0.startMS <= ms && ms < $0.endMS }
      precondition(MediaSubtitle.activeCue(in: cues, atMS: ms) == expected)
    }
    precondition(MediaSubtitle.activeCue(in: [], atMS: 100) == nil)
    // P2-B cueAt: binary-search lookup used for seek resync and PiP frames.
    precondition(MediaSubtitle.cueAt(in: cues, atMS: 99) == nil)
    precondition(MediaSubtitle.cueAt(in: cues, atMS: 100) == a)
    precondition(MediaSubtitle.cueAt(in: cues, atMS: 199) == a)
    precondition(MediaSubtitle.cueAt(in: cues, atMS: 200) == b)
    precondition(MediaSubtitle.cueAt(in: cues, atMS: 300) == nil)
    precondition(MediaSubtitle.cueAt(in: cues, atMS: 499) == nil)
    precondition(MediaSubtitle.cueAt(in: cues, atMS: 500) == c)
    precondition(MediaSubtitle.cueAt(in: cues, atMS: 650) == nil)
    precondition(MediaSubtitle.cueAt(in: cues, atMS: 100_000) == nil)
    precondition(MediaSubtitle.cueAt(in: cues, atMS: -1) == nil)
    precondition(MediaSubtitle.cueAt(in: [], atMS: 0) == nil)
    for ms in -1...1000 {
      precondition(MediaSubtitle.cueAt(in: cues, atMS: ms) == MediaSubtitle.activeCue(in: cues, atMS: ms))
    }
    precondition(MediaSubtitle.playbackText(a, language: .original) == "Ciao")
    precondition(MediaSubtitle.playbackText(a, language: .translation) == "你好")
    precondition(MediaSubtitle.playbackText(c, language: .bilingual) == "Arrivederci\n再见")
    let many = (0..<4000).map { MediaSubtitleCue(startMS: $0 * 100, endMS: $0 * 100 + 80, original: "a", translated: "b") }
    try MediaSubtitle.validate(many, durationMS: 400_000, requireTranslation: true)
    for i in 0..<4000 {
      precondition(MediaSubtitle.activeCue(in: many, atMS: i*100)?.id == many[i].id)
      precondition(MediaSubtitle.activeCue(in: many, atMS: i*100+80) == nil)
    }
    let full = ScreenCropRegion(width: 1, height: 1, horizontal: 1, vertical: 1)
    precondition(full.pixelBounds(width: 1080, height: 1920) == CGRect(x: 0, y: 0, width: 1080, height: 1920))
    let bottom = ScreenCropRegion(width: 0.5, height: 0.25, horizontal: 1, vertical: 1)
    precondition(bottom.pixelBounds(width: 1080, height: 1920) == CGRect(x: 540, y: 1440, width: 540, height: 480))
    precondition(bottom.pixelBounds(width: 0, height: 1920) == nil)
    for w in [-1.0, 0.05, 0.2, 0.9, 1, 2, Double.nan, Double.infinity] {
      for h in [-1.0, 0.05, 0.2, 0.9, 1, 2, Double.nan] {
        for x in [-1.0, 0, 0.5, 1, 2, Double.nan] {
          for y in [-1.0, 0, 0.5, 1, 2, Double.nan] {
            let region = ScreenCropRegion(width: w, height: h, horizontal: x, vertical: y)
            for (pw,ph) in [(1,1),(1080,1920),(1920,1080)] {
              let bounds = region.pixelBounds(width: pw, height: ph)!
              precondition(bounds.minX >= 0 && bounds.minY >= 0 && bounds.maxX <= Double(pw) && bounds.maxY <= Double(ph) && bounds.width >= 1 && bounds.height >= 1)
            }
          }
        }
      }
    }
    print("PASS: 6048 crop geometry combinations, landscape/portrait, clamping and non-finite inputs")
    print("PASS: subtitle timeline lookup, half-open boundaries, gaps, seeking in either direction, 4000 cues, three language modes")

    // Photo page: language resolution, auto-translate policy, region geometry.
    let allIDs = ImageOCRLanguagePolicy.allLanguageIDs
    func resolve(_ s: String, _ t: String, up: Bool, auto: Bool) -> (fromID: String, toID: String, auto: Bool) {
      PhotoLanguageResolver.resolve(sourceID: s, targetID: t, localID: "zh-CN", remoteID: "it-IT", up: up, autoDirection: auto, allIDs: allIDs)
    }
    var r = resolve("", "", up: false, auto: true)
    precondition(r.fromID == "it-IT" && r.toID == "zh-CN" && r.auto, "legacy auto pair")
    r = resolve("", "", up: true, auto: true)
    precondition(r.fromID == "zh-CN" && r.toID == "it-IT" && r.auto, "legacy auto pair flipped")
    r = resolve("", "", up: true, auto: false)
    precondition(r.fromID == "zh-CN" && r.toID == "it-IT" && !r.auto, "legacy manual pair")
    r = resolve("fr-FR", "", up: false, auto: true)
    precondition(r.fromID == "fr-FR" && r.toID == "zh-CN" && !r.auto, "explicit source wins over detection")
    r = resolve("es-ES", "de-DE", up: true, auto: false)
    precondition(r.fromID == "es-ES" && r.toID == "de-DE" && !r.auto, "explicit pair")
    r = resolve("auto", "it-IT", up: false, auto: false)
    precondition(r.fromID == "it-IT" && r.toID == "it-IT" && r.auto, "auto source may equal explicit target (UI disables translation)")
    r = resolve("auto", "", up: true, auto: false)
    precondition(r.fromID == "zh-CN" && r.toID == "it-IT" && r.auto, "auto source flips pair target")
    r = resolve("xx-YY", "zz-ZZ", up: false, auto: true)
    precondition(r.fromID == "it-IT" && r.toID == "zh-CN" && r.auto, "invalid ids fall back to legacy pair")
    r = resolve("zh-TW", "", up: false, auto: false)
    precondition(r.fromID == "zh-TW" && r.toID == "zh-CN", "third-language source defaults target to local")
    print("PASS: photo language resolution (legacy pair, explicit, auto, invalid ids)")

    precondition(PhotoAutoTranslatePolicy.shouldAutoTranslate(inAppImport: true, sourceEmpty: false, busy: false, sameLanguage: false))
    precondition(!PhotoAutoTranslatePolicy.shouldAutoTranslate(inAppImport: false, sourceEmpty: false, busy: false, sameLanguage: false), "inbox import never auto-translates")
    precondition(!PhotoAutoTranslatePolicy.shouldAutoTranslate(inAppImport: true, sourceEmpty: true, busy: false, sameLanguage: false))
    precondition(!PhotoAutoTranslatePolicy.shouldAutoTranslate(inAppImport: true, sourceEmpty: false, busy: true, sameLanguage: false))
    precondition(!PhotoAutoTranslatePolicy.shouldAutoTranslate(inAppImport: true, sourceEmpty: false, busy: false, sameLanguage: true))
    print("PASS: photo auto-translate policy truth table")

    let size = CGSize(width: 1080, height: 1920)
    precondition(PhotoCropGeometry.pixelRect(normalized: CGRect(x: 0, y: 0, width: 1, height: 1), imageSize: size) == CGRect(x: 0, y: 0, width: 1080, height: 1920))
    precondition(PhotoCropGeometry.pixelRect(normalized: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5), imageSize: size) == CGRect(x: 540, y: 960, width: 540, height: 960))
    precondition(PhotoCropGeometry.pixelRect(normalized: CGRect(x: -0.5, y: -0.5, width: 2, height: 2), imageSize: size) == CGRect(x: 0, y: 0, width: 1080, height: 1920), "out-of-range clamped")
    precondition(PhotoCropGeometry.pixelRect(normalized: CGRect(x: 0.75, y: 0.75, width: -0.5, height: -0.5), imageSize: size) == CGRect(x: 270, y: 480, width: 540, height: 960), "negative size standardized")
    precondition(PhotoCropGeometry.pixelRect(normalized: CGRect(x: 0, y: 0, width: 1, height: 1), imageSize: .zero) == .zero)
    let tiny = PhotoCropGeometry.pixelRect(normalized: CGRect(x: 0.999, y: 0.999, width: 0.001, height: 0.001), imageSize: CGSize(width: 100, height: 100))
    precondition(tiny.width >= 1 && tiny.height >= 1 && tiny.maxX <= 100 && tiny.maxY <= 100, "minimum pixel size at corner")
    let zeroSize = PhotoCropGeometry.pixelRect(normalized: CGRect(x: 0.5, y: 0.5, width: 0, height: 0), imageSize: size)
    precondition(zeroSize.width >= 1 && zeroSize.height >= 1, "zero-size selection gets minimum size")
    let nanRect = PhotoCropGeometry.pixelRect(normalized: CGRect(x: Double.nan, y: 0, width: 0.5, height: 0.5), imageSize: size)
    precondition(nanRect == CGRect(x: 0, y: 0, width: 1080, height: 1920), "non-finite selection falls back to full image")
    let dragged = PhotoCropGeometry.rect(from: CGPoint(x: 0.8, y: 0.9), to: CGPoint(x: 0.2, y: 0.1))
    precondition(abs(dragged.minX - 0.2) < 1e-9 && abs(dragged.minY - 0.1) < 1e-9 && abs(dragged.width - 0.6) < 1e-9 && abs(dragged.height - 0.8) < 1e-9, "reverse drag standardized")
    let movedEdge = PhotoCropGeometry.moved(CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5), dx: 5, dy: -5)
    precondition(movedEdge.minX == 0.5 && movedEdge.minY == 0, "move clamped to image")
    let line = PositionedLine(id: 3, text: "Ciao", x: 0.5, y: 0.5, width: 0.2, height: 0.1)
    let remapped = PhotoCropGeometry.remap(line, in: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
    precondition(remapped.id == 3 && remapped.text == "Ciao" && abs(remapped.x - 0.5) < 1e-12 && abs(remapped.y - 0.5) < 1e-12 && abs(remapped.width - 0.1) < 1e-12 && abs(remapped.height - 0.05) < 1e-12, "crop-space line remapped to full image")
    print("PASS: photo region geometry (pixel rect, clamping, minimum size, drag, remap)")
  }
}
