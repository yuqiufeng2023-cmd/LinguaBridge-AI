# Build 110 · Consolidated 21 — reliability follow-up to Muse C19

2026-12-18 (Europe/Rome). Baseline C20 archive SHA-256:
`20a4d1e57dbd1cc8906b011754ef372c57b201918822e2f1e7956cb1e415da6f`.
No GitHub upload/dispatch, production compilation, signing, device or real API test.

## Code changes and limits

1. NEW-C19-L1 / U-07: keep C19 signed drift debt plus original absolute
   instantaneous 20ms and window 40ms limits. Add an independent unsigned
   long-window debt, charging only the portion of a timestamp discontinuity
   beyond 2ms; recover at 2ms/sec of valid observed audio with the existing
   fractional remainder. 150ms cap and overflow rejection apply to both debts.
   No reset of lifetime absolute deviation or warning. Moderate balanced
   deviations below allowance, or rare larger deviations that recover, can
   still continue intentionally. The allowance/recovery are engineering
   choices, not calibrated device measurements.
2. N-R1: record last timeout; reset the contiguous contention budget after
   a gap greater than 2s. Preserve 8 consecutive timeouts or 2s elapsed within
   a contiguous burst, and success reset. Nonfinite/backwards time fails closed.
   Sparse contention across gaps can continue but original host freshness
   and authorization bounds still apply.
3. N-R2: foreground feedback lock timeout suppresses the renderer's text
   without dropping its owner/translation authorization; next poll must
   revalidate and publish. Dynamic PiP returns false on only the typed timeout,
   so the existing enqueue caller clears raster/pages and flushes the image.
   Other failures retain cancellation/close. No fallback to unprotected display.
4. N-R3: detailed claim result reports claimed, already claimed, invalid,
   timeout and other failure; preserve legacy Bool wrapper. Claim mkdir errno
   captured immediately, existing claim must be real directory. Failed claim
   does not publish on an unowned session. Existing generation, stable
   lock inode, non-reclaim rules remain. Timeout still ends that start attempt,
   with precise retry instruction; no unbounded start retry.
5. N-R3/N-R5: pause attempts publication twice (0.5s maximum lock wait each)
   before returning, even if video callbacks stop; remaining frame retries
   have a 0.5s minimum interval and keep 0.1s frame lock wait. Success/resume/
   end clear pending state. Terminal attempts wait up to 1s for the lock,
   after local state is ended; original matching/monotonic/idempotent checks
   stay intact. On error-triggered termination surface a failed terminal
   write; normal system finish does not invoke ReplayKit failure callback.
   If a peer is suspended past the wait and callbacks stop, no terminal or
   pause publication guarantee; host stale-frame/12s lease fallback remains.
   These are bounded lock waits, not guarantees on file I/O or Vision latency.

## Tests

Existing planned Swift smoke/replay files now include:
- ConsolidatedLiveReliabilitySmoke: 3 rates × 2 polarities, balanced 19ms
  discontinuities and sparse recoverable pairs; previous 2h jitter,
  stable drift, short-window and sustained drift tests retained.
- Build110Consolidated7RegionSmoke: real cross-process contention,
  typed claim/feedback, recovery, invalid claim file/symlink, budget decay,
  pause retry cadence and longer bounded terminal publication.
- Build110Stage8GSmoke: wrong-owner suppression rejected, current display
  suppressed without owner loss, revalidated poll restores display.
- Stage11UReplayMocks: real SampleHandler + mailbox, fake ReplayKit/Vision,
  claim timeout message, held lock released during pause without video
  callbacks, resume, longer terminal attempt, no revival after finish.
  Timed-release cases require native/portable execution to establish scheduler
  behavior. Existing plan unchanged at 211 groups.

Actual local results: 127/127 Python engineering tests (53 release,
37 dependencies, 28 runner, 9 SDK), static dependency, plan matrix,
135 shell syntax and 12 Python syntax checks all exit 0. Extracted C7 source
guards pass. Independent Python integer model (not Swift execution) finds
C20 balanced traces uninterrupted for 1h, C21 rejects buffer 47 (~4.7s)
at all three rates/both polarities; sparse pairs and mild drift continue,
4 × 2h jitter runs preserve exact lifetime diagnostics, sustained drift
still rejects buffer 50. Contention model confirms isolated and contiguous
boundaries. Raw commands/logs and manifests in separate evidence ZIP.

Swift compiler and Xcode unavailable locally. Added native/portable Swift
cases are NOT compiled or run; do not report them as passed. Real callback
pause/finish scheduling, host render suppression and audio thresholds need
Xcode/TSan/device validation. C20 IPA gate intact; actual IPA remains untested.

## Remaining scope
E-01 mailbox plaintext, E-02 host heartbeat/total duration, N-1 fsync,
R-02 lifecycle registration/queue ordering, synchronous OCR and other
C19 findings untouched. Do not reduce permission/feedback protection or
claim closed; original 135-item tracker unchanged, release closure 0/135
under Muse's prior gate. Full 211 groups, 11 hosted XCTest, Keychain,
native compile, real IPA, App Group certificate verification, re-sign,
device/real APIs remain required.
