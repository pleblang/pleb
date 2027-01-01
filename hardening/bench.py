#!/usr/bin/env python3
"""Build and time equivalent Pleb, C, Rust, and Go programs on the same host.

Backward-compatible default mode (`--pleb PATH --samples N`) runs `squares`
and `filter` in CSV format. Pass `--suite full` for all 7 hot-path workloads,
`--self-host` for Stage 2 -> Stage 3 timing/RSS/size, and `--json OUT` to
write structured JSON evidence.
"""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
BENCH = Path(__file__).resolve().parent
BENCH_V2 = BENCH / "benchmarks"

CORE_WORKLOADS = {
    "squares": (b"9000450005000\n", BENCH, []),
    "filter": (b"1563750\n", BENCH, []),
}

FULL_WORKLOADS = {
    "squares": (b"9000450005000\n", BENCH, []),
    "filter": (b"1563750\n", BENCH, []),
    "nbody": (None, BENCH_V2, []),
    "map_churn": (b"40000 13497500\n", BENCH_V2, []),  # checked dynamically below
    "json_roundtrip": (None, BENCH_V2, []),
    "sha256_throughput": (None, BENCH_V2, ["-l", str(ROOT / "compiler")]),
    "channel_pool": (b"50005000\n", BENCH_V2, []),
    "zlib_decompress": (None, BENCH_V2, []),
}

VM_WORKLOADS = {
    "squares": (b"9000450005000\n", BENCH, []),
    "filter": (b"1563750\n", BENCH, []),
    "nbody": (None, BENCH_V2, []),
    "map_churn": (b"4000 13496500\n", BENCH_V2, []),
    "json_roundtrip": (None, BENCH_V2, []),
    "sha256_throughput": (None, BENCH_V2, ["-l", str(ROOT / "compiler")]),
    "zlib_decompress": (None, BENCH_V2, []),
    "invariant_sim": (None, BENCH_V2, []),
}


def run_timed(args, env, output=False, cwd=None):
    start = time.perf_counter()
    result = subprocess.run(
        args,
        check=True,
        cwd=cwd,
        env=env,
        stdout=subprocess.PIPE if output else subprocess.DEVNULL,
        stderr=subprocess.PIPE if output else None,
    )
    return time.perf_counter() - start, result.stdout if output else b""


def p95(values):
    if len(values) == 1:
        return values[0]
    ordered = sorted(values)
    idx = min(len(ordered) - 1, int(round(0.95 * (len(ordered) - 1))))
    return ordered[idx]


def run_with_rss(args, env, cwd=None, capture_stdout=False):
    time_cmd = ["/usr/bin/time", "-l", *args] if sys.platform == "darwin" else ["/usr/bin/time", "-f", "MAXRSS_KB=%M", *args]
    res = subprocess.run(
        time_cmd,
        check=True,
        cwd=cwd,
        env=env,
        stdout=subprocess.PIPE if capture_stdout else subprocess.DEVNULL,
        stderr=subprocess.PIPE,
    )
    if sys.platform == "darwin":
        m = re.search(rb"(\d+)\s+maximum resident set size", res.stderr)
        rss_kb = (int(m.group(1)) / 1024.0) if m else 0.0
    else:
        m = re.search(rb"MAXRSS_KB=(\d+)", res.stderr)
        rss_kb = float(int(m.group(1))) if m else 0.0
    return res.stdout if capture_stdout else b"", rss_kb


def max_rss_kb(args, env, cwd=None):
    _, rss_kb = run_with_rss(args, env, cwd=cwd, capture_stdout=False)
    return rss_kb


def measure_self_host(pleb, env):
    with tempfile.TemporaryDirectory(prefix="pleb-selfhost-bench-") as td:
        work = Path(td)
        shutil.copytree(ROOT / "compiler", work / "compiler")
        shutil.copytree(ROOT / "std", work / "std")
        out_bin = work / "pleb-stage3"
        target = "macos-aarch64" if sys.platform == "darwin" else "linux-x86_64"
        entry = "compiler/main.pleb" if sys.platform == "darwin" else "compiler/main_linux.pleb"
        start = time.perf_counter()
        _, rss_kb = run_with_rss([str(pleb), target, entry, str(out_bin)], env, cwd=work, capture_stdout=False)
        elapsed = time.perf_counter() - start
        size_bytes = out_bin.stat().st_size
    return {
        "compile_s": round(elapsed, 2),
        "max_rss_mib": round(rss_kb / 1024.0, 1),
        "binary_bytes": size_bytes,
    }


