#!/usr/bin/env python3
"""Resume capability tests for run-stage13f-regression.py.

Scenarios:
1. Interruption: a run that lost its last group's artifacts resumes by
   reusing validated results and rerunning only the missing group.
2. Tamper: a group result whose log RESULT record no longer matches is
   refused reuse and rerun.
3. Binding mismatch: a prior run.json whose git_head differs refuses
   resume entirely (no group reruns).
4. Long groups (stage16x/cluster names) run in the serial phase after
   the parallel pool.
"""
import json, pathlib, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
RUNNER = ROOT / 'Tests/run-stage13f-regression.py'
failures = []

def check(condition, label):
    print(('PASS ' if condition else 'FAIL ') + label)
    if not condition:
        failures.append(label)

def counter_command(path):
    return ['python3', '-c',
            f"import pathlib; p=pathlib.Path({str(path)!r}); "
            f"p.write_text(str(int(p.read_text())+1) if p.exists() else '1')"]

def run_runner(out, plan, resume=False):
    cmd = [sys.executable, str(RUNNER), '--plan', str(plan), '--out', str(out), '--jobs', '2']
    if resume:
        cmd.append('--resume')
    return subprocess.run(cmd, capture_output=True, text=True, timeout=300)

def count(path):
    return int(path.read_text()) if path.exists() else 0

with tempfile.TemporaryDirectory(prefix='lb-resume-test-') as tmp:
    tmp = pathlib.Path(tmp)
    counters = {name: tmp / f'{name}.count' for name in ('g1', 'g2', 'g3', 'run-stage16x-fake-smoke')}
    plan = {name: counter_command(path) for name, path in counters.items()}
    plan_path = tmp / 'plan.json'
    plan_path.write_text(json.dumps(plan))
    out = tmp / 'evidence'

    first = run_runner(out, plan_path)
    check(first.returncode == 0, 'initial run passes')
    check(all(count(p) == 1 for p in counters.values()), 'initial run: every group ran once')
    lines = [json.loads(line) for line in first.stdout.splitlines() if line.startswith('{')]
    check(lines and lines[-1]['name'] == 'run-stage16x-fake-smoke',
          'long group runs in serial phase last')

    # Simulate an interruption that lost the last group's artifacts
    # and the summary.
    (out / 'g3.json').unlink()
    (out / 'g3.log').unlink()
    (out / 'summary.json').unlink()
    resumed = run_runner(out, plan_path, resume=True)
    check(resumed.returncode == 0, 'resume after interruption passes')
    check(count(counters['g1']) == 1 and count(counters['g2']) == 1,
          'resume reuses validated groups without rerunning')
    check(count(counters['g3']) == 2, 'resume reruns only the missing group')
    summary = json.loads((out / 'summary.json').read_text())
    check(summary['complete'] is True and summary['passed'] == 4,
          'resume assembles complete summary')
    check(summary.get('resumed') == 3 and set(summary.get('resumed_groups', [])) == {'g1', 'g2', 'run-stage16x-fake-smoke'},
          'summary discloses resumed groups')
    run_record = json.loads((out / 'run.json').read_text())
    check(len(run_record.get('resumes', [])) == 1 and run_record['resumes'][0]['rerun'] == ['g3'],
          'run.json records the resume')

    # Tamper with a reused result's log: the RESULT record no longer
    # matches the result file, so reuse must be refused.
    log_path = out / 'g1.log'
    log_text = log_path.read_text()
    log_path.write_text(log_text.replace('"seconds":', '"seconds": 9', 1) if '"seconds":' in log_text
                        else log_text + '\ntampered\n')
    tampered = run_runner(out, plan_path, resume=True)
    check(tampered.returncode == 0, 'resume after tamper still completes')
    check(count(counters['g1']) == 2, 'tampered result refused reuse and rerun')
    check(count(counters['g2']) == 1, 'untampered results still reused')

    # Binding mismatch: prior run bound to a different HEAD.
    run_record = json.loads((out / 'run.json').read_text())
    run_record['evidence']['git_head'] = '0' * 40
    (out / 'run.json').write_text(json.dumps(run_record))
    before = {name: count(p) for name, p in counters.items()}
    refused = run_runner(out, plan_path, resume=True)
    check(refused.returncode != 0, 'resume refused on HEAD mismatch')
    check(all(count(p) == before[name] for name, p in counters.items()),
          'refused resume reruns nothing')

    # Without --resume the directory must still be refused.
    plain = run_runner(out, plan_path)
    check(plain.returncode != 0, 'non-resume rerun into non-empty directory refused')

print(f"resume tests: {'FAILED ' + str(failures) if failures else 'all passed'}")
raise SystemExit(1 if failures else 0)
