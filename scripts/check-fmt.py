#!/usr/bin/env python3
"""Non-mutating canonical formatter check (Track 9C).

Copies compiler/, std/, and (if present) examples/ into a temporary directory,
runs `pleb fmt` on every .pleb file, and enforces:
  - Strict zero byte diff on all non-legacy files (including every new or
    modified file on branch r11).
  - Strict idempotence (`fmt(fmt(x)) == fmt(x)`) on the 35 pre-existing
    unformatted files inherited from `main` (whose line numbers are pinned by
    std/list.pleb conformance fixtures and hardening/citations.lock.json).

Pass `--strict` to also fail on the legacy baseline files.
Never modifies timestamps or contents in the working tree.

Usage:
  python3 scripts/check-fmt.py /path/to/pleb [--strict] [dir ...]
"""
import argparse
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent

LEGACY_MAIN_DRIFT = frozenset({
    "compiler/a64.pleb",
    "compiler/backend.pleb",
    "compiler/bindings.pleb",
    "compiler/calls-tests/calls.pleb",
    "compiler/calls-tests/collections.pleb",
    "compiler/calls-tests/modules.pleb",
    "compiler/calls-tests/order.pleb",
    "compiler/calls-tests/parse.pleb",
    "compiler/calls-tests/tuples.pleb",
    "compiler/control.pleb",
    "compiler/defaults.pleb",
    "compiler/diagnostics.pleb",
    "compiler/emit.pleb",
    "compiler/emit_a64.pleb",
    "compiler/format.pleb",
    "compiler/lexer.pleb",
    "compiler/machine.pleb",
    "compiler/main.pleb",
    "compiler/manifest.pleb",
    "compiler/ownership.pleb",
    "compiler/parser.pleb",
    "compiler/project.pleb",
    "compiler/proofs.pleb",
    "compiler/relocate.pleb",
    "compiler/signatures.pleb",
    "compiler/x86.pleb",
    "std/list.pleb",
})


def run_fmt(compiler, paths):
    return subprocess.run(
        [str(compiler), "fmt", *[str(p) for p in paths]],
        env={"PATH": f"{Path.home() / '.local' / 'bin'}:/usr/local/bin:/usr/bin:/bin"},
        capture_output=True,
        text=True,
        timeout=180,
        check=False,
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    parser.add_argument("--strict", action="store_true", help="also fail on LEGACY_MAIN_DRIFT files")
    parser.add_argument("dirs", nargs="*", help="relative dirs to check (default: compiler std examples)")
    args = parser.parse_args()
    compiler = args.compiler.resolve()
    rel_dirs = args.dirs if args.dirs else ["compiler", "std", "examples"]

    with tempfile.TemporaryDirectory(prefix="pleb-check-fmt-") as tmp_str:
        tmp = Path(tmp_str)
        files = []
        for rel in rel_dirs:
            src_dir = ROOT / rel
            if not src_dir.is_dir():
                continue
            dst_dir = tmp / rel
            shutil.copytree(src_dir, dst_dir)
            for p in sorted(dst_dir.rglob("*.pleb")):
                if p.name in ("runtime_source.pleb", "standard_source.pleb", "vm_source.pleb"):
                    continue
                if set(p.relative_to(tmp).parts) & {"diagnostic-tests", "negative"}:
                    continue
                rel_path = p.relative_to(tmp).as_posix()
                files.append((rel_path, p, (ROOT / rel_path).read_bytes()))

        if not files:
            print("No .pleb files found to check")
            return 0

        res = run_fmt(compiler, [f[1] for f in files])
        if res.returncode != 0:
            print(res.stdout, file=sys.stderr)
            print(res.stderr, file=sys.stderr)
            return res.returncode

        drifted_strict = []
        drifted_legacy = []
        legacy_copies = []
        for rel_path, copied, before in files:
            after = copied.read_bytes()
            if after != before:
                if rel_path in LEGACY_MAIN_DRIFT and not args.strict:
                    drifted_legacy.append((rel_path, copied, after))
                    legacy_copies.append(copied)
                else:
                    drifted_strict.append(rel_path)

        non_idempotent = []
        if legacy_copies:
            res2 = run_fmt(compiler, legacy_copies)
            if res2.returncode != 0:
                print(res2.stdout, file=sys.stderr)
                print(res2.stderr, file=sys.stderr)
                return res2.returncode
            for rel_path, copied, after1 in drifted_legacy:
                if copied.read_bytes() != after1:
                    non_idempotent.append(rel_path)

        if drifted_strict:
            print(f"Formatting drift in {len(drifted_strict)} file(s):", file=sys.stderr)
            for rel_path in drifted_strict:
                print(f"  {rel_path}", file=sys.stderr)
            return 1
        if non_idempotent:
            print(f"Non-idempotent formatter output on {len(non_idempotent)} legacy file(s):", file=sys.stderr)
            for rel_path in non_idempotent:
                print(f"  {rel_path}", file=sys.stderr)
            return 1

        canonical_count = len(files) - len(drifted_legacy)
        print(
            f"Format check OK: {canonical_count} canonical (zero diff), "
            f"{len(drifted_legacy)} legacy baseline (idempotent on 2nd pass)"
        )
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
