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
Path(sys.argv[1]).write_text('import Foundation\n#if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif\n' + controller + '\n' + Path('Tests/ConsolidatedLiveReliabilitySmoke.swift').read_text())
assert src.count('try beginAudio(w, id: id)\n              commitCaptionStart()\n              ready = true') == 2
assert 'pendingCaptionStart = false; onCaptionStart = nil' in src
assert 'pendingAudioUp ?? resultUp' in src
native=src[src.index('private func receive('):src.index('private func receiveLocked(')]
assert native.index('try beginAudio(w, id: id)') < native.index('ready = true') < native.index('guard finishReconnectCaptionGap()') < native.index('startHeartbeat(w, id: id)')
assert 'let previousGap = reconnectGapPending' in src and 'reconnectGapPending = previousGap' in src
assert 'guard reconnecting && reconnectGapPending else { return true }' in src
assert 'guard appendConnectionMarker(LiveConnectionCaptionMarker.restored) else { return false }' in src
assert 'guard appendConnectionMarker(LiveConnectionCaptionMarker.interrupted) else {' in src
assert 'reconnecting = false\n    reconnectGapPending = false\n    active = false' in src
assert 'self.stopForRevokedReconnect()' in src
transport=src[src.index('private func transportFailed'):src.index('private func privatePlaybackRouteAvailable')]
assert transport.index('guard appendConnectionMarker(LiveConnectionCaptionMarker.interrupted) else {') < transport.index('retryTask = Task')
assert 'scheduleRotation(id: id)' in src and 'beginRotation()' in src
assert 'self.finish()\n              }' not in src
protocol=Path('LinguaBridge/LiveProtocol.swift').read_text()
marker=protocol.split('enum LiveConnectionCaptionMarker {',1)[1].split('// Physical screen assignment',1)[0]
assert 'if buffer.hasText {' in marker and 'candidate.appendArchiving(marker)' in marker
assert 'archiveOldestLine()' in marker
assert 'guard let s = marked(source), let t = marked(target) else { return nil }' in marker
assert 'appendNative' not in marker
assert 'static let rotationLead: TimeInterval = 60' in protocol
assert 'func fallbackDirection' in protocol and 'enum LiveRecognitionTier' in protocol
print('PASS: native reconnect marker guards (source only)')
PY
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift LinguaBridge/MediaSubtitle.swift Tests/LockedControllerMocks.swift "$work/Controller.swift" -o "$work/smoke"
"$work/smoke"
