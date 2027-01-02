#!/usr/bin/env python3
"""Differential optimizer parity (-O0 vs -O1 vs -O2) and <50ms incremental build gate.

Track 1F:
  Compiles and runs edge-case programs (bignum overflow promotion, IEEE-754
  NaN/-0.0/inf, CoW & S1 RC/unique elision, UTF-8 + escaped backslash literals,
  binary io::read_bytes/create_bytes, std/compress/zlib round-trips, Python zlib
  bidirectional interop, S4 corrupt-stream errors, and all 8 benchmark workloads)
  at -O0, -O1, and -O2 with --no-cache, asserting identical exit code, stdout,
  and stderr.

Track 7-P2:
  Creates a multi-module project (pleb.toml + main.pleb + 4 sibling modules +
  std/json + sha256 + std/compress/zlib imports) with an isolated PLEB_CACHE_DIR,
  warms the cache, applies 5 sequential source edits to main.pleb, asserts each
  rebuilt binary emits the edited value, asserts median incremental build latency
  < 50.0 ms, and asserts byte-for-byte SHA-256 identity between warm-cache and
  --no-cache cold builds at both -O0 and -O2.
"""
import argparse
import hashlib
import os
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import time
import zlib

ROOT = Path(__file__).resolve().parent.parent
BENCH = ROOT / "hardening"
BENCH_V2 = BENCH / "benchmarks"

WORKLOADS = [
    ("squares", BENCH, []),
    ("filter", BENCH, []),
    ("nbody", BENCH_V2, []),
    ("map_churn", BENCH_V2, []),
    ("json_roundtrip", BENCH_V2, []),
    ("sha256_throughput", BENCH_V2, ["-l", str(ROOT / "compiler")]),
    ("channel_pool", BENCH_V2, []),
    ("zlib_decompress", BENCH_V2, []),
]

OPT_LEVELS = ("-O0", "-O1", "-O2")


