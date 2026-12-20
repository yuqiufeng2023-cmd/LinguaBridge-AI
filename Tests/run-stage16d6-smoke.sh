#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
python3 - "$work/SpeechController.swift" <<'PY2'
import sys
from pathlib import Path
src = Path('LinguaBridge/Speech.swift').read_text()
controller = src[src.index('@MainActor final class SpeechController'):src.index('enum ImageOCR {')]
# The extracted controller always uses synthetic buffers, including on macOS.
assert controller.count('#if canImport(AVFoundation)') == 2
controller = controller.replace('#if canImport(AVFoundation)', '#if false')
Path(sys.argv[1]).write_text('import Foundation\n' + controller + '\n' + Path('Tests/Build110Stage16D6Smoke.swift').read_text())
PY2
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift LinguaBridge/MediaSubtitle.swift LinguaBridge/PositionedTranslation.swift Tests/LockedControllerMocks.swift Tests/SpeechControllerMocks.swift "$work/SpeechController.swift" -o "$work/speech-smoke"
"$work/speech-smoke"
