#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift Tests/Build110Stage15CSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - "$work/CaptionLogic.swift" "$work/CaptionLogicSmoke.swift" <<'PYEXTRACT'
import sys
from pathlib import Path
s = Path('LinguaBridge/LinguaBridgeApp.swift').read_text()
logic = s[s.index('// WS-B pure logic begin'):s.index('// WS-B pure logic end')]
tests = '''
@main struct CaptionLogicSmoke {
  static func main() {
    var buffer = InterpreterCaptionBuffer()
    precondition(!buffer.hasVisibleContent && buffer.sideText(localSide: true).isEmpty)
    buffer.beginProvisional(original: "你好", up: true, requestID: nil)
    precondition(buffer.latestSideText(localSide: true) == "你好" && buffer.latestSideText(localSide: false).isEmpty)
    buffer.appendFinal(original: "你好", translated: "Ciao", up: true)
    precondition(buffer.captions.count == 1 && buffer.provisional == nil)
    buffer.appendFinal(original: "Grazie", translated: "谢谢", up: false)
    precondition(buffer.sideText(localSide: true) == "你好\\n谢谢", "local side accumulates in order")
    precondition(buffer.sideText(localSide: false) == "Ciao\\nGrazie", "remote side accumulates in order")
    precondition(buffer.latestSideText(localSide: true) == "谢谢" && buffer.latestSideText(localSide: false) == "Grazie")
    let ids = buffer.captions.map(\.id)
    buffer.flipDirections()
    precondition(buffer.captions.map(\.id) == ids, "swap keeps stable ids")
    precondition(buffer.sideText(localSide: true) == "Ciao\\nGrazie" && buffer.sideText(localSide: false) == "你好\\n谢谢", "swap exchanges sides")
    buffer.flipDirections()
    buffer.adoptTranslation(original: "Grazie", translated: "多谢", up: false)
    precondition(buffer.captions.count == 2 && buffer.latestSideText(localSide: true) == "多谢", "adopted translation replaces the pair")
    buffer.adoptTranslation(original: "Prego", translated: "不客气", up: false)
    precondition(buffer.captions.count == 3, "unmatched adoption appends")
    let request = UUID()
    buffer.beginProvisional(original: "新句子", up: true, requestID: request)
    buffer.setProvisionalTranslated("Nuova frase", requestID: UUID())
    precondition(buffer.provisional?.translated == "", "stale preview refused")
    buffer.setProvisionalTranslated("Nuova frase", requestID: request)
    precondition(buffer.latestSideText(localSide: false) == "Nuova frase", "provisional tail is latest")
    buffer.beginProvisional(original: "  ", up: true, requestID: nil)
    precondition(buffer.provisional == nil, "empty provisional clears")
    for index in 0..<65 { buffer.appendFinal(original: "句\(index)", translated: "Frase \(index)", up: true) }
    precondition(buffer.captions.count == InterpreterCaptionBuffer.maxVisibleCaptions, "visible cap holds")
    precondition(buffer.captions.first?.original == "句5", "oldest visible entries trimmed only")
    buffer.clear()
    precondition(buffer.captions.isEmpty && buffer.provisional == nil && !buffer.hasVisibleContent, "clear empties the list")
    precondition(AppearanceDefaultPolicy.migratedValue(existing: nil) == "light", "unset appearance defaults light")
    precondition(AppearanceDefaultPolicy.migratedValue(existing: "system") == "system", "explicit system kept")
    precondition(AppearanceDefaultPolicy.migratedValue(existing: "dark") == "dark", "explicit dark kept")
    precondition(AppearanceDefaultPolicy.migratedValue(existing: "bogus") == "light", "invalid appearance defaults light")
    precondition(AppearanceDefaultPolicy.schemeKind("dark") == "dark" && AppearanceDefaultPolicy.schemeKind("system") == "system" && AppearanceDefaultPolicy.schemeKind("light") == "light")
    precondition(!TextComposingGuard.permitsAutomatic(composing: true) && TextComposingGuard.permitsAutomatic(composing: false), "composing blocks automatic submission")
    print("PASS WS-B caption buffer, appearance default and composing guard (extracted production logic)")
  }
}
'''
Path(sys.argv[1]).write_text('import Foundation\n' + logic)
Path(sys.argv[2]).write_text('import Foundation\n' + tests)
PYEXTRACT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors "$work/CaptionLogic.swift" "$work/CaptionLogicSmoke.swift" -o "$work/caption-smoke"
"$work/caption-smoke"
python3 - <<'PY'
from pathlib import Path
s = Path('LinguaBridge/LinguaBridgeApp.swift').read_text()
a = s[s.index('@MainActor struct InterpreterView:'):s.index('struct TextInputView:')]
p = Path('LinguaBridge/ScreenshotTools.swift').read_text()
p = p[p.index('@MainActor struct ScreenshotView:'):p.index('struct ShortcutGuideView:')]
checks = {
 # Photo is now a sheet inside the region tab (selection 1), opened via
 # the showRegionPhoto signal; manual inbox delivery still waits out the
 # root screen-translation modal (checks below).
 'photo tab excludes root screen modal': 'RegionTranslationTabView(local: local, remote: remote, showPhoto: $showRegionPhoto)' in s and '.fullScreenCover(isPresented: $showRegionPhoto)' in s and 'Label("拍照翻译", systemImage: "camera.fill")' not in s and 'ScreenshotView(local: local, remote: remote, visible: .constant(true))' in s,
 'interpreter tab excludes root screen modal': 'selection == 2 && !showScreenTranslation' in s,
 'manual inbox not selected during root modal': 'else if !showScreenTranslation && ScreenshotInbox.hasImage' in s,
 'manual inbox recovered on dismiss': 'onDismiss: {\n        if ScreenshotInbox.hasImage { showRegionPhoto = true }' in s,
 'interpreter explicit visibility shutdown': '.onChange(of: visible) { _, available in\n        if available { applyPageEngine(); if autoSegment { flip = true } } else { leaveInterpreter() }\n      }' in a,
 'interpreter disappear shutdown': '.onDisappear { leaveInterpreter() }' in a,
 'interpreter visible draft preserved': 'if !continuous && speech.recording' in a and 'preserveDraft(); stopContinuous(); speech.stopPlayback()' in a,
 'interpreter auto-submit gated': a.count('active: visible && scenePhase == .active && sheet == nil') == 2,
 'interpreter final and preview gated': 'guard InterpreterOfflinePolicy.permits(capturedOffline: offline, currentOffline: appleOffline || store.current.appleAIUnavailable, active: visible && scenePhase != .background), !Task.isCancelled, requestID == id' in a and 'guard visible, scenePhase != .background, requestID == id, (offline == appleOffline || offline), !Task.isCancelled' in a,
 # Fullscreen preview button was replaced by in-place pinch zoom
 # (ZoomedScreenshotCanvas), so !fullPreview is gone; region framing
 # (!regionMode, in both inboxReady and receive) gates delivery instead.
 'photo inbox active visibility guard': 'guard available, scenePhase == .active, !busy, photo == nil,' in p and '!showCamera, !showLiveCamera, !showOffline, !showHistory, !showSettings,' in p and '!showShortcutGuide, !shareOverlay else { return }' in p and 'guard !regionMode else { return }' in p and '!shareOverlay && !regionMode }' in p and 'ZoomedScreenshotCanvas(image: image, lines: lines,' in p and 'try ScreenshotInbox.peek()' in p and 'try ScreenshotInbox.acknowledge(ticket)' in p,
 'photo foreground retry': 'else if phase == .active && visible { receive() }' in p,
 'photo visibility cancel': '.onChange(of: visible) { _, value in\n          if value { receive(); openCameraOnEntry() }\n          else { cameraOpenedThisEntry = false; cancel() }\n        }' in p,
 # Photo engine is page-local now: changing it (not the global active
 # provider) cancels an in-flight photo translation.
 'photo provider and language cancel': '.onChange(of: languagePair) { _, _ in cancel()' in p and '.onChange(of: photoEngineID) { _, _ in cancel()' in p and 'photoEngineID = provider.id.uuidString' in p and 'store.active = provider.id' not in p,
 'photo result request check before publish': 'context.permits(current: translationContext(positioned: context.positioned), available: available)' in p and 'guard acceptsTranslation(context, id: id) else { return }\n        guard p.isAppleFoundationModels || KeyStore.matches(key, provider: p)' in p and p.index('guard p.isAppleFoundationModels || KeyStore.matches(key, provider: p)') < p.index('let t: String', p.index('let key = p.isAppleFoundationModels')),
 'positioned input checked': 'source == lines.map(\\.text).joined(separator: "\\n") else' in p,
 'positioned output checked': 'guard source == captured.map(\\.text).joined(separator: "\\n") else { return }' in p,
 'interpreter captions accumulate': 'captionBuffer.appendFinal' in a and 'ScrollViewReader' in a and 'proxy.scrollTo' in a,
 'interpreter provisional tail': 'provisionalRow' in a and 'captionBuffer.beginProvisional' in a and 'captionBuffer.setProvisionalTranslated' in a,
 'interpreter clear and swap': 'captionBuffer.clear()' in a and 'captionBuffer.flipDirections()' in a,
 'interpreter no overwrite': 'bottom = text' not in a and 'top = ""' not in a and 'panel(text:' not in a,
 'interpreter tier picker': 'SpeechRecognitionTier.allCases' in a and a.count('tier: recognitionTier') == 2,
 # Five-tab layout: history/settings/phrases live once each in the page
 # menu (no history tab, no duplicate circle buttons).
 'interpreter menu dedup': a.count('Label("常用短语", systemImage') == 0 and a.count('sheet = .phrases') == 0 and a.count('Label("历史记录", systemImage') == 1 and a.count('sheet = .history') == 1 and a.count('Label("设置", systemImage') == 1 and 'Label("输入文字", systemImage' not in a and 'Label("清空", systemImage' not in a and 'circle("gearshape.fill", label: "设置")' not in a and 'circle("clock.arrow.circlepath"' not in a,
 'interpreter visible entries kept': 'clearInterpreterScreen()' in a and 'beginEditing(up:' in a,
 'appearance defaults light': '@AppStorage("appearanceV092") private var appearance = "light"' in s and 'AppearanceDefaultPolicy.migrate()' in s,
 'text composing guard wired': 'InterpreterInput(value: source' in s and 'TextComposingGuard.permitsAutomatic(composing: sourceComposing)' in s,
 'return key translates': 'onSubmit: { dismissEditor(); submit() }' in s and 'onSubmit: { sendDraft(up: up) }' in s and 'shouldChangeTextIn' in Path('LinguaBridge/ScreenshotTools.swift').read_text(),
 'media engine shared': 'mediaEngineSharedV1' in Path('LinguaBridge/LiveVideoAudio.swift').read_text() and 'audioEngineV110' not in Path('LinguaBridge/MediaTranslationView.swift').read_text().split('engineSelection')[0].split('MediaTranslationModeView')[1],
 'media picker item': '[.item, .data, .movie, .content]' in Path('LinguaBridge/LiveVideoAudio.swift').read_text() and 'asCopy: true' in Path('LinguaBridge/LiveVideoAudio.swift').read_text(),
 'picker present retry': 'isBeingDismissed' in Path('LinguaBridge/LiveVideoAudio.swift').read_text() and 'attempt < 6' in Path('LinguaBridge/LiveVideoAudio.swift').read_text(),
 'resumable does not block picker': 'job.resumable != nil' not in Path('LinguaBridge/MediaTranslationView.swift').read_text().split('entryButton')[1].split('pickFile')[0] and 'abandonCurrentForNewFile()' in Path('LinguaBridge/MediaTranslationView.swift').read_text() and 'abandonResumable' in Path('LinguaBridge/MediaTranslationView.swift').read_text(),
 'keychain group fallback': 'errSecMissingEntitlement' in Path('LinguaBridge/API.swift').read_text() and 'pinnedGroupUsable = false' in Path('LinguaBridge/API.swift').read_text(),
 'offline direct session': 'TranslationSession(installedSource:' in Path('LinguaBridge/OfflineTranslation.swift').read_text(),
}
for label, ok in checks.items():
    assert ok, label
print(f'PASS Stage15C: {len(checks)} static UI wiring checks (not runtime UI)')
PY
