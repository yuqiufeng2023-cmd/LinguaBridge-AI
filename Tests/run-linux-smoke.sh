#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Compile production API.swift directly; Keychain uses conditional compilation.
swiftc -swift-version 5 LinguaBridge/API.swift Tests/APISmoke.swift -o "$work/smoke"
bash Tests/run-stage16b-smoke.sh
bash Tests/run-stage16b2-smoke.sh
bash Tests/run-stage16b3-smoke.sh
bash Tests/run-stage16c1-smoke.sh
bash Tests/run-stage16c2-smoke.sh
bash Tests/run-stage16c3-smoke.sh
bash Tests/run-stage16d1-smoke.sh
"$work/smoke"
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift Tests/LiveSmoke.swift -o "$work/live-smoke"
"$work/live-smoke"
swiftc -swift-version 5 LinguaBridge/API.swift Tests/UsageSmoke.swift -o "$work/usage-smoke"
"$work/usage-smoke"
# Compile actual production history code without string extraction.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/HistoryTools.swift Tests/HistorySmoke.swift -o "$work/history-smoke"
"$work/history-smoke"
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/PhraseTools.swift Tests/PolishSmoke.swift -o "$work/polish-smoke"
"$work/polish-smoke"
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift LinguaBridge/PhraseTools.swift LinguaBridge/Backup.swift Tests/BackupSmoke.swift -o "$work/backup-smoke"
"$work/backup-smoke"

# Exercise the exact production controller with Apple-platform mocks.
bash Tests/run-locked-controller-smoke.sh

# Exercise exact ordinary speech state machine with platform mocks.
bash Tests/run-speech-controller-smoke.sh

# Build 103: SSE parser, glossary, VAD analysis / fallback.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift Tests/Feature103Smoke.swift -o "$work/feature103-smoke"
"$work/feature103-smoke"

# Exercise all SSE request paths with a test-only byte transport on Linux.
bash Tests/run-stream-transport-smoke.sh

# Build 110: subtitle export, Google v2 and dual-language session payloads.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/MediaSubtitle.swift LinguaBridge/LiveProtocol.swift Tests/Build110Smoke.swift -o "$work/build110-smoke"
"$work/build110-smoke"

# Build 110 stage 2: production subtitle timeline and crop math.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/MediaSubtitle.swift Tests/Build110Stage2Smoke.swift -o "$work/build110-stage2-smoke"
"$work/build110-stage2-smoke"

# Build 110 stage 3: private media copy ownership and cleanup.
swiftc -swift-version 5 LinguaBridge/MediaSubtitle.swift Tests/Build110Stage3Smoke.swift -o "$work/build110-stage3-smoke"
"$work/build110-stage3-smoke"

bash Tests/run-stage16f1-smoke.sh
bash Tests/run-stage16f2-smoke.sh
bash Tests/run-stage16f3-smoke.sh

# Build 110 stage 4: actual production recognition review policy.
swiftc -swift-version 5 LinguaBridge/MediaSubtitle.swift Tests/Build110Stage4Smoke.swift -o "$work/build110-stage4-smoke"
"$work/build110-stage4-smoke"

# Build 110 stage 5: actual media export policy and format diagnostics.
swiftc -swift-version 5 LinguaBridge/MediaSubtitle.swift Tests/Build110Stage5Smoke.swift -o "$work/build110-stage5-smoke"
"$work/build110-stage5-smoke"

# Build 110 stage 6: independent, fail-closed engine selection.
swiftc -swift-version 5 LinguaBridge/API.swift Tests/Build110Stage6Smoke.swift -o "$work/build110-stage6-smoke"
"$work/build110-stage6-smoke"
bash Tests/run-apple-feature-bridge-smoke.sh

# Build 110 Stage 6B: bounded OCR subtitle scheduling (no Apple SDK required).
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage6BSmoke.swift -o "$work/build110-stage6b-smoke"
"$work/build110-stage6b-smoke"

# Stage 6C portable capture mailbox (no ReplayKit / device).
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage6CSmoke.swift -o "$work/stage6c-smoke"
"$work/stage6c-smoke"

# Stage 6D: distinct mailbox observations and stale translation response rejection.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage6DSmoke.swift -o "$work/stage6d-smoke"
"$work/stage6d-smoke"

# Stage 6E: shared overlay suppression and stale output regression.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage6ESmoke.swift -o "$work/stage6e-smoke"
"$work/stage6e-smoke"

