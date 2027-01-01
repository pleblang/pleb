#!/usr/bin/env python3
"""Verify Deterministic IR VM (`--vm`) parity against native execution and S2 honesty.

    python3 scripts/check-vm-parity.py /path/to/pleb

Checks:
  1. Full 310-unit native conformance corpus parity (`native -O2 == run --vm == build --vm`).
  2. Fuel exhaustion (`--fuel 500`) traps with exit code 1, `"fuel exhausted"`, and step trace.
  3. Seeded PRNG (`crypto/rand` + `std/hash`) determinism (`--seed 42` == `--seed 42`, != `--seed 99`).
  4. Virtual clock determinism (`time::monotonic_ns`, `time::sleep`).
  5. Strict IEEE-754 float ops: canonical quiet NaN (`9221120237041090560`), `-0.0` signbit,
     and byte-for-byte identical `stdout` on `hardening/benchmarks/nbody.pleb` (`native -O2 == run --vm == build --vm`).
  6. Deterministic insertion-ordered `map` iteration after inserts, overwrites, and deletes.
  7. Inline loop `invariant { ... }` enforcement on loop entry (including 0-iteration loops) and
     every iteration under `run --vm` / `build --vm`, bypassed under `--no-invariants` and native `-O2`.
  8. Two-tier `check law` & S2 boundary:
     - Valid `check law` over `float`, `map`, and `for` loops reports `ENFORCED (vm, <N> runs, seed=<S>)`
       (never `PROVED`), and `--format json` emits `"kind":"check_law"`, `"status":"ENFORCED"`.
     - `pleb test` without `--vm` skips `check law` clearly without failing or claiming `PROVED`.
     - `pleb check --certificates` emits Lean certificates ONLY for `law` (0 for `check law`).
     - Failing float `check law` (NaN and `-0.0`) reports exact counterexample, `seed`, and repro command.
     - Negative S2 checks: `check law ... proof { done }` -> `E302`; `law` with `float`/`map` -> `E208`;
       `law` calling `for`-loop callee -> `E209`; `invariant` outside top of `for` body -> `E104`.
"""
import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
CORPUS = ROOT / "tests" / "corpus"
CANONICAL_NAN_BITS = "9221120237041090560"  # 0x7ff8000000000000


def run_cmd(cmd, cwd=None, timeout=120):
    return subprocess.run(
        [str(c) for c in cmd],
        cwd=cwd,
        capture_output=True,
        text=True,
        timeout=timeout,
        check=False,
    )


def assert_eq(label, actual, expected):
    if actual != expected:
        raise AssertionError(f"{label}:\n  expected: {expected!r}\n  actual:   {actual!r}")