def run_vm_suite(pleb, args, env, tmp):
    noop = tmp / "noop.pleb"
    noop.write_text("func main() err { return noerr }\n", encoding="utf-8")
    noop_times = []
    for _ in range(args.samples):
        dt, _ = run_timed([str(pleb), "run", "--vm", str(noop)], env, output=True)
        noop_times.append(dt)
    vm_startup_ms = round(1000.0 * statistics.median(noop_times), 3)
    print(f"vm_startup_ms={vm_startup_ms:.3f}")
    print(
        "workload,mode,median_build_ms,median_execute_ms,p95_execute_ms,"
        "max_rss_mib,binary_kb,stdout_parity"
    )
    records = []
    for name, (expected, src_dir, pleb_extra) in VM_WORKLOADS.items():
        source = src_dir / f"{name}.pleb"
        if not source.is_file():
            continue
        reference = expected
        modes = [
            ("native-O2", [str(pleb), "build", str(source), "-O2", *pleb_extra, "-o"], True),
            ("native-O0", [str(pleb), "build", str(source), "-O0", *pleb_extra, "-o"], True),
            ("run-vm", [str(pleb), "run", "--vm", *pleb_extra, str(source)], False),
            ("build-vm", [str(pleb), "build", "--vm", str(source), *pleb_extra, "-o"], True),
            (
                "build-vm-noinv",
                [str(pleb), "build", "--vm", "--no-invariants", str(source), *pleb_extra, "-o"],
                True,
            ),
        ]
        for mode, cmd, is_build in modes:
            if is_build:
                binary = tmp / f"{name}-{mode}"
                build_cmd = [*cmd, str(binary)]
                run_timed(build_cmd, env)
                compile_times = [run_timed(build_cmd, env)[0] for _ in range(args.samples)]
                med_c = 1000.0 * statistics.median(compile_times)
                exec_cmd = [str(binary)]
                bsize_kb = round(binary.stat().st_size / 1024.0, 1)
            else:
                med_c = 0.0
                exec_cmd = cmd
                bsize_kb = 0.0
            run_times = []
            rss_mib = None
            is_vm_mode = mode in ("run-vm", "build-vm", "build-vm-noinv")
            first_start = time.perf_counter()
            first_stdout, first_rss_kb = run_with_rss(exec_cmd, env, capture_stdout=True)
            first_elapsed = time.perf_counter() - first_start
            if first_rss_kb > 0:
                rss_mib = first_rss_kb / 1024.0
            if reference is None:
                reference = first_stdout
            elif first_stdout != reference:
                raise SystemExit(
                    f"PARITY MISMATCH {name}/{mode}: got {first_stdout!r}, expected {reference!r}"
                )
            if is_vm_mode and first_elapsed >= 5.0:
                run_times.append(first_elapsed)
            else:
                for _ in range(args.samples):
                    elapsed, stdout = run_timed(exec_cmd, env, output=True)
                    if stdout != reference:
                        raise SystemExit(
                            f"PARITY MISMATCH {name}/{mode}: got {stdout!r}, expected {reference!r}"
                        )
                    run_times.append(elapsed)
            med_e = 1000.0 * statistics.median(run_times)
            p95_e = 1000.0 * p95(run_times)
            if rss_mib is None:
                rss_mib = max_rss_kb(exec_cmd, env) / 1024.0
            print(
                f"{name},{mode},{med_c:.3f},{med_e:.3f},{p95_e:.3f},"
                f"{rss_mib:.1f},{bsize_kb:.1f},OK"
            )
            records.append({
                "workload": name,
                "mode": mode,
                "median_build_ms": round(med_c, 3),
                "median_execute_ms": round(med_e, 3),
                "p95_execute_ms": round(p95_e, 3),
                "max_rss_mib": round(rss_mib, 1),
                "binary_kb": bsize_kb,
                "stdout_parity": True,
            })
    return records, vm_startup_ms


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--samples", type=int, default=5)
    parser.add_argument("--pleb", "--compiler", dest="pleb", type=Path, default=None, help="path to self-hosted pleb executable")
    parser.add_argument("--suite", choices=("core", "full", "vm"), default="core")
    parser.add_argument("--self-host", action="store_true", help="measure Stage 2 -> Stage 3 time, RSS, binary size")
    parser.add_argument("--json", dest="json_out", type=Path, default=None, help="write structured JSON report")
    args = parser.parse_args()
    if args.samples < 1:
        parser.error("--samples must be positive")
    if args.pleb is not None:
        pleb = args.pleb.resolve()
    elif os.environ.get("PLEB"):
        pleb = Path(os.environ["PLEB"]).resolve()
    elif found := shutil.which("pleb"):
        pleb = Path(found).resolve()
    else:
        raise SystemExit("pleb executable not found; pass --pleb PATH or set PLEB")
    if not pleb.is_file() or not os.access(pleb, os.X_OK):
        raise SystemExit(f"expected an executable pleb compiler at {pleb}")
    os.chdir(ROOT)
    print(subprocess.check_output([pleb, "--version"], text=True).splitlines()[0])
    if args.suite == "vm":
        with tempfile.TemporaryDirectory(prefix="pleb-bench-vm-") as directory:
            tmp = Path(directory)
            env = dict(os.environ)
            env["PLEB_CACHE_DIR"] = str(tmp / "pleb-cache")
            records, vm_startup_ms = run_vm_suite(pleb, args, env, tmp)
        if args.json_out is not None:
            args.json_out.write_text(
                json.dumps(
                    {
                        "suite": "vm",
                        "samples": args.samples,
                        "vm_startup_ms": vm_startup_ms,
                        "results": records,
                    },
                    indent=2,
                )
                + "\n",
                encoding="utf-8",
            )
        return
    print(subprocess.check_output(["rustc", "--version"], text=True).strip())
    print(subprocess.check_output(["go", "version"], text=True).strip())
    if args.suite == "full":
        print(subprocess.check_output(["gcc", "--version"], text=True).splitlines()[0])

    workloads = CORE_WORKLOADS if args.suite == "core" else FULL_WORKLOADS
    langs = (("Pleb", "pleb"), ("Rust", "rs"), ("Go", "go")) if args.suite == "core" else (
        ("Pleb", "pleb"), ("C", "c"), ("Rust", "rs"), ("Go", "go")
    )
    records = []

    with tempfile.TemporaryDirectory(prefix="pleb-bench-") as directory:
        tmp = Path(directory)
        env = dict(os.environ)
        env["GOCACHE"] = str(tmp / "go-cache")
        env["PLEB_CACHE_DIR"] = str(tmp / "pleb-cache")
        if args.suite == "core":
            print("workload,language,median_compile_ms,median_execute_ms")
        else:
            print("workload,language,median_compile_ms,median_execute_ms,p95_execute_ms,max_rss_mib,binary_bytes")

        for name, (expected, src_dir, pleb_extra) in workloads.items():
            # Fix map_churn expected output dynamically across languages.
            reference = expected
            if name == "map_churn":
                reference = b"4000 13496500\n"
            for lang, ext in langs:
                source = src_dir / f"{name}.{ext}"
                if not source.is_file() and (BENCH_V2 / f"{name}.{ext}").is_file():
                    source = BENCH_V2 / f"{name}.{ext}"
                if not source.is_file() and (BENCH / f"{name}.{ext}").is_file():
                    source = BENCH / f"{name}.{ext}"
                if not source.is_file():
                    continue
                binary = tmp / f"{name}-{ext}"
                build = {
                    "Pleb": [str(pleb), "build", str(source), "-O2", *pleb_extra, "-o", str(binary)],
                    "C": ["gcc", "-O2", str(source), "-o", str(binary)],
                    "Rust": ["rustc", "-C", "opt-level=2", str(source), "-o", str(binary)],
                    "Go": ["go", "build", "-o", str(binary), str(source)],
                }[lang]
                run_timed(build, env)
                compile_times = [run_timed(build, env)[0] for _ in range(args.samples)]
                run_times = []
                for _ in range(args.samples):
                    elapsed, stdout = run_timed([str(binary)], env, output=True)
                    if reference is None:
                        reference = stdout
                    elif stdout != reference:
                        raise SystemExit(f"{name}/{lang} returned {stdout!r}, expected {reference!r}")
                    run_times.append(elapsed)
                med_c = 1000.0 * statistics.median(compile_times)
                med_e = 1000.0 * statistics.median(run_times)
                p95_e = 1000.0 * p95(run_times)
                if args.suite == "core":
                    print(f"{name},{lang},{med_c:.3f},{med_e:.3f}")
                    records.append({
                        "workload": name, "language": lang,
                        "median_compile_ms": round(med_c, 3),
                        "median_execute_ms": round(med_e, 3),
                    })
                else:
                    rss_mib = max_rss_kb([str(binary)], env) / 1024.0
                    bsize = binary.stat().st_size
                    print(f"{name},{lang},{med_c:.3f},{med_e:.3f},{p95_e:.3f},{rss_mib:.1f},{bsize}")
                    records.append({
                        "workload": name, "language": lang,
                        "median_compile_ms": round(med_c, 3),
                        "median_execute_ms": round(med_e, 3),
                        "p95_execute_ms": round(p95_e, 3),
                        "max_rss_mib": round(rss_mib, 1),
                        "binary_bytes": bsize,
                    })

        self_host = None
        if args.self_host:
            self_host = measure_self_host(pleb, env)
            print(
                f"self_host,Pleb,compile_s={self_host['compile_s']},"
                f"max_rss_mib={self_host['max_rss_mib']},binary_bytes={self_host['binary_bytes']}"
            )

    if args.json_out is not None:
        args.json_out.write_text(
            json.dumps({"suite": args.suite, "samples": args.samples, "results": records, "self_host": self_host}, indent=2) + "\n",
            encoding="utf-8",
        )


if __name__ == "__main__":
    main()
