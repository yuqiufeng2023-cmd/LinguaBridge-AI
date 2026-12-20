#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# R3 §6 (cluster D6a): keyboard revocation manifest-failure barrier.
# Extracts the exact production barrier policy from LinguaBridgeApp.swift
# and drives it with fault-injected file I/O; SwiftUI host wiring is
# pinned by the Python source guard plus a parse of the app file.
python3 - "$work/policy.swift" <<'PY'
from pathlib import Path
import sys
s = Path('LinguaBridge/LinguaBridgeApp.swift').read_text()
begin = s.index('// R3D6A-POLICY-BEGIN')
end = s.index('// R3D6A-POLICY-END')
Path(sys.argv[1]).write_text('import Foundation\n' + s[begin:end] + '\n')
PY
swiftc -parse -swift-version 5 LinguaBridge/LinguaBridgeApp.swift
swiftc -swift-version 5 -O -strict-concurrency=complete -warnings-as-errors \
  "$work/policy.swift" Tests/R3D6ARevocationBarrierSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 Tests/test-r3d6a-revocation-barrier.py
