#!/usr/bin/env python3
"""Build a self-contained cross-check review package (R4 P2-3).

The ZIP carries everything a reviewer needs to recompute the
evidence binding from this single package, without splicing an
earlier delivery:

    source/                      tracked source tree (see rules below)
    manifest-source-only.tsv     per-file SHA256 for source-only set
    manifest-full.tsv            per-file SHA256 for the full set
    manifest.json                rules, both aggregates, git state
    exclusion-list.tsv           every tracked file omitted from
                                 source/: path, SHA256, reason
    commits.txt                  packaged HEAD and commit range
    diff.patch                   base..HEAD diff (only with --base)
    CROSS-CHECK-README.md        layout and recompute instructions

Manifest semantics match Tests/run-stage13f-regression.py exactly:
git mode hashes the working-tree bytes of `git ls-files` paths;
walk mode (no git) hashes every regular file except .git/ and
__pycache__/. The full manifest covers all of those files; the
source-only manifest additionally excludes historical evidence
directories (Tests/evidence-*/). Aggregates are SHA256 over
"<sha256>  <path>" lines sorted by path, joined with "\\n".

Historical evidence directories are omitted from source/ by
default and itemised in exclusion-list.tsv with their hashes, so
every full-manifest row still verifies from this package alone.
Pass --evidence-dir Tests/evidence-<round>-fix to ship the current
round's evidence under source/, or --include-history-evidence to
ship all of it. The working-tree state (clean, or the exact
git status --porcelain lines) is recorded in manifest.json;
--require-clean refuses to package a dirty tree.
"""
import argparse
import datetime
import hashlib
import json
import pathlib
import subprocess
import sys
import zipfile

ZIP_DATE = (1980, 1, 1, 0, 0, 0)  # reproducible entry timestamps


def is_historical_evidence(rel):
    parts = pathlib.PurePosixPath(rel).parts
    return len(parts) >= 2 and parts[0] == "Tests" and parts[1].startswith("evidence-")


def aggregate(rows):
    ordered = sorted(rows, key=lambda row: row[1])
    return hashlib.sha256(
        "\n".join(f"{sha}  {rel}" for sha, rel in ordered).encode()).hexdigest()


def run_git(root, *args):
    try:
        result = subprocess.run(["git", *args], cwd=root,
                                capture_output=True, text=True, timeout=120)
    except Exception:
        return None
    return result if result.returncode == 0 else None


def collect_rows(root, out_path):
    """Returns (mode, [(sha256, relpath), ...] sorted by relpath)."""
    listed = run_git(root, "ls-files")
    rows = []
    if listed is not None and listed.stdout.strip():
        for rel in sorted(listed.stdout.splitlines()):
            target = root / rel
            data = target.read_bytes() if target.is_file() else b""
            rows.append((hashlib.sha256(data).hexdigest(), rel))
        return "git", rows
    out_resolved = out_path.resolve()
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        rel = path.relative_to(root)
        if ".git" in rel.parts or "__pycache__" in rel.parts:
            continue
        if path.resolve() == out_resolved:
            continue
        rows.append((hashlib.sha256(path.read_bytes()).hexdigest(), rel.as_posix()))
    # Canonical order is the path string (as in git mode), not Path
    # components: the same file set must aggregate identically with
    # and without .git.
    rows.sort(key=lambda row: row[1])
    return "walk", rows


def git_state(root):
    head = run_git(root, "rev-parse", "HEAD")
    if head is None or not head.stdout.strip():
        return {"git_head": "unavailable", "git_dirty": "unavailable",
                "git_dirty_files": "unavailable"}
    status = run_git(root, "status", "--porcelain")
    if status is None:
        return {"git_head": head.stdout.strip(), "git_dirty": "unavailable",
                "git_dirty_files": "unavailable"}
    lines = [line for line in status.stdout.splitlines() if line]
    return {"git_head": head.stdout.strip(), "git_dirty": bool(lines),
            "git_dirty_files": lines}


