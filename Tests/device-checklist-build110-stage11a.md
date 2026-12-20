# Stage 11A native integration checklist (not executed)

Use non-sensitive test content. Record OS, device, model, observed behavior, actual request count when applicable; do not capture API keys or personal text in logs.

| Test | Expected behavior | Status |
|---|---|---|
| Xcode build main app + BroadcastOCR extension, iOS 18 deployment target | Targets type-check; signing and App Group entitlements match | Pending |
| iOS 26+ installed Italian/Simplified Chinese Apple pack | Native dynamic path translates stable supported source; no cloud requests | Pending |
| Missing language pack / unsupported pair | Clear error or foreground pack workflow, no silent cloud fallback | Pending |
| PiP + ReplayKit broadcast, foreground then another app | Explicit system consent; record if OS permits simultaneous operation and host refresh | Pending |
| Hold same stable subtitle on screen 30s | Current cue only, no repeated raster generation for same caption; profile actual CPU and memory | Pending |
| Change subtitle while translation in flight | Old candidate not presented; worker slot retained until completion | Pending |
| Different source with identical Chinese target | New identity authorized; old cue never reused as authorization | Pending |
| Pause PiP, resume, stop; change app; change engine/key | Old display removal requested; no new job while disallowed; observe native clearing | Pending |
| Audio interruption, low memory, system media reset | Existing cleanup/ownership gates operate; no automatic restart | Pending |
| Cloud path consent and cancellation | No unapproved provider fallback; request count and billing risk measured separately | Pending |
| Foreground video OCR and live audio translation | Check existing per-feature ownership, seek, pause, subtitle export | Pending |
| Long playback with Instruments | Measure memory, render allocations, energy, refresh latency and suspension; no assumed savings | Pending |

Cross-app execution and actual native flush timing are platform-dependent. A frozen PiP frame does not demonstrate successful ongoing translation. If the system suspends the host, stop the broadcast manually when needed; do not attempt to bypass system scheduling.
