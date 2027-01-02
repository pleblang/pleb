#!/usr/bin/env python3
"""Cross-emit and structurally/cryptographically verify linux-aarch64 ELF64,
windows-x86_64 PE32+, macos-aarch64 Mach-O, and macos-x86_64 Mach-O binaries.

Usage:
  python3 scripts/verify-binary-format.py /path/to/pleb [input.pleb]
"""
import argparse
import hashlib
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent


def read_cstr(data, offset):
    end = data.index(b"\x00", offset)
    return data[offset:end].decode("ascii")


def rva_to_off(sections, rva):
    for name, vaddr, vsize, raw_off, raw_size, chars in sections:
        if vaddr <= rva < vaddr + max(vsize, raw_size):
            return raw_off + (rva - vaddr)
    raise AssertionError(f"RVA {rva:#x} not inside any section")


def verify_elf_a64(path):
    data = path.read_bytes()
    assert data[:4] == b"\x7fELF", "bad ELF magic"
    assert data[4] == 2 and data[5] == 1, "expected ELF64 little-endian"
    e_type, e_machine = struct.unpack_from("<HH", data, 16)
    assert e_type == 2, f"expected ET_EXEC, got {e_type}"
    assert e_machine == 183, f"expected AArch64 (183), got {e_machine}"
    e_phoff = struct.unpack_from("<Q", data, 32)[0]
    e_phentsize, e_phnum = struct.unpack_from("<HH", data, 54)
    has_load = False
    for i in range(e_phnum):
        p_type = struct.unpack_from("<I", data, e_phoff + i * e_phentsize)[0]
        assert p_type not in (2, 3), f"unexpected dynamic/interp segment {p_type}"
        if p_type == 1:
            has_load = True
    assert has_load, "missing PT_LOAD segment"
    print(f"OK linux-aarch64 ELF64: {len(data):,} bytes, static e_machine=183")