def commits_text(root, state, base, head_ref):
    lines = [f"git_head: {state['git_head']}",
             f"base: {base or 'none'}",
             f"head: {head_ref}"]
    if state["git_head"] == "unavailable":
        lines.append("commit log unavailable (no git)")
        return "\n".join(lines) + "\n"
    log_args = ["log", "--oneline", f"{base}..{head_ref}"] if base else ["log", "--oneline", "-20", head_ref]
    log = run_git(root, *log_args)
    lines.append("")
    lines.append(log.stdout.rstrip("\n") if log is not None else "commit log unavailable")
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--source-root", type=pathlib.Path,
                        default=pathlib.Path(__file__).resolve().parents[1])
    parser.add_argument("--out", required=True, type=pathlib.Path)
    parser.add_argument("--base", default=None,
                        help="git ref for diff.patch and the commits.txt range")
    parser.add_argument("--head", default="HEAD",
                        help="git ref ending the commits/diff range (default HEAD)")
    parser.add_argument("--evidence-dir", action="append", default=[],
                        metavar="Tests/evidence-<round>-fix",
                        help="evidence directory to ship under source/ (repeatable)")
    parser.add_argument("--include-history-evidence", action="store_true",
                        help="ship all Tests/evidence-*/ directories under source/")
    parser.add_argument("--require-clean", action="store_true",
                        help="refuse to package when the git working tree is dirty")
    args = parser.parse_args()

    root = args.source_root.resolve()
    if not root.is_dir():
        parser.error(f"source root is not a directory: {root}")
    state = git_state(root)
    if args.require_clean and state["git_dirty"] is True:
        print("package-crosscheck: working tree is dirty; refusing with --require-clean",
              file=sys.stderr)
        for line in state["git_dirty_files"]:
            print(f"  {line}", file=sys.stderr)
        return 2

    mode, rows = collect_rows(root, args.out)
    source_only_rows = [(sha, rel) for sha, rel in rows if not is_historical_evidence(rel)]
    shipped_evidence_dirs = {pathlib.PurePosixPath(d).as_posix().rstrip("/")
                             for d in args.evidence_dir}

    def shipped(rel):
        if not is_historical_evidence(rel):
            return True
        if args.include_history_evidence:
            return True
        return any(rel == d or rel.startswith(d + "/") for d in shipped_evidence_dirs)

    exclusions = []
    for sha, rel in rows:
        if not shipped(rel):
            exclusions.append((sha, rel,
                               "historical evidence directory Tests/evidence-*/: "
                               "retained in the full manifest; bytes omitted from "
                               "source/ (ship with --include-history-evidence)"))

    meta = {
        "format": "linguabridge-evidence-manifest/1",
        "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "git": state,
        "rules": {
            "mode": mode,
            "inclusion": ("git mode: every path listed by `git ls-files`, hashed from the "
                          "working-tree bytes; walk mode (no git): every regular file under "
                          "the source root except the exclusions below"),
            "line_format": ("aggregate lines are '<sha256>  <relative path>' (two spaces); "
                            "TSV rows are '<sha256>\\t<relative path>', sorted by path"),
            "aggregate_recipe": ("SHA256 of the UTF-8 bytes of the aggregate lines sorted "
                                 "by path, joined with '\\n', no trailing newline"),
            "exclusions": [
                {"pattern": "Tests/evidence-*/", "applies_to": "source-only manifest",
                 "reason": ("historical per-round run evidence; retained in the full "
                            "manifest and itemised in package exclusion lists")},
                {"pattern": ".git/", "applies_to": "both manifests (walk mode)",
                 "reason": "version-control internals, never tracked source"},
                {"pattern": "__pycache__/", "applies_to": "both manifests (walk mode)",
                 "reason": "Python bytecode cache, regenerated from source"},
                {"pattern": "untracked files", "applies_to": "both manifests (git mode)",
                 "reason": "git ls-files lists tracked paths only; untracked files appear in git_dirty_files instead"},
            ],
        },
        "full": {"file": "manifest-full.tsv", "file_count": len(rows),
                 "sha256": aggregate(rows)},
        "source_only": {"file": "manifest-source-only.tsv",
                        "file_count": len(source_only_rows),
                        "sha256": aggregate(source_only_rows),
                        "excluded_evidence_file_count": len(rows) - len(source_only_rows)},
        "package": {
            "source_prefix": "source/",
            "evidence_dirs_shipped": sorted(shipped_evidence_dirs),
            "include_history_evidence": bool(args.include_history_evidence),
            "excluded_file_count": len(exclusions),
            "base": args.base,
            "head": args.head,
        },
    }

    readme = f"""# Cross-check package

Packaged HEAD: `{state['git_head']}` (git_dirty: {state['git_dirty']}).
Source-only manifest SHA256: `{meta['source_only']['sha256']}`
({meta['source_only']['file_count']} files). Full manifest SHA256:
`{meta['full']['sha256']}` ({meta['full']['file_count']} files).

## Layout

- `source/` — the tracked source tree. Historical evidence
  directories (`Tests/evidence-*/`) are omitted unless listed under
  `package.evidence_dirs_shipped` in `manifest.json` or
  `--include-history-evidence` was used.
- `manifest-source-only.tsv` / `manifest-full.tsv` — per-file
  SHA256 rows (`<sha256>\\t<path>`, sorted by path).
- `manifest.json` — inclusion/exclusion rules, both aggregates,
  and the git state at packaging time (including the exact
  `git status --porcelain` dirty list).
- `exclusion-list.tsv` — every tracked file omitted from
  `source/`: path, SHA256, reason.
- `commits.txt`, `diff.patch` (when a base ref was given).

## Recompute (single package, no splicing)

1. Source-only aggregate: hash each file named in
   `manifest-source-only.tsv` under `source/`, compare with its
   row, then SHA256 the lines `<sha256>  <path>` (two spaces)
   sorted by path and joined with `\\n` (no trailing newline).
   The result must equal `source_only.sha256` in `manifest.json`
   and the run evidence's `source_only_manifest_sha256`.
2. Full aggregate: every row of `manifest-full.tsv` either ships
   under `source/` with matching bytes or appears in
   `exclusion-list.tsv` with the same SHA256. The same recipe
   over all full rows must equal `full.sha256` and the run
   evidence's `source_manifest_sha256`.
3. Run binding: `run.json` / `summary.json` inside the shipped
   evidence directory carry `git_head`, `plan_sha256`,
   `source_manifest_sha256`, `source_only_manifest_sha256` and
   `git_dirty_files` for the exact tree that produced them.
"""

    entries = {}
    for sha, rel in rows:
        if shipped(rel):
            entries[f"source/{rel}"] = (root / rel).read_bytes()
    entries["manifest-full.tsv"] = "".join(
        f"{sha}\t{rel}\n" for sha, rel in rows).encode()
    entries["manifest-source-only.tsv"] = "".join(
        f"{sha}\t{rel}\n" for sha, rel in source_only_rows).encode()
    entries["manifest.json"] = (json.dumps(meta, indent=2) + "\n").encode()
    entries["exclusion-list.tsv"] = "".join(
        f"{rel}\t{sha}\t{reason}\n" for sha, rel, reason in exclusions).encode()
    entries["commits.txt"] = commits_text(root, state, args.base, args.head).encode()
    if args.base and state["git_head"] != "unavailable":
        diff = run_git(root, "diff", f"{args.base}..{args.head}")
        entries["diff.patch"] = (diff.stdout if diff is not None else "").encode()
    entries["CROSS-CHECK-README.md"] = readme.encode()

    args.out.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(args.out, "w", zipfile.ZIP_DEFLATED) as zf:
        for name in sorted(entries):
            info = zipfile.ZipInfo(name, ZIP_DATE)
            info.compress_type = zipfile.ZIP_DEFLATED
            if name.startswith("source/"):
                mode_bits = (root / name[len("source/"):]).stat().st_mode
                info.external_attr = (mode_bits & 0xFFFF) << 16
            zf.writestr(info, entries[name])

    # Self-check: recompute the source-only aggregate from the ZIP alone.
    with zipfile.ZipFile(args.out) as zf:
        recomputed = []
        for sha, rel in source_only_rows:
            data = zf.read(f"source/{rel}")
            recomputed.append((hashlib.sha256(data).hexdigest(), rel))
    if aggregate(recomputed) != meta["source_only"]["sha256"]:
        print("package-crosscheck: self-check failed: source-only aggregate "
              "does not recompute from the ZIP", file=sys.stderr)
        return 1
    zip_sha = hashlib.sha256(args.out.read_bytes()).hexdigest()
    print(f"package: {args.out}")
    print(f"zip_sha256: {zip_sha}")
    print(f"git_head: {state['git_head']} git_dirty: {state['git_dirty']}")
    print(f"source_only: {len(source_only_rows)} files sha256 {meta['source_only']['sha256']}")
    print(f"full: {len(rows)} files sha256 {meta['full']['sha256']}")
    print(f"excluded from source/: {len(exclusions)} files (see exclusion-list.tsv)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
