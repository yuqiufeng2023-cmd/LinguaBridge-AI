#!/usr/bin/env python3
"""Fail-closed compile-only SDK probe for both iOS targets, before app build."""
import pathlib, re, subprocess, sys
ROOT = pathlib.Path(__file__).resolve().parents[1]

def run(*args):
    print('+', ' '.join(map(str, args)), flush=True)
    return subprocess.check_output(args, cwd=ROOT, text=True, stderr=subprocess.STDOUT).strip()

def check():
    versions = {}
    for sdk in ('iphoneos', 'iphonesimulator'):
        version = run('xcrun', '--sdk', sdk, '--show-sdk-version')
        if not re.fullmatch(r'\d+(?:\.\d+){0,2}', version) or int(version.split('.')[0]) < 18:
            raise ValueError(f'{sdk}: expected iOS SDK >= 18, got {version!r}')
        versions[sdk] = version
    if versions['iphoneos'] != versions['iphonesimulator']:
        raise ValueError(f'Mismatched device and simulator SDK versions: {versions}')
    for sdk, target in [('iphoneos', 'arm64-apple-ios18.0'), ('iphonesimulator', 'arm64-apple-ios18.0-simulator')]:
        sdk_path = run('xcrun', '--sdk', sdk, '--show-sdk-path')
        if not pathlib.Path(sdk_path).is_dir():
            raise ValueError(f'{sdk}: SDK directory unavailable: {sdk_path!r}')
        print(run('xcrun', '--sdk', sdk, 'swiftc', '--version'), flush=True)
        print(run('xcrun', '--sdk', sdk, 'swiftc', '-typecheck', '-swift-version', '5', '-target', target, '-sdk', sdk_path, 'Tests/Stage15ASDKProbe.swift'), flush=True)
    print('SDK contract typecheck passed for both targets; full project build and device checks still required.')

if __name__ == '__main__':
    try:
        check()
    except (OSError, ValueError, subprocess.CalledProcessError) as e:
        if isinstance(e, subprocess.CalledProcessError): print(e.output, file=sys.stderr)
        print(f'SDK preflight failed: {e}', file=sys.stderr)
        sys.exit(1)