def verify_pe32plus(path, windowing=False):
    data = path.read_bytes()
    assert data[:2] == b"MZ", "missing MZ header"
    lfanew = struct.unpack_from("<I", data, 0x3C)[0]
    assert data[lfanew:lfanew + 4] == b"PE\x00\x00", "missing PE signature"
    machine, nsects, timestamp, _, _, opt_size, chars = struct.unpack_from(
        "<HHIIIHH", data, lfanew + 4
    )
    assert machine == 0x8664, f"expected AMD64 (0x8664), got {machine:#x}"
    assert nsects == 2, f"expected 2 sections, got {nsects}"
    assert timestamp == 0, f"expected deterministic timestamp 0, got {timestamp}"
    assert opt_size == 240, f"expected OptionalHeader size 240, got {opt_size}"
    assert (chars & 0x0002) != 0, "missing EXECUTABLE_IMAGE flag"

    opt_off = lfanew + 24
    magic = struct.unpack_from("<H", data, opt_off)[0]
    assert magic == 0x020B, f"expected PE32+ (0x20b), got {magic:#x}"
    entry_rva = struct.unpack_from("<I", data, opt_off + 16)[0]
    image_base = struct.unpack_from("<Q", data, opt_off + 24)[0]
    sec_align, file_align = struct.unpack_from("<II", data, opt_off + 32)
    size_image, size_headers = struct.unpack_from("<II", data, opt_off + 56)
    subsystem, dll_chars = struct.unpack_from("<HH", data, opt_off + 68)
    stack_reserve = struct.unpack_from("<Q", data, opt_off + 72)[0]
    assert image_base == 0x140000000, f"unexpected ImageBase {image_base:#x}"
    assert sec_align == 0x1000 and file_align == 0x200
    assert size_headers == 0x200
    assert subsystem == 3, f"expected CUI subsystem 3, got {subsystem}"
    assert stack_reserve >= 0x800000, f"stack reserve too small: {stack_reserve:#x}"
    assert len(data) % file_align == 0, "file length not FileAlignment multiple"

    imp_rva, imp_size = struct.unpack_from("<II", data, opt_off + 112 + 8)
    iat_rva, iat_size = struct.unpack_from("<II", data, opt_off + 112 + 12 * 8)
    assert imp_rva > 0 and imp_size > 0 and iat_rva > 0 and iat_size > 0

    sections = []
    sec_off = opt_off + opt_size
    for i in range(nsects):
        raw = data[sec_off + i * 40:sec_off + (i + 1) * 40]
        name = raw[:8].rstrip(b"\x00").decode("ascii")
        vsize, vaddr, raw_size, raw_ptr = struct.unpack_from("<IIII", raw, 8)
        schars = struct.unpack_from("<I", raw, 36)[0]
        assert vaddr % sec_align == 0 and raw_ptr % file_align == 0
        assert not ((schars & 0x80000000) and (schars & 0x20000000)), f"section {name} is W+X"
        assert raw_ptr + raw_size <= len(data), f"section {name} exceeds file"
        sections.append((name, vaddr, vsize, raw_ptr, raw_size, schars))

    assert sections[0][0] == ".text" and entry_rva == sections[0][1]
    assert sections[1][0] == ".data"
    assert size_image % sec_align == 0

    # Walk Import Directory Table -> ILT & IAT -> Hint/Name table.
    idt_off = rva_to_off(sections, imp_rva)
    dlls = {}
    cursor = idt_off
    while True:
        ilt_rva, _, _, name_rva, d_iat_rva = struct.unpack_from("<IIIII", data, cursor)
        cursor += 20
        if ilt_rva == 0 and name_rva == 0 and d_iat_rva == 0:
            break
        dll_name = read_cstr(data, rva_to_off(sections, name_rva))
        funcs = []
        ilt_off = rva_to_off(sections, ilt_rva)
        d_iat_off = rva_to_off(sections, d_iat_rva)
        j = 0
        while True:
            ilt_val = struct.unpack_from("<Q", data, ilt_off + j * 8)[0]
            iat_val = struct.unpack_from("<Q", data, d_iat_off + j * 8)[0]
            assert ilt_val == iat_val, f"ILT/IAT mismatch in {dll_name}[{j}]"
            if ilt_val == 0:
                break
            hint_off = rva_to_off(sections, ilt_val)
            funcs.append(read_cstr(data, hint_off + 2))
            j += 1
        dlls[dll_name] = funcs

    expected_dlls = {"KERNEL32.dll", "WS2_32.dll", "api-ms-win-core-synch-l1-2-0.dll", "bcrypt.dll"}
    if windowing:
        expected_dlls |= {"USER32.dll", "GDI32.dll"}
    assert set(dlls.keys()) == expected_dlls, f"unexpected DLLs: {dlls.keys()}"
    for req in (
        "VirtualAlloc",
        "CreateThread",
        "GetSystemTimePreciseAsFileTime",
        "MoveFileExW",
        "SetCurrentDirectoryW",
        "GetEnvironmentStringsW",
        "GetCurrentProcessId",
        "GetFileSizeEx",
    ):
        assert req in dlls["KERNEL32.dll"], f"missing {req}"
    assert {
        "WSAStartup",
        "WSAGetLastError",
        "WSAPoll",
        "select",
        "socket",
        "bind",
        "listen",
        "accept",
        "connect",
        "closesocket",
        "ioctlsocket",
    } <= set(dlls["WS2_32.dll"])
    assert {"WaitOnAddress", "WakeByAddressAll"} <= set(dlls["api-ms-win-core-synch-l1-2-0.dll"])
    assert "BCryptGenRandom" in dlls["bcrypt.dll"]
    total_syms = sum(len(v) for v in dlls.values())
    print(f"OK windows-x86_64 PE32+: {len(data):,} bytes, {len(dlls)} DLLs, {total_syms} imports, W^X & deterministic")


def verify_a64_no_x18_source():
    for rel in ("compiler/a64.pleb", "compiler/emit_a64.pleb"):
        text = (ROOT / rel).read_text(encoding="utf-8")
        assert re.search(r"\bx18\b", text) is None, f"forbidden Darwin register x18 referenced in {rel}"


def verify_a64_no_x18_binary(code_bytes):
    # Scan only executable instructions (up to first static string sentinel -1:u64).
    sentinel = b"\xff" * 8
    end = code_bytes.find(sentinel)
    if end < 0:
        end = len(code_bytes)
    end -= end % 4
    # Common AArch64 encodings where bits [4:0] are Rd/Rt (register written/loaded).
    # Exclude branches, stores (STR/STP), compares (subs xzr), svc, ret, nop.
    for off in range(0, end, 4):
        word = struct.unpack_from("<I", code_bytes, off)[0]
        rd = word & 0x1F
        if rd != 18:
            continue
        top = (word >> 24) & 0xFF
        if top in (0xD2, 0xF2, 0x92, 0x90, 0x10, 0x91, 0xD1, 0x8B, 0xAB, 0xCB, 0xEB,
                   0x8A, 0xAA, 0xCA, 0x9A, 0x9B, 0xD3, 0x93, 0xDA, 0x9E):
            raise AssertionError(f"AArch64 instruction at text+{off:#x} ({word:#010x}) writes x18")
        if (word & 0xFFC00000) in (0xF9400000, 0xF8400000, 0x39400000):
            raise AssertionError(f"AArch64 load at text+{off:#x} ({word:#010x}) targets x18")


