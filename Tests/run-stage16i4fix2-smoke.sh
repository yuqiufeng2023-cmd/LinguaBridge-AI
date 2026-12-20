#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift Tests/Build110Stage16I4Fix2Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - "$work/Controller.swift" <<'PY'
import sys
from pathlib import Path
src = Path('LinguaBridge/Live.swift').read_text()
controller = src[src.index('private final class LiveResourceSafety'):src.index('private final class LiveViewLifetime')]
Path(sys.argv[1]).write_text('import Foundation\n#if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif\n' + controller + '\n' + Path('Tests/Build110Stage16I4Fix2ControllerSmoke.swift').read_text())
PY
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift LinguaBridge/MediaSubtitle.swift Tests/LockedControllerMocks.swift "$work/Controller.swift" -o "$work/controllersmoke"
"$work/controllersmoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/Live.swift').read_text()
def func_body(src, signature):
  start=src.index(signature); brace=src.index('{', start); depth=0; i=brace
  while i < len(src):
    c=src[i]
    if c=='"':
      if src.startswith('"""', i): i=src.index('"""', i+3)+3; continue
      i+=1
      while i < len(src) and src[i]!='"':
        if src[i]=='\\': i+=1
        i+=1
      i+=1; continue
    if c=='/' and src.startswith('//', i):
      nl=src.find('\n', i); i=len(src) if nl<0 else nl; continue
    if c=='{': depth+=1
    elif c=='}':
      depth-=1
      if depth==0: return src[brace:i+1]
    i+=1
  raise AssertionError('unterminated body: '+signature)
def ordered(body, *needles):
  pos=-1
  for needle in needles:
    nxt=body.find(needle, pos+1)
    if nxt<0: return False
    pos=nxt
  return True
assert 'setupDeadline: setupDeadline, expectedTarget: code)' in s
assert 'backend.events(d, deduplicating: eventIDs, expectedTarget: expectedTarget)' in s
assert 'transportFailed(LiveServerRetirement(seconds: seconds)' in s
assert 'error is LiveServerRetirement' in s
# Cluster D: the old file-order assertion compared validateTarget inside
# startSession with flushPendingHistorySync/clearScreen inside
# changeLanguage, which proved nothing about either path. Scope each
# ordering to its own function body instead.
session=func_body(s, 'private func startSession(up: Bool')
assert ordered(session, 'try selectedBackend.validateTarget(locale: targetLanguage.id, model: selectedModel)', 'catch { self.error = error.localizedDescription; return }', 'launching = true; scheduled = true', 'await live.start('), 'startSession validates before launching'
assert 'flushPendingHistory()' not in session and 'handoffPendingHistoryOnExit()' not in session and 'clearScreen()' not in session, 'startSession never flushes or clears, so validation failure preserves history and screen'
assert ordered(session, 'guard authorize() else', 'await live.start('), 'startSession rechecks authorization before start'
change=func_body(s, 'private func changeLanguage(_ lang: Language')
assert ordered(change, 'guard canChangeLanguages', 'flushPendingHistory()', 'clearScreen()', 'if localSide { localID = lang.id } else { remoteID = lang.id }'), 'changeLanguage flushes history before clearing the screen'
mic=func_body(s, 'private func mic(_ localSide: Bool)')
assert ordered(mic, 'try effectiveBackend.validateTarget(locale: to(side).id, model: model)', 'reverseAfterFinish = side'), 'mic queue path validates the reverse target before queueing'
start=func_body(s, 'func start(\n    backend: LiveBackend')
assert ordered(start, 'try backend.validateTarget(locale: to.id, model: model)', 'let retainedOwner ='), 'controller validates target before acquiring the media owner'
print('PASS: 11 scoped source wiring checks (not native execution)')
PY
