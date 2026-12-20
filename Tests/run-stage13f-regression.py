#!/usr/bin/env python3
"""Frozen historical group plan with isolated binaries and explicit results."""
import argparse, concurrent.futures, datetime, hashlib, json, os, pathlib, platform, re, signal, subprocess, tempfile, time
root = pathlib.Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--out', required=True, type=pathlib.Path)
parser.add_argument('--jobs', type=int, default=3, choices=range(1,5))
parser.add_argument('--plan', type=pathlib.Path, default=root/'Tests/stage13f-regression-plan.json')
parser.add_argument('--limit', type=int, default=None)
parser.add_argument('--offset', type=int, default=0)
for option, default in [('compile-timeout', 100), ('run-timeout', 100), ('script-timeout', 180)]:
    parser.add_argument('--'+option, type=int, default=default, choices=range(1,901), metavar='SECONDS')
parser.add_argument('--resume', action='store_true',
    help='reuse validated per-group results already in --out and run only missing/failed/stale groups')
args = parser.parse_args()
plan_bytes = args.plan.read_bytes()
plan = json.loads(plan_bytes)
if not isinstance(plan, dict) or not all(
    re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]*", name) and name not in {"run", "summary", "manifest", "manifest-full", "manifest-source-only"}
    and isinstance(command, list) and command and all(isinstance(part, str) and part for part in command)
    for name, command in plan.items()
): parser.error("invalid regression plan")
if args.offset < 0 or (args.limit is not None and args.limit < 1): parser.error('invalid regression range')
selected = list(plan.items())[args.offset:None if args.limit is None else args.offset+args.limit]
if not selected: parser.error('empty regression selection')
# Evidence binding (R3 §2/§7): artifacts carry the actual test HEAD,
# plan hash, source-file manifest hash, Swift version and environment
# so a run can be tied to the exact tree that produced it. Git fields
# are explicitly "unavailable" when git info cannot be obtained (for
# example a source package without .git), never omitted. Group
# commands and execution semantics are unchanged.
#
# Evidence self-containment (R4 P2-3): the run also emits per-file
# manifest artifacts (manifest-full.tsv, manifest-source-only.tsv,
# manifest.json) so a reviewer can recompute both aggregates and
# verify every file from a single package. The full manifest keeps
# the pre-existing semantics and aggregate field
# (source_manifest_sha256); the source-only manifest additionally
# excludes historical evidence directories (Tests/evidence-*/),
# which remain in the full manifest. git_dirty_files lists the raw
# `git status --porcelain` lines (empty when clean, "unavailable"
# without git) so a dirty tree is itemised, not just flagged.
def _run_ok(command):
    try:
        result = subprocess.run(command, cwd=root, capture_output=True, text=True, timeout=60)
        return (result.returncode == 0, result.stdout.strip())
    except Exception:
        return (False, "")
def _is_historical_evidence(rel):
    parts = pathlib.PurePosixPath(rel).parts
    return len(parts) >= 2 and parts[0] == 'Tests' and parts[1].startswith('evidence-')
def _source_manifest_rows():
    # Returns (mode, [(sha256, relpath), ...] sorted by relpath).
    ok, listed = _run_ok(['git', 'ls-files'])
    rows = []
    if ok and listed:
        for rel in sorted(listed.splitlines()):
            target = root / rel
            data = target.read_bytes() if target.is_file() else b""
            rows.append((hashlib.sha256(data).hexdigest(), rel))
        return 'git', rows
    out_resolved = args.out.resolve()
    for path in root.rglob('*'):
        if not path.is_file(): continue
        rel = path.relative_to(root)
        if '.git' in rel.parts or '__pycache__' in rel.parts: continue
        if out_resolved in path.resolve().parents: continue
        rows.append((hashlib.sha256(path.read_bytes()).hexdigest(), rel.as_posix()))
    # Canonical order is the path string (as in git mode), not Path
    # components: the same file set must aggregate identically with
    # and without .git.
    rows.sort(key=lambda row: row[1])
    return 'walk', rows
def _manifest_aggregate(rows):
    ordered = sorted(rows, key=lambda row: row[1])
    return hashlib.sha256("\n".join(f"{sha}  {rel}" for sha, rel in ordered).encode()).hexdigest()
