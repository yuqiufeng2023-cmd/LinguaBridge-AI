# Stage 8E native device validation (not yet executed)

Use a non-sensitive test video and a properly provisioned host + BroadcastOCR extension with matching App Group entitlements. Do not treat successful synthetic diagnostics as proof of background OCR or translation.

1. Open region capture → concurrent broadcast/PiP diagnostics. Do not authorize broadcast. Confirm the probe closes once the two-minute initial arming window expires while host code is scheduled; verify only the matching diagnostic config is revoked.
2. Start PiP, authorize the broadcast. Verify the label changes to video-frame received (not merely broadcast started), and the on-screen clock changes. Verify continued playback past two minutes.
3. Switch to a third-party player, verify the PiP clock and frame status independently. Record if iOS suspends the host or prevents concurrency. Do not infer frame delivery from a frozen image.
4. Stop the broadcast in Control Center. On the next scheduled check, expect immediate termination for a fresh stopped event, or termination when the frame lease expires. If the OS suspended the host, verify cleanup upon resumption.
5. Pause the PiP playback or intentionally interrupt capture; verify only genuine new callbacks refresh the lease. If video callbacks stop, expect termination after at most 12 seconds from the last frame while checks run. A system-paused host may not execute on schedule.
6. Close the preview rapidly during initialization and during the pending PiP start. Verify no late start, no reopened controller, and no diagnostic configuration left armed. Retry by opening a new diagnostic preview.
7. Test a new normal capture session after closing the probe. Verify diagnostic cleanup never removes a replacement config. Ordinary demo and real-caption preview must remain mutually exclusive with capture, and no real OCR text, image, audio, or credentials may enter diagnostic PiP.
8. Check both Apple and explicit cloud foreground region translation after exiting the probe. Confirm existing consent, language selection and cancellation behavior. Check no accidental impact on audio/video translation or interpreter features.