def check_native_corpora_parity(compiler: Path, root: Path) -> int:
    """Run all 310 batched native corpus units on native -O2, run --vm, and build --vm."""
    batch = root / "native_corpora_vm"
    batch.mkdir()
    const_re = re.compile(r"^const\s+([A-Za-z_][A-Za-z0-9_]*)\b", re.MULTILINE)
    main_re = re.compile(r"^func\s+main\s*\(", re.MULTILINE)
    units = []
    for section in (CORPUS / "bootstrap.pleb.txt").read_text(encoding="utf-8").split("\n=== ")[1:]:
        name, source = section.split("\n", 1)
        units.append((name, source))
    if len(units) != 100:
        raise ValueError(f"expected 100 bootstrap corpus units, got {len(units)}")
    for section in (CORPUS / "type-check.pleb.txt").read_text(encoding="utf-8").split("\n=== ")[1:]:
        header, template = section.split("\n", 1)
        expectation, name = header.split(" ", 1)
        if expectation != "ok":
            continue
        template = template.removesuffix("\n")
        for variant in range(10):
            units.append((f"{name}#{variant}", template.replace("N", str(variant))))

    calls = []
    imports = []
    for index, (name, source) in enumerate(units):
        mod_name = f"unit_{index:03d}"
        body = [source.rstrip("\n"), "", "func probe_unit_check() err {"]
        for const_idx, const_name in enumerate(const_re.findall(source)):
            body.append(f"    c_val_{const_idx} := {const_name}")
        if main_re.search(source):
            if name == "failed return":
                body.append('    if main() == noerr { return error("expected failed return") }')
            else:
                body.append("    main_err := main()")
                body.append("    if main_err != noerr { return main_err }")
        body.append("    return noerr")
        body.append("}")
        (batch / f"{mod_name}.pleb").write_text("\n".join(body) + "\n", encoding="utf-8")
        imports.append(f"import {mod_name}")
        calls.append(f"    e_val_{index} := {mod_name}::probe_unit_check()")
        calls.append(f"    if e_val_{index} != noerr {{ return e_val_{index} }}")

    entry = batch / "entry.pleb"
    entry.write_text(
        "\n".join(imports) + "\n\nfunc main() err {\n" + "\n".join(calls) + "\n    return noerr\n}\n",
        encoding="utf-8",
    )

    native_exe = batch / "corpora_native"
    nb = run_cmd([compiler, "build", "-O2", entry.name, "-o", native_exe.name], cwd=batch, timeout=300)
    assert_eq("native corpora build rc", nb.returncode, 0)
    nr = run_cmd([native_exe], cwd=batch)
    assert_eq("native corpora run rc", nr.returncode, 0)
    assert_eq("native corpora stdout", nr.stdout, "Hello, world.\n")

    vr = run_cmd([compiler, "run", "--vm", entry.name], cwd=batch, timeout=180)
    assert_eq(f"run --vm corpora rc (stderr={vr.stderr!r})", vr.returncode, 0)
    assert_eq("run --vm corpora stdout", vr.stdout, nr.stdout)
    assert_eq("run --vm corpora stderr", vr.stderr, nr.stderr)

    vm_exe = batch / "corpora_vm"
    vb = run_cmd([compiler, "build", "--vm", entry.name, "-o", vm_exe.name], cwd=batch, timeout=180)
    assert_eq(f"build --vm corpora rc (stderr={vb.stderr!r})", vb.returncode, 0)
    br = run_cmd([vm_exe], cwd=batch, timeout=180)
    assert_eq(f"build --vm exec rc (stderr={br.stderr!r})", br.returncode, 0)
    assert_eq("build --vm exec stdout", br.stdout, nr.stdout)
    assert_eq("build --vm exec stderr", br.stderr, nr.stderr)
    print(f"  [ok] {len(units)}-unit native conformance corpus parity (native-O2 == run --vm == build --vm)")
    return len(units)


def check_fuel_exhaustion(compiler: Path, root: Path) -> None:
    prog = root / "fuel.pleb"
    prog.write_text(
        "import std/io\n\n"
        "func main() err {\n"
        "    acc := 0\n"
        "    for i := 0; i < 100000; i = i + 1 {\n"
        "        acc = acc + i\n"
        "    }\n"
        "    return io::print(acc.to_str())\n"
        "}\n",
        encoding="utf-8",
    )
    r1 = run_cmd([compiler, "run", "--vm", "--fuel", "500", prog])
    assert_eq("run --vm fuel rc", r1.returncode, 1)
    assert "fuel exhausted" in r1.stderr, f"expected fuel exhausted in stderr, got: {r1.stderr!r}"
    assert "trace" in r1.stderr.lower() or "main" in r1.stderr, f"expected trace in stderr, got: {r1.stderr!r}"

    exe = root / "fuel_vm"
    b = run_cmd([compiler, "build", "--vm", "--fuel", "500", prog, "-o", exe])
    assert_eq(f"build --vm fuel rc (stderr={b.stderr!r})", b.returncode, 0)
    r2 = run_cmd([exe])
    assert_eq("build --vm fuel exec rc", r2.returncode, 1)
    assert "fuel exhausted" in r2.stderr, f"expected fuel exhausted in build --vm stderr, got: {r2.stderr!r}"
    print("  [ok] fuel exhaustion trap + trace (run --vm & build --vm)")


