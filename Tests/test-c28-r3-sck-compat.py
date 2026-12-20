#!/usr/bin/env python3
"""C28-R3 source guards for real iOS device / simulator SDK differences.

This is not a substitute for the two Xcode builds or physical-device testing.
"""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
PROBE = (ROOT / 'LinguaBridge/RegionNativeCaptureProbe.swift').read_text()
VIEW = (ROOT / 'LinguaBridge/RegionCaptureView.swift').read_text()
BUILD = (ROOT / 'Scripts/build-ios.sh').read_text()

def check(probe, view, build):
    for member in ('maximumStreamCount', 'allowedPickerModes', 'allowsChangingSelectedContent',
                   'captureMicrophone', 'queueDepth', 'minimumFrameInterval'):
        assert '.' + member not in probe, member
    assert '#if os(iOS) && !targetEnvironment(simulator) && LINGUABRIDGE_SCK_PROBE && !canImport(ScreenCaptureKit)' in probe
    assert '#if os(iOS) && !targetEnvironment(simulator) && canImport(ScreenCaptureKit) && LINGUABRIDGE_SCK_PROBE\nimport ScreenCaptureKit' in probe
    assert view.count('#if !targetEnvironment(simulator) && canImport(ScreenCaptureKit) && LINGUABRIDGE_SCK_PROBE') == 2
    assert '#elseif targetEnvironment(simulator) && LINGUABRIDGE_SCK_PROBE' in view
    assert 'picker.present()' in probe and 'presentForCurrentApplication' not in probe
    assert 'config.showsCameraControl = false; config.showsMicrophoneControl = false' in probe
    selected = probe.split('fileprivate func selected(_ id: UUID, filter: SCContentFilter)', 1)[1].split('func stopAndTranslate()', 1)[0]
    guard = 'guard RegionNativeCaptureAdmission.permits(microphoneEnabled: filter.isMicrophoneEnabled,\n      cameraEnabled: filter.isCameraEnabled) else {'
    assert guard in selected
    assert selected.index(guard) < selected.index('guard lifecycle.selected(id)') < selected.index('let candidate = SCStream(')
    assert 'stop(); status = ' in selected.split(guard, 1)[1].split('guard lifecycle.selected(id)', 1)[0]
    assert '!microphoneEnabled && !cameraEnabled' in probe
    assert 'config.capturesAudio = false' in selected and probe.count('addStreamOutput(') == 1 and 'type: .screen' in selected
    assert 'guard lifecycle.ticket == id, lifecycle.phase == .picking' in selected
    assert 'if stream != nil { invalidate() }' in probe
    assert 'static let interval: TimeInterval = 0.75' in probe
    assert 'guard active, inFlight == nil else' in probe and 'guard let ticket = policy.reserve' in probe
    assert 'RegionNativeOCRPolicy.crop(' in probe and 'RegionBroadcastRasterBudget.allows(' in probe
    assert 'let sampleQueue = DispatchQueue(' in probe and 'sampleHandlerQueue: sampleQueue' in selected
    assert 'if let savedPickerConfiguration { picker.defaultConfiguration = savedPickerConfiguration }' in probe
    assert 'picker.isActive = pickerWasActive' in probe
    assert '-sdk iphoneos' in build and '-sdk iphonesimulator' in build
    assert build.count('"${mode_flags[@]}" build') == 2
    assert build.count('"${bundle_flags[@]}" 2>&1') == 2
    assert 'LINGUABRIDGE_EXPERIMENTAL_SWIFT_CONDITIONS=LINGUABRIDGE_SCK_PROBE' in build
    assert 'if [[ $sim -ne 0 || $device -ne 0 ]]' in build
    assert 'No IPA generated' in build

class CompatibilityTests(unittest.TestCase):
    def test_source_and_both_build_gates(self):
        check(PROBE, VIEW, BUILD)

    def test_rejects_reintroduced_unavailable_api(self):
        for member in ('maximumStreamCount', 'allowedPickerModes', 'allowsChangingSelectedContent',
                       'captureMicrophone', 'queueDepth', 'minimumFrameInterval'):
            with self.subTest(member=member), self.assertRaises(AssertionError):
                check(PROBE + '\nconfig.' + member + ' = 1\n', VIEW, BUILD)

    def test_rejects_privacy_and_simulator_gate_regressions(self):
        for source, old, new in [
            ('probe', '!microphoneEnabled && !cameraEnabled', 'true'),
            ('probe', 'config.capturesAudio = false', 'config.capturesAudio = true'),
            ('probe', 'config.showsMicrophoneControl = false', 'config.showsMicrophoneControl = true'),
            ('probe', 'cameraEnabled: filter.isCameraEnabled', 'cameraEnabled: false'),
            ('probe', 'if stream != nil { invalidate() }', 'if stream != nil { }'),
            ('probe', 'picker.present()', 'picker.presentForCurrentApplication()'),
            ('probe', '&& !targetEnvironment(simulator)', ''),
            ('view', '!targetEnvironment(simulator) && ', ''),
            ('build', 'if [[ $sim -ne 0 || $device -ne 0 ]]', 'if [[ $device -ne 0 ]]'),
        ]:
            with self.subTest(source=source, old=old), self.assertRaises(AssertionError):
                values = {'probe': PROBE, 'view': VIEW, 'build': BUILD}
                values[source] = values[source].replace(old, new)
                check(values['probe'], values['view'], values['build'])

if __name__ == '__main__':
    unittest.main()
