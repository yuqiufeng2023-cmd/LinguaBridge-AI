# Stage 11C native tests — pending
- On iOS 18 and newer, check Italian → Simplified Chinese and reverse direction with no packs, partially downloaded packs, installed packs and packs removed via system settings.
- Explicit download: accept, decline, cancel, background/foreground, reopen during download; verify success only on installed status, no duplicate prep call beyond capacity and no stale UI reply.
- Airplane mode with installed packs: run text, camera/region OCR and video subtitle translation via Apple; check failures are clear and no cloud provider is selected automatically.
- Remove a pack between status and translation; verify native error or prompt behavior and no silent network fallback; profile added system query latency and saturation under short sequential cues.
- Cancel one native install while a translation runs; confirm occupied slots drain on actual return. Verify UI remains responsive and retry is possible when native tasks exit.
- Run prior Stage 11A/11B native checklists; no native results claimed yet.
