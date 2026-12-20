#!/usr/bin/env python3
"""R3 §6 (cluster D6a) source guards: keyboard revocation barriers.

Pins the host wiring that portable logic cannot exercise: a failed
manifest write is never ignored, at least one persistent refusal
barrier must verifiably land before revocation counts as complete,
manifest failures are recorded persistently, cleanup targets old
manifest / ever-mirrored / pending provider IDs (not only the
current provider list), and a barrier-less revocation surfaces a
visible error with a scheduled retry.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
failures = []


def check(condition, name):
    print(("ok - " if condition else "FAIL - ") + name)
    if not condition:
        failures.append(name)


app = (ROOT / "LinguaBridge/LinguaBridgeApp.swift").read_text(encoding="utf-8")

check("_ = Self.writeKeyboardManifest" not in app,
      "R3D6A manifest write result is never discarded")
check("R3D6A-POLICY-BEGIN" in app and "R3D6A-POLICY-END" in app
      and "KeyboardRevocationBarrierPolicy" in app,
      "R3D6A production barrier policy exists between extraction markers")
check("keyboardRevocationFailure" in app,
      "R3D6A manifest write failure has a persistent record")
check("keyboardPendingRevocation" in app,
      "R3D6A incomplete revocation is persisted for retry")
check("keyboardEverMirroredProviderIDs" in app,
      "R3D6A ever-mirrored provider IDs are persisted")
check("keyboardAuthorizationRevokedGeneration" in app,
      "R3D6A shared-defaults refusal marker is written")
check("providerIDs" in app,
      "R3D6A manifest carries provider IDs for old-ID cleanup")

revoke = re.search(r"func revokeKeyboardSharedAuthorization\(.*?\n  \}", app, re.S)
check(revoke is not None, "R3D6A revoke helper exists")
if revoke:
    body = revoke.group(0)
    check("cleanupTargets" in body,
          "R3D6A revoke cleans the union of historical provider IDs")
    check("manifestBarrierVerified" in body and "readKeyboardManifest" in body,
          "R3D6A revoke verifies the manifest barrier by readback")
    check("sharedDefaultsBarrierVerified" in body,
          "R3D6A revoke verifies the shared-defaults barrier")
    check("mirrorBarrierVerified" in body,
          "R3D6A revoke verifies the mirror tombstone barrier")
    check("revocationComplete" in body,
          "R3D6A revoke completion requires a landed barrier")
    check("requiresVisibleErrorAndRetry" in body and "configurationError" in body,
          "R3D6A barrier-less revocation surfaces a visible error")
    check("shouldPersistManifestFailure" in body,
          "R3D6A revoke persists the manifest failure record")

retry = re.search(r"func retryPendingMirrorRevocations\(\) \{(.*?)\n  \}", app, re.S)
check(retry is not None, "R3D6A mirror-revocation retry exists")
if retry:
    body = retry.group(1)
    check("providers.filter" not in body,
          "R3D6A retry no longer filters pending IDs by the current provider list")
    check("remainingPendingIDs" in body,
          "R3D6A retry preserves unresolved pending IDs")

sync = re.search(r"func syncKeyboardSharedConfig\(\) \{(.*?)\n  \}", app, re.S)
check(sync is not None, "R3D6A sync exists")
if sync:
    body = sync.group(1)
    check("keyboardPendingRevocation" in body or "retryPendingKeyboardRevocation" in body,
          "R3D6A sync retries a persisted incomplete revocation")
    check("keyboardEverMirroredProviderIDs" in body or "recordEverMirrored" in body,
          "R3D6A publish records ever-mirrored provider IDs")

if failures:
    print(f"test-r3d6a-revocation-barrier: {len(failures)} failure(s)")
    sys.exit(1)
print("test-r3d6a-revocation-barrier: all checks passed")