def verify_macho(path, expected_cpu, expected_page, is_x64):
    data = path.read_bytes()
    magic, cpu, subtype, filetype, ncmds, sizeofcmds, flags, reserved = struct.unpack_from(
        "<IIIIIIII", data, 0
    )
    assert magic == 0xFEEDFACF, f"bad Mach-O magic {magic:#x}"
    assert cpu == expected_cpu, f"expected CPU {expected_cpu:#x}, got {cpu:#x}"
    assert filetype == 2, f"expected MH_EXECUTE, got {filetype}"

    pos = 32
    segments = {}
    dylibs = []
    dylinker = None
    entryoff = None
    fixups_cmd = None
    exports_cmd = None
    codesig_cmd = None
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, pos)
        if cmd == 0x19:  # LC_SEGMENT_64
            segname = data[pos + 8:pos + 24].rstrip(b"\x00").decode("ascii")
            vmaddr, vmsize, fileoff, filesize = struct.unpack_from("<QQQQ", data, pos + 24)
            maxprot, initprot, nsects, sflags = struct.unpack_from("<IIII", data, pos + 56)
            assert vmaddr % expected_page == 0
            assert fileoff % expected_page == 0
            assert not ((initprot & 2) and (initprot & 4)), f"segment {segname} is W+X"
            sects = []
            for j in range(nsects):
                sp = pos + 72 + j * 80
                sname = data[sp:sp + 16].rstrip(b"\x00").decode("ascii")
                saddr, ssize = struct.unpack_from("<QQ", data, sp + 32)
                soff = struct.unpack_from("<I", data, sp + 48)[0]
                sects.append((sname, saddr, ssize, soff))
            segments[segname] = (vmaddr, vmsize, fileoff, filesize, initprot, sects)
        elif cmd == 0x0E:
            str_off = struct.unpack_from("<I", data, pos + 8)[0]
            dylinker = read_cstr(data, pos + str_off)
        elif cmd == 0x0C:
            str_off = struct.unpack_from("<I", data, pos + 8)[0]
            dylibs.append(read_cstr(data, pos + str_off))
        elif cmd == 0x80000028:
            entryoff = struct.unpack_from("<Q", data, pos + 8)[0]
        elif cmd == 0x80000034:
            fixups_cmd = struct.unpack_from("<II", data, pos + 8)
        elif cmd == 0x80000033:
            exports_cmd = struct.unpack_from("<II", data, pos + 8)
        elif cmd == 0x1D:
            codesig_cmd = struct.unpack_from("<II", data, pos + 8)
        pos += cmdsize

    assert pos == 32 + sizeofcmds
    assert set(segments.keys()) == {"__PAGEZERO", "__TEXT", "__DATA", "__LINKEDIT"}
    assert segments["__PAGEZERO"][4] == 0
    assert segments["__TEXT"][4] == 5
    assert segments["__DATA"][4] == 3
    assert segments["__LINKEDIT"][4] == 1
    assert dylinker == "/usr/lib/dyld"
    assert dylibs == ["/usr/lib/libSystem.B.dylib"]
    assert entryoff == 4096
    assert fixups_cmd is not None and exports_cmd is not None and codesig_cmd is not None

    # Validate LC_DYLD_CHAINED_FIXUPS and walk the GOT bind chain.
    fx_off, fx_size = fixups_cmd
    fx_ver, starts_off, imp_off, sym_off, imp_count, imp_fmt, sym_fmt = struct.unpack_from(
        "<IIIIIII", data, fx_off
    )
    assert fx_ver == 0 and imp_fmt == 1 and sym_fmt == 0 and imp_count > 20
    seg_count = struct.unpack_from("<I", data, fx_off + starts_off)[0]
    assert seg_count == 4
    data_seg_info_rel = struct.unpack_from("<I", data, fx_off + starts_off + 4 + 2 * 4)[0]
    assert data_seg_info_rel > 0
    si_off = fx_off + starts_off + data_seg_info_rel
    si_size, si_page_size, ptr_fmt = struct.unpack_from("<IHH", data, si_off)
    si_seg_offset = struct.unpack_from("<Q", data, si_off + 8)[0]
    page_count, page_start0 = struct.unpack_from("<HH", data, si_off + 20)
    assert si_page_size == expected_page and ptr_fmt == 6 and page_count == 1 and page_start0 == 0
    assert si_seg_offset == segments["__DATA"][2]

    symbols = []
    for i in range(imp_count):
        val = struct.unpack_from("<I", data, fx_off + imp_off + i * 4)[0]
        lib_ord = val & 0xFF
        name_off = val >> 9
        assert lib_ord == 1, f"expected lib_ordinal 1, got {lib_ord}"
        symbols.append(read_cstr(data, fx_off + sym_off + name_off))

    # Walk chained pointers in __DATA.__got.
    got_off = si_seg_offset + page_start0
    walked = 0
    cur = got_off
    while True:
        slot = struct.unpack_from("<Q", data, cur)[0]
        bind = (slot >> 63) & 1
        nxt = (slot >> 51) & 0xFFF
        ordinal = slot & 0xFFFFFF
        assert bind == 1, f"expected bind=1 at GOT slot {walked}"
        assert ordinal == walked, f"expected ordinal {walked}, got {ordinal}"
        walked += 1
        if nxt == 0:
            break
        cur += nxt * 4
    assert walked == imp_count, f"chained walk visited {walked}, expected {imp_count}"

    if is_x64:
        for s in ("_stat$INODE64", "_fstat$INODE64", "_lstat$INODE64", "_readdir$INODE64"):
            assert s in symbols, f"missing x86_64 symbol {s}"
    else:
        for s in ("_stat", "_fstat", "_lstat", "_readdir"):
            assert s in symbols, f"missing arm64 symbol {s}"
        text_off = segments["__TEXT"][5][0][3]
        text_size = segments["__TEXT"][5][0][2]
        verify_a64_no_x18_binary(data[text_off:text_off + text_size])

    # Cryptographically verify LC_CODE_SIGNATURE SHA-256 page slots.
    sig_off, sig_size = codesig_cmd
    sb_magic, sb_len, sb_count = struct.unpack_from(">III", data, sig_off)
    assert sb_magic == 0xFADE0CC0 and sb_len == sig_size and sb_count == 1
    _, cd_rel = struct.unpack_from(">II", data, sig_off + 12)
    cd_off = sig_off + cd_rel
    (cd_magic, cd_len, cd_ver, cd_flags, hash_off, ident_off,
     n_special, n_code, code_limit, hash_size, hash_type, platform,
     page_pow) = struct.unpack_from(">IIIIIIIIIBBBB", data, cd_off)
    assert cd_magic == 0xFADE0C02 and hash_size == 32 and hash_type == 2
    assert (1 << page_pow) == 4096
    assert code_limit == sig_off
    expected_slots = (code_limit + 4095) // 4096
    assert n_code == expected_slots, f"expected {expected_slots} slots, got {n_code}"
    code_limit64, exec_seg_base, exec_seg_limit, exec_seg_flags = struct.unpack_from(
        ">QQQQ", data, cd_off + 56
    )
    assert code_limit64 == 0 and exec_seg_base == 0 and exec_seg_limit == segments["__TEXT"][3] and exec_seg_flags == 1
    for i in range(n_code):
        page = data[i * 4096:min((i + 1) * 4096, code_limit)]
        actual = hashlib.sha256(page).digest()
        stored = data[cd_off + hash_off + i * 32:cd_off + hash_off + (i + 1) * 32]
        assert actual == stored, f"CodeDirectory SHA-256 mismatch at page {i}"

    label = "macos-x86_64" if is_x64 else "macos-aarch64"
    print(f"OK {label} Mach-O64: {len(data):,} bytes, {imp_count} chained binds, {n_code} SHA-256 code-sig pages verified")


