# Build 110 Stage 8M — foreground translation consent and provider identity

Baseline: complete Stage 8L archive, recovered from Library. No change to version, build number, project targets, entitlements, audio/video pipelines or capture duration. No GitHub write or native build.

## Findings and changes
- Pending cloud approval is revoked if an observed capture state becomes non-live (including orientation mismatch, unavailable or overlay detection), the resolved engine changes or disappears, or the host leaves foreground. A later fresh frame cannot restore a revoked approval. Active translation retains its earlier behavior on temporary non-running frames; pauses and stale capture still cancel it.
- Dialog actions are bound to a unique pending ticket; an obsolete action cannot approve or cancel a replacement ticket. Confirmation displays the selected engine/model. Explicit cancel and new attempts clear pending state; a dismissed dialog cannot strand the UI (explicit clear and re-request available). Native SwiftUI presentation ordering still needs a device test.
- Engine selection changes during an active run invalidate the run. Resolve and compare the complete configured engine before sending and after a response, including changes behind the current-provider alias. No silent fallback. A request already transmitted cannot be recalled, and changes between polls that return to the exact same configuration are not observable.
- Pure authorization predicates are used by the host and covered by the new smoke group. No key material stored in a ticket. Existing provider credential lookup and routing unchanged.

## Verification
New 8M fixture passed with matching/nonmatching/nil ticket, 16 engine/live/foreground combinations, Apple selection, and all six capture states. Adjacent 8F–8L groups passed before the final ticket addition. Final 8M rerun and syntax parse of all 25 production Swift files passed; smoke script shell syntax passed. See build110-stage8m-test.log. Stage 8L previously recorded all 38 groups and 8 XCTest cases passing; those results are historical, not a complete Stage 8M rerun.

## Remaining gate
Native Apple SDK typecheck, Xcode build, signing and iPhone validation still required. Test outside dialog dismissal, confirm/cancel ordering, old ticket, orientation changes, provider edits/removal, foreground changes, and no new cloud request after revocation. Test original Stage 8K/8L device checklist. Do not enable actual concurrent OCR/PiP or background translation without device validation.
