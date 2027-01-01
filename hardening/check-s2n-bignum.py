#!/usr/bin/env python3
"""Check compiler/s2n_bignum.pleb against s2n-bignum and its formal proofs.

The compiler carries the machine code of a few routines of AWS's s2n-bignum
(https://github.com/awslabs/s2n-bignum). Each has a proof in HOL Light, and
that proof names the exact bytes it is about. This script checks, for every
routine, that three things are the same bytes:

  1. what compiler/s2n_bignum.pleb holds,
  2. what the assembler makes of the source file, and
  3. what the proof is about.

A table that a routine reads is not written out in its proof, which takes it
from the same source file; it is checked against the assembler's only.

It does not run the proofs: hardening/replay-s2n-proofs.sh does.

usage: check-s2n-bignum.py S2N_BIGNUM_CHECKOUT [--write]

Needs gcc, nm and objcopy for x86-64. --write makes the file anew.
"""
import pathlib
import re
import subprocess
import sys
import tempfile

COMMIT = "e4063e2e02299f490a8acff83d18baa16cc6b762"
# The name in the compiler, the source file, and whether there is a proof as well that the order of instructions and
# memory accesses does not depend on the numbers, and that no access leaves the memory that the routine is given.
ROUTINES = [
    ("s2n_x25519", "curve25519/curve25519_x25519_alt", True),
    ("s2n_edwards_times", "curve25519/edwards25519_scalarmuldouble_alt", True),
    ("s2n_edwards_decode", "curve25519/edwards25519_decode_alt", True),
    ("s2n_edwards_encode", "curve25519/edwards25519_encode", True),
    ("s2n_n25519_mod", "curve25519/bignum_mod_n25519", True),
    ("s2n_n25519_madd", "curve25519/bignum_madd_n25519_alt", True),
    ("s2n_p256_times", "p256/p256_montjscalarmul_alt", True),
    ("s2n_p256_add", "p256/p256_montjadd_alt", True),
    ("s2n_p256_double", "p256/p256_montjdouble_alt", True),
    ("s2n_p256_mul", "p256/bignum_montmul_p256_alt", False),
    ("s2n_p256_invert", "p256/bignum_montinv_p256", True),
    ("s2n_p384_times", "p384/p384_montjscalarmul_alt", True),
    ("s2n_p384_add", "p384/p384_montjadd_alt", True),
    ("s2n_p384_double", "p384/p384_montjdouble_alt", True),
    ("s2n_p384_mul", "p384/bignum_montmul_p384_alt", True),
    ("s2n_p384_invert", "p384/bignum_montinv_p384", True),
    ("s2n_mod_invert", "generic/bignum_modinv", False),
    ("s2n_mod_power", "generic/bignum_modexp", False),
    ("s2n_mont_mul", "generic/bignum_montmul", False),
    ("s2n_mont_square", "generic/bignum_montifier", False),
]
TARGET = pathlib.Path(__file__).resolve().parent.parent / "compiler" / "s2n_bignum.pleb"


def run(*command):
    return subprocess.run([str(c) for c in command], check=True, capture_output=True, text=True).stdout


def assembled(root, file, work):
    """The code and the table that the assembler makes of a source file, and where the code refers to the table."""
    name = file.split("/")[1]
    obj = work / "code.o"
    run("gcc", "-c", "-fcf-protection=full", "-I", root / "include", "-o", obj, root / "x86" / f"{file}.S")
    places = []
    for line in run("objdump", "-r", "-j", ".text", obj).splitlines():
        if "R_X86_64" in line:
            match = re.fullmatch(r"([0-9a-f]+) R_X86_64_PC32 +\.rodata-0x0*4", line.strip())
            if not match:
                sys.exit(f"{file}: the code refers to something outside itself: {line}")
            places.append(int(match.group(1), 16))
    if not re.search(rf"^0+ T {name}$", run("nm", obj), re.M):
        sys.exit(f"{file}: the routine is not at the beginning of its code")
    parts = []
    for section in (".text", ".rodata"):
        raw = work / "part.bin"
        raw.write_bytes(b"")
        if section == ".text" or places:
            if section != ".text" and "R_X86_64" in run("objdump", "-r", "-j", section, obj):
                sys.exit(f"{file}: the table holds addresses")
            run("objcopy", "-O", "binary", "-j", section, obj, raw)
        parts.append(raw.read_bytes())
    return parts[0], parts[1], places


