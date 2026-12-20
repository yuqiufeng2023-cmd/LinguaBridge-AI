#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Activate the Apple JSON and SSE branches in a scratch copy. The test substitutes
# a deterministic, lazy byte sequence for URLSession.AsyncBytes, not a server.
python3 - "$work" <<'PY'
from pathlib import Path
import sys
out = Path(sys.argv[1])
api = Path("LinguaBridge/API.swift").read_text()
needle = "#if canImport(Darwin)\n    let (bytes, response) = try await session.bytes(for: r)"
assert api.count(needle) == 1
api = api.replace(needle, "#if true\n    let (bytes, response) = try await session.stage9GBytes(for: r)")
for needle in ["#if canImport(Darwin)\n  private func streamTranslation", "#if canImport(Darwin)\n    if let preview"]:
    assert api.count(needle) == 1
    api = api.replace(needle, needle.replace("canImport(Darwin)", "true"))
assert api.count("session.bytes(for: request)") == 1
(out / "API.swift").write_text(api.replace("session.bytes(for: request)", "session.stage9GBytes(for: request)"))
src = Path("LinguaBridge/Live.swift").read_text()
controller = src[src.index("private final class LiveResourceSafety"):src.index("private final class LiveViewLifetime")]
(out / "Controller.swift").write_text("import Foundation\n#if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif\n" + controller + "\n" + Path("Tests/Build110Stage9GSmoke.swift").read_text())
PY
swiftc -swift-version 5 -parse-as-library "$work/API.swift" LinguaBridge/LiveProtocol.swift LinguaBridge/MediaSubtitle.swift Tests/LockedControllerMocks.swift "$work/Controller.swift" -o "$work/stage9g-smoke"
"$work/stage9g-smoke"
