#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Only enable the platform-gated transport in a temporary copy. Linux's mock
# and macOS both use the same test-only byte adapter; no production source or server is modified.
python3 - "$work/API.swift" <<'PY'
import sys
from pathlib import Path
s=Path('LinguaBridge/API.swift').read_text()
s=s.replace('#if canImport(Darwin)\n  private func streamTranslation', '#if true\n  private func streamTranslation')
s=s.replace('#if canImport(Darwin)\n    if let preview', '#if true\n    if let preview')
assert s.count('session.bytes(for: request)') == 1
s=s.replace('session.bytes(for: request)', 'session.fixtureBytes(for: request)')
# The buffered fixture has no native URLSession.AsyncBytes.task; native cancellation remains device-only.
s=s.replace('defer { bytes.task.cancel() }', '')
Path(sys.argv[1]).write_text(s)
PY
swiftc -swift-version 5 "$work/API.swift" Tests/StreamTransportSmoke.swift -o "$work/stream-smoke"
"$work/stream-smoke"