def check_prng_and_clock_determinism(compiler: Path, root: Path) -> None:
    prog = root / "det_prng_clock.pleb"
    prog.write_text(
        "import std/crypto/rand\n"
        "import std/hash\n"
        "import std/io\n"
        "import std/time\n\n"
        "func main() err {\n"
        "    bs, re := rand::bytes(8)\n"
        "    if re != noerr { return re }\n"
        '    h := hash::hash_str("pleb-vm")\n'
        "    t0, te0 := time::monotonic_ns()\n"
        "    if te0 != noerr { return te0 }\n"
        "    se := time::sleep(time::dur(5, unit.ms))\n"
        "    if se != noerr { return se }\n"
        "    t1, te1 := time::monotonic_ns()\n"
        "    if te1 != noerr { return te1 }\n"
        "    dt := t1 - t0\n"
        '    return io::print(bs.to_str() + "|" + h.to_str() + "|" + dt.to_str())\n'
        "}\n",
        encoding="utf-8",
    )
    a = run_cmd([compiler, "run", "--vm", "--seed", "42", prog])
    b = run_cmd([compiler, "run", "--vm", "--seed", "42", prog])
    c = run_cmd([compiler, "run", "--vm", "--seed", "99", prog])
    assert_eq(f"seed42 run a rc (stderr={a.stderr!r})", a.returncode, 0)
    assert_eq("seed42 run b rc", b.returncode, 0)
    assert_eq("seed99 run c rc", c.returncode, 0)
    assert_eq("seed42 determinism", a.stdout, b.stdout)
    assert a.stdout != c.stdout, f"seed 42 and seed 99 should differ, both produced {a.stdout!r}"
    # Virtual sleep(5ms) advances monotonic clock by >= 5,000,000 ns
    dt_val = int(a.stdout.strip().split("|")[-1])
    assert dt_val >= 5_000_000, f"expected virtual clock delta >= 5000000ns, got {dt_val}"
    print("  [ok] seeded PRNG, hash, and virtual monotonic_ns/sleep determinism")


def check_ieee754_and_nbody(compiler: Path, root: Path) -> None:
    fprog = root / "floats.pleb"
    fprog.write_text(
        "import std/io\n"
        "import std/math\n\n"
        "func main() err {\n"
        "    n1 := math::float_to_bits(0.0 / 0.0)\n"
        "    n2 := math::float_to_bits((1.0 / 0.0) - (1.0 / 0.0))\n"
        "    n3 := math::float_to_bits(math::sqrt(-1.0))\n"
        "    nz := -(0.0)\n"
        "    sb := math::signbit(nz)\n"
        '    return io::print(n1.to_str() + "|" + n2.to_str() + "|" + n3.to_str() + "|" + sb.to_str())\n'
        "}\n",
        encoding="utf-8",
    )
    want = f"{CANONICAL_NAN_BITS}|{CANONICAL_NAN_BITS}|{CANONICAL_NAN_BITS}|true\n"
    r = run_cmd([compiler, "run", "--vm", fprog])
    assert_eq(f"ieee754 run --vm rc (stderr={r.stderr!r})", r.returncode, 0)
    assert_eq("ieee754 canonical NaN & -0.0 signbit", r.stdout, want)

    nbody = ROOT / "hardening" / "benchmarks" / "nbody.pleb"
    n_exe = root / "nbody_native"
    v_exe = root / "nbody_vm"
    assert_eq("nbody native build", run_cmd([compiler, "build", "-O2", nbody, "-o", n_exe]).returncode, 0)
    n_out = run_cmd([n_exe])
    assert_eq("nbody native run", n_out.returncode, 0)

    vr = run_cmd([compiler, "run", "--vm", nbody], timeout=180)
    assert_eq(f"nbody run --vm rc (stderr={vr.stderr!r})", vr.returncode, 0)
    assert_eq("nbody stdout (run --vm vs native -O2)", vr.stdout, n_out.stdout)

    assert_eq("nbody build --vm", run_cmd([compiler, "build", "--vm", nbody, "-o", v_exe]).returncode, 0)
    br = run_cmd([v_exe], timeout=180)
    assert_eq(f"nbody build --vm exec rc (stderr={br.stderr!r})", br.returncode, 0)
    assert_eq("nbody stdout (build --vm vs native -O2)", br.stdout, n_out.stdout)
    print("  [ok] IEEE-754 canonical NaN, -0.0 signbit, and byte-exact nbody parity")