_head_ok, _head = _run_ok(['git', 'rev-parse', 'HEAD'])
_status_ok, _status_lines = (False, [])
if _head_ok and _head:
    try:
        _status_result = subprocess.run(['git', 'status', '--porcelain'], cwd=root,
                                        capture_output=True, text=True, timeout=60)
        _status_ok = _status_result.returncode == 0
        _status_lines = [line for line in _status_result.stdout.splitlines() if line] if _status_ok else []
    except Exception:
        _status_ok, _status_lines = (False, [])
_git_available = bool(_head_ok and _head and _status_ok)
_manifest_mode, _manifest_rows = _source_manifest_rows()
_source_only_rows = [(sha, rel) for sha, rel in _manifest_rows if not _is_historical_evidence(rel)]
_swift_ok, _swift_version = _run_ok(['swiftc', '--version'])
if not (_swift_ok and _swift_version):
    _swift_ok, _swift_version = _run_ok(['swift', '--version'])
evidence = {
    'git_head': _head if (_head_ok and _head) else 'unavailable',
    'git_dirty': bool(_status_lines) if _git_available else 'unavailable',
    'git_dirty_files': _status_lines if _git_available else 'unavailable',
    'plan_sha256': hashlib.sha256(plan_bytes).hexdigest(),
    'source_manifest_sha256': _manifest_aggregate(_manifest_rows),
    'source_file_count': len(_manifest_rows),
    'source_only_manifest_sha256': _manifest_aggregate(_source_only_rows),
    'source_only_file_count': len(_source_only_rows),
    'excluded_evidence_file_count': len(_manifest_rows) - len(_source_only_rows),
    'manifest_files': {'full': 'manifest-full.tsv', 'source_only': 'manifest-source-only.tsv',
                       'metadata': 'manifest.json'},
    'swift_version': _swift_version if (_swift_ok and _swift_version) else 'unavailable',
    'environment': {
        'platform': platform.platform(),
        'python_version': platform.python_version(),
        'os': os.name,
        'cpu_count': os.cpu_count() or 'unavailable',
        'github_sha': os.environ.get('GITHUB_SHA', 'unavailable'),
        'github_ref': os.environ.get('GITHUB_REF', 'unavailable'),
        'github_run_id': os.environ.get('GITHUB_RUN_ID', 'unavailable'),
        'runner_os': os.environ.get('RUNNER_OS', 'unavailable'),
    },
    'generated_at': datetime.datetime.now(datetime.timezone.utc).isoformat(),
}
# Refuse previous/partial result directories; exclusive creation also prevents
# concurrent invocations from accidentally mixing evidence in an empty directory.
# With --resume, an existing directory may be continued: the previous run's
# binding (plan hash, selection, HEAD, Swift version, source manifest) must
# match the current tree exactly, and each reused group result must still
# match its log (command line and RESULT record). Anything else is rerun.
# complete=true still requires every selected group to hold a passed result,
# fresh or validated-reused; reused groups are marked in the summary.
args.out.mkdir(parents=True, exist_ok=True)
_resume_prior = None
if any(args.out.iterdir()):
    if not args.resume:
        parser.error('output directory must be empty; use a new directory or --resume')
    try:
        _resume_prior = json.loads((args.out/'run.json').read_text())
    except Exception:
        parser.error('resume refused: existing run.json missing or unreadable')
    _prior_evidence = _resume_prior.get('evidence', {})
    _mismatches = []
    if _resume_prior.get('plan_sha256') != hashlib.sha256(plan_bytes).hexdigest():
        _mismatches.append('plan_sha256')
    if _resume_prior.get('selected') != [name for name, _ in selected]:
        _mismatches.append('selected')
    if _prior_evidence.get('swift_version') != evidence['swift_version']:
        _mismatches.append('swift_version')
    if _prior_evidence.get('git_head') != evidence['git_head']:
        _mismatches.append('git_head')
    if _prior_evidence.get('source_manifest_sha256') != evidence['source_manifest_sha256']:
        _mismatches.append('source_manifest_sha256')
    if _mismatches:
        parser.error('resume refused: prior run binding mismatch: ' + ', '.join(_mismatches))
