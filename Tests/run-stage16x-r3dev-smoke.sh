#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# R3 §2/§7 (cluster D evidence): regression run.json/summary bind the
# actual test HEAD, plan hash, source manifest hash, Swift version
# and environment; git fields are explicitly unavailable without .git.
python3 Tests/test-r3d-evidence.py
python3 - <<'PY'
from pathlib import Path
workflow = Path('.github/workflows/build-ios.yml').read_text()
checks = [
  ('CI build evidence retained', 'build-evidence.json' in workflow),
  ('CI evidence binds git head', 'git_head' in workflow),
  ('CI evidence binds source manifest', 'source_manifest_sha256' in workflow),
]
assert all(ok for _, ok in checks), [name for name, ok in checks if not ok]
print(f'PASS {len(checks)} R3DEV CI evidence checks (not native runtime)')
PY
