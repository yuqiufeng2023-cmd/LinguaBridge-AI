#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift Tests/Build110Stage16I2ASmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/Live.swift').read_text()
receive=s[s.index('private func receive(_ w:'):s.index('private func receiveLocked(')]
assert receive.index('LiveNativeInboundPolicy.accepts(e, ready: ready)') < receive.index('switch e {') < receive.index('case .source(let t):')
assert 'guard generation == id, !Task.isCancelled else { return }' in receive
assert 'stop("实时服务在连接确认前返回内容' in receive
print('PASS: 3 source wiring checks (not native execution)')
PY
