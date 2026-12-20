#!/usr/bin/env python3
"""R3 §2/§7 (cluster D evidence): regression artifacts bind to source.

run.json and summary.json must carry the actual test HEAD
(git rev-parse HEAD), the plan hash, a source-file manifest hash,
the Swift version and environment info. When git information is
unavailable (no .git), fields are explicitly "unavailable", never
omitted. The 226 existing group commands are untouched.

R4 P2-3 (evidence self-containment): the runner also emits
per-file manifest artifacts (manifest-full.tsv,
manifest-source-only.tsv, manifest.json) so a reviewer can
recompute both aggregates and verify every file from one package.
The source-only manifest excludes historical evidence directories
(Tests/evidence-*/); the full manifest keeps the pre-existing
semantics and aggregate field. Evidence also carries the
git status --porcelain dirty-file list (empty when clean,
"unavailable" without git). Scripts/package-crosscheck.py builds
a self-contained review ZIP whose exclusion list itemises every
tracked file left out of source/ (path, SHA256, reason), so both
aggregates recompute from the single package.
"""
import hashlib
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
RUNNER = ROOT / "Tests/run-stage13f-regression.py"
PACKAGER = ROOT / "Scripts/package-crosscheck.py"
failures = []

GIT_ENV = dict(os.environ,
               GIT_AUTHOR_NAME="fixture", GIT_AUTHOR_EMAIL="fixture@example.com",
               GIT_COMMITTER_NAME="fixture", GIT_COMMITTER_EMAIL="fixture@example.com")


def check(condition, name):
    print(("ok - " if condition else "FAIL - ") + name)
    if not condition:
        failures.append(name)


def run_runner(runner, root, plan_path, out_path):
    return subprocess.run(
        [sys.executable, str(runner), "--plan", str(plan_path),
         "--out", str(out_path), "--jobs", "1"],
        cwd=root, capture_output=True, text=True, timeout=120)


def git(base, *args):
    return subprocess.run(["git", *args], cwd=base, env=GIT_ENV,
                          capture_output=True, text=True, timeout=60, check=True)


def git_manifest(root):
    files = subprocess.run(
        ["git", "ls-files"], cwd=root, capture_output=True, text=True, timeout=60)
    lines = []
    for rel in sorted(files.stdout.splitlines()):
        target = root / rel
        data = target.read_bytes() if target.is_file() else b""
        lines.append(f"{hashlib.sha256(data).hexdigest()}  {rel}")
    return hashlib.sha256("\n".join(lines).encode()).hexdigest(), len(lines)


def walk_manifest(root, out_path):
    rows = []
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        rel = path.relative_to(root)
        if ".git" in rel.parts or "__pycache__" in rel.parts:
            continue
        if out_path.resolve() in path.resolve().parents:
            continue
        rows.append((hashlib.sha256(path.read_bytes()).hexdigest(), rel.as_posix()))
    rows.sort(key=lambda r: r[1])
    lines = [f"{sha}  {rel}" for sha, rel in rows]
    return hashlib.sha256("\n".join(lines).encode()).hexdigest(), len(lines)


def is_historical_evidence(rel):
    parts = pathlib.PurePosixPath(rel).parts
    return len(parts) >= 2 and parts[0] == "Tests" and parts[1].startswith("evidence-")


def read_tsv_manifest(path):
    rows = []
    for line in path.read_text().splitlines():
        if not line:
            continue
        sha, rel = line.split("\t", 1)
        rows.append((sha, rel))
    return rows


def aggregate(rows):
    lines = [f"{sha}  {rel}" for sha, rel in sorted(rows, key=lambda r: r[1])]
    return hashlib.sha256("\n".join(lines).encode()).hexdigest()


def check_evidence(evidence, name_prefix):
    for key in ("git_head", "git_dirty", "plan_sha256", "source_manifest_sha256",
                "source_file_count", "swift_version", "environment", "generated_at"):
        check(key in evidence, f"{name_prefix} evidence carries {key}")
    env = evidence.get("environment") or {}
    for key in ("platform", "python_version", "os", "cpu_count"):
        check(key in env, f"{name_prefix} environment carries {key}")


