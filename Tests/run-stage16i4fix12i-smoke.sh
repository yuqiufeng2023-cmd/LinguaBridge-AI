#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
python3 - "$work/Controller.swift" <<'PY'
import sys
from pathlib import Path
src = Path('LinguaBridge/Live.swift').read_text()
controller = src[src.index('private final class LiveResourceSafety'):src.index('private final class LiveViewLifetime')]
Path(sys.argv[1]).write_text('import Foundation\n#if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif\n' + controller + '\n' + Path('Tests/Build110Stage16I4Fix12ISmoke.swift').read_text())
PY
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift LinguaBridge/MediaSubtitle.swift Tests/LockedControllerMocks.swift "$work/Controller.swift" -o "$work/smoke"
"$work/smoke"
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
assert 'authorize: @escaping @MainActor () -> Bool' in s
assert 'authorizeConnection = nil' in s
assert 'currentKey: KeyStore.availableKey(current)' in s
assert 'currentKey: KeyStore.availableKey(store.current)' in s
# Cluster D: every authorization assertion is scoped to its function body.
start=func_body(s, 'func start(\n    backend: LiveBackend')
assert ordered(start, 'guard authorize() else', 'let retainedOwner ='), 'start entry authorize precedes owner acquisition'
assert ordered(start, 'guard connectionAuthorized() else', 'let remainingForSetup = budget.remaining()', 'session = s', 'socket = w'), 'start rechecks authorization before socket creation'
assert ordered(start, 'guard acceptHandshake(id: id, until: setupDeadline) else { return }', 'try await send(setup, on: w)'), 'handshake recheck precedes setup send'
reconnect=func_body(s, 'private func transportFailed(_ error: Error')
assert ordered(reconnect, 'guard let authorize = authorizeConnection, authorize() else', 'stopForRevokedReconnect(); return', 'retryTask = Task'), 'reconnect checks authorization before scheduling retry'
assert ordered(reconnect, 'guard authorize() else', 'self.stopForRevokedReconnect(); return', 'await self.start('), 'reconnect rechecks authorization after the delay, before start'
assert 'authorize: authorize)' in reconnect and 'resuming: true, noiseReduction: config.noiseReduction,' in reconnect, 'reconnect passes the captured authorize closure'
rotation=func_body(s, 'private func restartAfterRotation(config: Configuration')
assert ordered(rotation, 'await self.start(', 'customEndpoint: config.customEndpoint, resumptionHandle: preservedHandle,', 'authorize: authorize)'), 'rotation passes authorize into start'
stop=func_body(s, 'func stop(_ message: String')
assert ordered(stop, 'let rotationAuthorize = authorizeConnection', 'authorizeConnection = nil', 'rotationAuthorize()', 'restartAfterRotation(config: rotationConfig, authorize: rotationAuthorize)'), 'stop captures, checks and forwards the rotation authorize closure'
launch = s[s.index('await live.start(backend: selectedBackend'): ]
launch = launch[:launch.index('}, authorize: authorize)') + len('}, authorize: authorize)')]
assert 'earlyHandoff: earlyHandoff,' in launch and 'onCaptionStart:' in launch and launch.endswith('}, authorize: authorize)')
print('PASS 12 scoped integration assertions')
PY
