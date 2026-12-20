# Stage 16F-2 — photo import and camera access

Baseline: Stage16F1 review ZIP; all 808 prior manifest entries verified before editing. Stage16E native capture work remains deferred by user request.

## Production changes
- `PositionedTranslation.swift`: `OCRPhotoImport` limits encoded images to 25 MiB (screen/region) or 50 MiB (ordinary photos), reads regular files in 1 MiB blocks with cancellation checkpoints, no-follow/nonblocking descriptor opening, fstat size verification, and EOF check. Detects size changes, not all same-size edits; file providers can materialize assets before import.
- `Speech.swift`, `ScreenshotTools.swift`, `LinguaBridgeApp.swift`: four PhotosPicker paths now use FileRepresentation and bounded worker admission, no fallback to unbounded Data transfer. ImageIO reads pixel metadata before thumbnail decode, keeps 1800px thumbnail and existing 64 Mi-pixel/16384-side source policy. Shortcut inbox validates metadata and limits its file read. Metadata validation alone does not prove complete decodability; corrupt images can still be rejected later. AppIntent input is supplied as Data by the OS, and ordinary UIImagePickerController camera still returns a UIImage; these platform allocations are not bounded by the new file reader.
- `LinguaBridgeApp.swift`: ordinary camera checks availability and authorization before creation, requests only undetermined permission, offers settings and PhotosPicker fallback, refreshes on active scene, cancels/discards pending images on dismissal/background, prevents duplicate delivery. `LiveCameraScanner.swift`: settings/retry/fallback navigation, foreground recheck, current language pair on rescan, late callback guard.
- No new third-party dependencies, no new Xcode source files; direct media playback and Stage16F1 import limits unchanged. Existing photo providers that do not supply a file representation may fail with an explicit error; no unsafe Data fallback. Raw camera raster and real provider compatibility must be tested on device.

## Verification
- Stage16F2: 123 direct production Foundation assertions (real temporary-file reads, exact byte limits, cancellation, growth/truncation, symlink, invalid file, raster bounds); 14 textual wiring checks. Not iOS UI/runtime tests.
- Stage16E6 6,897 assertions + 10 wiring checks; Stage16F1 87 assertions + 8 wiring checks; 45 build-policy tests (16+9+20); all 26 production Swift files parsed. All listed tests exited 0. No native Xcode/SDK type check, no real PhotosPicker/camera/permission or memory profiling, no GitHub upload.
- Apple references: https://developer.apple.com/documentation/avfoundation/requesting-authorization-to-capture-and-save-media ; https://developer.apple.com/documentation/coretransferable/filerepresentation ; https://developer.apple.com/documentation/photokit/bringing-photos-picker-to-your-swiftui-app ; https://developer.apple.com/documentation/imageio/cgimagesourcecopypropertiesatindex(_:_:_:)

Next: Stage16F-3 media operation draining/cancellation, progress and remaining native media UI risks. Keep B-06/E-06/E-07/G-05 open for real device verification. New ScreenCaptureKit work deferred to final repair before 16I.
