#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Compile the actual host's one-shot actions with a test state wrapper and
# deterministic mock Apple worker. The filesystem and worker gate are real.
python3 - "$work/Return.swift" <<'PY'
from pathlib import Path
import sys
view = Path("LinguaBridge/RegionCaptureView.swift").read_text()
methods = view[view.index("  private func armReturn()"):view.index("  private func pollCapture(")]
test = Path("Tests/Build110Stage9JSmoke.swift").read_text()
assert test.count("// HOST_ACTIONS") == 1
Path(sys.argv[1]).write_text(test.replace("// HOST_ACTIONS",methods))
PY
swiftc -warnings-as-errors -swift-version 5 LinguaBridge/{API,RegionCaptureChannel,PositionedTranslation,MediaSubtitle}.swift "$work/Return.swift" -o "$work/check"
"$work/check"