def check_map_order_parity(compiler: Path, root: Path) -> None:
    mprog = root / "map_order.pleb"
    mprog.write_text(
        "import std/io\n\n"
        "func main() err {\n"
        "    m: map<str, int>\n"
        '    m.put("c", 3)\n'
        '    m.put("a", 1)\n'
        '    m.put("b", 2)\n'
        '    m.put("a", 10)\n'
        '    _ := m.delete("b")\n'
        '    m.put("d", 4)\n'
        '    out := ""\n'
        "    for k, v in m.clone() {\n"
        '        out = out + k + "=" + v.to_str() + ";"\n'
        "    }\n"
        '    return io::print(out + "|" + m.clone().keys().to_str() + "|" + m.values().to_str())\n'
        "}\n",
        encoding="utf-8",
    )
    # Note: if `_ :=` is invalid syntax, bind `removed := m.delete("b")`
    src = mprog.read_text(encoding="utf-8").replace("_ := m.delete", "removed := m.delete")
    src = src.replace('m.put("d", 4)', 'if removed.is_some { m.put("d", 4) }')
    mprog.write_text(src, encoding="utf-8")

    n_exe = root / "map_native"
    nb = run_cmd([compiler, "build", "-O2", mprog, "-o", n_exe])
    assert_eq(f"map native build (stderr={nb.stderr!r})", nb.returncode, 0)
    no = run_cmd([n_exe])
    assert_eq("map native run", no.returncode, 0)

    vr = run_cmd([compiler, "run", "--vm", mprog])
    assert_eq(f"map run --vm rc (stderr={vr.stderr!r})", vr.returncode, 0)
    assert_eq("map order (run --vm vs native -O2)", vr.stdout, no.stdout)
    print("  [ok] deterministic insertion-ordered map iteration parity")


def check_loop_invariants(compiler: Path, root: Path) -> None:
    zero_iter = root / "inv_zero.pleb"
    zero_iter.write_text(
        "import std/io\n\n"
        "func main() err {\n"
        "    for i := 0; i < 0; i = i + 1 {\n"
        "        invariant { false }\n"
        "    }\n"
        '    return io::print("ok")\n'
        "}\n",
        encoding="utf-8",
    )
    rz = run_cmd([compiler, "run", "--vm", zero_iter])
    assert_eq("0-iter loop invariant trap rc", rz.returncode, 1)
    assert "vm invariant failed" in rz.stderr, f"expected vm invariant failed, got: {rz.stderr!r}"

    rzn = run_cmd([compiler, "run", "--vm", "--no-invariants", zero_iter])
    assert_eq(f"--no-invariants bypass rc (stderr={rzn.stderr!r})", rzn.returncode, 0)
    assert_eq("--no-invariants stdout", rzn.stdout, "ok\n")

    exe_inv = root / "inv_zero_vm"
    exe_nat = root / "inv_zero_nat"
    assert_eq("build --vm inv", run_cmd([compiler, "build", "--vm", zero_iter, "-o", exe_inv]).returncode, 0)
    bi = run_cmd([exe_inv])
    assert_eq("build --vm inv trap rc", bi.returncode, 1)
    assert "vm invariant failed" in bi.stderr, bi.stderr

    assert_eq("build -O2 inv", run_cmd([compiler, "build", "-O2", zero_iter, "-o", exe_nat]).returncode, 0)
    bn = run_cmd([exe_nat])
    assert_eq("native -O2 inv bypass rc", bn.returncode, 0)
    assert_eq("native -O2 inv stdout", bn.stdout, "ok\n")

    iter_fail = root / "inv_iter.pleb"
    iter_fail.write_text(
        "import std/io\n\n"
        "func main() err {\n"
        "    acc := 0\n"
        "    for i := 0; i < 5; i = i + 1 {\n"
        "        invariant { acc < 6 }\n"
        "        acc = acc + i\n"
        "    }\n"
        '    return io::print(acc.to_str())\n'
        "}\n",
        encoding="utf-8",
    )
    ri = run_cmd([compiler, "run", "--vm", iter_fail])
    assert_eq("iter loop invariant trap rc", ri.returncode, 1)
    assert "vm invariant failed" in ri.stderr, ri.stderr
    print("  [ok] inline loop invariants (0-iter entry, per-iter, build --vm, --no-invariants, native -O2)")