def check_manifest_artifacts(out, evidence, name_prefix):
    full_tsv = out / "manifest-full.tsv"
    source_tsv = out / "manifest-source-only.tsv"
    meta_json = out / "manifest.json"
    for artifact in (full_tsv, source_tsv, meta_json):
        check(artifact.is_file(), f"{name_prefix} emits {artifact.name}")
    for key in ("source_only_manifest_sha256", "source_only_file_count",
                "excluded_evidence_file_count", "git_dirty_files", "manifest_files"):
        check(key in evidence, f"{name_prefix} evidence carries {key}")
    if not (full_tsv.is_file() and source_tsv.is_file() and meta_json.is_file()):
        return None, None, None
    full_rows = read_tsv_manifest(full_tsv)
    source_rows = read_tsv_manifest(source_tsv)
    meta = json.loads(meta_json.read_text())
    check(aggregate(full_rows) == evidence.get("source_manifest_sha256"),
          f"{name_prefix} full TSV recomputes the retained aggregate field")
    check(len(full_rows) == evidence.get("source_file_count"),
          f"{name_prefix} full TSV row count matches source_file_count")
    check(aggregate(source_rows) == evidence.get("source_only_manifest_sha256"),
          f"{name_prefix} source-only TSV recomputes its aggregate")
    check(len(source_rows) == evidence.get("source_only_file_count"),
          f"{name_prefix} source-only TSV row count matches its count field")
    check(all(not is_historical_evidence(rel) for _, rel in source_rows),
          f"{name_prefix} source-only TSV excludes historical evidence dirs")
    excluded = [rel for _, rel in full_rows if is_historical_evidence(rel)]
    check(len(excluded) == evidence.get("excluded_evidence_file_count"),
          f"{name_prefix} excluded evidence count matches the full TSV")
    check(len(full_rows) == len(source_rows) + len(excluded),
          f"{name_prefix} full = source-only + excluded evidence")
    check(set(source_rows) <= set(full_rows),
          f"{name_prefix} source-only rows are a subset of the full rows")
    rules = json.dumps(meta)
    for token in ("evidence-", ".git", "__pycache__", "git ls-files"):
        check(token in rules, f"{name_prefix} manifest.json documents rule {token}")
    check(meta.get("full", {}).get("sha256") == evidence.get("source_manifest_sha256")
          and meta.get("source_only", {}).get("sha256") == evidence.get("source_only_manifest_sha256"),
          f"{name_prefix} manifest.json aggregates match run evidence")
    return full_rows, source_rows, meta


tiny_plan = {"one": [sys.executable, "-c", "print('fixture')"]}

