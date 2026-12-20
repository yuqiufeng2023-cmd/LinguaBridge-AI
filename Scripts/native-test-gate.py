#!/usr/bin/env python3
"""Fail closed if the hosted XCTest log does not prove the full source inventory ran."""
import argparse
import pathlib
import re
import sys

REQUIRED = frozenset({
    'testHostConnectsWindowScene', 'testCredentialTransactionMarkerInKeychain',
    'testMalformedCredentialTransactionFailsClosed', 'testQueuePreservesUnfinishedDirection',
    'testHeartbeatRejectsLateAndDuplicatePong', 'testStreamRejectsSplitFixtureCredential',
    'testOfflineSpeechPolicyCannotDowngrade', 'testProtectedJSONRejectedSavePreservesExistingValue',
    'testEncryptedBackupAuthenticatesPasswordAndPayload', 'testCredentialDurabilityBarrierOnNativeFilesystem',
    'testOrphanInventoryProtectsExistingCredentials',
})


def expected_names(source):
    # The hosted suite uses ordinary XCTest methods, including @MainActor methods.
    # Keep a named floor: simply deleting a required method cannot make the gate green.
    names = re.findall(r'(?m)^\s*(?:@[\w.]+\s+)*func\s+(test[A-Z]\w*)\s*\(\s*\)', source)
    if len(names) != len(set(names)) or not REQUIRED.issubset(names):
        raise ValueError('Missing or duplicate required hosted XCTest methods')
    # This gate currently knows the exact hosted suite; require explicit review
    # if another XCTest class is introduced rather than silently counting it.
    # Only ordinary single-suite Swift declarations are supported; source examples
    # containing test declarations can cause a conservative false rejection.
    if re.findall(r'(?m)^\s*(?:@[\w.]+\s+)*(?:final\s+)?class\s+(\w+)\s*:\s*XCTestCase\b', source) != ['ProductionModuleTests']:
        raise ValueError('Hosted XCTest class inventory changed')
    return frozenset(names)


def expected_tests(source):
    return len(expected_names(source))


def check_log(source, log):
    from collections import Counter
    names = expected_names(source)
    expected = len(names)
    # Match the exact XCTest case identity and status, not merely aggregate count.
    events = re.findall(r"(?m)^\s*Test Case '-\[([^ ]+) (test\w+)\]' (started|passed|failed|skipped)\b", log)
    wanted = Counter({('LinguaBridgeNativeTests.ProductionModuleTests', name): 1 for name in names})
    for status in ('started', 'passed'):
        found = Counter((suite, name) for suite, name, event in events if event == status)
        if found != wanted:
            raise ValueError(f'Native XCTest {status} inventory does not match expected methods')
    active = set()
    for suite, name, event in events:
        identity = (suite, name)
        if event == 'started':
            active.add(identity)
        elif event == 'passed':
            if identity not in active:
                raise ValueError('XCTest passed before its start record')
            active.remove(identity)
    if active:
        raise ValueError('Unfinished XCTest cases')
    if any(event in ('failed', 'skipped') for _, _, event in events):
        raise ValueError('Native XCTest case failed or skipped')
    # XCTest prints several nested-suite summaries. Require the final aggregate,
    # not just any successful line. Reject skipped tests as incomplete coverage.
    summaries = re.findall(r'(?m)^\s*Executed (\d+) tests?,\s*(?:(\d+) tests? skipped,\s*and\s*)?with (\d+) failures?\b[^\n]*', log)
    # Also handle XCTest's "Executed N tests, with S tests skipped and F failures" format.
    summary_lines = re.findall(r'(?m)^\s*Executed \d+ tests?,[^\n]*', log)
    if not summary_lines or len(summaries) != len(summary_lines):
        raise ValueError('Missing or unsupported XCTest execution summary (including skipped tests)')
    if any(int(skipped or 0) or int(failed) for _, skipped, failed in summaries):
        raise ValueError('XCTest contains skipped or failed tests')
    if int(summaries[-1][0]) != expected:
        raise ValueError(f'Expected {expected} hosted tests; final summary reports {summaries[-1][0]}')
    if not re.search(r'(?m)^\s*\*\* TEST SUCCEEDED \*\*\s*$', log):
        raise ValueError('Missing Xcode test success marker')
    return expected


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=pathlib.Path)
    parser.add_argument('log', type=pathlib.Path)
    args = parser.parse_args()
    try:
        count = check_log(args.source.read_text(), args.log.read_text())
    except (OSError, UnicodeError, ValueError) as error:
        print(f'ERROR: {error}', file=sys.stderr)
        return 1
    print(f'Native XCTest gate: {count} expected tests executed, none skipped or failed.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
