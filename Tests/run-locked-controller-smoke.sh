#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Extract the exact production controller, substituting only Apple platform
# imports with mock declarations. No UI, real microphone, or network runs.
python3 - "$work/Controller.swift" <<'PY'
import sys
from pathlib import Path
src = Path('LinguaBridge/Live.swift').read_text()
controller = src[src.index('private final class LiveResourceSafety'):src.index('private final class LiveViewLifetime')]
Path(sys.argv[1]).write_text('import Foundation\n#if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif\n' + controller + '\n' + Path('Tests/LockedControllerSmoke.swift').read_text())
PY
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift LinguaBridge/MediaSubtitle.swift Tests/LockedControllerMocks.swift "$work/Controller.swift" -o "$work/controller-smoke"
"$work/controller-smoke"
