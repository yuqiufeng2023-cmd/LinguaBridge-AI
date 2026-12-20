#!/usr/bin/env python3
"""R2-03 source guards: host revocation wiring and keyboard fresh-read paths.

These guards pin the wiring that portable Swift logic cannot exercise:
the main app must write the authorization manifest (the security
boundary) before notifying and deleting mirrors whenever it enters an
untrusted configuration state, and the keyboard must re-read the
latest manifest before sending and before applying or copying a
result.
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


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


app = read("LinguaBridge/LinguaBridgeApp.swift")
api = read("LinguaBridge/API.swift")
vc = read("KeyboardExtension/KeyboardViewController.swift")
client = read("KeyboardExtension/KeyboardTranslationClient.swift")
core = read("KeyboardExtension/KeyboardCore.swift")

# Host: sync revokes instead of silently returning when untrusted.
sync = re.search(r"func syncKeyboardSharedConfig\(\) \{(.*?)\n  \}", app, re.S)
check(sync is not None, "R2-03 syncKeyboardSharedConfig exists")
if sync:
    body = sync.group(1)
    check("revokeKeyboardSharedAuthorization" in body,
          "R2-03 sync revokes shared authorization when configuration is untrusted")
    check(body.index("revokeKeyboardSharedAuthorization") < body.index("remirrorAllKeys"),
          "R2-03 revocation happens before any republish attempt")
    check("authGeneration" in body,
          "R2-03 publish carries a monotonic authorization generation")
    check("writeKeyboardManifest" in body,
          "R2-03 publish writes the authorization manifest")
    check("retryPendingMirrorRevocations" in body,
          "R2-03 sync retries failed mirror deletions")

# Host: manifest is a separate App Group file, atomically written,
# with a private monotonic counter.
check("credential-auth.json" in app and "credential-auth.json" in core,
      "R2-03 manifest file name agrees between host and keyboard")
check(".atomic" in app, "R2-03 manifest write is atomic")
check("keyboardAuthGenerationCounter" in app and "max(counter, manifestGeneration) + 1" in app,
      "R2-03 generation counter only increases")

# Host: revocation order is manifest -> notify -> mirror deletion.
revoke = re.search(r"func revokeKeyboardSharedAuthorization\(.*?\n  \}", app, re.S)
check(revoke is not None, "R2-03 revoke helper exists")
if revoke:
    body = revoke.group(0)
    check(body.index("writeKeyboardManifest") < body.index("postKeyboardAuthorizationChanged")
          < body.index("revokeAllMirrors"),
          "R2-03 revoke order: manifest, notification, mirror deletion")
    check("revokedThroughGeneration" in body and '"revoked"' in body,
          "R2-03 revoke marks generations revoked in the manifest")
    check('removeObject(forKey: "keyboardProviderJSON")' in body,
          "R2-03 revoke clears the shared provider JSON")
    check("keyboardPendingMirrorRevocations" in body,
          "R2-03 revoke records mirror-deletion failures for retry")

# Host: every entry into the untrusted state reaches revocation, and
# a successful retry republishes.
check(app.count("unreadableKeys.insert(ConfigurationSnapshot.key)") >= 3,
      "R2-03 untrusted-state entry points still marked")
retry = re.search(r"func retryUnreadableConfiguration\(\) \{(.*?)\n  \}", app, re.S)
check(retry is not None and "syncKeyboardSharedConfig()" in retry.group(1),
      "R2-03 successful retry republishes keyboard authorization")

# KeyStore: mirrors are self-describing (generation + fingerprint);
# revocation retries deletion, then overwrites a tombstone, and
# reports OSStatus failures. The manifest, not deletion, is the
# authority.
check("static func revokeAllMirrors" in api and "-> [UUID: OSStatus]" in api,
      "R2-03 KeyStore revoke reports OSStatus failures")
check('"revoked"' in api and "Tombstone" in api,
      "R2-03 failed deletion falls back to a tombstone overwrite")
check("generation: generation" in api and "fingerprint: fingerprint" in api,
      "R2-03 mirrors carry generation and fingerprint")
check("remirrorAllKeys(providers: [Provider], generation: Int)" in api,
      "R2-03 remirror is generation-bound")

# Keyboard: manifest read, rollback persistence and recheck points.
check("KeyboardAuthorizationStore" in client and "credential-auth.json" not in client,
      "R2-03 keyboard reads the manifest through the authorization store")
check("highestSeenGeneration" in core and "highestRevokedThrough" in core,
      "R2-03 keyboard persists highest observed generations")
check("KeyboardAuthorizationStore.decision" in vc,
      "R2-03 keyboard send path checks fresh authorization")
check("authorizationRevoked" in client,
      "R2-03 client surfaces revoked authorization error")
check("401" in client and "decision(cached: config)" in client,
      "R2-03 client re-checks authorization after 401/403")
check("CFNotificationCenterGetDarwinNotifyCenter" in vc
      and "authorizationDidChange" in vc,
      "R2-03 keyboard re-reads authorization on Darwin notification")
check("com.linguabridge.ai.credentialAuthChanged" in app
      and "com.linguabridge.ai.credentialAuthChanged" in core,
      "R2-03 Darwin notification name agrees between host and keyboard")

# Keyboard: completion, replace and copy all re-validate the result.
check(vc.count("resultIsCurrent") >= 2 and vc.count("pendingResultIsCurrent()") >= 3,
      "R2-03 completion, replace and copy re-validate result authorization")
copy_body = re.search(r"@objc private func copyTapped\(\) \{(.*?)\n  \}", vc, re.S)
check(copy_body is not None and "pendingResultIsCurrent()" in copy_body.group(1)
      and "hasFullAccess" in copy_body.group(1),
      "R2-03 copy validates authorization and Full Access")

# Core: generation is part of the fingerprint; manifest binds digest
# and fingerprint; legacy JSON without a generation fails closed.
fp = re.search(r"static func providerFingerprint.*?\n  \}", core, re.S)
check(fp is not None and "authGeneration" in fp.group(0),
      "R2-03 fingerprint includes authorization generation")
check("configDigest" in core and "credentialFingerprint" in core,
      "R2-03 manifest binds config digest and credential fingerprint")
check("revokedThroughGeneration" in core and "credentialState" in core,
      "R2-03 manifest carries revoked-through and credential state")

# Language-menu operations must not revoke: they never touch shared keys.
for fn in ("selectSource", "selectTarget", "swapLanguages"):
    body = re.search(rf"func {fn}\(.*?\{{\n(.*?)\n  \}}", vc, re.S)
    check(body is not None and "Revoked" not in body.group(1)
          and "keyboardProviderJSON" not in body.group(1),
          f"R2-03 {fn} does not revoke authorization")

if failures:
    print(f"test-r2-keyboard-revocation: {len(failures)} failure(s)")
    sys.exit(1)
print("test-r2-keyboard-revocation: all checks passed")
