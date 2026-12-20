#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage16F2Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
base=Path('LinguaBridge'); a=(base/'LinguaBridgeApp.swift').read_text(); s=(base/'ScreenshotTools.swift').read_text(); o=(base/'Speech.swift').read_text(); l=(base/'LiveCameraScanner.swift').read_text(); p=(base/'PositionedTranslation.swift').read_text()
checks=[('no Data transfer',all('loadTransferable(type: Data.self)' not in x for x in [a,s])),('two file representations',s.count('FileRepresentation(importedContentType: .image)')==2),('both old limits', 'limit: OCRPhotoImport.photoLimit' in s and 'limit: OCRPhotoImport.screenshotLimit' in s),('bounded worker', 'try OCRPhotoImport.read(url, limit: limit, check: cancellation.check)' in o),('pixel metadata before raster', o.index('CGImageSourceCopyPropertiesAtIndex')<o.index('CGImageSourceCreateThumbnailAtIndex')),('protected inbox', 'ImageOCR.validEncodedImage(data)' in s and 'OCRPhotoImport.read(file, limit: OCRPhotoImport.screenshotLimit)' in p and '.completeFileProtection' in p),('no-follow read','O_NOFOLLOW | O_NONBLOCK' in p),('permission before picker',a.index('guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized')<a.index('p.sourceType = .camera')),('request once','guard hardware, status == .notDetermined' in a),('permission lifecycle','appeared, !finished' in a and 'if value == .active' in a),('fallback settings and photo','UIApplication.openSettingsURLString' in a and 'PhotosPicker(selection: $photo' in a),('live permission refresh','if value == .active, recognized.isEmpty { refreshCamera() }' in l),('live current languages','ScannerRepresentable(languages: scannerLanguages)' in l and 'CameraRecognitionLanguagePolicy.supported([fromID, toID]' in l and 'guard !supported.isEmpty' in l and 'if permitted && !scannerLanguages.isEmpty' in l),('live late callback guard','delivered = true; dataScanner.stopScanning(); parent.failed' in l)]
assert all(c for _,c in checks),[name for name,c in checks if not c]
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