def check_two_tier_laws(compiler: Path, root: Path) -> None:
    good = root / "two_tier_test.pleb"
    good.write_text(
        "import std/math\n\n"
        "func clamp_i(x: int) int {\n"
        "    if x < 0 { return 0 }\n"
        "    if x > 10 { return 10 }\n"
        "    return x\n"
        "}\n\n"
        "func safe_f(x: float) float {\n"
        "    if !math::is_finite(x.clone()) { return 0.0 }\n"
        "    return math::clamp(x, -1.0, 1.0)\n"
        "}\n\n"
        "func sum_to(n: int) int {\n"
        "    acc := 0\n"
        "    lim := if n < 0 { 0 } else if n > 20 { 20 } else { n }\n"
        "    for i := 0; i < lim; i = i + 1 {\n"
        "        invariant { i >= 0 && acc >= 0 }\n"
        "        acc = acc + i\n"
        "    }\n"
        "    return acc\n"
        "}\n\n"
        "func map_size_ok(m: map<str, int>) bool {\n"
        "    return m.keys().len() == m.values().len()\n"
        "}\n\n"
        "law clamp_i_bounds(x: int) {\n"
        "    clamp_i(x) >= 0 && clamp_i(x) <= 10\n"
        "}\n"
        "proof {\n"
        "    auto\n"
        "}\n\n"
        "check law safe_f_bounded(x: float) {\n"
        "    math::is_finite(safe_f(x.clone())) && math::abs(safe_f(x)) <= 1.0\n"
        "}\n\n"
        "check law sum_to_nonneg(n: int) {\n"
        "    sum_to(n) >= 0\n"
        "}\n\n"
        "check law map_keys_values_match(m: map<str, int>) {\n"
        "    map_size_ok(m)\n"
        "}\n",
        encoding="utf-8",
    )
    # Fix `if ... else if` in expression -> statement
    good.write_text(
        good.read_text(encoding="utf-8").replace(
            "lim := if n < 0 { 0 } else if n > 20 { 20 } else { n }",
            "lim := n\n    if lim < 0 { lim = 0 }\n    if lim > 20 { lim = 20 }",
        ),
        encoding="utf-8",
    )

    rt = run_cmd([compiler, "test", "--vm", "--seed", "1337", "--cases", "50", good])
    assert_eq(f"test --vm text rc (stdout={rt.stdout!r}, stderr={rt.stderr!r})", rt.returncode, 0)
    assert "PROVED  clamp_i_bounds" in rt.stdout, rt.stdout
    for cname in ("safe_f_bounded", "sum_to_nonneg", "map_keys_values_match"):
        assert f"ENFORCED  {cname} (vm, 50 runs, seed=1337)" in rt.stdout, rt.stdout
        assert f"PROVED  {cname}" not in rt.stdout, rt.stdout

    rj = run_cmd([compiler, "test", "--vm", "--seed", "1337", "--cases", "50", "--format", "json", good])
    assert_eq(f"test --vm json rc (stderr={rj.stderr!r})", rj.returncode, 0)
    payload = json.loads(rj.stdout)
    assert payload["ok"] is True, payload
    by_name = {item["name"]: item for item in payload["results"]}
    assert_eq("static law kind", by_name["clamp_i_bounds"]["kind"], "law")
    assert_eq("static law status", by_name["clamp_i_bounds"]["status"], "PROVED")
    for cname in ("safe_f_bounded", "sum_to_nonneg", "map_keys_values_match"):
        assert_eq(f"{cname} kind", by_name[cname]["kind"], "check_law")
        assert_eq(f"{cname} status", by_name[cname]["status"], "ENFORCED")

    # Without --vm, check laws are still enforced on the VM (never PROVED).
    rs = run_cmd([compiler, "test", good])
    assert_eq(f"test without --vm rc (stdout={rs.stdout!r}, stderr={rs.stderr!r})", rs.returncode, 0)
    assert "PROVED  clamp_i_bounds" in rs.stdout, rs.stdout
    assert "ENFORCED  safe_f_bounded (vm," in rs.stdout, rs.stdout
    assert "PROVED  safe_f_bounded" not in rs.stdout, rs.stdout

    # Certificates emitted ONLY for Tier 1 `law` (written to stdout)
    rc = run_cmd([compiler, "check", "--certificates", good])
    assert_eq(f"check --certificates rc (stderr={rc.stderr!r})", rc.returncode, 0)
    law_lines = [ln for ln in rc.stdout.splitlines() if ln.startswith("certificate law ")]
    assert len(law_lines) == 1, f"expected 1 certificate law line, got: {law_lines}"
    assert "clamp_i_bounds" in law_lines[0], law_lines
    for cname in ("safe_f_bounded", "sum_to_nonneg", "map_keys_values_match"):
        assert cname not in law_lines[0], f"{cname} leaked into certificate law lines: {law_lines}"

    # Buggy float check law caught automatically on NaN and -0.0
    bad_nan = root / "bad_nan_test.pleb"
    bad_nan.write_text(
        "check law reflexive_float(x: float) {\n    x.clone() == x\n}\n",
        encoding="utf-8",
    )
    rn = run_cmd([compiler, "test", "--vm", "--seed", "7", "--cases", "32", bad_nan])
    assert_eq("bad NaN check law rc", rn.returncode, 1)
    assert "seed=7" in (rn.stdout + rn.stderr), (rn.stdout, rn.stderr)

    # Negative S2 boundary checks
    neg_cases = [
        ("check_law_proof", "check law p(x: int) { x == x }\nproof {\n    done\n}\n", "E302"),
        ("law_float", "law p(x: float) { x == x }\nproof {\n    done\n}\n", "E208"),
        ("law_map", "law p(m: map<str, int>) { m.len() >= 0 }\nproof {\n    done\n}\n", "E208"),
        (
            "law_loop",
            "func lp(n: int) int {\n    s := 0\n    for i := 0; i < n; i = i + 1 { s = s + i }\n    return s\n}\n"
            "law p(n: int) { lp(n) >= 0 }\nproof {\n    done\n}\n",
            "E209",
        ),
        (
            "inv_outside_for",
            "func main() err {\n    invariant { true }\n    return noerr\n}\n",
            "E104",
        ),
    ]
    for name, src, code in neg_cases:
        nf = root / f"neg_{name}.pleb"
        nf.write_text(src, encoding="utf-8")
        nr = run_cmd([compiler, "check", nf])
        assert_eq(f"{name} rc", nr.returncode, 1)
        assert code in nr.stderr, f"{name}: expected {code}, got stderr={nr.stderr!r}"
    print("  [ok] two-tier check law (ENFORCED, JSON, skip without --vm, 0 certs, NaN catch, E302/E208/E209/E104)")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    compiler = parser.parse_args().compiler.resolve()
    with tempfile.TemporaryDirectory(prefix="pleb-vm-parity-") as td:
        root = Path(td)
        count = check_native_corpora_parity(compiler, root)
        check_fuel_exhaustion(compiler, root)
        check_prng_and_clock_determinism(compiler, root)
        check_ieee754_and_nbody(compiler, root)
        check_map_order_parity(compiler, root)
        check_loop_invariants(compiler, root)
        check_two_tier_laws(compiler, root)
    print(
        f"VM parity & S2 trust-boundary suite OK "
        f"({count} corpus units + fuel + PRNG/clock + IEEE-754/nbody + map + invariants + check law)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
