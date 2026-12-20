# Build110 Stage16E-4 — Region engine and language linkage

Baseline: Stage16E3 review ZIP; 780 prior manifest entries verified before editing. All baseline source, configuration, test and documentation files retained. Three generated Python bytecode cache files from the prior archive are excluded (not project source). No native Xcode build, signing, actual vendor request, or GitHub upload.

## Production changes
- `RegionCaptureView.swift` and `ScreenshotTools.swift`: the broadcast host now reads the same region language and engine AppStorage keys as the screen region page. Default engine follows that region setting; the previous independent broadcast engine key/value remains available when the new follow toggle is off. This intentionally changes the default for existing installs that have not chosen the new toggle. The dynamic PiP follows the *effective broadcast engine* (which may be explicitly overridden) and the region language pair by default, with its old explicit independent controls retained. No implicit paid request; the existing cloud consent dialog remains mandatory.
- `API.swift`: pure selection/eligibility helpers, rejecting deleted/edited provider identities, known non-text models, empty models, non-HTTPS and localChat for dynamic PiP. Ordinary foreground local support unchanged. Native KeyStore gains a read accessor distinguishing absent from inaccessible or invalid; region authorizations fail closed on inaccessible or invalid credentials.
- `RegionCaptureChannel.swift`: pack tickets may receive an unavailable selected pair, so an unsupported inherited pair cannot authorize an older pack check. Existing legacy mailbox compatibility remains unchanged. Dynamic PiP remains limited to six Latin-script source languages and two Chinese targets (12 combinations); no automatic language substitution. Apple direct sessions still require iOS 26+ and installed packs. Cloud mode still requires explicit separate consent and never falls back to another provider.
- Foreground active authorization now binds actual provider, source and target, key and preference snapshot before request and publish/display. Target is bound to the pending consent; source/target changes clear pending approval, stop the ordinary capture configuration, or dismiss the active probe. Dynamic config is checked against current pair and selected engine at preparation and renderer authorization; the existing PiP driver retains current cue and lease checks. Cloud credentials and settings remain host-memory-only, not sent to OCR extension.
- CI includes the new test runner. No new dependency. Keychain access frequency and SwiftUI propagation timing require device verification; conservative checks may revoke a caption if the native vault becomes inaccessible.

## Executed tests
- Stage16E4: 1,820 direct production policy assertions, 40 extracted production host predicate assertions with mock UI storage and mock Keychain, 18 static integration checks. Initial test fixture attempted mutation of immutable config ID; fixed the fixture and reran successfully. Native Keychain branch not executed on Linux.
- Stage9X: 12 pair mailbox roundtrips and 20,000 pack ticket transitions passed.
- Stage9Y: 20,000 authorization identity rounds, actual temporary mailbox, mock URLProtocol OpenAI/Gemini/DeepSeek response and revocation tests passed. No actual provider requests.
- Stage8M: full engine identity and six capture states passed.
- Stage16E3: 12,000 style assertions and 10 wiring checks passed. Stage16E2: 13,617 retirement assertions and 10 wiring checks passed.
- Build dependency, SDK preflight and release bundle Python suites: 16 + 9 + 20 = 45 tests passed. All 25 production Swift files parsed. These are not a full native typecheck or Xcode build.

## Sources
- https://developer.apple.com/documentation/swiftui/appstorage
- https://developer.apple.com/documentation/translation/languageavailability
- https://developer.apple.com/documentation/translation/translationsession

## Remaining
Native UI setting propagation, Keychain access latency, actual language-pack availability, system PiP lifecycle and cloud endpoints are unverified. Wider dynamic language combinations, background process limits, capture API migration and OCR performance remain open. Other screen/media output attribution remains in the audit tracker. No blanket closure of all Muse findings. Next: Stage16E5 cross-application and OS compatibility.