with tempfile.TemporaryDirectory() as tmp:
    base = pathlib.Path(tmp)
    plan_path = base / "plan.json"
    plan_path.write_text(json.dumps(tiny_plan))
    out = base / "out"
    result = run_runner(RUNNER, ROOT, plan_path, out)
    check(result.returncode == 0, "R3DEV runner completes on a tiny plan")
    if result.returncode == 0:
        run_meta = json.loads((out / "run.json").read_text())
        summary = json.loads((out / "summary.json").read_text())
        check("evidence" in run_meta, "R3DEV run.json carries evidence")
        check("evidence" in summary, "R3DEV summary.json carries evidence")
        evidence = run_meta.get("evidence") or {}
        check_evidence(evidence, "R3DEV")
        head_result = subprocess.run(
            ["git", "rev-parse", "HEAD"], cwd=ROOT,
            capture_output=True, text=True, timeout=60)
        if head_result.returncode == 0 and head_result.stdout.strip():
            head = head_result.stdout.strip()
            check(evidence.get("git_head") == head and len(head) == 40,
                  "R3DEV git_head is the actual test HEAD")
            check(evidence.get("git_dirty") in (True, False),
                  "R3DEV git_dirty is explicit when git is available")
            manifest, count = git_manifest(ROOT)
            check(evidence.get("source_manifest_sha256") == manifest,
                  "R3DEV source manifest hash recomputes from tracked files")
            check(evidence.get("source_file_count") == count,
                  "R3DEV source file count matches the manifest")
            check(summary.get("evidence", {}).get("git_head") == head
                  and summary.get("evidence", {}).get("source_manifest_sha256") == manifest,
                  "R3DEV summary evidence matches run evidence")
            dirty_files = evidence.get("git_dirty_files")
            check(isinstance(dirty_files, list),
                  "R3DEV git_dirty_files lists porcelain entries when git is available")
            check(bool(dirty_files) == bool(evidence.get("git_dirty")),
                  "R3DEV dirty list emptiness matches git_dirty")
        else:
            # Unpacked review package without .git: same assertions as the
            # no-git fixture below, against the walk semantics.
            check(evidence.get("git_head") == "unavailable",
                  "R3DEV git_head is explicitly unavailable without .git")
            check(evidence.get("git_dirty") == "unavailable",
                  "R3DEV git_dirty is explicitly unavailable without .git")
            check(evidence.get("git_dirty_files") == "unavailable",
                  "R3DEV git_dirty_files is explicitly unavailable without .git")
            manifest, count = walk_manifest(ROOT, out)
            check(evidence.get("source_manifest_sha256") == manifest,
                  "R3DEV no-git source manifest recomputes from the file walk")
            check(evidence.get("source_file_count") == count,
                  "R3DEV no-git source file count matches the walk")
        check(evidence.get("plan_sha256") == hashlib.sha256(plan_path.read_bytes()).hexdigest(),
              "R3DEV plan hash binds the executed plan")
        check_manifest_artifacts(out, evidence, "R3DEV")
        if shutil.which("swiftc") or shutil.which("swift"):
            check("Swift" in str(evidence.get("swift_version", "")),
                  "R3DEV swift_version records the toolchain")
        else:
            check(evidence.get("swift_version") == "unavailable",
                  "R3DEV swift_version is explicitly unavailable without a toolchain")

# No .git: git fields must say "unavailable", manifest still binds files.
with tempfile.TemporaryDirectory() as tmp:
    base = pathlib.Path(tmp)
    (base / "Tests").mkdir()
    copied = base / "Tests/run-stage13f-regression.py"
    shutil.copy(RUNNER, copied)
    (base / "source.txt").write_text("evidence fixture\n")
    (base / "Tests/evidence-old-fix").mkdir()
    (base / "Tests/evidence-old-fix/old.log").write_text("old evidence\n")
    (base / "__pycache__").mkdir()
    (base / "__pycache__/junk.pyc").write_bytes(b"\x00junk")
    plan_path = base / "plan.json"
    plan_path.write_text(json.dumps(tiny_plan))
    out = base / "out"
    result = run_runner(copied, base, plan_path, out)
    check(result.returncode == 0, "R3DEV runner completes without .git")
    if result.returncode == 0:
        evidence = (json.loads((out / "run.json").read_text()).get("evidence") or {})
        check_evidence(evidence, "R3DEV no-git")
        check(evidence.get("git_head") == "unavailable",
              "R3DEV git_head is explicitly unavailable without .git")
        check(evidence.get("git_dirty") == "unavailable",
              "R3DEV git_dirty is explicitly unavailable without .git")
        check(evidence.get("git_dirty_files") == "unavailable",
              "R3DEV git_dirty_files is explicitly unavailable without .git")
        manifest, count = walk_manifest(base, out)
        check(evidence.get("source_manifest_sha256") == manifest,
              "R3DEV no-git source manifest recomputes from the file walk")
        check(evidence.get("source_file_count") == count,
              "R3DEV no-git source file count matches the walk")
        _, source_rows, _ = check_manifest_artifacts(out, evidence, "R3DEV no-git")
        if source_rows is not None:
            paths = {rel for _, rel in source_rows}
            check("source.txt" in paths and "Tests/evidence-old-fix/old.log" not in paths,
                  "R3DEV no-git source-only keeps source, drops historical evidence")
            check(all("__pycache__" not in rel for rel in paths),
                  "R3DEV no-git source-only excludes __pycache__")