# Stage 6F: one-shot real-caption handoff and foreground/expiry gates.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage6FSmoke.swift -o "$work/stage6f-smoke"
"$work/stage6f-smoke"

# Stage 7A: live video audio window policy, independent of batch duration limits.
swiftc -swift-version 5 LinguaBridge/MediaSubtitle.swift Tests/Build110Stage7ASmoke.swift -o "$work/stage7a-smoke"
"$work/stage7a-smoke"

# Stage 7B: padded recognition ownership, conservative silence and bounded context cache.
swiftc -swift-version 5 LinguaBridge/MediaSubtitle.swift Tests/Build110Stage7BSmoke.swift -o "$work/stage7b-smoke"
"$work/stage7b-smoke"

# Stage 7C: separate audio/video track selection and preference namespaces.
swiftc -swift-version 5 LinguaBridge/MediaSubtitle.swift Tests/Build110Stage7CSmoke.swift -o "$work/stage7c-smoke"
"$work/stage7c-smoke"

# Stage 7D: completed audio transcript, exact replay and bounded collection.
swiftc -swift-version 5 LinguaBridge/MediaSubtitle.swift Tests/Build110Stage7DSmoke.swift -o "$work/stage7d-smoke"
"$work/stage7d-smoke"

# Stage 8A: capture-side stability evidence and consumer mailbox handoff.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage8ASmoke.swift -o "$work/stage8a-smoke"
"$work/stage8a-smoke"

# Stage 8B: synthetic PiP/broadcast coexistence policy; no native SDK.
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage8BSmoke.swift -o "$work/stage8b-smoke"
"$work/stage8b-smoke"

# Stage 8C: actual host-only caption relay (not native background or PiP).
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage8CSmoke.swift -o "$work/stage8c-smoke"
"$work/stage8c-smoke"

# Stage 8D: fail-closed frame lease after clearing and wall-clock changes.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage8DSmoke.swift -o "$work/stage8d-smoke"
"$work/stage8d-smoke"

# Stage 8E diagnostic-only lifecycle watchdog.
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage8ESmoke.swift -o "$work/stage8e-smoke"
"$work/stage8e-smoke"

# Stage 8F: isolated foreground-only real-caption consumer contract.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage8FSmoke.swift -o "$work/stage8f-smoke"
"$work/stage8f-smoke"

# Stage 8G: owned foreground caption renderer, no Apple SDK required.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage8GSmoke.swift -o "$work/stage8g-smoke"
"$work/stage8g-smoke"

# Stage 8H: bounded recent-output and clipped-caption feedback suppression.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage8HSmoke.swift -o "$work/stage8h-smoke"
"$work/stage8h-smoke"

# Stage 8I: independently revocable native renderer authorization (portable).
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage8ISmoke.swift -o "$work/stage8i-smoke"
"$work/stage8i-smoke"

# Stage 8J: host capture lease and ownership-safe cleanup.
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage8JSmoke.swift -o "$work/stage8j-smoke"
"$work/stage8j-smoke"

# Stage 8K: per-session mailbox isolation and exclusive extension claims.
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage8KSmoke.swift -o "$work/stage8k-smoke"
"$work/stage8k-smoke"

# Stage 8L: fail-closed config migration and mixed generation isolation.
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage8LSmoke.swift -o "$work/stage8l-smoke"
"$work/stage8l-smoke"

# Stage 8M: pending cloud consent and resolved-provider authorization.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage8MSmoke.swift -o "$work/stage8m-smoke"
"$work/stage8m-smoke"

# Stage 8N: native PiP asynchronous start policy (no native SDK).
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage8NSmoke.swift -o "$work/stage8n-smoke"
"$work/stage8n-smoke"

# Stage 8O: broadcast transition idempotence and monotonic playback stall policy.
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift LinguaBridge/MediaSubtitle.swift Tests/Build110Stage8OSmoke.swift -o "$work/stage8o-smoke"
"$work/stage8o-smoke"

# Stage 8P: scoped playback translation cache and immutable request preferences.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/MediaSubtitle.swift Tests/Build110Stage8PSmoke.swift -o "$work/stage8p-smoke"
"$work/stage8p-smoke"

# Stage 8Q: automatic resume context and exact native boundary evidence policy.
swiftc -swift-version 5 LinguaBridge/MediaSubtitle.swift Tests/Build110Stage8QSmoke.swift -o "$work/stage8q-smoke"
"$work/stage8q-smoke"