def sha256_file(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run_cmd(cmd, env, cwd=None, timeout=180):
    return subprocess.run(
        cmd,
        cwd=cwd,
        env=env,
        capture_output=True,
        timeout=timeout,
        check=False,
    )


def pleb_escape(text):
    return text.replace("\\", "\\\\").replace('"', '\\"')


def check_parity_case(pleb, env, work, name, pleb_source, extra_args=None, check_fn=None):
    src_path = pleb_source if isinstance(pleb_source, Path) else work / f"{name}.pleb"
    if not isinstance(pleb_source, Path):
        src_path.write_text(pleb_source, encoding="utf-8", newline="\n")
    extra = extra_args or []
    baseline = None
    for level in OPT_LEVELS:
        out = work / f"{name}{level}"
        build = run_cmd(
            [str(pleb), "build", str(src_path), level, "--no-cache", *extra, "-o", str(out)],
            env=env,
            cwd=ROOT,
        )
        if build.returncode != 0:
            raise AssertionError(
                f"{name} ({level}) build failed ({build.returncode}):\n"
                f"{build.stdout.decode(errors='replace')}\n{build.stderr.decode(errors='replace')}"
            )
        run = run_cmd([str(out)], env=env, cwd=work)
        result = (run.returncode, run.stdout, run.stderr)
        if baseline is None:
            baseline = result
            if run.returncode != 0:
                raise AssertionError(
                    f"{name} ({level}) exited {run.returncode}:\n"
                    f"{run.stdout.decode(errors='replace')}\n{run.stderr.decode(errors='replace')}"
                )
            if check_fn is not None:
                check_fn(run.stdout)
        elif result != baseline:
            raise AssertionError(
                f"{name}: parity mismatch between {OPT_LEVELS[0]} and {level}:\n"
                f"  -O0: rc={baseline[0]} out={baseline[1]!r} err={baseline[2]!r}\n"
                f"  {level}: rc={result[0]} out={result[1]!r} err={result[2]!r}"
            )
    print(f"  [OK] {name} (-O0 == -O1 == -O2)")


def test_overflow_bignum():
    return """import std/io

func main() err {
    max_i := 9223372036854775807
    min_i := -9223372036854775807 - 1
    acc := 9223372036854775800
    for i := 0; i < 15; i = i + 1 {
        acc = acc + 1
    }
    over1 := max_i.clone() + 1
    under1 := min_i.clone() - 1
    qneg := min_i.clone() / -1
    big_mul := (max_i.clone() + 10) * (max_i.clone() + 20)
    mixed_add := over1.clone() + 7
    mixed_cmp1 := over1.clone() > max_i.clone()
    mixed_cmp2 := under1.clone() < min_i.clone()
    mixed_cmp3 := qneg.clone() == max_i.clone() + 1
    lines := acc.to_str() + "|" + over1.to_str() + "|" + under1.to_str() + "|" +
            qneg.to_str() + "|" + big_mul.to_str() + "|" + mixed_add.to_str() + "|" +
            mixed_cmp1.to_str() + "|" + mixed_cmp2.to_str() + "|" + mixed_cmp3.to_str()
    return io::print(lines)
}
"""


def test_float_edge_cases():
    return """import std/io

struct FloatBox {
    v: float,
}

func bump(b: &mut FloatBox, delta: float) {
    b.v = b.v.clone() + delta
}

func main() err {
    z := 0.0
    nz := -0.0
    nan := z.clone() / z.clone()
    pinf := 1.0 / z.clone()
    ninf := -1.0 / z.clone()
    box := FloatBox{v: 3.5}
    bump(&mut box, 2.25)
    before := box.v.clone()
    bump(&mut box, -1.75)
    after := box.v.clone()
    neg_m := -box.v
    neg_z_eq := nz == z
    out := (nan.clone() < 0.0).to_str() + "|" +
            (nan.clone() <= 0.0).to_str() + "|" +
            (nan.clone() > 0.0).to_str() + "|" +
            (nan.clone() >= 0.0).to_str() + "|" +
            (nan.clone() == nan.clone()).to_str() + "|" +
            (nan != nan).to_str() + "|" +
            neg_z_eq.to_str() + "|" +
            (pinf > 1.0e300).to_str() + "|" +
            (ninf < -1.0e300).to_str() + "|" +
            before.to_str() + "|" + after.to_str() + "|" + neg_m.to_str()
    return io::print(out)
}
"""


def test_cow_and_rc_elision():
    return """import std/io

struct Pair {
    a: list<int>,
    b: map<str, int>,
}

func make_pair(n: int) Pair {
    xs: list<int>
    ms: map<str, int>
    for i := 0; i < n; i = i + 1 {
        xs.push(i.clone() * 3)
        ms.put("k" + i.to_str(), i.clone())
    }
    return Pair{a: xs, b: ms}
}

func mutate_copy(src: list<int>) (list<int>, list<int>) {
    snap := src.clone()
    work := src
    work.push(999)
    work[0] = -42
    return snap, work
}

func main() err {
    base := [10, 20, 30, 40]
    snap, work := mutate_copy(base)
    p := make_pair(6)
    p_snap := p.clone()
    p.a.push(777)
    p.b.put("extra", 88)
    has_extra_snap := p_snap.b.get("extra").is_some
    has_extra_p := p.b.get("extra").is_some
    out := snap[0].to_str() + ":" + snap.len().to_str() + "|" +
            work[0].to_str() + ":" + work.len().to_str() + ":" + work[4].to_str() + "|" +
            p_snap.a.len().to_str() + ":" + p.a.len().to_str() + "|" +
            has_extra_snap.to_str() + ":" + has_extra_p.to_str()
    return io::print(out)
}
"""


def test_place_writes():
    """In-place writes at every place shape, each with a second owner that must not change."""
    return """import std/io

struct Body {
    pos:  list<float>,
    mass: float,
    live: bool,
    tag:  byte,
    raw:  list<byte>,
    id:   int,
    name: str,
}

func set_floats(xs: &mut list<float>, v: float) {
    for i := 0; i < xs.len(); i = i + 1 { xs[i.clone()] = v.clone() + xs[i.clone()] }
}

func set_bytes(xs: &mut list<byte>, v: byte) {
    for i := 0; i < xs.len(); i = i + 1 { xs[i.clone()] = v.clone() }
}

func edit(bodies: &mut list<Body>, at: int) {
    bodies[at.clone()].pos[1] = 9.5
    bodies[at.clone()].mass = bodies[at.clone()].mass * 2.0
    bodies[at.clone()].live = false
    bodies[at.clone()].tag = 0x2a
    bodies[at.clone()].raw[0] = 0xfe
    bodies[at.clone()].id = 9223372036854775807 + 1
    bodies[at.clone()].id = bodies[at.clone()].id * 2
    bodies[at].name = "edited" + "!"
}

func show(b: &Body) str {
    return b.pos.to_str() + b.mass.to_str() + b.live.to_str() + b.tag.to_str() + b.raw.to_str() +
            b.id.to_str() + b.name.clone()
}

func main() err {
    one := Body{pos: [1.0, 2.0], mass: 3.5, live: true, tag: 0x01, raw: [0x01, 0x02], id: 7, name: "one"}
    bodies := [one.clone(), one.clone()]
    shared := bodies.clone()
    edit(&mut bodies, 1)
    edit(&mut bodies, 1)
    fs: list<float> = [1.0, 2.0]
    fs_old := fs.clone()
    set_floats(&mut fs, 0.5)
    bs: list<byte> = [0x01, 0x02]
    bs_old := bs.clone()
    set_bytes(&mut bs, 0x09)
    ints: list<int> = [1, 2]
    ints[0] = 9223372036854775807 + 2
    ints[1] = ints[0].clone()
    ints[0] = 5
    grid: list<list<int>> = [[1], [2]]
    row := grid[0].clone()
    grid[0][0] = 8
    flags: list<bool> = [true, false]
    flags[1] = true
    m := map<str, list<float>>{"k": [1.0]}
    m_old := m.clone()
    m["k"][0] = 4.0
    out := show(&bodies[0]) + "|" + show(&bodies[1]) + "|" + show(&shared[1]) + "|" + show(&one) +
            "|" + fs.to_str() + fs_old.to_str() + bs.to_str() + bs_old.to_str() + ints.to_str() +
            grid.to_str() + row.to_str() + flags.to_str() + m.to_str() + m_old.to_str()
    return io::print(out)
}
"""


def assert_place_writes(stdout):
    one = b"[1, 2]3.5true0x01[0x01, 0x02]7one"
    edited = b"[1, 9.5]14false0x2a[0xfe, 0x02]18446744073709551616edited!"
    lists = (
        b"[1.5, 2.5][1, 2][0x09, 0x09][0x01, 0x02][5, 9223372036854775809]"
        b"[[8], [2]][1][true, true]{k: [4]}{k: [1]}"
    )
    want = b"|".join([one, edited, one, one, lists]) + b"\n"
    assert stdout == want, f"place_writes:\n  got  {stdout!r}\n  want {want!r}"


def check_place_write_faults(pleb, env, work):
    """A write outside the list stops the program the same way at every level."""
    for kind, value in (("float", "1.5"), ("byte", "0x05"), ("str", '"x"')):
        for index in ("2", "0 - 1", "9223372036854775807 + 1"):
            faults = set()
            for level in OPT_LEVELS:
                src = work / "place_fault.pleb"
                src.write_text(
                    f"func put(xs: &mut list<{kind}>, at: int) {{ xs[at] = {value} }}\n\n"
                    f"func main() err {{\n    xs: list<{kind}> = [{value}, {value}]\n"
                    f"    put(&mut xs, {index})\n    return noerr\n}}\n",
                    encoding="utf-8",
                )
                out = work / "place_fault"
                build = run_cmd([str(pleb), "build", str(src), level, "--no-cache", "-o", str(out)], env=env, cwd=ROOT)
                assert build.returncode == 0, build.stderr.decode(errors="replace")
                run = run_cmd([str(out)], env=env, cwd=work)
                faults.add((run.returncode, run.stdout, run.stderr))
            assert len(faults) == 1, f"list<{kind}>[{index}]: {faults}"
            code, _, message = faults.pop()
            assert code != 0 and message, f"list<{kind}>[{index}] did not fault"
    print("  [OK] place_write_faults (-O0 == -O1 == -O2)")


def test_utf8_and_binary_io(work):
    target_path = str(work / "bin-roundtrip.dat")
    escaped_path = pleb_escape(target_path)
    return f"""import std/io
import std/math/bits

func main() err {{
    label := "\\\\hello-λ.txt"
    buf: list<byte>
    for i := 0; i < 256; i = i + 1 {{
        buf.push(bits::low_byte(i.clone()))
    }}
    if io::exists("{escaped_path}") {{
        rmerr := io::remove("{escaped_path}")
        if rmerr != noerr {{ return rmerr }}
    }}
    werr := io::create_bytes("{escaped_path}", buf)
    if werr != noerr {{ return werr }}
    got, rerr := io::read_bytes("{escaped_path}")
    if rerr != noerr {{ return rerr }}
    sum := 0
    bad := 0
    for i := 0; i < got.len(); i = i + 1 {{
        v := bits::byte_to_int(got[i.clone()].clone())
        if v != i {{ bad = bad + 1 }}
        sum = sum + v
    }}
    return io::print(label + "|" + label.len().to_str() + "|" + got.len().to_str() + "|" + sum.to_str() + "|" + bad.to_str())
}}
"""


def test_zlib_roundtrip_and_errors(work):
    def write_bytes_expr(var_name, data):
        lines = [f"    {var_name}: list<byte>"]
        for b in data:
            lines.append(f"    {var_name}.push(0x{b:02x})")
        return "\n".join(lines)

    # Prepare payloads for bidirectional Python <-> Pleb interop.
    payloads = {
        "empty": b"",
        "short": b"hello verified pleb zlib!",
        "json": (b'{"k":"pleb_row","n":42,"ok":true}\n' * 80),
        "binary": bytes(range(256)) * 4,
    }
    p_files = {}
    for pname, pdata in payloads.items():
        raw_p = work / f"zlib_{pname}.raw"
        raw_p.write_bytes(pdata)
        p_files[pname] = raw_p
        for lvl in (0, 1, 6, 9):
            py_z = work / f"zlib_{pname}_py{lvl}.z"
            py_z.write_bytes(zlib.compress(pdata, level=lvl))

    parts = [
        "import std/compress/zlib",
        "import std/io",
        "",
        "func bytes_eq(a: &list<byte>, b: &list<byte>) bool {",
        "    if a.len() != b.len() { return false }",
        "    for i := 0; i < a.len(); i = i + 1 {",
        "        if a[i.clone()] != b[i.clone()] { return false }",
        "    }",
        "    return true",
        "}",
        "",
        "func expect_bad(label: str, data: list<byte>) err {",
        "    ignored, e := zlib::decompress(data)",
        "    if e == noerr { return error(\"expected error for \" + label) }",
        "    return noerr",
        "}",
        "",
        "func main() err {",
    ]
    for pname in payloads:
        raw_esc = pleb_escape(str(p_files[pname]))
        parts.append(f'    raw_{pname}, er_{pname} := io::read_bytes("{raw_esc}")')
        parts.append(f"    if er_{pname} != noerr {{ return er_{pname} }}")
        for lvl in (0, 1, 6, 9):
            py_z_esc = pleb_escape(str(work / f"zlib_{pname}_py{lvl}.z"))
            out_z_esc = pleb_escape(str(work / f"zlib_{pname}_pleb{lvl}.z"))
            parts.append(f"    pz_{pname}_{lvl}, ep_{pname}_{lvl} := zlib::compress_level(raw_{pname}.clone(), {lvl})")
            parts.append(f"    if ep_{pname}_{lvl} != noerr {{ return ep_{pname}_{lvl} }}")
            parts.append(f'    if io::exists("{out_z_esc}") {{')
            parts.append(f'        rme_{pname}_{lvl} := io::remove("{out_z_esc}")')
            parts.append(f"        if rme_{pname}_{lvl} != noerr {{ return rme_{pname}_{lvl} }}")
            parts.append("    }")
            parts.append(f'    ew_{pname}_{lvl} := io::create_bytes("{out_z_esc}", pz_{pname}_{lvl}.clone())')
            parts.append(f"    if ew_{pname}_{lvl} != noerr {{ return ew_{pname}_{lvl} }}")
            parts.append(f"    rt_{pname}_{lvl}, ed_{pname}_{lvl} := zlib::decompress(pz_{pname}_{lvl})")
            parts.append(f"    if ed_{pname}_{lvl} != noerr {{ return ed_{pname}_{lvl} }}")
            parts.append(f'    if !bytes_eq(&rt_{pname}_{lvl}, &raw_{pname}) {{ return error("roundtrip mismatch {pname} lvl {lvl}") }}')
            parts.append(f'    pyz_{pname}_{lvl}, epy_{pname}_{lvl} := io::read_bytes("{py_z_esc}")')
            parts.append(f"    if epy_{pname}_{lvl} != noerr {{ return epy_{pname}_{lvl} }}")
            parts.append(f"    pyrt_{pname}_{lvl}, epyd_{pname}_{lvl} := zlib::decompress(pyz_{pname}_{lvl})")
            parts.append(f"    if epyd_{pname}_{lvl} != noerr {{ return epyd_{pname}_{lvl} }}")
            parts.append(f'    if !bytes_eq(&pyrt_{pname}_{lvl}, &raw_{pname}) {{ return error("py interop mismatch {pname} lvl {lvl}") }}')

    # S4 negative checks: malformed / corrupt streams.
    good_stored = list(zlib.compress(b"abc", level=0))
    bad_fcheck = list(good_stored)
    bad_fcheck[1] = (bad_fcheck[1] + 1) & 0xFF
    bad_nlen = list(good_stored)
    bad_nlen[5] ^= 0x01
    bad_adler = list(good_stored)
    bad_adler[-1] ^= 0xFF
    # Invalid block type 3: BFINAL=1, BTYPE=11 -> 0b111 = 0x07
    bad_btype3 = [0x78, 0x9C, 0x07, 0x00, 0x00, 0x00, 0x00, 0x01]
    # Bad CM (CM=9, CINFO=7 => 0x79), fix FCHECK so only CM fails.
    cmf_bad = 0x79
    flg_bad = (31 - ((cmf_bad * 256) % 31)) % 31
    bad_cm = [cmf_bad, flg_bad, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01]
    # FDICT set (0x78 0x20? Wait: 0x78*256 + 0x20 = 30752; 30752 % 31 = 0 -> valid FCHECK, FDICT=1).
    bad_fdict = [0x78, 0xBB, 0x00, 0x00, 0x00, 0x00, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01]
    # Out-of-window LZ77 distance (distance 1 with empty output): fixed lit/len 257 (len 3) + dist 0 (distance 1)
    # 257 => 7-bit code 0000001 (LSB-first: 1000000), dist 0 => 5-bit 00000
    # Header: BFINAL=1, BTYPE=01 => 011 (bits 0..2), next 7 bits = 1000000 => bit 3..9: bit3=1, rest 0 => bytes [0x0b, 0x00, 0x00]
    bad_dist = [0x78, 0x9C, 0x0B, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01]
    # Wait: ensure 0x78 0x20 is tested explicitly if valid FCHECK: 0x78*256=30720, 30720%31=30, +0x20(32)->62%31=0!
    assert (0x78 * 256 + 0x20) % 31 == 0
    bad_fdict_20 = [0x78, 0x20, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01]

    cases = [
        ("truncated", [0x78, 0x9C, 0x03]),
        ("bad_cm", bad_cm),
        ("bad_fcheck", bad_fcheck),
        ("fdict_set", bad_fdict_20),
        ("bad_nlen", bad_nlen),
        ("bad_btype3", bad_btype3),
        ("bad_dist", bad_dist),
        ("bad_adler", bad_adler),
        ("fdict_bb", bad_fdict),
    ]
    for idx, (cname, cbytes) in enumerate(cases):
        parts.append(write_bytes_expr(f"bad_{idx}", cbytes))
        parts.append(f'    be_{idx} := expect_bad("{cname}", bad_{idx})')
        parts.append(f"    if be_{idx} != noerr {{ return be_{idx} }}")

    parts.append('    return io::print("ZLIB_INTEROP_OK")')
    parts.append("}")
    src = "\n".join(parts) + "\n"

    def verify_py_decompress(stdout):
        assert stdout == b"ZLIB_INTEROP_OK\n", f"unexpected stdout: {stdout!r}"
        for pname, pdata in payloads.items():
            for lvl in (0, 1, 6, 9):
                blob = (work / f"zlib_{pname}_pleb{lvl}.z").read_bytes()
                got = zlib.decompress(blob)
                if got != pdata:
                    raise AssertionError(
                        f"Python zlib.decompress mismatch on {pname} level {lvl}: len {len(got)} != {len(pdata)}"
                    )

    return src, verify_py_decompress


def check_incremental_cache(pleb, work):
    proj = work / "inc-proj"
    proj.mkdir()
    (proj / "pleb.toml").write_text(
        '[package]\nname = "incdemo"\n',
        encoding="utf-8",
        newline="\n",
    )
    for idx in range(4):
        (proj / f"mod{idx}.pleb").write_text(
            "\n".join([
                "import std/json",
                "import std/compress/zlib",
                f"func compute_{idx}(n: int) int {{",
                '    raw := ("{\\"v\\":" + n.to_str() + "}").bytes()',
                "    z := zlib::compress(raw)",
                "    back, e := zlib::decompress(z)",
                "    if e != noerr { return -1 }",
                f"    return back.len() + {idx + 1}",
                "}",
                f"func label_{idx}() str {{ return \"m{idx}\" }}",
            ]) + "\n",
            encoding="utf-8",
            newline="\n",
        )

    def write_main(tag):
        (proj / "main.pleb").write_text(
            "\n".join([
                "import std/io",
                "import std/json",
                "import std/compress/zlib",
                "import sha256",
                "import mod0",
                "import mod1",
                "import mod2",
                "import mod3",
                "func main() err {",
                f"    total := mod0::compute_0({tag}) + mod1::compute_1({tag}) + mod2::compute_2({tag}) + mod3::compute_3({tag})",
                "    doc, pe := json::parse(\"{\\\"ok\\\":true}\")",
                "    if pe != noerr { return pe }",
                "    txt, se := json::stringify(doc)",
                "    if se != noerr { return se }",
                "    sum := sha256::digest(txt.bytes())",
                f"    return io::print(\"tag={tag} total=\" + total.to_str() + \" h0=\" + sum[0].to_str())",
                "}",
            ]) + "\n",
            encoding="utf-8",
            newline="\n",
        )

    cache_dir = work / "inc-cache"
    env = {
        "PATH": os.environ.get("PATH", "/usr/local/bin:/usr/bin:/bin"),
        "PLEB_CACHE_DIR": str(cache_dir),
    }
    out_cached = proj / "inc-app"
    out_cold = proj / "inc-app-cold"
    build_cmd = [str(pleb), "build", "main.pleb", "-l", str(ROOT / "compiler"), "-o", str(out_cached)]

    write_main(0)
    warm = run_cmd(build_cmd, env=env, cwd=proj)
    if warm.returncode != 0:
        raise AssertionError(
            f"incremental warm build failed ({warm.returncode}):\n"
            f"{warm.stdout.decode(errors='replace')}\n{warm.stderr.decode(errors='replace')}"
        )

    timings_ms = []
    for tag in range(1, 6):
        write_main(tag)
        t0 = time.perf_counter()
        res = run_cmd(build_cmd, env=env, cwd=proj)
        dt_ms = (time.perf_counter() - t0) * 1000.0
        if res.returncode != 0:
            raise AssertionError(
                f"incremental build {tag} failed:\n"
                f"{res.stdout.decode(errors='replace')}\n{res.stderr.decode(errors='replace')}"
            )
        exec_res = run_cmd([str(out_cached)], env=env, cwd=proj)
        if exec_res.returncode != 0:
            raise AssertionError(f"incremental binary {tag} failed: {exec_res.stderr!r}")
        expected_prefix = f"tag={tag} ".encode()
        if not exec_res.stdout.startswith(expected_prefix):
            raise AssertionError(
                f"incremental binary {tag} stale output: {exec_res.stdout!r}"
            )
        timings_ms.append(dt_ms)

    median_ms = statistics.median(timings_ms)
    # Byte-identity check at -O0 (warm cache vs --no-cache).
    cold_cmd = [str(pleb), "build", "main.pleb", "--no-cache", "-l", str(ROOT / "compiler"), "-o", str(out_cold)]
    cold = run_cmd(cold_cmd, env=env, cwd=proj)
    if cold.returncode != 0:
        raise AssertionError(f"cold -O0 build failed: {cold.stderr.decode(errors='replace')}")
    h_cached = sha256_file(out_cached)
    h_cold = sha256_file(out_cold)
    if h_cached != h_cold:
        raise AssertionError(f"-O0 cache byte mismatch: cached={h_cached} cold={h_cold}")

    # Byte-identity check at -O2 (warm cache vs --no-cache).
    o2_cold = proj / "inc-app-o2-cold"
    o2_warm = proj / "inc-app-o2-warm"
    for cmd_out, extra in ((o2_warm, []), (o2_warm, []), (o2_cold, ["--no-cache"])):
        res = run_cmd(
            [str(pleb), "build", "main.pleb", "-O2", *extra, "-l", str(ROOT / "compiler"), "-o", str(cmd_out)],
            env=env,
            cwd=proj,
        )
        if res.returncode != 0:
            raise AssertionError(f"-O2 cache check failed: {res.stderr.decode(errors='replace')}")
    if sha256_file(o2_warm) != sha256_file(o2_cold):
        raise AssertionError(
            f"-O2 cache byte mismatch: warm={sha256_file(o2_warm)} cold={sha256_file(o2_cold)}"
        )

    print(
        f"  [OK] incremental cache: timings_ms={[round(x, 2) for x in timings_ms]} "
        f"median={median_ms:.2f}ms (-O0 & -O2 byte-identical)"
    )
    if median_ms >= 50.0:
        raise AssertionError(f"incremental build median {median_ms:.2f} ms >= 50.0 ms budget")


def check_cross_program_shared_cache(pleb, work):
    proj = work / "shared-ed25519"
    proj.mkdir()
    cache_dir = work / "shared-ed25519-cache"
    env = {
        "PATH": os.environ.get("PATH", "/usr/local/bin:/usr/bin:/bin"),
        "PLEB_CACHE_DIR": str(cache_dir),
    }

    programs = [
        (
            "ed_sign",
            """import std/crypto/ed25519
import std/encoding/hex
import std/io

func main() err {
    seed, e0 := hex::decode("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60")
    if e0 != noerr { return e0 }
    pub, e1 := ed25519::public_key(&seed)
    if e1 != noerr { return e1 }
    msg: list<byte> = []
    sig, e2 := ed25519::sign(&seed, &msg)
    if e2 != noerr { return e2 }
    ok, e3 := ed25519::verify(&pub, &msg, &sig)
    if e3 != noerr { return e3 }
    return io::print("sign:" + ok.to_str() + ":" + hex::encode(&pub).slice(0, 12))
}
""",
            b"sign:true:d75a980182b1\n",
        ),
        (
            "ed_kex",
            """import std/bytes
import std/crypto/aes
import std/crypto/chacha20
import std/crypto/ed25519
import std/crypto/hmac
import std/crypto/sha256
import std/io

func main() err {
    priv_a: list<byte>
    priv_b: list<byte>
    for i := 0; i < 32; i = i + 1 {
        priv_a.push(0x11)
        priv_b.push(0x22)
    }
    pub_a, ea := ed25519::x25519_public(&priv_a)
    if ea != noerr { return ea }
    pub_b, eb := ed25519::x25519_public(&priv_b)
    if eb != noerr { return eb }
    s1, e1 := ed25519::x25519(&priv_a, &pub_b)
    if e1 != noerr { return e1 }
    s2, e2 := ed25519::x25519(&priv_b, &pub_a)
    if e2 != noerr { return e2 }
    mac := hmac::sum_sha256(&s1, &s2)
    return io::print("kex:" + bytes::equal(&s1, &s2).to_str() + ":" + mac.len().to_str())
}
""",
            b"kex:true:32\n",
        ),
        (
            "ed_no_io",
            """import std/crypto/ed25519
import std/process

func main() err {
    if !ed25519::valid_key_len(32) || !ed25519::valid_sig_len(64) {
        return process::exit(2)
    }
    return process::exit(0)
}
""",
            b"",
        ),
    ]

    cached_bins = {}
    for name, src, expected in programs:
        src_path = proj / f"{name}.pleb"
        src_path.write_text(src, encoding="utf-8", newline="\n")
        out_cached = proj / f"{name}_cached"
        res = run_cmd([str(pleb), "build", str(src_path), "-O2", "-o", str(out_cached)], env=env, cwd=proj)
        if res.returncode != 0:
            raise AssertionError(
                f"shared-cache build failed for {name} ({res.returncode}):\n"
                f"{res.stdout.decode(errors='replace')}\n{res.stderr.decode(errors='replace')}"
            )
        run = run_cmd([str(out_cached)], env=env, cwd=proj)
        if run.returncode != 0 or run.stdout != expected:
            raise AssertionError(
                f"shared-cache binary {name} failed: rc={run.returncode} out={run.stdout!r} err={run.stderr!r}"
            )
        cached_bins[name] = (src_path, out_cached, expected)

    # Rebuild the first program against the populated shared cache and verify byte identity vs --no-cache.
    for name, (src_path, out_cached, expected) in cached_bins.items():
        if name == "ed_sign":
            res = run_cmd([str(pleb), "build", str(src_path), "-O2", "-o", str(out_cached)], env=env, cwd=proj)
            if res.returncode != 0:
                raise AssertionError(
                    f"shared-cache rebuild failed for {name} ({res.returncode}):\n"
                    f"{res.stderr.decode(errors='replace')}"
                )
        out_cold = proj / f"{name}_cold"
        cold = run_cmd(
            [str(pleb), "build", str(src_path), "-O2", "--no-cache", "-o", str(out_cold)],
            env=env,
            cwd=proj,
        )
        if cold.returncode != 0:
            raise AssertionError(
                f"no-cache build failed for {name} ({cold.returncode}):\n"
                f"{cold.stderr.decode(errors='replace')}"
            )
        h_cached = sha256_file(out_cached)
        h_cold = sha256_file(out_cold)
        if h_cached != h_cold:
            raise AssertionError(
                f"shared-cache byte mismatch for {name}: cached={h_cached} cold={h_cold}"
            )
        run_cold = run_cmd([str(out_cold)], env=env, cwd=proj)
        if run_cold.returncode != 0 or run_cold.stdout != expected:
            raise AssertionError(
                f"no-cache binary {name} failed: rc={run_cold.returncode} out={run_cold.stdout!r}"
            )
    print("  [OK] cross-program shared-cache (-O2, std/crypto/ed25519, 3 programs byte-identical to --no-cache)")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    parser.add_argument("--skip-cache-budget", action="store_true")
    args = parser.parse_args()
    pleb = args.compiler.resolve()

    with tempfile.TemporaryDirectory(prefix="pleb-opt-parity-") as td:
        work = Path(td)
        env = dict(os.environ)
        env["PLEB_CACHE_DIR"] = str(work / "parity-cache")

        print("=== Track 1F: Differential Optimizer Parity (-O0 vs -O1 vs -O2) ===")
        expected_overflow = (
            f"{9223372036854775800 + 15}|{9223372036854775807 + 1}|{-9223372036854775808 - 1}|"
            f"{9223372036854775808}|{(9223372036854775807 + 10) * (9223372036854775807 + 20)}|"
            f"{9223372036854775808 + 7}|true|true|true\n"
        ).encode("utf-8")
        check_parity_case(
            pleb, env, work, "overflow_bignum", test_overflow_bignum(),
            check_fn=lambda out: (
                out == expected_overflow
                or (_ for _ in ()).throw(AssertionError(f"overflow_bignum bad stdout: {out!r}, expected {expected_overflow!r}"))
            ),
        )
        check_parity_case(
            pleb, env, work, "float_edge_cases", test_float_edge_cases(),
            check_fn=lambda out: (
                out == b"false|false|false|false|false|true|true|true|true|5.75|4|-4\n"
                or (_ for _ in ()).throw(AssertionError(f"float_edge_cases bad stdout: {out!r}"))
            ),
        )
        check_parity_case(
            pleb, env, work, "place_writes", test_place_writes(),
            check_fn=assert_place_writes,
        )
        check_place_write_faults(pleb, env, work)
        check_parity_case(
            pleb, env, work, "cow_rc_elision", test_cow_and_rc_elision(),
            check_fn=lambda out: (
                out == b"10:4|-42:5:999|6:7|false:true\n"
                or (_ for _ in ()).throw(AssertionError(f"cow_rc_elision bad stdout: {out!r}"))
            ),
        )
        check_parity_case(
            pleb, env, work, "utf8_binary_io", test_utf8_and_binary_io(work),
            check_fn=lambda out: (
                out == "\\hello-λ.txt|13|256|32640|0\n".encode("utf-8")
                or (_ for _ in ()).throw(AssertionError(f"utf8_binary_io bad stdout: {out!r}"))
            ),
        )
        zlib_src, zlib_check = test_zlib_roundtrip_and_errors(work)
        check_parity_case(pleb, env, work, "zlib_interop", zlib_src, check_fn=zlib_check)

        for name, src_dir, extra in WORKLOADS:
            check_parity_case(pleb, env, work, name, src_dir / f"{name}.pleb", extra_args=extra)

        print("=== Cross-Program Shared Cache Regression (-O2, std/crypto/ed25519) ===")
        check_cross_program_shared_cache(pleb, work)

        if not args.skip_cache_budget:
            print("=== Track 7-P2: Incremental Build (<50ms) & Cache Determinism ===")
            check_incremental_cache(pleb, work)

    print("OPT-PARITY GREEN")


if __name__ == "__main__":
    main()
