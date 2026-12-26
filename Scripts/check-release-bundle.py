#!/usr/bin/env python3
"""Check built bundle metadata, not signatures or App Store eligibility."""
import argparse
import pathlib
import plistlib


def require(condition, message):
    if not condition:
        raise ValueError(message)


def plist(path):
    with path.open('rb') as f:
        return plistlib.load(f)


EXPECTED_HOST_ID = "com.linguabridge.ai.interpreter"
EXPECTED_GROUP = "group.com.linguabridge.ai.interpreter"
EXPECTED_MINIMUM_OS = "18.0"

def validate(app, source_root, experimental=False):
    app = pathlib.Path(app)
    source_root = pathlib.Path(source_root)
    extension = app / 'PlugIns' / 'BroadcastOCR.appex'
    keyboard = app / 'PlugIns' / 'KeyboardExtension.appex'
    safari = app / 'PlugIns' / 'SafariExtension.appex'
    require(app.is_dir() and extension.is_dir() and keyboard.is_dir(), 'host app or embedded app extension missing')
    require({p.name for p in (app / 'PlugIns').iterdir() if p.name.endswith('.appex')} == {'BroadcastOCR.appex', 'KeyboardExtension.appex', 'SafariExtension.appex'}, 'unexpected embedded app extension set')
    group = None
    for name, bundle, kind in [('LinguaBridge', app, 'APPL'), ('BroadcastOCR', extension, 'XPC!'), ('KeyboardExtension', keyboard, 'XPC!')]:
        expected_name = 'Info-SCK-Experimental.plist' if name == 'LinguaBridge' and experimental else 'Info.plist'
        expected = plist(source_root / name / expected_name)
        actual = plist(bundle / 'Info.plist')
        for key in ('CFBundleShortVersionString', 'CFBundleVersion', 'CFBundlePackageType'):
            require(actual.get(key) == expected[key], f'{name}: incorrect {key}')
        require(actual['CFBundlePackageType'] == kind, f'{name}: wrong bundle kind')
        require(actual.get('MinimumOSVersion') == EXPECTED_MINIMUM_OS, f'{name}: unexpected minimum OS')
        require(actual.get('CFBundleIdentifier') == EXPECTED_HOST_ID + {'BroadcastOCR': '.BroadcastOCR', 'KeyboardExtension': '.KeyboardExtension'}.get(name, ''), f'{name}: unexpected bundle identifier')
        require(actual.get('UIBackgroundModes', []) == expected.get('UIBackgroundModes', []), f'{name}: unexpected background modes')
        require(actual.get('LinguaBridgeExperimentalScreenBackground') == expected.get('LinguaBridgeExperimentalScreenBackground'), f'{name}: unexpected experimental marker')
        for key in ('NSMicrophoneUsageDescription', 'NSSpeechRecognitionUsageDescription', 'NSCameraUsageDescription', 'NSPhotoLibraryUsageDescription', 'NSLocalNetworkUsageDescription', 'CFBundleURLTypes', 'NSAppTransportSecurity'):
            if key in expected:
                require(actual.get(key) == expected[key], f'{name}: missing or changed {key}')
        executable = actual.get('CFBundleExecutable')
        require(isinstance(executable, str) and executable not in ('', '.', '..') and '/' not in executable
                and (bundle / executable).is_file() and not (bundle / executable).is_symlink() and (bundle / executable).stat().st_size > 0,
                f'{name}: executable missing or invalid')
        current_group = actual.get('RegionCaptureGroup')
        require(isinstance(current_group, str) and current_group.startswith('group.') and '$(' not in current_group,
                f'{name}: unresolved App Group')
        if group is None:
            group = current_group
        require(current_group == group == EXPECTED_GROUP, 'App Group mismatch or differs from reviewed identifier')
        require(plist(bundle / 'PrivacyInfo.xcprivacy') == plist(source_root / name / 'PrivacyInfo.xcprivacy'),
                f'{name}: missing or mismatched privacy manifest')
    # Safari web extension is useless without its web resources; a missing
    # Resources build phase once shipped an appex Safari would not list.
    for name in ('manifest.json', 'content.js', 'background.js', 'popup.html',
                 'popup.js', 'popup.css', 'icon.svg'):
        bundled = safari / name
        require(bundled.is_file() and bundled.stat().st_size > 0
                and bundled.read_bytes() == (source_root / 'SafariExtension' / 'Resources' / name).read_bytes(),
                f'safari extension resource missing or differs: {name}')
    require(plist(safari / 'PrivacyInfo.xcprivacy') == plist(source_root / 'SafariExtension' / 'PrivacyInfo.xcprivacy'),
            'safari extension: missing or mismatched privacy manifest')
    safari_info = plist(safari / 'Info.plist')
    require(safari_info.get('CFBundleIdentifier') == EXPECTED_HOST_ID + '.SafariExtension',
            'safari extension: unexpected bundle identifier')
    require((safari / 'SafariExtension').is_file() and (safari / 'SafariExtension').stat().st_size > 0,
            'safari extension: executable missing or invalid')
    require((app / 'ThirdPartyNotices.txt').is_file() and (app / 'ThirdPartyNotices.txt').read_bytes() == (source_root / 'LinguaBridge' / 'ThirdPartyNotices.txt').read_bytes(), 'Third-party notices missing or changed')
    host = plist(app / 'Info.plist')
    child = plist(extension / 'Info.plist')
    host_id = host.get('CFBundleIdentifier', '')
    require(isinstance(host_id, str) and host_id and '$(' not in host_id and
            child.get('CFBundleIdentifier') == host_id + '.BroadcastOCR', 'embedded bundle identifier mismatch')
    expected_ext = plist(source_root / 'BroadcastOCR' / 'Info.plist')['NSExtension']
    actual_ext = child.get('NSExtension', {})
    for key in ('NSExtensionPointIdentifier', 'RPBroadcastProcessMode'):
        require(actual_ext.get(key) == expected_ext[key], f'extension: incorrect {key}')
    principal = actual_ext.get('NSExtensionPrincipalClass', '')
    require(isinstance(principal, str) and principal == 'BroadcastOCR.SampleHandler' and '$(' not in principal,
            'extension: principal class unresolved')
    keyboard_info = plist(keyboard / 'Info.plist')
    require(keyboard_info.get('CFBundleIdentifier') == host_id + '.KeyboardExtension', 'embedded keyboard bundle identifier mismatch')
    expected_kb = plist(source_root / 'KeyboardExtension' / 'Info.plist')['NSExtension']
    actual_kb = keyboard_info.get('NSExtension', {})
    require(actual_kb.get('NSExtensionPointIdentifier') == expected_kb['NSExtensionPointIdentifier'] == 'com.apple.keyboard-service', 'keyboard: incorrect extension point')
    kb_principal = actual_kb.get('NSExtensionPrincipalClass', '')
    require(isinstance(kb_principal, str) and kb_principal == 'KeyboardExtension.KeyboardViewController' and '$(' not in kb_principal,
            'keyboard: principal class unresolved')
    require(actual_kb.get('NSExtensionAttributes') == expected_kb['NSExtensionAttributes'], 'keyboard: extension attributes differ')
    require(actual_kb['NSExtensionAttributes'].get('RequestsOpenAccess') is True
            and actual_kb['NSExtensionAttributes'].get('IsASCIICapable') is False
            and actual_kb['NSExtensionAttributes'].get('PrefersRightToLeft') is False
            and actual_kb['NSExtensionAttributes'].get('PrimaryLanguage') == 'zh-Hans', 'keyboard: reviewed attributes changed')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', type=pathlib.Path)
    parser.add_argument('--source-root', type=pathlib.Path, default=pathlib.Path(__file__).resolve().parents[1])
    parser.add_argument('--experimental', action='store_true', help='Validate explicit SCK experimental host, not ordinary release')
    args = parser.parse_args()
    try:
        validate(args.app, args.source_root, experimental=args.experimental)
    except (OSError, ValueError, KeyError, TypeError, plistlib.InvalidFileException) as exc:
        parser.exit(1, f'ERROR bundle validation: {exc}\n')
    print(f'PASS bundle structure and metadata: {args.app} (not signature validation)')


if __name__ == '__main__':
    main()