if _resume_prior is None:
    try:
        with (args.out/'run.json').open('x') as metadata:
            json.dump({'plan_sha256': hashlib.sha256(plan_bytes).hexdigest(),
                       'selected': [name for name, _ in selected], 'jobs': args.jobs,
                       'evidence': evidence,
                       'timeouts': {'compile': args.compile_timeout, 'run': args.run_timeout, 'script': args.script_timeout}} , metadata)
            metadata.write('\n')
    except FileExistsError:
        parser.error('output directory already claimed')
# Per-file manifest artifacts (R4 P2-3): TSV rows are
# "<sha256>\t<relative path>" sorted by path; manifest.json records
# the inclusion/exclusion rules and both aggregates so either hash
# recomputes from the artifacts alone.
_manifest_meta = {
    'format': 'linguabridge-evidence-manifest/1',
    'generated_at': evidence['generated_at'],
    'git': {'git_head': evidence['git_head'], 'git_dirty': evidence['git_dirty'],
            'git_dirty_files': evidence['git_dirty_files']},
    'rules': {
        'mode': _manifest_mode,
        'inclusion': ("git mode: every path listed by `git ls-files`, hashed from the "
                      "working-tree bytes; walk mode (no git): every regular file under "
                      "the source root except the exclusions below"),
        'line_format': ("aggregate lines are '<sha256>  <relative path>' (two spaces); "
                        "TSV rows are '<sha256>\\t<relative path>', sorted by path"),
        'aggregate_recipe': ("SHA256 of the UTF-8 bytes of the aggregate lines sorted "
                             "by path, joined with '\\n', no trailing newline"),
        'exclusions': [
            {'pattern': 'Tests/evidence-*/', 'applies_to': 'source-only manifest',
             'reason': ('historical per-round run evidence; retained in the full '
                        'manifest and itemised in package exclusion lists')},
            {'pattern': '.git/', 'applies_to': 'both manifests (walk mode)',
             'reason': 'version-control internals, never tracked source'},
            {'pattern': '__pycache__/', 'applies_to': 'both manifests (walk mode)',
             'reason': 'Python bytecode cache, regenerated from source'},
            {'pattern': '<run output directory>', 'applies_to': 'both manifests',
             'reason': "the run's own artifacts (run.json, logs, manifests) are outputs, not source"},
            {'pattern': 'untracked files', 'applies_to': 'both manifests (git mode)',
             'reason': 'git ls-files lists tracked paths only; untracked files appear in git_dirty_files instead'},
        ],
    },
    'full': {'file': 'manifest-full.tsv', 'file_count': len(_manifest_rows),
             'sha256': evidence['source_manifest_sha256']},
    'source_only': {'file': 'manifest-source-only.tsv', 'file_count': len(_source_only_rows),
                    'sha256': evidence['source_only_manifest_sha256'],
                    'excluded_evidence_file_count': evidence['excluded_evidence_file_count']},
}
(args.out/'manifest-full.tsv').write_text("".join(f"{sha}\t{rel}\n" for sha, rel in _manifest_rows))
(args.out/'manifest-source-only.tsv').write_text("".join(f"{sha}\t{rel}\n" for sha, rel in _source_only_rows))
(args.out/'manifest.json').write_text(json.dumps(_manifest_meta, indent=2) + '\n')
def atomic_json(path, value):
    with tempfile.NamedTemporaryFile(mode='w', dir=path.parent, prefix='.'+path.name+'-', delete=False) as f:
        json.dump(value,f); f.write('\n'); temporary=pathlib.Path(f.name)
    os.replace(temporary,path)
def run(command, log, timeout):
    with subprocess.Popen(command,cwd=root,stdout=log,stderr=subprocess.STDOUT,start_new_session=True) as proc:
        try: rc=proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            os.killpg(proc.pid,signal.SIGKILL); proc.wait(); raise
        if rc: raise subprocess.CalledProcessError(rc,command)
