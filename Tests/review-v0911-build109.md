# LinguaBridge AI v0.9.11 Build 109 — targeted fixes

Base: LinguaBridge_AI_v0.9.11_Build108.zip. No GitHub upload or native build performed.

## Changes
- BUG-108-01: multipart translation preserves `.pause` when wrapping AppError; `.retry` and other failures remain `.singleFailure` to avoid automatic replay of already billed parts. Cancellation handling is unchanged.
- BUG-108-02: moved the live credential provider predicate to `LiveBackend.acceptsCredentialProvider` so it can be tested directly. Only hostname comparison is now case-insensitive. HTTPS, official host equality, port 443, encoded path and provider mode constraints remain unchanged.
- Build number 109, marketing version unchanged at 0.9.11. No changes to VAD, PCM, segmentation, ASR language policy, retry delay or reconnect strategy. No new UI or manual sentence retry.

## Verification (Swift 6.2.1 Linux, Swift 5 source mode)
- 17/17 production Swift files passed `swiftc -frontend -parse` (syntax only).
- All ten smoke groups passed in separate runs: API, Live, Usage, History, Polish, Backup, LockedController, SpeechController, Feature103 and StreamTransport.
- Portable XCTest: 8 tests, zero failures.
- Added live controller scenarios: six permanent HTTP statuses (400, 401, 402, 403, 404, 429), each failing on first or second multipart request; confirm circuit pauses, later queued utterance sends no request, and source captions remain. A second-part 503 confirms no replay and successful next utterance. This exercises the production controller and API with mock platform and HTTP fixtures.
- Added six streaming/non-streaming multipart cases (quota, delayed rate limit, explicit temporary rate limit). Fixture adapter only, not native AsyncBytes. Initial test compilation failed due to ambiguous closure inference; explicit closure assignment corrected it and the entire stream smoke group passed on rerun.
- Added 21 positive/negative credential-source assertions directly against the shared production predicate (mixed-case official hosts, invalid host/scheme/port/path/mode/credentials/query). Existing security constraints remain in place.

## Not verified
Apple SDK type checking, native Xcode compilation/signing, installation, real iPhone ASR and NaturalLanguage, WebRTC VAD, live API latency/charges, network disconnect/reconnect, and UI operation remain unverified. Run Italian/Chinese bidirectional device checks before release. Gemini's prior truncated audit did not cover all files; export text is now split into smaller volumes.
