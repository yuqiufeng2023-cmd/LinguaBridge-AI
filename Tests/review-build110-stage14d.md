# Stage 14D — non-streaming multi-provider completion validation
Base: complete Stage 14C archive; previous SHA-256 manifest checked before edits. No dependencies, version, signing or retry policy changes.

## References (independent implementation)
- https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create
- https://ai.google.dev/api/generate-content
- https://api-docs.deepseek.com/api/create-chat-completion
- https://platform.claude.com/docs/en/build-with-claude/handling-stop-reasons

## Scope
Non-streaming text responses: reject present but invalid completion markers (including null), mixed tool/non-text blocks, incomplete Responses messages, multiple or nonzero-index Chat/Gemini candidates. Responses legacy untyped text items and convenience output_text (only if structured output absent) remain supported. Missing finish markers remain permitted for legacy compatible gateways; present invalid markers are not. Claude reasoning and Gemini thought text are not returned. Gemini non-text payload fields are rejected even alongside text. Error messages are fixed, without response bodies. Existing streaming implementation, HTTP recovery policies, Apple Translation, realtime protocols, local endpoint restrictions and Google NMT unchanged. No guarantee that a missing completion marker means actual completion; stricter validation may reject unusual gateway payloads. DeepSeek is tested through generic Chat compatibility only. No live model or device test.

## Tests
35 mocked HTTP response fixtures (12 accepted, 23 rejected as singleFailure); original APISmoke passes; previously interrupted Stage 9G mock transport/controller passes. Initial test fixture incorrectly used public .example address in localChat; changed to permitted .local host, security guard unchanged. Parallel batch timed out after 9G; locked-controller and 14A have no completed exit records; 14B, stream-transport and portable review not completed. 25 production Swift files parsed; 56 shell scripts syntax checked; project and five plist/entitlement/privacy files passed plutil. No full historical rerun, SwiftPM rerun, Xcode/iOS SDK compilation, live API, real device or GitHub upload.
