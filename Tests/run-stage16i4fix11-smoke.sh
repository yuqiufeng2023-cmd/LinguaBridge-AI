#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/{API,PhraseTools,Backup}.swift Tests/Build110Stage16I4Fix11Smoke.swift -o "$work/smoke"
python3 - "$work/smoke" <<'PY'
import subprocess,sys
subprocess.run([sys.argv[1]], check=True, timeout=15)
PY