# Stage 8R: file recognition terminal arbitration and Apple worker timeout.
swiftc -swift-version 5 LinguaBridge/MediaSubtitle.swift Tests/Build110Stage8RSmoke.swift -o "$work/stage8r-smoke"
"$work/stage8r-smoke"

# Stage 8S: app-owned recognition scratch lifecycle.
swiftc -swift-version 5 LinguaBridge/MediaSubtitle.swift Tests/Build110Stage8SSmoke.swift -o "$work/stage8s-smoke"
"$work/stage8s-smoke"

# Stage 8T: media ownership and payload budgets.
swiftc -swift-version 5 LinguaBridge/MediaSubtitle.swift Tests/Build110Stage8TSmoke.swift -o "$work/stage8t-smoke"
"$work/stage8t-smoke"

# Stage 8W: region cloud session identity and frozen preferences.
swiftc -swift-version 5 LinguaBridge/API.swift Tests/Build110Stage8WSmoke.swift -o "$work/stage8w-smoke"
"$work/stage8w-smoke"

# Stage 8X: process-wide regional worker and subordinate drain ownership.
swiftc -swift-version 5 LinguaBridge/MediaSubtitle.swift Tests/Build110Stage8XSmoke.swift -o "$work/stage8x-smoke"
"$work/stage8x-smoke"

# Stage 8Y: PiP retirement and ownership policy (no native SDK).
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift LinguaBridge/MediaSubtitle.swift Tests/Build110Stage8YSmoke.swift -o "$work/stage8y-smoke"
"$work/stage8y-smoke"

# Stage 8Z: bounded broadcast OCR work and safe crop geometry.
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage8ZSmoke.swift -o "$work/stage8z-smoke"
"$work/stage8z-smoke"

# Stage 9A: bounded, time-scoped host overlay echo fingerprints.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage9ASmoke.swift -o "$work/stage9a-smoke"
"$work/stage9a-smoke"

# Stage 9B: bounded regular-file IPC reads and ordered terminal publication.
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage9BSmoke.swift -o "$work/stage9b-smoke"
"$work/stage9b-smoke"

# Stage 9C: foreground caption digest lease and channel ownership.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage9CSmoke.swift -o "$work/stage9c-smoke"
"$work/stage9c-smoke"

# Stage 9D: foreground native live renderer authorization and dual-child gate.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/MediaSubtitle.swift Tests/Build110Stage9DSmoke.swift -o "$work/stage9d-smoke"
"$work/stage9d-smoke"

# Stage 9E: live renderer owner, mailbox evidence and one-image cache.
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage9ESmoke.swift -o "$work/stage9e-smoke"
"$work/stage9e-smoke"

# Stage 9F: Apple worker lifecycle.
bash Tests/run-stage9f-smoke.sh

# Stage 9G: bounded JSON, SSE and reconnect lifecycle.
bash Tests/run-stage9g-smoke.sh

# Stage 9H: unseen pause identity and cloud revocation before each chunk.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage9HSmoke.swift -o "$work/stage9h-smoke"
"$work/stage9h-smoke"

# Stage 9I: Vision language selection and per-level capture budget.
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage9ISmoke.swift -o "$work/stage9i-smoke"
"$work/stage9i-smoke"

# Stage 9J: foreground offline handoff (mock Apple, production actions).
bash Tests/run-stage9j-smoke.sh

# Stage 9K: same deadline on event and timer paths.
bash Tests/run-stage9k-smoke.sh

# Stage 9L: retain one pre-return Apple candidate through a foreground change.
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage9LSmoke.swift -o "$work/stage9l-smoke"
"$work/stage9l-smoke"

# Stage 9M: coalesced language pack probes.
bash Tests/run-stage9m-smoke.sh

# Stage 9N: producer cue identity and consumer reply/render isolation.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage9NSmoke.swift -o "$work/stage9n-smoke"
"$work/stage9n-smoke"

# Stage 9O: identity-aware renderer and final enqueue boundary.
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage9OSmoke.swift -o "$work/stage9o-smoke"
"$work/stage9o-smoke"

# Stage 9P: cancel superseded OCR requests without releasing the active worker early.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage9PSmoke.swift -o "$work/stage9p-smoke"
"$work/stage9p-smoke"

# Stage 9Q: distinct decoded video frames and bounded evidence freshness.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage9QSmoke.swift -o "$work/stage9q-smoke"
"$work/stage9q-smoke"

# Stage 9R: bounded local video frame/OCR recovery and stale cue revocation.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage9RSmoke.swift -o "$work/stage9r-smoke"
"$work/stage9r-smoke"