def proven(root, file, safe):
    """The code that the proof of a routine is about. None stands for a byte of the distance to the table, for which
    the theorem holds whatever it is."""
    name = file.split("/")[1]
    text = (root / "x86" / "proofs" / f"{name}.ml").read_text()
    for theorem in [f"{name.upper()}_SUBROUTINE_CORRECT"] + [f"{name.upper()}_SUBROUTINE_SAFE"] * safe:
        if not re.search(rf"^let {theorem} = ", text, re.M):
            sys.exit(f"{name}.ml: there is no theorem {theorem}")
    text = re.sub(r"\(\*.*?\*\)", "", text, flags=re.S)
    whole = re.search(rf'define_assert_from_elf\s+"{name}_mc"\s+"x86/{file}\.o"\s*\[(.*?)\];;', text, re.S)
    if whole:
        body = whole.group(1)
    else:
        # The body is written as a function of what goes in front of it, which is ENDBR64 here.
        body = re.search(rf"^let {name}_body .*?fun prefix b ADDR -> \[b\(prefix @ \[(.*?)\]\];;", text, re.S | re.M)
        use = re.search(rf'define_assert_relocs_from_elf\s+"{name}_mc"\s+"x86/{file}\.o"\s+'
                        rf"\(fun b ADDR -> {name}_body\s+\[(.*?)\]\s+b ADDR\);;", text, re.S)
        if not body or not use:
            sys.exit(f"{name}.ml: can't find the bytes that the proof is about")
        body = use.group(1) + ";" + body.group(1)
        body = re.sub(r'\]\)?;\s*ADDR\s*\("WHOLE_READONLY_data",\(-4\)\);\s*b\[', "; -; -; -; -;", body)
    parts = [p.strip() for p in body.split(";") if p.strip()]
    if not all(re.fullmatch(r"0x[0-9a-f]{2}|-", p) for p in parts):
        sys.exit(f"{name}.ml: the list holds something other than bytes")
    return [None if p == "-" else int(p, 16) for p in parts]


def joined(root, file, safe, work):
    """The proven code with its table behind it."""
    code, table, places = assembled(root, file, work)
    want = proven(root, file, safe)
    holes = {at + i for at in places for i in range(4)}
    if [None if i in holes else b for i, b in enumerate(code)] != want:
        sys.exit(f"{file}: the proof is about other bytes than the assembler makes")
    code = bytearray(code)
    if table:
        # The table begins at a multiple of 16 after int3 instructions, which nothing runs.
        code += b"\xcc" * (-len(code) % 16)
        for at in places:
            code[at:at + 4] = (len(code) - at - 4).to_bytes(4, "little")
    return bytes(code) + table


def source(codes):
    lines = [
        "# Machine code of s2n-bignum for x86-64. Made by hardening/check-s2n-bignum.py; do not edit.",
        "#",
        f"# From https://github.com/awslabs/s2n-bignum at {COMMIT}.",
        "# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.",
        "# SPDX-License-Identifier: Apache-2.0 OR ISC OR MIT-0",
        "",
        "# The code of a routine in hexadecimal, or nothing for an unknown name.",
        "func code(name: str) list<str> {",
    ]
    for (name, file, _), code in zip(ROUTINES, codes):
        text = code.hex()
        lines += [f"    # {file}.S, {len(code):,} bytes", f'    if name == "{name}" {{', "        return ["]
        lines += [f'                "{text[i:i + 2000]}",' for i in range(0, len(text), 2000)]
        lines += ["        ]", "    }"]
    return "\n".join(lines + ["    return []", "}", ""])


def main():
    if len(sys.argv) not in (2, 3) or sys.argv[2:] not in ([], ["--write"]):
        sys.exit(__doc__)
    root = pathlib.Path(sys.argv[1]).resolve()
    head = run("git", "-C", root, "rev-parse", "HEAD").strip()
    if head != COMMIT:
        sys.exit(f"s2n-bignum is at {head}, not at {COMMIT}")
    if run("git", "-C", root, "status", "--porcelain", "--untracked-files=no").strip():
        sys.exit("s2n-bignum has local changes")
    codes = []
    with tempfile.TemporaryDirectory() as tmp:
        for name, file, safe in ROUTINES:
            codes.append(joined(root, file, safe, pathlib.Path(tmp)))
    text = source(codes)
    if sys.argv[2:]:
        TARGET.write_text(text, newline="\n") if sys.version_info >= (3, 10) else TARGET.write_text(text)
    elif TARGET.read_text() != text:
        sys.exit(f"{TARGET.name} differs from the proven code")
    print(f"{len(codes)} routines, {sum(map(len, codes)):,} bytes: the embedded code is what the proofs are about")


main()
