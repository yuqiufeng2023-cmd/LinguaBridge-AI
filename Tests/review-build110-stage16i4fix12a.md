# LinguaBridge AI v0.9.11 Build 110 — Stage16I4Fix12A

## Scope and finding
Original 135-entry tracker retained byte-for-byte; this is a targeted re-review of F-07 and B-17 (Keychain error propagation), not closure of all 135 entries. Fix11E baseline manifest verified before editing. Original `KeyStore.get` collapsed absent, inaccessible and invalid into an empty String. 15 call sites used the lossy lookup across seven production callers; a keyless local HTTP/HTTPS endpoint could pass authentication when the vault was inaccessible, and a cached keyless region session could match that empty value. This is a source-confirmed policy defect, not an observed native Keychain incident.

## Patch
- API.swift: remove lossy accessor; add throwing `requireAvailableKey`, with portable `CredentialAccess.require` implementation; retain `availableKey`: nil for invalid/inaccessible, empty for genuinely absent. `canAuthenticate` and `RegionCloudConfiguration.matches` now reject nil explicitly. Existing empty-key local endpoint policy preserved.
- Direct requests in LiveCameraScanner, LinguaBridgeApp (text and interpreter), ScreenshotTools and Live typed translation use the throwing accessor. Live session validates stored realtime and, when needed, text credentials before launching or altering transcript. Early handoff cleanup retained.
- Extras comparison availability and RegionCaptureView per-part authorization/replacement checks use optional lookup without collapsing nil. Settings network test checks stored credential before entering busy state. Explicitly entered test credentials retain existing behavior; no new API request, retry, secret logging or persisted state added.
- Reference: Apple, Searching for keychain items (distinguishes errSecItemNotFound from other errors), https://developer.apple.com/documentation/security/searching-for-keychain-items ; Apple Developer Forums, SecItem: Pitfalls and Best Practices, https://developer.apple.com/forums/thread/724013 . Independent Swift patch.

## Verification
- 18 focused production policy assertions, strict concurrency complete and warnings-as-errors, passed; 10 static wiring checks passed. Includes nil, genuine empty, stored key, HTTP/TLS/cloud policy and cached authorization mismatch.
- Three targeted historical suites exit 0: 16E4 (40 extracted host predicates + 1820 assertions + 18 integration checks); 16G1 (515 assertions + 17 checks); Fix11E (20000 assertions + 12 checks). Logs in Tests/stage16i4fix12a-evidence.
- 26 production Swift frontend parse checks passed; this does not typecheck Apple SDK paths. New focused suite wired to CI. No GitHub upload.
- F-07/B-17 partially addressed; real Keychain access, orphan recovery/cleanup and usage cancellation still pending, as are all remaining tracker items, full 176 post-fix suites, native Xcode compilation and device tests. No claim of complete cross-store protection: explicit new keys, active network requests and other existing authorization policies remain unchanged.