# Stage 9S: independent local operation deadlines and stale caption revocation.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage9SSmoke.swift -o "$work/stage9s-smoke"
"$work/stage9s-smoke"

swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage9TSmoke.swift -o "$work/stage9t-smoke"
"$work/stage9t-smoke"

# Stage 9U: status-only real OCR coexistence device harness policy.
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage9USmoke.swift -o "$work/stage9u-smoke"
"$work/stage9u-smoke"

# Stage 9V: fixed bilingual test cue transport, not a translation engine.
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage9VSmoke.swift -o "$work/stage9v-smoke"
"$work/stage9v-smoke"

# Stage 9W: dynamic Apple PiP experiment (portable IPC and request gate only).
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage9WSmoke.swift -o "$work/stage9w-smoke"
"$work/stage9w-smoke"

# Stage 9X: multi-language pair and foreground pack authorization policy.
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage9XSmoke.swift -o "$work/stage9x-smoke"
"$work/stage9x-smoke"

# Stage 9Y: explicit cloud consent, host-only provider identity and request admission.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage9YSmoke.swift -o "$work/stage9y-smoke"
"$work/stage9y-smoke"

# Stage 9Z: dynamic PiP bounded repeat cache and cloud task admission.
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage9ZSmoke.swift -o "$work/stage9z-smoke"
"$work/stage9z-smoke"

# Stage 10A: completed playback transcript and source-time SRT export.
swiftc -swift-version 5 LinguaBridge/MediaSubtitle.swift Tests/Build110Stage10ASmoke.swift -o "$work/stage10a-smoke"
"$work/stage10a-smoke"

# Stage 10B: recover continuous short replies with contiguous speech evidence.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift Tests/Build110Stage10BSmoke.swift -o "$work/stage10b-smoke"
"$work/stage10b-smoke"

# Stage 10C: automatic bilingual direction policy (injected native hypotheses).
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift Tests/Build110Stage10CSmoke.swift -o "$work/stage10c-smoke"
"$work/stage10c-smoke"

# Stage 10D: complete adjacent live context, monotonic expiry and direction isolation.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift Tests/Build110Stage10DSmoke.swift -o "$work/stage10d-smoke"
"$work/stage10d-smoke"

# Stage 10E: advisory Italian/Chinese numeric fact comparison.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift Tests/Build110Stage10ESmoke.swift -o "$work/stage10e-smoke"
"$work/stage10e-smoke"

# Stage 10F: structured facts, bounded written-out amounts and address/ID comparison.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift Tests/Build110Stage10FSmoke.swift -o "$work/stage10f-smoke"
"$work/stage10f-smoke"

# Stage 10G: compositional EUR, measurements, clock and scoped polarity.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift Tests/Build110Stage10GSmoke.swift -o "$work/stage10g-smoke"
"$work/stage10g-smoke"

# Stage 10H: spoken decimals, directional scene glossaries and immutable snapshot.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift Tests/Build110Stage10HSmoke.swift -o "$work/stage10h-smoke"
"$work/stage10h-smoke"

# Stage 10I: bounded two-pair spoken context and request separation.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift Tests/Build110Stage10ISmoke.swift -o "$work/stage10i-smoke"
"$work/stage10i-smoke"

# Stage 10J: explicit source fact vs incomplete target label.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift Tests/Build110Stage10JSmoke.swift -o "$work/stage10j-smoke"
"$work/stage10j-smoke"

# Stage 10K: explicit Latin-script names and street fields.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift Tests/Build110Stage10KSmoke.swift -o "$work/stage10k-smoke"
"$work/stage10k-smoke"

# Stage 11D: one authorized presentation snapshot for video region captions.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage11DSmoke.swift -o "$work/stage11d-smoke"
"$work/stage11d-smoke"

# Stage 13A scoped spoken-language semantic review
bash Tests/run-stage13a-smoke.sh

# Stage 14F: updated translation quality, caches, and stability checks.
# Full 135-group regression is defined separately in stage14f-regression-plan.json.
for stage in 12a 12b 12c 13b 13c 13d 13e 13f 14a 14b 14c 14d 14e; do
  bash "Tests/run-stage${stage}-smoke.sh"
done
# Cluster B: keyboard credential binding, replacement safety, Google v2.
bash Tests/run-stage16x-keyboard-clusterb-smoke.sh

PYTHONDONTWRITEBYTECODE=1 python3 Tests/test-release-bundle.py