# Long cross-check smokes (stage16x/cluster groups regularly take
# 50-100s of compile+run) run serially after the parallel phase with
# extended timeouts, so parallel load cannot turn them into false
# timeouts. Everything else keeps the parallel pool.
_LONG_GROUP = re.compile(r'stage16x|cluster', re.IGNORECASE)
def _timeouts_for(name):
    if _LONG_GROUP.search(name):
        return (min(args.compile_timeout*3, 900), min(args.run_timeout*3, 900),
                min(args.script_timeout*3, 900))
    return (args.compile_timeout, args.run_timeout, args.script_timeout)
def group(item):
    name, command = item
    compile_timeout, run_timeout, script_timeout = _timeouts_for(name)
    start = time.monotonic()
    result = {'name': name, 'status': 'not_completed'}
    with tempfile.TemporaryDirectory(prefix='lb13f-') as tmp, (args.out/(name+'.log')).open('w') as log:
        log.write(repr(command)+'\n'); log.flush()
        try:
            if command[0] == 'swiftc':
                binary = str(pathlib.Path(tmp)/'smoke')
                run(command+['-o',binary],log,compile_timeout)
                run([binary]+(["11V"] if name=="Stage11VMix" else []),log,run_timeout)
            else: run(command,log,script_timeout)
            result['status']='passed'
        except subprocess.TimeoutExpired: result['status']='timeout'
        except subprocess.CalledProcessError as e: result.update(status='failed',returncode=e.returncode)
        except OSError as e: result.update(status='error',detail=str(e))
        result['seconds']=round(time.monotonic()-start,2)
        log.write('\nRESULT '+json.dumps(result)+'\n')
    atomic_json(args.out/(name+'.json'),result)
    return result
def _reusable_result(item):
    # A prior result is reusable only when it passed, its log still
    # records the exact planned command, and the log's RESULT record
    # matches the result file (tamper-evident pair).
    name, command = item
    result_path = args.out/(name+'.json')
    log_path = args.out/(name+'.log')
    if not result_path.is_file() or not log_path.is_file(): return None
    try:
        result = json.loads(result_path.read_text())
        log_text = log_path.read_text()
    except Exception:
        return None
    if result.get('name') != name or result.get('status') != 'passed': return None
    lines = log_text.splitlines()
    if not lines or lines[0] != repr(command): return None
    marker = '\nRESULT '
    index = log_text.rfind(marker)
    if index < 0: return None
    try:
        logged = json.loads(log_text[index+len(marker):].strip().splitlines()[0])
    except Exception:
        return None
    if logged != result: return None
    return dict(result, resumed=True)
results = []
pending = []
for item in selected:
    reused = _reusable_result(item) if _resume_prior is not None else None
    if reused is not None:
        results.append(reused); print(json.dumps(reused),flush=True)
    else:
        pending.append(item)
resumed_names = [r['name'] for r in results]
parallel = [item for item in pending if not _LONG_GROUP.search(item[0])]
serial = [item for item in pending if _LONG_GROUP.search(item[0])]
with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
    futures = [pool.submit(group, item) for item in parallel]
    for f in concurrent.futures.as_completed(futures):
        results.append(f.result()); print(json.dumps(results[-1]),flush=True)
for item in serial:
    results.append(group(item)); print(json.dumps(results[-1]),flush=True)
complete = len(results) == len(selected) and all(r['status']=='passed' for r in results)
summary = {'complete': complete, 'selected': len(selected),
    'passed': sum(r['status']=='passed' for r in results), 'results': results,
    'evidence': evidence}
if _resume_prior is not None:
    summary['resumed'] = len(resumed_names)
    summary['resumed_groups'] = resumed_names
    _run_record = dict(_resume_prior)
    _run_record.setdefault('resumes', []).append({
        'at': datetime.datetime.now(datetime.timezone.utc).isoformat(),
        'reused': resumed_names,
        'rerun': [name for name, _ in pending],
        'jobs': args.jobs,
        'timeouts': {'compile': args.compile_timeout, 'run': args.run_timeout, 'script': args.script_timeout},
    })
    atomic_json(args.out/'run.json', _run_record)
atomic_json(args.out/'summary.json', summary)
raise SystemExit(not complete)