WINDOWED_SOURCE = """import std/window

func main() err {
    win, problem := window::open("t", 64, 48, false)
    if problem != noerr { return problem }
    return window::close(&mut win)
}
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    parser.add_argument("input", nargs="?", default="compiler/main.pleb")
    args = parser.parse_args()
    compiler = args.compiler.resolve()
    verify_a64_no_x18_source()

    with tempfile.TemporaryDirectory(prefix="pleb-binverify-") as tmp:
        tmp_path = Path(tmp)
        targets = [
            ("linux-aarch64", tmp_path / "pleb-linux-aarch64"),
            ("windows-x86_64", tmp_path / "pleb-windows-x86_64.exe"),
            ("macos-aarch64", tmp_path / "pleb-macos-aarch64"),
            ("macos-x86_64", tmp_path / "pleb-macos-x86_64"),
        ]
        for target, out in targets:
            res = subprocess.run(
                [str(compiler), target, args.input, str(out)],
                cwd=ROOT,
                capture_output=True,
                text=True,
                timeout=300,
                check=False,
            )
            if res.returncode != 0:
                print(f"FAILED cross-build for {target}:\n{res.stdout}{res.stderr}", file=sys.stderr)
                return 1
        verify_elf_a64(targets[0][1])
        verify_pe32plus(targets[1][1])
        # Only programs that open windows import the window system.
        win_src = tmp_path / "windowed.pleb"
        win_exe = tmp_path / "windowed.exe"
        win_src.write_text(WINDOWED_SOURCE, encoding="utf-8")
        subprocess.run(
            [str(compiler), "windows-x86_64", str(win_src), str(win_exe)],
            cwd=ROOT, capture_output=True, text=True, timeout=300, check=True,
        )
        verify_pe32plus(win_exe, windowing=True)
        verify_macho(targets[2][1], 0x0100000C, 16384, is_x64=False)
        verify_macho(targets[3][1], 0x01000007, 4096, is_x64=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
