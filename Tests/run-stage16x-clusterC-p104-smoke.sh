#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -O -strict-concurrency=complete -warnings-as-errors \
  LinguaBridge/API.swift LinguaBridge/HistoryTools.swift \
  Tests/ClusterC_P104HistoryRestoreSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
store = Path('LinguaBridge/LinguaBridgeApp.swift').read_text()
view = Path('LinguaBridge/BackupView.swift').read_text()
checks = [
  ('store enqueues queue-time merge', 'HistoryTools.restoreTransform(backup: backup, recovering: recovering)(current)' in store),
  ('constant snapshot transform removed', '{ _ in entries }' not in store),
  ('view restores via queue-time API', 'store.restoreHistory(backup: historyBackup, recovering: recovering)' in view),
  ('snapshot set no longer committed', 'historySet' not in view),
  ('rebuild requires second confirmation', '确认重建并整体替换历史' in view and 'confirmRebuild = true' in view),
  ('history failure not shown as complete', '历史恢复失败，未完成' in view),
  ('history-only retry offered', '重试恢复历史' in view and 'retryHistoryRestore()' in view),
  ('completion bound to queue result', '历史已恢复，共 \\(store.history.count) 条' in view),
]
assert all(ok for _, ok in checks), [name for name, ok in checks if not ok]
print(f'PASS {len(checks)} P1-04 source integration checks (not native runtime)')
PY