# Git fixture: source-only manifest, dirty list, unpack recompute.
with tempfile.TemporaryDirectory() as tmp:
    base = pathlib.Path(tmp) / "repo"
    (base / "Tests/evidence-round9-fix/run").mkdir(parents=True)
    shutil.copy(RUNNER, base / "Tests/run-stage13f-regression.py")
    (base / "src.txt").write_text("source v1\n")
    # a.txt vs a/b.txt: path-component order and path-string order
    # disagree here, which exposes non-canonical manifest ordering.
    (base / "a.txt").write_text("sibling file\n")
    (base / "a").mkdir()
    (base / "a/b.txt").write_text("nested file\n")
    (base / "Tests/evidence-round9-fix/old.log").write_text("old evidence\n")
    (base / "Tests/evidence-round9-fix/run/summary.json").write_text("{}\n")
    git(base, "init", "-q")
    git(base, "add", "-A")
    git(base, "commit", "-q", "-m", "fixture")
    plan_path = pathlib.Path(tmp) / "plan.json"
    plan_path.write_text(json.dumps(tiny_plan))
    copied = base / "Tests/run-stage13f-regression.py"

    out = pathlib.Path(tmp) / "out-clean"
    result = run_runner(copied, base, plan_path, out)
    check(result.returncode == 0, "R4D runner completes on a clean git fixture")
    if result.returncode == 0:
        evidence = (json.loads((out / "run.json").read_text()).get("evidence") or {})
        check(evidence.get("git_dirty") is False, "R4D clean fixture reports git_dirty=false")
        check(evidence.get("git_dirty_files") == [],
              "R4D clean fixture reports an empty dirty list")
        _, source_rows, _ = check_manifest_artifacts(out, evidence, "R4D clean")
        if source_rows is not None:
            # Unpack simulation: copy only source-only files elsewhere and
            # recompute every hash plus the aggregate from the TSV alone.
            unpacked = pathlib.Path(tmp) / "unpacked"
            for _, rel in source_rows:
                target = unpacked / rel
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy(base / rel, target)
            recomputed = [(hashlib.sha256((unpacked / rel).read_bytes()).hexdigest(), rel)
                          for _, rel in source_rows]
            check(recomputed == source_rows,
                  "R4D unpacked source-only files recompute per-file hashes")
            check(aggregate(recomputed) == evidence.get("source_only_manifest_sha256"),
                  "R4D unpacked source-only aggregate recomputes")
            # Mode equivalence: the same file set must yield the same
            # aggregates in walk mode (unpacked package, no .git) as in
            # git mode, or a reviewer cannot tie the two together.
            walk_out = pathlib.Path(tmp) / "out-walk"
            walk_result = run_runner(unpacked / "Tests/run-stage13f-regression.py",
                                     unpacked, plan_path, walk_out)
            check(walk_result.returncode == 0, "R4D runner completes on the unpacked tree")
            if walk_result.returncode == 0:
                walk_evidence = (json.loads((walk_out / "run.json").read_text()).get("evidence") or {})
                check(walk_evidence.get("source_only_manifest_sha256")
                      == evidence.get("source_only_manifest_sha256"),
                      "R4D walk-mode source-only aggregate equals the git-mode aggregate")
                check(walk_evidence.get("source_manifest_sha256")
                      == evidence.get("source_only_manifest_sha256"),
                      "R4D walk-mode full aggregate equals source-only when no evidence dirs ship")

    (base / "src.txt").write_text("source v2\n")
    (base / "untracked.txt").write_text("untracked\n")
    (base / "__pycache__").mkdir()
    (base / "__pycache__/junk.pyc").write_bytes(b"\x00junk")
    out = pathlib.Path(tmp) / "out-dirty"
    result = run_runner(copied, base, plan_path, out)
    check(result.returncode == 0, "R4D runner completes on a dirty git fixture")
    if result.returncode == 0:
        evidence = (json.loads((out / "run.json").read_text()).get("evidence") or {})
        dirty = evidence.get("git_dirty_files") or []
        check(evidence.get("git_dirty") is True, "R4D dirty fixture reports git_dirty=true")
        check(any(line.endswith("src.txt") for line in dirty),
              "R4D dirty list names the modified tracked file")
        check(any(line.endswith("untracked.txt") for line in dirty),
              "R4D dirty list names the untracked file")
        _, source_rows, _ = check_manifest_artifacts(out, evidence, "R4D dirty")
        if source_rows is not None:
            paths = {rel for _, rel in source_rows}
            check("untracked.txt" not in paths,
                  "R4D git-mode manifests follow git ls-files (untracked excluded)")
            src_sha = dict((rel, sha) for sha, rel in source_rows).get("src.txt")
            check(src_sha == hashlib.sha256(b"source v2\n").hexdigest(),
                  "R4D source-only TSV hashes the actual dirty bytes")

# Packaging script: one ZIP recomputes both aggregates without a second pack.
check(PACKAGER.is_file(), "R4D Scripts/package-crosscheck.py exists")
if PACKAGER.is_file():
    with tempfile.TemporaryDirectory() as tmp:
        base = pathlib.Path(tmp) / "repo"
        (base / "Tests/evidence-round8-fix").mkdir(parents=True)
        (base / "Tests/evidence-round9-fix").mkdir(parents=True)
        (base / "Scripts").mkdir()
        shutil.copy(RUNNER, base / "Tests/run-stage13f-regression.py")
        shutil.copy(PACKAGER, base / "Scripts/package-crosscheck.py")
        (base / "src.txt").write_text("source v1\n")
        (base / "Tests/evidence-round8-fix/old.log").write_text("round8 evidence\n")
        (base / "Tests/evidence-round9-fix/new.log").write_text("round9 evidence\n")
        git(base, "init", "-q")
        git(base, "add", "-A")
        git(base, "commit", "-q", "-m", "base")
        base_sha = git(base, "rev-parse", "HEAD").stdout.strip()
        (base / "src.txt").write_text("source v2\n")
        git(base, "add", "-A")
        git(base, "commit", "-q", "-m", "change")
        head_sha = git(base, "rev-parse", "HEAD").stdout.strip()

        pkg = pathlib.Path(tmp) / "pkg.zip"
        result = subprocess.run(
            [sys.executable, str(base / "Scripts/package-crosscheck.py"),
             "--source-root", str(base), "--out", str(pkg),
             "--base", base_sha, "--evidence-dir", "Tests/evidence-round9-fix"],
            capture_output=True, text=True, timeout=120)
        check(result.returncode == 0, f"R4D packager builds a review ZIP ({result.stderr.strip()[:200]})")
        if result.returncode == 0:
            with zipfile.ZipFile(pkg) as zf:
                names = set(zf.namelist())
            for expected in ("source/src.txt",
                             "source/Tests/evidence-round9-fix/new.log",
                             "manifest-source-only.tsv", "manifest-full.tsv",
                             "manifest.json", "exclusion-list.tsv",
                             "commits.txt", "diff.patch", "CROSS-CHECK-README.md"):
                check(expected in names, f"R4D package contains {expected}")
            check("source/Tests/evidence-round8-fix/old.log" not in names,
                  "R4D package omits historical evidence from source/ by default")
            extracted = pathlib.Path(tmp) / "extracted"
            with zipfile.ZipFile(pkg) as zf:
                zf.extractall(extracted)
            meta = json.loads((extracted / "manifest.json").read_text())
            source_rows = read_tsv_manifest(extracted / "manifest-source-only.tsv")
            recomputed = [(hashlib.sha256((extracted / "source" / rel).read_bytes()).hexdigest(), rel)
                          for _, rel in source_rows]
            check(recomputed == source_rows,
                  "R4D package source/ recomputes every source-only hash")
            check(aggregate(recomputed) == meta.get("source_only", {}).get("sha256"),
                  "R4D package source-only aggregate recomputes from the ZIP alone")
            exclusions = []
            for line in (extracted / "exclusion-list.tsv").read_text().splitlines():
                if not line:
                    continue
                rel, sha, reason = line.split("\t", 2)
                exclusions.append((sha, rel, reason))
            old = [e for e in exclusions if e[1] == "Tests/evidence-round8-fix/old.log"]
            check(len(old) == 1 and old[0][0] == hashlib.sha256(b"round8 evidence\n").hexdigest()
                  and "evidence" in old[0][2],
                  "R4D exclusion list itemises omitted evidence with hash and reason")
            # Every full-manifest row must be verifiable from this package
            # alone: shipped under source/ with matching bytes, or itemised
            # in the exclusion list with the same hash. Together with the
            # aggregate check this recomputes the full manifest hash
            # without splicing a second package.
            full_rows = read_tsv_manifest(extracted / "manifest-full.tsv")
            excl_map = {rel: sha for sha, rel, _ in exclusions}
            verifiable = True
            for sha, rel in full_rows:
                shipped_path = extracted / "source" / rel
                if shipped_path.is_file():
                    verifiable &= hashlib.sha256(shipped_path.read_bytes()).hexdigest() == sha
                else:
                    verifiable &= excl_map.get(rel) == sha
            check(verifiable,
                  "R4D every full-manifest row verifies from the ZIP alone")
            check(all(not (extracted / "source" / rel).exists() for rel in excl_map),
                  "R4D exclusion list and shipped source/ are disjoint")
            check(set(source_rows) <= set(full_rows),
                  "R4D packaged source-only rows are a subset of the full rows")
            check(aggregate(full_rows) == meta.get("full", {}).get("sha256"),
                  "R4D packaged full TSV matches its aggregate")
            # Runner and packager must agree on manifest semantics.
            plan_path = pathlib.Path(tmp) / "plan.json"
            plan_path.write_text(json.dumps(tiny_plan))
            runner_out = pathlib.Path(tmp) / "runner-out"
            runner_result = run_runner(base / "Tests/run-stage13f-regression.py",
                                       base, plan_path, runner_out)
            check(runner_result.returncode == 0, "R4D runner runs on the packager fixture")
            if runner_result.returncode == 0:
                runner_evidence = (json.loads((runner_out / "run.json").read_text()).get("evidence") or {})
                check(runner_evidence.get("source_only_manifest_sha256")
                      == meta.get("source_only", {}).get("sha256"),
                      "R4D runner and packager source-only aggregates agree")
                check(runner_evidence.get("source_manifest_sha256")
                      == meta.get("full", {}).get("sha256"),
                      "R4D runner and packager full aggregates agree")
            check(head_sha in (extracted / "commits.txt").read_text(),
                  "R4D commits.txt names the packaged HEAD")
            check("src.txt" in (extracted / "diff.patch").read_text(),
                  "R4D diff.patch carries the base..HEAD change")
            check(meta.get("git", {}).get("git_head") == head_sha
                  and meta.get("git", {}).get("git_dirty_files") == [],
                  "R4D package manifest records clean git state")

            pkg2 = pathlib.Path(tmp) / "pkg2.zip"
            result = subprocess.run(
                [sys.executable, str(base / "Scripts/package-crosscheck.py"),
                 "--source-root", str(base), "--out", str(pkg2),
                 "--include-history-evidence"],
                capture_output=True, text=True, timeout=120)
            check(result.returncode == 0, "R4D packager supports --include-history-evidence")
            if result.returncode == 0:
                with zipfile.ZipFile(pkg2) as zf:
                    names2 = set(zf.namelist())
                    excl2 = zf.read("exclusion-list.tsv").decode()
                check("source/Tests/evidence-round8-fix/old.log" in names2,
                      "R4D --include-history-evidence ships historical evidence")
                check("evidence-round8" not in excl2,
                      "R4D included evidence leaves the exclusion list")

            (base / "src.txt").write_text("source v3 dirty\n")
            pkg3 = pathlib.Path(tmp) / "pkg3.zip"
            result = subprocess.run(
                [sys.executable, str(base / "Scripts/package-crosscheck.py"),
                 "--source-root", str(base), "--out", str(pkg3)],
                capture_output=True, text=True, timeout=120)
            check(result.returncode == 0, "R4D packager records a dirty tree instead of hiding it")
            if result.returncode == 0:
                with zipfile.ZipFile(pkg3) as zf:
                    meta3 = json.loads(zf.read("manifest.json"))
                    shipped = zf.read("source/src.txt")
                dirty3 = meta3.get("git", {}).get("git_dirty_files") or []
                check(any(line.endswith("src.txt") for line in dirty3),
                      "R4D package manifest lists the dirty file")
                check(shipped == b"source v3 dirty\n",
                      "R4D package hashes and ships the actual dirty bytes")

if failures:
    print(f"test-r3d-evidence: {len(failures)} failure(s)")
    sys.exit(1)
print("test-r3d-evidence: all checks passed")
