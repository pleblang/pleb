#!/usr/bin/env python3
"""Comprehensive Linux x86_64 runtime, RFC/NIST vector, interop, loopback, and X11 test suite for std/*.

    python3 scripts/check-stdlib.py COMPILER

Exercises Tiers 1, 2, and 3 of the Pleb standard library end-to-end:
  1. Tier 1 core: unicode, utf8, bytes, str, strconv, path, os, bufio, fmt, log,
     time, math (checked against Python math within 1e-10), math/bits, math/rand,
     sort, slices, maps, heap, flag.
  2. Tier 2 crypto & encodings & formats: NIST FIPS 180-4 SHA-256 & SHA-512,
     RFC 4231 HMAC, RFC 5869 HKDF, crypto/rand, NIST FIPS 197 AES-128/256 &
     SP 800-38D AES-GCM + tamper rejection, RFC 8439 ChaCha20 + Poly1305 + AEAD
     + tamper rejection, RFC 7748 X25519, RFC 8032 Ed25519 sign/verify + reject,
     RFC 4648 hex/base64, binary/varint, RFC 4180 csv, toml, encoding/json,
     RFC 1951/1950/1952 flate/zlib/gzip bidirectional Python interop,
     archive/tar & archive/zip bidirectional Python tarfile/zipfile interop.
  3. Tier 2 networking: net TCP/UDP/poll loopback, net/url, net/http client/server
     loopback (GET, POST, headers, cookies, gzip, SSE, chunked), crypto/tls 1.3
     loopback handshake + encrypted app data + wrong-key rejection.
  4. Tier 3: regexp Thompson NFA (including pathological a?^25 a^25 linear-time
     check), html, template, multi-threaded sync (WaitGroup/Semaphore/Mutex/Once),
     testing, image + image/png bidirectional verification, window (headless +
     live X11 under xvfb-run when available).
"""
import argparse
import concurrent.futures
import gzip
import math
import os
from pathlib import Path
import shutil
import socket
import ssl
import struct
import subprocess
import tarfile
import tempfile
import time
import zipfile
import zlib


TIER1_PLEB = r'''
import std/bufio
import std/bytes
import std/flag
import std/fmt
import std/heap
import std/io
import std/log
import std/maps
import std/math
import std/math/bits
import std/math/rand
import std/os
import std/path
import std/slices
import std/sort
import std/str
import std/strconv
import std/testing
import std/time
import std/unicode
import std/utf8

func main() err {
    t := testing::new("tier1")

    # unicode & utf8
    testing::assert_true(&mut t, "unicode ascii", unicode::is_letter(65) && unicode::is_digit(57))
    testing::assert_true(&mut t, "unicode surrogate", unicode::is_surrogate(55296) && !unicode::is_valid_rune(55296))
    testing::assert_eq_int(&mut t, "unicode to_lower", unicode::to_lower(90), 122)
    runes := [65, 233, 8364, 128640]
    u8_bytes, u8e := utf8::encode_all(&runes)
    testing::assert_true(&mut t, "utf8 encode_all", u8e == noerr)
    testing::assert_eq_int(&mut t, "utf8 byte len", u8_bytes.len(), 10)
    testing::assert_true(&mut t, "utf8 valid", utf8::valid(&u8_bytes))
    rc, rce := utf8::rune_count(&u8_bytes)
    testing::assert_true(&mut t, "utf8 rune_count", rce == noerr)
    testing::assert_eq_int(&mut t, "utf8 rune count", rc, 4)
    dec_r, dre := utf8::decode_all(&u8_bytes)
    testing::assert_true(&mut t, "utf8 decode_all", dre == noerr)
    testing::assert_true(&mut t, "utf8 roundtrip", slices::equal_ints(&dec_r, &runes))
    bad_u8: list<byte> = [0xff, 0xfe]
    testing::assert_true(&mut t, "utf8 invalid detected", !utf8::valid(&bad_u8))
    bad_s, bad_se := bytes::to_str(bad_u8)
    testing::assert_true(&mut t, "bytes::to_str invalid utf8 err", bad_se != noerr)
    good_s, good_se := bytes::to_str(u8_bytes.clone())
    testing::assert_true(&mut t, "bytes::to_str valid utf8", good_se == noerr)
    good_sb := good_s.bytes()
    testing::assert_true(&mut t, "bytes::to_str roundtrip", bytes::equal(&good_sb, &u8_bytes))

    # bytes & str
    buf := bytes::new()
    bytes::write_str(&mut buf, "hello")
    bytes::write_byte(&mut buf, 0x20)
    bytes::write_str(&mut buf, "pleb")
    bvec   := bytes::into_bytes(buf)
    pleb_b := "pleb".bytes()
    testing::assert_true(&mut t, "bytes contains", bytes::contains(&bvec, &pleb_b))
    testing::assert_eq_str(&mut t, "str trim/upper", str::to_upper(str::trim("  pleb  ")), "PLEB")
    testing::assert_eq_str(&mut t, "str replace_all", str::replace_all("a-b-c", "-", "::"), "a::b::c")
    testing::assert_eq_str(&mut t, "str pad_left", str::pad_left("42", 5, "0"), "00042")
    testing::assert_true(&mut t, "str equal_fold", str::equal_fold("PlebLang", "pleblang"))
    # UTF-8 multi-byte string search and replace (must not crash on non-ASCII boundaries)
    testing::assert_eq_int(&mut t, "str index_of utf8", str::index_of("aé:", ":"), 3)
    testing::assert_eq_int(&mut t, "str last_index_of utf8", str::last_index_of("aé:b🚀:c", ":"), 9)
    testing::assert_eq_int(&mut t, "str count utf8", str::count("é:é:é", ":"), 2)
    testing::assert_eq_str(&mut t, "str replace_all utf8", str::replace_all("aé:b🚀:c", ":", "/"), "aé/b🚀/c")
    testing::assert_eq_str(&mut t, "str to_lower utf8", str::to_lower("CAFÉ"), "café")
    testing::assert_eq_str(&mut t, "str to_upper utf8", str::to_upper("café"), "CAFÉ")
    # String escapes (\n, \r, \t), else-if expressions, and assert_noerr error checking
    testing::assert_eq_str(&mut t, "str escapes", "\r\n\t", str::cr() + str::newline() + str::tab())
    tier_tag := if 2 == 1 { "one" } else if 2 == 2 { "two" } else { "other" }
    testing::assert_eq_str(&mut t, "else if expr", tier_tag, "two")
    ok_num, ok_err := strconv::atoi("77")
    testing::assert_noerr(&mut t, "assert_noerr checks E005", ok_err)
    testing::assert_eq_int(&mut t, "assert_noerr val", ok_num, 77)

    # strconv
    i1, ie1 := strconv::atoi("-12345")
    testing::assert_true(&mut t, "atoi", ie1 == noerr)
    testing::assert_eq_int(&mut t, "atoi val", i1, -12345)
    hx, hxe := strconv::parse_int("ff", 16)
    testing::assert_true(&mut t, "parse_int hex", hxe == noerr)
    testing::assert_eq_int(&mut t, "parse_int hex val", hx, 255)
    hx_str, hxs_e := strconv::format_int(255, 16)
    testing::assert_true(&mut t, "format_int hex", hxs_e == noerr)
    testing::assert_eq_str(&mut t, "format_int hex val", hx_str, "ff")
    bad_i, bad_ie := strconv::atoi("notanint")
    testing::assert_true(&mut t, "atoi bad err", bad_ie != noerr)
    pf, pfe := strconv::parse_float("-3.25")
    testing::assert_true(&mut t, "parse_float", pfe == noerr)
    testing::assert_true(&mut t, "parse_float val", pf < -3.24 && pf > -3.26)
    pb, pbe := strconv::parse_bool("true")
    testing::assert_true(&mut t, "parse_bool", pbe == noerr)
    testing::assert_eq_bool(&mut t, "parse_bool val", pb, true)

    # path
    testing::assert_eq_str(&mut t, "path clean", path::clean("/a/b/../c/./d/"), "/a/c/d")
    testing::assert_eq_str(&mut t, "path join", path::join("/usr/local", "bin/pleb"), "/usr/local/bin/pleb")
    testing::assert_eq_str(&mut t, "path base", path::base("/a/b/main.pleb"), "main.pleb")
    testing::assert_eq_str(&mut t, "path ext", path::ext("/a/b/main.pleb"), ".pleb")
    gm1, gme1 := path::match_glob("*.pleb", "compiler.pleb")
    testing::assert_true(&mut t, "glob ok", gme1 == noerr)
    testing::assert_eq_bool(&mut t, "glob match", gm1, true)
    gm2, gme2 := path::match_glob("*.rs", "compiler.pleb")
    testing::assert_true(&mut t, "glob ok2", gme2 == noerr)
    testing::assert_eq_bool(&mut t, "glob nonmatch", gm2, false)

    # os & bufio
    args, aerr := os::args()
    testing::assert_true(&mut t, "os args", aerr == noerr)
    workdir := args[0].clone()
    sub     := path::join(workdir.clone(), "a/b/c")
    e_mk    := os::mkdir_all(sub.clone())
    testing::assert_true(&mut t, "os mkdir_all", e_mk == noerr)
    fpath := path::join(sub.clone(), "sample.bin")
    payload: list<byte> = [0x00, 0x01, 0x0a, 0x41, 0x42, 0x0a, 0xff]
    e_wb := os::write_bytes(fpath.clone(), payload.clone())
    testing::assert_true(&mut t, "os write_bytes", e_wb == noerr)
    got_p, gpe := os::read_bytes(fpath.clone())
    testing::assert_true(&mut t, "os read_bytes", gpe == noerr)
    testing::assert_eq_bytes(&mut t, "os binary roundtrip", &got_p, &payload)
    st, ste := os::stat(fpath.clone())
    testing::assert_true(&mut t, "os stat", ste == noerr)
    testing::assert_eq_int(&mut t, "os stat size", st.size, 7)
    fd, fde := os::open(fpath.clone())
    testing::assert_true(&mut t, "os open", fde == noerr)
    pos_s, ske := os::seek(&fd, 3, os::seek_set())
    testing::assert_true(&mut t, "os seek", ske == noerr)
    testing::assert_eq_int(&mut t, "os seek pos", pos_s, 3)
    chunk, rde := os::read(&fd, 2)
    testing::assert_true(&mut t, "os read", rde == noerr)
    want_ab: list<byte> = [0x41, 0x42]
    testing::assert_eq_bytes(&mut t, "os seek+read", &chunk, &want_ab)
    e_cls := os::close(&mut fd)
    testing::assert_true(&mut t, "os close", e_cls == noerr)
    testing::assert_true(&mut t, "os pid > 0", os::getpid() > 0)
    walked, wke := os::walk(workdir.clone())
    testing::assert_true(&mut t, "os walk", wke == noerr)
    testing::assert_true(&mut t, "os walk found file", walked.len() >= 1)

    # bufio Writer + Reader over real file
    bfile := path::join(workdir.clone(), "lines.txt")
    wf, wfe := os::create(bfile.clone())
    testing::assert_true(&mut t, "bufio create", wfe == noerr)
    bw   := bufio::new_writer(&wf, 16)
    nl   := str::newline()
    e_bw := bufio::write_str(&mut bw, "alpha" + nl.clone() + "beta" + nl.clone() + "gamma")
    testing::assert_true(&mut t, "bufio write 1", e_bw == noerr)
    e_fl := bufio::flush(&mut bw)
    testing::assert_true(&mut t, "bufio flush", e_fl == noerr)
    e_cw := os::close(&mut wf)
    testing::assert_true(&mut t, "bufio close w", e_cw == noerr)
    rf, rfe := os::open(bfile.clone())
    testing::assert_true(&mut t, "bufio open r", rfe == noerr)
    br := bufio::new_reader(&rf, 8)
    l1, eof1, le1 := bufio::read_line(&mut br)
    l2, eof2, le2 := bufio::read_line(&mut br)
    l3, eof3, le3 := bufio::read_line(&mut br)
    testing::assert_true(&mut t, "bufio rl1", le1 == noerr)
    testing::assert_true(&mut t, "bufio rl2", le2 == noerr)
    testing::assert_true(&mut t, "bufio rl3", le3 == noerr)
    testing::assert_eq_str(&mut t, "bufio l1", l1, "alpha")
    testing::assert_eq_str(&mut t, "bufio l2", l2, "beta")
    testing::assert_eq_str(&mut t, "bufio l3", l3, "gamma")
    e_cr := os::close(&mut rf)
    testing::assert_true(&mut t, "bufio close r", e_cr == noerr)
    e_rm := os::remove_all(path::join(workdir, "a"))
    testing::assert_true(&mut t, "os remove_all", e_rm == noerr)

    # fmt & log
    testing::assert_eq_str(&mut t, "fmt hex", fmt::hex(255), "ff")
    testing::assert_eq_str(&mut t, "fmt bin", fmt::bin(10), "1010")
    testing::assert_eq_str(&mut t, "fmt center", fmt::center("hi", 6), "  hi  ")
    entry := log::format_entry(log::Level.info, "srv", "started", [("port", "8080")])
    testing::assert_true(&mut t, "log format", str::contains(entry.clone(), "INFO") && str::contains(entry, "port=8080"))

    # time
    dt2024 := time::from_unix(1709164800)
    testing::assert_eq_str(&mut t, "time leap 2024-02-29", time::format_rfc3339(dt2024.clone()), "2024-02-29T00:00:00Z")
    testing::assert_eq_int(&mut t, "time to_unix roundtrip", time::to_unix(dt2024), 1709164800)
    dtp, dtpe := time::parse_rfc3339("2000-02-29T12:34:56Z")
    testing::assert_true(&mut t, "time parse_rfc3339", dtpe == noerr)
    testing::assert_eq_str(&mut t, "time parse roundtrip", time::format_rfc3339(dtp), "2000-02-29T12:34:56Z")
    t0, te0 := time::instant_now()
    testing::assert_true(&mut t, "time instant_now", te0 == noerr)
    e_slp := time::sleep(time::ms(5))
    testing::assert_true(&mut t, "time sleep 5ms", e_slp == noerr)
    t1, te1 := time::instant_now()
    testing::assert_true(&mut t, "time instant_now 2", te1 == noerr)
    testing::assert_true(&mut t, "time slept >= 4ms", time::elapsed_ns(t0.ns, t1.ns) >= 4000000)

    # math & bits & rand
    fb := math::float_to_bits(3.5)
    testing::assert_true(&mut t, "float_to_bits roundtrip", math::bits_to_float(fb) == 3.5)
    nan_i, nan_e := math::trunc_int(math::nan())
    testing::assert_true(&mut t, "trunc_int NaN S4 err", nan_e != noerr)
    inf_i, inf_e := math::trunc_int(math::inf())
    testing::assert_true(&mut t, "trunc_int Inf S4 err", inf_e != noerr)
    # Conversions on both sides of the one-instruction range (|x| < 2^63).
    for probe in [(-1.9, -1), (0.9, 0), (4611686018427387904.0, 4611686018427387904),
            (9223372036854774784.0, 9223372036854774784),
            (-9223372036854775808.0, -9223372036854775808),
            (9223372036854775808.0, 9223372036854775808), (1e20, 100000000000000000000)] {
        ti, tie := math::trunc_int(probe.0)
        testing::assert_true(&mut t, "trunc_int range err", tie == noerr)
        testing::assert_eq_int(&mut t, "trunc_int range", ti, probe.1)
    }
    testing::assert_true(&mut t, "from_int ties to even", math::from_int(9007199254740993) == 9007199254740992.0 &&
            math::from_int(-9007199254740995) == -9007199254740996.0)
    testing::assert_true(&mut t, "from_int big", math::from_int(100000000000000000000) == 1e20)
    testing::assert_eq_int(&mut t, "negative float_to_bits", math::float_to_bits(-2.0), 13835058055282163712)
    testing::assert_true(&mut t, "negative bits_to_float", math::bits_to_float(13835058055282163712) == -2.0)
    testing::assert_eq_int(&mut t, "literal subnormal", math::float_to_bits(5e-324), 1)
    testing::assert_eq_int(&mut t, "literal max", math::float_to_bits(1.7976931348623157e308), 9218868437227405311)
    testing::assert_eq_int(&mut t, "sqrt correctly rounded", math::float_to_bits(math::sqrt(2.0)), 4609047870845172685)
    testing::assert_eq_int(&mut t, "sqrt subnormal", math::float_to_bits(math::sqrt(5e-324)), 2188749418902061056)
    testing::assert_true(&mut t, "sqrt edges", math::sqrt(0.25) == 0.5 && math::is_nan(math::sqrt(-1.0)) &&
            math::is_nan(math::sqrt(math::nan())) && math::is_inf(math::sqrt(math::inf())) && math::signbit(math::sqrt(-0.0)))
    testing::assert_true(&mut t, "abs clears sign", math::abs(-2.5) == 2.5 && math::abs(2.5) == 2.5 &&
            !math::signbit(math::abs(-0.0)) && !math::signbit(math::abs(0.0 - math::nan())))
    testing::assert_true(&mut t, "trunc keeps zero sign", math::signbit(math::trunc(-0.5)) && !math::signbit(math::trunc(0.5)))
    testing::assert_true(&mut t, "floor ceil round", math::floor(-0.5) == -1.0 && math::floor(2.9) == 2.0 &&
            math::ceil(-2.9) == -2.0 && math::ceil(2.1) == 3.0 && math::round(-2.5) == -3.0)
    testing::assert_eq_int(&mut t, "bits ones_count32", bits::ones_count32(0x55aa00ff), 16)
    testing::assert_eq_int(&mut t, "bits leading_zeros32", bits::leading_zeros32(1), 31)
    testing::assert_eq_int(&mut t, "bits rotr32", bits::rotr32(1, 1), 2147483648)
    rng1 := rand::new(42)
    rng2 := rand::new(42)
    r1a  := rand::next_u32(&mut rng1)
    r2a  := rand::next_u32(&mut rng2)
    testing::assert_eq_int(&mut t, "rand deterministic", r1a, r2a)
    ri, rie := rand::intn(&mut rng1, 100)
    testing::assert_true(&mut t, "rand intn", rie == noerr)
    testing::assert_true(&mut t, "rand intn range", ri >= 0 && ri < 100)

    # sort, slices, maps, heap, flag
    sints := sort::ints([5, 1, 9, -2, 3, 5])
    testing::assert_true(&mut t, "sort ints", sort::is_sorted_ints(&sints) && sints[0] == -2 && sints[5] == 9)
    bidx, bfound := sort::binary_search_ints(&sints, 3)
    testing::assert_true(&mut t, "binary_search_ints", bfound && sints[bidx] == 3)
    uniq := slices::unique_sorted_ints(&sints)
    testing::assert_eq_int(&mut t, "unique_sorted_ints len", uniq.len(), 5)
    m1 := map<str, int>{"b": 2, "a": 1}
    ks := maps::keys_sorted_si(&m1)
    testing::assert_eq_str(&mut t, "maps sorted keys", ks[0].clone() + "," + ks[1].clone(), "a,b")
    mh := heap::new_min()
    heap::push(&mut mh, 30)
    heap::push(&mut mh, 10)
    heap::push(&mut mh, 20)
    p1      := heap::pop(&mut mh)
    p2      := heap::pop(&mut mh)
    p3      := heap::pop(&mut mh)
    heap_ok := false
    if p1.is_some {
        if p2.is_some {
            if p3.is_some { heap_ok = p1.value == 10 && p2.value == 20 && p3.value == 30 }
        }
    }
    testing::assert_true(&mut t, "heap order", heap_ok)
    fs := flag::new("demo")
    flag::define_int(&mut fs, "port", 80, "listen port")
    flag::define_bool(&mut fs, "v", false, "verbose")
    flag::define_str(&mut fs, "host", "localhost", "host")
    e_fp := flag::parse(&mut fs, ["--port=8080", "-v", "--host", "0.0.0.0", "extra"])
    testing::assert_true(&mut t, "flag parse", e_fp == noerr)
    testing::assert_eq_int(&mut t, "flag port", flag::get_int(&fs, "port"), 8080)
    testing::assert_eq_bool(&mut t, "flag v", flag::get_bool(&fs, "v"), true)
    testing::assert_eq_str(&mut t, "flag host", flag::get_str(&fs, "host"), "0.0.0.0")
    rest := flag::rest_args(&fs)
    testing::assert_eq_int(&mut t, "flag rest len", rest.len(), 1)

    # Emit math probes for exact Python verification within 1e-10
    merr := io::print("MATH:" + math::sqrt(2.0).to_str() + "," + math::sin(1.0).to_str() + "," +
            math::cos(1.0).to_str() + "," + math::atan2(1.0, 2.0).to_str() + "," +
            math::exp(1.5).to_str() + "," + math::ln(10.0).to_str() + "," +
            math::pow(2.5, 3.2).to_str())
    if merr != noerr { return merr }
    return testing::finish(&t)
}
'''


TIER2_CRYPTO_ENC_PLEB = r'''
import std/archive/tar
import std/archive/zip
import std/bytes
import std/compress/flate
import std/compress/gzip
import std/compress/zlib
import std/crypto/aes
import std/crypto/chacha20
import std/crypto/ed25519
import std/crypto/hmac
import std/crypto/rand
import std/crypto/sha256
import std/crypto/sha512
import std/encoding/base64
import std/encoding/binary
import std/encoding/csv
import std/encoding/hex
import std/encoding/json
import std/encoding/toml
import std/math/bits
import std/os
import std/path
import std/str
import std/task
import std/testing

func ed25519_in_task() err {
    seed, e1 := hex::decode("c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7")
    if e1 != noerr { return e1 }
    want_pub := "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025"
    msg, e2 := hex::decode("af82")
    if e2 != noerr { return e2 }
    want_sig := "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a"
    pub, e3 := ed25519::public_key(&seed)
    if e3 != noerr { return e3 }
    if hex::encode(&pub) != want_pub { return error("public key") }
    sig, e4 := ed25519::sign(&seed, &msg)
    if e4 != noerr { return e4 }
    if hex::encode(&sig) != want_sig { return error("signature") }
    ok, e5 := ed25519::verify(&pub, &msg, &sig)
    if e5 != noerr { return e5 }
    # The same signature with the group order added to S.
    twin, e6 := hex::decode("6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac05d391b0a77904e98404ef037747a56e4a7c15e9716ed28dc027beceea1ec41a")
    if e6 != noerr { return e6 }
    twin_ok, e7 := ed25519::verify(&pub, &msg, &twin)
    if e7 != noerr { return e7 }
    # y = 2 is not on the curve.
    off := pub.clone()
    for i := 0; i < 32; i = i + 1 { off[i.clone()] = 0x00 }
    off[0] = 0x02
    off_ok, e8 := ed25519::verify(&off, &msg, &sig)
    if e8 != noerr { return e8 }
    if !ok || twin_ok || off_ok { return error("verify") }
    return noerr
}

func main() err {
    t := testing::new("tier2-crypto-enc")
    args, aerr := os::args()
    testing::assert_true(&mut t, "args", aerr == noerr)
    workdir := args[0].clone()

    # NIST FIPS 180-4 SHA-256
    testing::assert_eq_str(&mut t, "sha256 empty", sha256::hex_str(""),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    testing::assert_eq_str(&mut t, "sha256 abc", sha256::hex_str("abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    testing::assert_eq_str(&mut t, "sha256 multi-block",
            sha256::hex_str("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")

    # NIST FIPS 180-4 SHA-512
    testing::assert_eq_str(&mut t, "sha512 empty", sha512::hex_str(""),
            "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e")
    testing::assert_eq_str(&mut t, "sha512 abc", sha512::hex_str("abc"),
            "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f")

    # RFC 4231 HMAC-SHA256 & HMAC-SHA512 Test Case 2 ("Jefe" / "what do ya want for nothing?")
    hkey := "Jefe".bytes()
    hmsg := "what do ya want for nothing?".bytes()
    testing::assert_eq_str(&mut t, "hmac-sha256 rfc4231 tc2", hmac::hex_sha256(&hkey, &hmsg),
            "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
    testing::assert_eq_str(&mut t, "hmac-sha512 rfc4231 tc2", hmac::hex_sha512(&hkey, &hmsg),
            "164b7a7bfcf819e2e395fbe73b56e0a387bd64222e831fd610270cd7ea2505549758bf75c05a994a6d034f65f8f0e6fdcaeab1a34d4a6b4b636e070a38bce737")

    # RFC 5869 HKDF-SHA256 Test Case 1
    ikm, e_ikm := hex::decode("0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b")
    salt, e_salt := hex::decode("000102030405060708090a0b0c")
    info, e_info := hex::decode("f0f1f2f3f4f5f6f7f8f9")
    testing::assert_true(&mut t, "hkdf hex1", e_ikm == noerr)
    testing::assert_true(&mut t, "hkdf hex2", e_salt == noerr)
    testing::assert_true(&mut t, "hkdf hex3", e_info == noerr)
    prk := hmac::hkdf_extract_sha256(&salt, &ikm)
    testing::assert_eq_str(&mut t, "hkdf prk", hex::encode(&prk),
            "077709362c2e32df0ddc3f0dc47bba6390b6c73bb50f9c3122ec844ad7c2b3e5")
    okm, e_okm := hmac::hkdf_expand_sha256(&prk, &info, 42)
    testing::assert_true(&mut t, "hkdf expand", e_okm == noerr)
    testing::assert_eq_str(&mut t, "hkdf okm", hex::encode(&okm),
            "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865")

    # crypto/rand
    r_a, re_a := rand::bytes(32)
    r_b, re_b := rand::bytes(32)
    testing::assert_true(&mut t, "crand a", re_a == noerr)
    testing::assert_true(&mut t, "crand b", re_b == noerr)
    testing::assert_true(&mut t, "crand distinct", !bytes::equal(&r_a, &r_b))

    # NIST FIPS 197 AES-128 block + SP 800-38D AES-128-GCM Test Case 2 (empty AAD, 16B zero pt)
    ak128, e_ak := hex::decode("000102030405060708090a0b0c0d0e0f")
    ap128, e_ap := hex::decode("00112233445566778899aabbccddeeff")
    testing::assert_true(&mut t, "aes hex1", e_ak == noerr)
    testing::assert_true(&mut t, "aes hex2", e_ap == noerr)
    act128, e_act := aes::encrypt_block(&ak128, &ap128)
    testing::assert_true(&mut t, "aes128 block", e_act == noerr)
    testing::assert_eq_str(&mut t, "aes128 fips197", hex::encode(&act128),
            "69c4e0d86a7b0430d8cdb78070b4c55a")
    gk, e_gk := hex::decode("00000000000000000000000000000000")
    gn, e_gn := hex::decode("000000000000000000000000")
    gp, e_gp := hex::decode("00000000000000000000000000000000")
    empty_b: list<byte>
    testing::assert_true(&mut t, "gcm hex1", e_gk == noerr)
    testing::assert_true(&mut t, "gcm hex2", e_gn == noerr)
    testing::assert_true(&mut t, "gcm hex3", e_gp == noerr)
    gsealed, e_gs := aes::gcm_seal(&gk, &gn, &gp, &empty_b)
    testing::assert_true(&mut t, "aes-gcm seal", e_gs == noerr)
    testing::assert_eq_str(&mut t, "aes-gcm nist tc2", hex::encode(&gsealed),
            "0388dace60b6a392f328c2b971b2fe78ab6e47d42cec13bdf53a67b21257bddf")
    gopen, e_go := aes::gcm_open(&gk, &gn, &gsealed, &empty_b)
    testing::assert_true(&mut t, "aes-gcm open", e_go == noerr)
    testing::assert_eq_bytes(&mut t, "aes-gcm roundtrip", &gopen, &gp)
    gtampered := gsealed.clone()
    gtampered[0] = 0xff
    gbad, e_gbad := aes::gcm_open(&gk, &gn, &gtampered, &empty_b)
    testing::assert_true(&mut t, "aes-gcm tamper rejected", e_gbad != noerr)

    # RFC 8439 Section 2.8.2 ChaCha20-Poly1305 AEAD vector
    ckey, e_ck := hex::decode("808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f")
    cnonce, e_cn := hex::decode("070000004041424344454647")
    caad, e_ca := hex::decode("50515253c0c1c2c3c4c5c6c7")
    cpt := "Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.".bytes()
    testing::assert_true(&mut t, "cc hex1", e_ck == noerr)
    testing::assert_true(&mut t, "cc hex2", e_cn == noerr)
    testing::assert_true(&mut t, "cc hex3", e_ca == noerr)
    csealed, e_cs := chacha20::seal(&ckey, &cnonce, &cpt, &caad)
    testing::assert_true(&mut t, "chacha20 seal", e_cs == noerr)
    ctag := bytes::slice(&csealed, csealed.len() - 16, csealed.len())
    testing::assert_eq_str(&mut t, "chacha20-poly1305 rfc8439 tag", hex::encode(&ctag),
            "1ae10b594f09e26a7e902ecbd0600691")
    copen, e_co := chacha20::open(&ckey, &cnonce, &csealed, &caad)
    testing::assert_true(&mut t, "chacha20 open", e_co == noerr)
    testing::assert_eq_bytes(&mut t, "chacha20 roundtrip", &copen, &cpt)
    ctamp := csealed.clone()
    ctamp[5] = 0x00
    cbad, e_cb := chacha20::open(&ckey, &cnonce, &ctamp, &caad)
    testing::assert_true(&mut t, "chacha20 tamper rejected", e_cb != noerr)

    # Every length from 0 to 200, so that all block edges come up: SHA-256 over all sealed messages
    csum: list<byte>
    for n := 0; n <= 200; n = n + 1 {
        cp: list<byte>
        for i := 0; i < n; i = i + 1 { cp.push(bits::low_byte(i.clone() * 7 + n)) }
        ca: list<byte>
        for i := 0; i < n % 37; i = i + 1 { ca.push(bits::low_byte(i.clone() + n)) }
        cs, e_cs2 := chacha20::seal(&ckey, &cnonce, &cp, &ca)
        if e_cs2 != noerr { return e_cs2 }
        cback, e_cback := chacha20::open(&ckey, &cnonce, &cs, &ca)
        if e_cback != noerr { return e_cback }
        testing::assert_eq_bytes(&mut t, "chacha20-poly1305 length roundtrip", &cback, &cp)
        at := n.clone() / 2
        cs[at.clone()] = bits::low_byte(bits::bit_xor(bits::byte_to_int(cs[at.clone()].clone()), 128))
        cflip, e_cflip := chacha20::open(&ckey, &cnonce, &cs, &ca)
        testing::assert_true(&mut t, "chacha20-poly1305 flipped bit rejected",
                e_cflip != noerr && cflip.len() == 0)
        cs[at.clone()] = bits::low_byte(bits::bit_xor(bits::byte_to_int(cs[at.clone()].clone()), 128))
        for b in cs { csum.push(b) }
    }
    csumh := sha256::sum(&csum)
    testing::assert_eq_str(&mut t, "chacha20-poly1305 all lengths", hex::encode(&csumh),
            "a185c84d6f1fc9407e93cebeb1be6429bfec0f7fec5a561e596b9f75b5bbe2ec")
    cw0 := chacha20::chacha20_block(&ckey, 0, &cnonce)
    cw1 := chacha20::chacha20_block(&ckey, 4294967296, &cnonce)
    testing::assert_eq_bytes(&mut t, "chacha20 counter is 32 bits", &cw1, &cw0)

    # Poly1305 at the edges of its arithmetic: RFC 8439 A.3 #7 to #11, then a wrapping sum and all-ones keys and messages
    for v in [["0100000000000000000000000000000000000000000000000000000000000000", "fffffffffffffffffffffffffffffffff0ffffffffffffffffffffffffffffff11000000000000000000000000000000", "05000000000000000000000000000000"],
            ["0100000000000000000000000000000000000000000000000000000000000000", "fffffffffffffffffffffffffffffffffbfefefefefefefefefefefefefefefe01010101010101010101010101010101", "00000000000000000000000000000000"],
            ["0200000000000000000000000000000000000000000000000000000000000000", "fdffffffffffffffffffffffffffffff", "faffffffffffffffffffffffffffffff"],
            ["0100000000000000040000000000000000000000000000000000000000000000", "e33594d7505e43b900000000000000003394d7505e4379cd01000000000000000000000000000000000000000000000001000000000000000000000000000000", "14000000000000005500000000000000"],
            ["0100000000000000040000000000000000000000000000000000000000000000", "e33594d7505e43b900000000000000003394d7505e4379cd010000000000000000000000000000000000000000000000", "13000000000000000000000000000000"],
            ["02000000000000000000000000000000ffffffffffffffffffffffffffffffff", "02000000000000000000000000000000", "03000000000000000000000000000000"],
            ["ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff", "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff", "900fe32bc15fa8d7bca8efe4c7e37eb1"],
            ["ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff", "ffffffffffffffffffffffffffffffffff", "7cfe7ff768f81f2763f8bf565df85f86"],
            ["ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff", "", "ffffffffffffffffffffffffffffffff"]] {
        pk, e_pk := hex::decode(v[0].clone())
        if e_pk != noerr { return e_pk }
        pm, e_pm := hex::decode(v[1].clone())
        if e_pm != noerr { return e_pm }
        ptag, e_ptag := chacha20::poly1305(&pk, &pm)
        if e_ptag != noerr { return e_ptag }
        testing::assert_eq_str(&mut t, "poly1305 edges", hex::encode(&ptag), v[2].clone())
    }

    # RFC 7748 Section 6.1 X25519
    xa_priv, e_xa := hex::decode("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a")
    xb_priv, e_xb := hex::decode("5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb")
    testing::assert_true(&mut t, "x25519 hex1", e_xa == noerr)
    testing::assert_true(&mut t, "x25519 hex2", e_xb == noerr)
    xa_pub, e_xap := ed25519::x25519_public(&xa_priv)
    xb_pub, e_xbp := ed25519::x25519_public(&xb_priv)
    testing::assert_true(&mut t, "x25519 pub a", e_xap == noerr)
    testing::assert_true(&mut t, "x25519 pub b", e_xbp == noerr)
    testing::assert_eq_str(&mut t, "x25519 rfc7748 alice pub", hex::encode(&xa_pub),
            "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a")
    s1, e_s1 := ed25519::x25519(&xa_priv, &xb_pub)
    s2, e_s2 := ed25519::x25519(&xb_priv, &xa_pub)
    testing::assert_true(&mut t, "x25519 shared1", e_s1 == noerr)
    testing::assert_true(&mut t, "x25519 shared2", e_s2 == noerr)
    testing::assert_eq_str(&mut t, "x25519 rfc7748 shared", hex::encode(&s1),
            "4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742")
    testing::assert_eq_bytes(&mut t, "x25519 symmetric", &s1, &s2)

    # RFC 7748 Section 5.2: both vectors (the second point has its top bit set), and 1,000 iterations
    xk1, e_xk1 := hex::decode("a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4")
    testing::assert_true(&mut t, "x25519 xk1", e_xk1 == noerr)
    xu1, e_xu1 := hex::decode("e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c")
    testing::assert_true(&mut t, "x25519 xu1", e_xu1 == noerr)
    xo1, e_xo1 := ed25519::x25519(&xk1, &xu1)
    testing::assert_true(&mut t, "x25519 rfc7748 5.2 #1", e_xo1 == noerr)
    testing::assert_eq_str(&mut t, "x25519 rfc7748 5.2 #1 out", hex::encode(&xo1),
            "c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552")
    xk2, e_xk2 := hex::decode("4b66e9d4d1b4673c5ad22691957d6af5c11b6421e0ea01d42ca4169e7918ba0d")
    testing::assert_true(&mut t, "x25519 xk2", e_xk2 == noerr)
    xu2, e_xu2 := hex::decode("e5210f12786811d3f4b7959d0538ae2c31dbe7106fc03c3efc4cd549c715a493")
    testing::assert_true(&mut t, "x25519 xu2", e_xu2 == noerr)
    xo2, e_xo2 := ed25519::x25519(&xk2, &xu2)
    testing::assert_true(&mut t, "x25519 rfc7748 5.2 #2", e_xo2 == noerr)
    testing::assert_eq_str(&mut t, "x25519 rfc7748 5.2 #2 out", hex::encode(&xo2),
            "95cbde9476e8907d7aade45cb4b873f88b595a68799fa152e6f8f7647aac7957")
    xik, e_xik := hex::decode("0900000000000000000000000000000000000000000000000000000000000000")
    testing::assert_true(&mut t, "x25519 xik", e_xik == noerr)
    xiu := xik.clone()
    for i := 0; i < 1000; i = i + 1 {
        xir, e_xir := ed25519::x25519(&xik, &xiu)
        if e_xir != noerr { return e_xir }
        xiu = xik
        xik = xir
    }
    testing::assert_eq_str(&mut t, "x25519 rfc7748 iterated", hex::encode(&xik),
            "684cf59ba83309552800ef566f2f4d3c1c3887c49360e3875f2eb94d99532c51")
    # p + 9 is another way to write the base point; 0, 1, p - 1 and p have a small order
    xnine, e_xnine := hex::decode("f6ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f")
    testing::assert_true(&mut t, "x25519 xnine", e_xnine == noerr)
    xn, e_xn := ed25519::x25519(&xa_priv, &xnine)
    testing::assert_true(&mut t, "x25519 point above p", e_xn == noerr)
    testing::assert_eq_bytes(&mut t, "x25519 point above p out", &xn, &xa_pub)
    for low in ["0000000000000000000000000000000000000000000000000000000000000000",
            "0100000000000000000000000000000000000000000000000000000000000000",
            "ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
            "edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f"] {
        xlow, e_xlow := hex::decode(low)
        if e_xlow != noerr { return e_xlow }
        xz, e_xzero := ed25519::x25519(&xa_priv, &xlow)
        testing::assert_true(&mut t, "x25519 small order rejected", e_xzero != noerr && xz.len() == 0)
    }

    # RFC 8032 Section 7.1 Ed25519 Test 1 (empty message)
    ed_seed, e_eds := hex::decode("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60")
    testing::assert_true(&mut t, "ed25519 seed hex", e_eds == noerr)
    ed_pub, e_edp := ed25519::public_key(&ed_seed)
    testing::assert_true(&mut t, "ed25519 pub", e_edp == noerr)
    testing::assert_eq_str(&mut t, "ed25519 rfc8032 pub", hex::encode(&ed_pub),
            "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a")
    ed_sig, e_edsig := ed25519::sign(&ed_seed, &empty_b)
    testing::assert_true(&mut t, "ed25519 sign", e_edsig == noerr)
    testing::assert_eq_str(&mut t, "ed25519 rfc8032 sig", hex::encode(&ed_sig),
            "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b")
    ed_ok, e_edv := ed25519::verify(&ed_pub, &empty_b, &ed_sig)
    testing::assert_true(&mut t, "ed25519 verify", e_edv == noerr)
    testing::assert_eq_bool(&mut t, "ed25519 valid", ed_ok, true)
    other_msg := "tampered".bytes()
    ed_bad, e_edvb := ed25519::verify(&ed_pub, &other_msg, &ed_sig)
    testing::assert_true(&mut t, "ed25519 verify bad", e_edvb == noerr)
    testing::assert_eq_bool(&mut t, "ed25519 rejects bad msg", ed_bad, false)
    ed_h := task::spawn(ed25519_in_task)
    testing::assert_true(&mut t, "ed25519 within the stack of a task", ed_h.join() == noerr)

    # RFC 4648 base64 & binary & csv & toml & encoding/json
    foobar_b := "foobar".bytes()
    testing::assert_eq_str(&mut t, "b64 foobar", base64::encode(&foobar_b), "Zm9vYmFy")
    b64d, e_b64 := base64::decode("Zm9vYmFy")
    testing::assert_true(&mut t, "b64 decode", e_b64 == noerr)
    testing::assert_eq_bytes(&mut t, "b64 roundtrip", &b64d, &foobar_b)
    b64_bad, e_b64b := base64::decode("!!!invalid!!!")
    testing::assert_true(&mut t, "b64 invalid err", e_b64b != noerr)
    uv, e_uv := binary::put_uvarint(300)
    testing::assert_true(&mut t, "put_uvarint", e_uv == noerr)
    uv_val, uv_n, e_uvr := binary::uvarint(&uv, 0)
    testing::assert_true(&mut t, "uvarint", e_uvr == noerr)
    testing::assert_true(&mut t, "uvarint val", uv_val == 300 && uv_n == 2)
    nl := str::newline()
    csv_src := "name,note" + nl.clone() + "alice,\"hello, \"\"pleb\"\"\"" + nl.clone()
    csv_rows, e_csv := csv::parse(csv_src)
    testing::assert_true(&mut t, "csv parse", e_csv == noerr)
    testing::assert_eq_str(&mut t, "csv cell", csv_rows[1][1].clone(), "hello, \"pleb\"")
    toml_src := "[package]" + nl.clone() + "name = \"demo\"" + nl.clone() + "port = 8080" + nl.clone() + "tls = true" + nl.clone()
    tdoc, e_toml := toml::parse(toml_src)
    testing::assert_true(&mut t, "toml parse", e_toml == noerr)
    tname   := toml::get_str(&tdoc, "package", "name")
    tport   := toml::get_int(&tdoc, "package", "port")
    ttls    := toml::get_bool(&tdoc, "package", "tls")
    toml_ok := false
    if tname.is_some {
        if tport.is_some {
            if ttls.is_some { toml_ok = tname.value == "demo" && tport.value == 8080 && ttls.value }
        }
    }
    testing::assert_true(&mut t, "toml values", toml_ok)
    jv, e_jv := json::parse("{\"ok\":true,\"n\":42}")
    testing::assert_true(&mut t, "json parse", e_jv == noerr)
    jn    := json::obj_get(jv, "n")
    jn_ok := false
    if jn.is_some {
        ji := json::as_int(jn.value)
        if ji.is_some { jn_ok = ji.value == 42 }
    }
    testing::assert_true(&mut t, "json obj_get as_int", jn_ok)

    # compress/{flate,zlib,gzip} + archive/{tar,zip} roundtrip + Python interop files
    rep := str::repeat("pleb standard library compression test! ", 40).bytes()
    fl_c := flate::compress(rep.clone())
    fl_d, e_fld := flate::decompress(fl_c.clone())
    testing::assert_true(&mut t, "flate decompress", e_fld == noerr)
    testing::assert_eq_bytes(&mut t, "flate roundtrip", &fl_d, &rep)
    gz_c := gzip::compress(rep.clone())
    gz_d, e_gzd := gzip::decompress(gz_c.clone())
    testing::assert_true(&mut t, "gzip decompress", e_gzd == noerr)
    testing::assert_eq_bytes(&mut t, "gzip roundtrip", &gz_d, &rep)
    e_wgz := os::write_bytes(path::join(workdir.clone(), "pleb.gz"), gz_c)
    testing::assert_true(&mut t, "write pleb.gz", e_wgz == noerr)
    py_gz, e_pgz := os::read_bytes(path::join(workdir.clone(), "py.gz"))
    testing::assert_true(&mut t, "read py.gz", e_pgz == noerr)
    py_gz_d, e_pgzd := gzip::decompress(py_gz)
    testing::assert_true(&mut t, "decompress py.gz", e_pgzd == noerr)
    want_pgz := "python-to-pleb gzip payload!".bytes()
    testing::assert_eq_bytes(&mut t, "py.gz content", &py_gz_d, &want_pgz)

    t_entries := [
        tar::Entry{name: "hello.txt", mode: 420, size: 9, mtime: 0, typeflag: 0x30, data: "hello tar".bytes()},
        tar::Entry{name: "dir/sub.txt", mode: 420, size: 14, mtime: 0, typeflag: 0x30, data: "nested payload".bytes()},
    ]
    tar_raw, e_tw := tar::write(&t_entries)
    testing::assert_true(&mut t, "tar write", e_tw == noerr)
    e_wtar := os::write_bytes(path::join(workdir.clone(), "pleb.tar"), tar_raw.clone())
    testing::assert_true(&mut t, "write pleb.tar", e_wtar == noerr)
    tar_back, e_tr := tar::read(&tar_raw)
    testing::assert_true(&mut t, "tar read", e_tr == noerr)
    testing::assert_eq_int(&mut t, "tar count", tar_back.len(), 2)
    py_tar, e_ptar := os::read_bytes(path::join(workdir.clone(), "py.tar"))
    testing::assert_true(&mut t, "read py.tar", e_ptar == noerr)
    py_tar_e, e_ptare := tar::read(&py_tar)
    testing::assert_true(&mut t, "parse py.tar", e_ptare == noerr)
    testing::assert_eq_str(&mut t, "py.tar name", py_tar_e[0].name.clone(), "from_py.txt")

    z_entries := [
        zip::Entry{name: "a.txt", data: rep.clone(), compress: true},
        zip::Entry{name: "b.txt", data: "stored entry".bytes(), compress: false},
    ]
    zip_raw, e_zw := zip::write(&z_entries)
    testing::assert_true(&mut t, "zip write", e_zw == noerr)
    e_wzip := os::write_bytes(path::join(workdir.clone(), "pleb.zip"), zip_raw.clone())
    testing::assert_true(&mut t, "write pleb.zip", e_wzip == noerr)
    zip_back, e_zr := zip::read(&zip_raw)
    testing::assert_true(&mut t, "zip read", e_zr == noerr)
    testing::assert_eq_int(&mut t, "zip count", zip_back.len(), 2)
    testing::assert_eq_bytes(&mut t, "zip entry 0", &zip_back[0].data, &rep)
    py_zip, e_pzip := os::read_bytes(path::join(workdir, "py.zip"))
    testing::assert_true(&mut t, "read py.zip", e_pzip == noerr)
    py_zip_e, e_pzipe := zip::read(&py_zip)
    testing::assert_true(&mut t, "parse py.zip", e_pzipe == noerr)
    testing::assert_eq_str(&mut t, "py.zip name", py_zip_e[0].name.clone(), "py_deflated.txt")
    testing::assert_eq_bytes(&mut t, "py.zip data", &py_zip_e[0].data, &rep)

    return testing::finish(&t)
}
'''


TIER2_NET_PLEB = r'''
import std/bytes
import std/encoding/hex
import std/net
import std/net/http
import std/net/url
import std/str
import std/sync
import std/testing

func close_both(conn: &mut net::TcpConn, listener: &mut net::TcpListener, problem: err) err {
    c1  := net::tcp_close(conn)
    c2  := net::close_listener(listener)
    ok1 := c1 == noerr
    ok2 := c2 == noerr
    if !ok1 || !ok2 { return problem }
    return problem
}

func tcp_echo_worker(listener: net::TcpListener) err {
    conn, aerr := net::accept(&listener)
    if aerr != noerr {
        c1 := net::close_listener(&mut listener)
        if c1 != noerr { return aerr }
        return aerr
    }
    data, rerr := net::tcp_read(&conn, 1024)
    if rerr != noerr { return close_both(&mut conn, &mut listener, rerr) }
    werr := net::tcp_write_all(&conn, &data)
    if werr != noerr { return close_both(&mut conn, &mut listener, werr) }
    c1 := net::tcp_close(&mut conn)
    if c1 != noerr {
        c2 := net::close_listener(&mut listener)
        if c2 != noerr { return c1 }
        return c1
    }
    return net::close_listener(&mut listener)
}

func http_server_worker(listener: net::TcpListener) err {
    for step := 0; step < 3; step = step + 1 {
        conn, aerr := net::accept(&listener)
        if aerr != noerr {
            c1 := net::close_listener(&mut listener)
            if c1 != noerr { return aerr }
            return aerr
        }
        leftover: list<byte>
        req, has_req, rerr := http::read_request(&conn, &mut leftover)
        if rerr != noerr { return close_both(&mut conn, &mut listener, rerr) }
        if has_req {
            resp := http::text_response(404, "not found")
            if req.path == "/hello" {
                resp = http::gzip_response(http::text_response(200, "hello compressed http world!"))
            } else if req.path == "/echo" {
                s, se := bytes::to_str(req.body)
                if se == noerr { resp = http::json_response(200, "{\"echo\":\"" + s + "\"}") }
            } else if req.path == "/sse" {
                resp = http::text_response(200, http::format_sse("tick", "42"))
                http::header_set(&mut resp.headers, "content-type", "text/event-stream")
            }
            werr := http::write_response(&conn, &resp, false)
            if werr != noerr { return close_both(&mut conn, &mut listener, werr) }
        }
        c1 := net::tcp_close(&mut conn)
        if c1 != noerr { return c1 }
    }
    return net::close_listener(&mut listener)
}

func epoll_client_worker(port: int, n_clients: int) err {
    conns: list<net::TcpConn>
    for i := 0; i < n_clients; i = i + 1 {
        c, ce := net::dial_tcp("127.0.0.1", port.clone())
        if ce != noerr { return ce }
        conns.push(c)
    }
    for i := 0; i < n_clients; i = i + 1 {
        msg := ("ep-" + i.clone().to_str()).bytes()
        we  := net::tcp_write_all(&conns[i.clone()], &msg)
        if we != noerr { return we }
    }
    for i := 0; i < n_clients; i = i + 1 {
        want := ("ack-ep-" + i.clone().to_str()).bytes()
        got, re := net::tcp_read_exact(&conns[i.clone()], want.len())
        if re != noerr { return re }
        if !bytes::equal(&got, &want) {
            return error("epoll echo payload mismatch")
        }
    }
    for i := 0; i < conns.len(); i = i + 1 {
        ce := net::tcp_close(&mut conns[i.clone()])
        if ce != noerr { return ce }
    }
    return noerr
}

struct EpSlot {
    conn:    net::TcpConn,
    in_buf:  list<byte>,
    out_buf: list<byte>,
    out_off: int,
}

func empty_ep_slot() EpSlot {
    return EpSlot{
            conn: net::TcpConn{fd: -1, peer_host: "", peer_port: 0, closed: true},
            in_buf: [],
            out_buf: [],
            out_off: 0,
    }
}

func main() err {
    t := testing::new("tier2-net-http-tls")

    # net/url
    u, uerr := url::parse("http://127.0.0.1:8080/api/items?q=hello%20world&tag=pleb")
    testing::assert_true(&mut t, "url parse", uerr == noerr)
    testing::assert_eq_str(&mut t, "url host", u.host.clone(), "127.0.0.1")
    testing::assert_eq_int(&mut t, "url port", u.port.clone(), 8080)
    testing::assert_eq_str(&mut t, "url path", u.path.clone(), "/api/items")
    qp, qpe := url::parse_query(u.query.clone())
    testing::assert_true(&mut t, "url parse_query", qpe == noerr)
    qv    := qp.get("q")
    qv_ok := false
    if qv.is_some { qv_ok = qv.value == "hello world" }
    testing::assert_true(&mut t, "url query unescaped", qv_ok)

    # TCP loopback + poll_fd
    l1, l1e := net::listen_tcp("127.0.0.1", 0)
    testing::assert_true(&mut t, "tcp listen", l1e == noerr)
    port1 := l1.port.clone()
    h1    := sync::spawn(tcp_echo_worker, l1)
    c1, c1e := net::dial_tcp("127.0.0.1", port1)
    testing::assert_true(&mut t, "tcp dial", c1e == noerr)
    ping_b := "ping-tcp".bytes()
    e_tw1  := net::tcp_write_all(&c1, &ping_b)
    testing::assert_true(&mut t, "tcp write", e_tw1 == noerr)
    rev, pe := net::poll_fd(c1.fd.clone(), net::poll_in(), 2000)
    testing::assert_true(&mut t, "poll_fd", pe == noerr)
    testing::assert_true(&mut t, "poll_fd readable", rev > 0)
    echo, re := net::tcp_read_exact(&c1, 8)
    testing::assert_true(&mut t, "tcp read", re == noerr)
    testing::assert_eq_bytes(&mut t, "tcp echo match", &echo, &ping_b)
    e_tc1 := net::tcp_close(&mut c1)
    testing::assert_true(&mut t, "tcp close", e_tc1 == noerr)
    e_jh1 := h1.join()
    testing::assert_true(&mut t, "tcp worker join", e_jh1 == noerr)

    # UDP loopback
    u1, u1e := net::bind_udp("127.0.0.1", 0)
    u2, u2e := net::bind_udp("127.0.0.1", 0)
    testing::assert_true(&mut t, "udp bind 1", u1e == noerr)
    testing::assert_true(&mut t, "udp bind 2", u2e == noerr)
    udp_b := "udp-ok".bytes()
    sent, se := net::udp_send_to(&u1, "127.0.0.1", u2.port.clone(), udp_b.clone())
    testing::assert_true(&mut t, "udp send", se == noerr)
    testing::assert_eq_int(&mut t, "udp sent len", sent, 6)
    ubuf, uip, uport, ure := net::udp_recv_from(&u2, 128)
    testing::assert_true(&mut t, "udp recv", ure == noerr)
    testing::assert_eq_bytes(&mut t, "udp payload", &ubuf, &udp_b)
    testing::assert_eq_str(&mut t, "udp peer ip", uip, "127.0.0.1")
    e_uc1 := net::udp_close(&mut u1)
    e_uc2 := net::udp_close(&mut u2)
    testing::assert_true(&mut t, "udp close 1", e_uc1 == noerr)
    testing::assert_true(&mut t, "udp close 2", e_uc2 == noerr)

    # HTTP/1.1 loopback (GET gzip, POST JSON, SSE)
    hl, hle := net::listen_tcp("127.0.0.1", 0)
    testing::assert_true(&mut t, "http listen", hle == noerr)
    hport := hl.port.clone()
    hh    := sync::spawn(http_server_worker, hl)
    base  := "http://127.0.0.1:" + hport.to_str()
    r_get, ge := http::get(base.clone() + "/hello")
    testing::assert_true(&mut t, "http get gzip", ge == noerr)
    testing::assert_eq_int(&mut t, "http get status", r_get.status, 200)
    want_hello := "hello compressed http world!".bytes()
    testing::assert_eq_bytes(&mut t, "http get gzip body", &r_get.body, &want_hello)
    r_post, pse := http::post(base.clone() + "/echo", "text/plain", "pleb11".bytes())
    testing::assert_true(&mut t, "http post", pse == noerr)
    want_echo := "{\"echo\":\"pleb11\"}".bytes()
    testing::assert_eq_bytes(&mut t, "http post body", &r_post.body, &want_echo)
    r_sse, ssee := http::get(base + "/sse")
    testing::assert_true(&mut t, "http sse", ssee == noerr)
    sse_s, sse_se := bytes::to_str(r_sse.body)
    testing::assert_true(&mut t, "http sse utf8", sse_se == noerr)
    testing::assert_true(&mut t, "http sse content", str::contains(sse_s.clone(), "event: tick") && str::contains(sse_s, "data: 42"))
    e_jhh := hh.join()
    testing::assert_true(&mut t, "http server join", e_jhh == noerr)

    # HTTP chunked transfer decoding + cookies
    ck     := http::parse_cookies("sid=abc123; theme=dark")
    ck_sid := ck.get("sid")
    ck_ok  := false
    if ck_sid.is_some { ck_ok = ck_sid.value == "abc123" }
    testing::assert_true(&mut t, "http cookie", ck_ok)
    crlf         := http::crlf()
    chunked_wire := ("5" + crlf.clone() + "hello" + crlf.clone() + "6" + crlf.clone() + " world" + crlf.clone() + "0" + crlf.clone() + crlf).bytes()
    dec_ch, e_dc := http::decode_chunked(&chunked_wire)
    testing::assert_true(&mut t, "http chunked", e_dc == noerr)
    want_hw := "hello world".bytes()
    testing::assert_eq_bytes(&mut t, "http chunked val", &dec_ch, &want_hw)
    # HTTP non-ASCII request safety and RFC 9112 smuggling rejection
    utf8_req := "GET /café?k=é HTTP/1.1\r\nHost: example.com\r\nX-Note: aé:b\r\n\r\n".bytes()
    u_req, u_err := http::parse_request(&utf8_req)
    testing::assert_noerr(&mut t, "http utf8 parse", u_err)
    testing::assert_eq_str(&mut t, "http utf8 path", u_req.path, "/café")
    testing::assert_eq_str(&mut t, "http utf8 header", http::header_get(&u_req.headers, "x-note"), "aé:b")
    smug_cl_te := "POST / HTTP/1.1\r\nHost: example.com\r\nContent-Length: 5\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n".bytes()
    s1_req, s1_err := http::parse_request(&smug_cl_te)
    testing::assert_err(&mut t, "http reject CL+TE", s1_err)
    smug_dup_cl := "POST / HTTP/1.1\r\nHost: example.com\r\nContent-Length: 5\r\nContent-Length: 10\r\n\r\n".bytes()
    s2_req, s2_err := http::parse_request(&smug_dup_cl)
    testing::assert_err(&mut t, "http reject conflicting CL", s2_err)
    smug_ws := "GET / HTTP/1.1\r\nHost: example.com\r\nContent-Length : 5\r\n\r\n".bytes()
    s3_req, s3_err := http::parse_request(&smug_ws)
    testing::assert_err(&mut t, "http reject header name whitespace", s3_err)

    # Linux epoll multi-socket multiplexer (16 simultaneous non-blocking clients + S4 errors)
    el, ele := net::listen_tcp("127.0.0.1", 0)
    testing::assert_true(&mut t, "epoll listen", ele == noerr)
    eport := el.port.clone()
    e_nb  := net::set_listener_nonblocking(&el, true)
    testing::assert_true(&mut t, "epoll listener nonblock", e_nb == noerr)
    ignored_c, has_empty, e_empty := net::accept_nb(&el)
    e_empty_ok := e_empty == noerr
    testing::assert_true(&mut t, "epoll accept_nb empty eagain",
            e_empty_ok && !has_empty && ignored_c.closed)

    ep, epe := net::poller_new()
    testing::assert_true(&mut t, "epoll poller_new", epe == noerr)
    e_badfd := net::poller_add(&ep, -1, net::epoll_in(), -1)
    testing::assert_true(&mut t, "epoll add bad fd err", e_badfd != noerr)
    e_addl := net::poller_add(&ep, el.fd.clone(), net::epoll_in(), el.fd.clone())
    testing::assert_true(&mut t, "epoll add listener", e_addl == noerr)

    n_clients := 16
    ech := sync::spawn(epoll_client_worker, eport, n_clients.clone())
    slots: list<EpSlot>
    fd_map: map<int, int>
    accepted := 0
    closed   := 0
    base_ev  := net::epoll_in() + net::epoll_rdhup()
    rw_ev    := base_ev.clone() + net::epoll_out()
    for tick := 0; tick < 2000 && closed < n_clients; tick = tick + 1 {
        evs, e_wait := net::poller_wait(&ep, 32, 200)
        testing::assert_true(&mut t, "epoll wait ok", e_wait == noerr)
        for ei := 0; ei < evs.len(); ei = ei + 1 {
            ev := evs[ei.clone()].clone()
            if ev.token == el.fd {
                for a := 0; a < 32; a = a + 1 {
                    cc, has_c, e_ac := net::accept_nb(&el)
                    testing::assert_true(&mut t, "epoll accept_nb", e_ac == noerr)
                    if !has_c { break }
                    cfd := cc.fd.clone()
                    e_ac_add := net::poller_add(&ep, cfd.clone(), base_ev.clone(), cfd.clone())
                    testing::assert_true(&mut t, "epoll add client", e_ac_add == noerr)
                    fd_map.put(cfd, slots.len())
                    slots.push(EpSlot{conn: cc, in_buf: [], out_buf: [], out_off: 0})
                    accepted = accepted + 1
                }
                continue
            }
            sopt := fd_map.get(ev.token.clone())
            if sopt.is_some {
                idx := sopt.value
                es  := slots[idx.clone()].clone()
                slots[idx.clone()] = empty_ep_slot()
                eof_seen := false
                if net::mask_has_in(ev.events.clone()) || net::mask_has_rdhup(ev.events.clone()) {
                    chunk, wb, eof, e_rd := net::tcp_read_nb(&es.conn, 128)
                    testing::assert_true(&mut t, "epoll read_nb", e_rd == noerr)
                    if !wb {
                        if eof {
                            eof_seen = true
                        } else {
                            for b in chunk { es.in_buf.push(b) }
                            if es.out_buf.len() == 0 && es.in_buf.len() >= 4 {
                                es.out_buf = bytes::concat("ack-".bytes(), es.in_buf.clone())
                                es.in_buf = []
                                e_mod1 := net::poller_mod(&ep, ev.token.clone(), rw_ev.clone(),
                                        ev.token.clone())
                                testing::assert_true(&mut t, "epoll mod out", e_mod1 == noerr)
                            }
                        }
                    }
                }
                if net::mask_has_out(ev.events.clone()) && es.out_off < es.out_buf.len() {
                    rem := bytes::slice(&es.out_buf, es.out_off.clone(), es.out_buf.len())
                    sent, wb, e_wr := net::tcp_write_nb(&es.conn, rem)
                    testing::assert_true(&mut t, "epoll write_nb", e_wr == noerr)
                    if !wb {
                        es.out_off = es.out_off + sent
                        if es.out_off >= es.out_buf.len() {
                            es.out_buf = []
                            es.out_off = 0
                            e_mod2 := net::poller_mod(&ep, ev.token.clone(), base_ev.clone(),
                                    ev.token.clone())
                            testing::assert_true(&mut t, "epoll mod clear out", e_mod2 == noerr)
                        }
                    }
                }
                if eof_seen && es.out_off >= es.out_buf.len() {
                    e_del := net::poller_del(&ep, ev.token.clone())
                    testing::assert_true(&mut t, "epoll del client", e_del == noerr)
                    e_cl := net::tcp_close(&mut es.conn)
                    testing::assert_true(&mut t, "epoll close client", e_cl == noerr)
                    fd_map.delete(ev.token)
                    closed = closed + 1
                } else {
                    slots[idx] = es
                }
            }
        }
    }
    testing::assert_eq_int(&mut t, "epoll accepted count", accepted, n_clients.clone())
    testing::assert_eq_int(&mut t, "epoll closed count", closed, n_clients)
    e_jeh := ech.join()
    testing::assert_true(&mut t, "epoll client join", e_jeh == noerr)
    e_ecl := net::poller_close(&mut ep)
    testing::assert_true(&mut t, "epoll poller close", e_ecl == noerr)
    ignored_evs, e_after_close := net::poller_wait(&ep, 8, 10)
    e_ac_err := e_after_close != noerr
    testing::assert_true(&mut t, "epoll wait closed err",
            e_ac_err && ignored_evs.len() == 0)
    e_elc := net::close_listener(&mut el)
    testing::assert_true(&mut t, "epoll listener close", e_elc == noerr)

    return testing::finish(&t)
}
'''


TIER3_PLEB = r'''
import std/html
import std/image
import std/image/png
import std/os
import std/path
import std/regexp
import std/str
import std/sync
import std/template
import std/testing
import std/time
import std/window

func sync_worker(
    sem:  sync::Semaphore,
    mtx:  sync::Mutex,
    once: sync::Once,
    wg:   sync::WaitGroup,
    out:  channel<int>
) err {
    e1 := sync::sem_acquire(&sem)
    if e1 != noerr { return e1 }
    e2 := sync::mutex_lock(&mtx)
    if e2 != noerr { return e2 }
    claimed := if sync::once_claim(&once) { 1 } else { 0 }
    e3      := out.send(claimed)
    ok3     := e3 == noerr
    e4      := sync::mutex_unlock(&mtx)
    ok4     := e4 == noerr
    e5      := sync::sem_release(&sem)
    ok5     := e5 == noerr
    e6      := sync::wg_done(&wg)
    ok6     := e6 == noerr
    if !ok3 { return e3 }
    if !ok4 { return e4 }
    if !ok5 { return e5 }
    if !ok6 { return e6 }
    return noerr
}

func main() err {
    t := testing::new("tier3")
    args, aerr := os::args()
    testing::assert_true(&mut t, "args", aerr == noerr)
    workdir  := args[0].clone()
    x11_mode := args.len() > 1 && args[1] == "--x11"

    # regexp (Thompson NFA + linear-time pathological check)
    r1, e_r1 := regexp::compile("[a-z]+-[0-9]+")
    testing::assert_true(&mut t, "re compile 1", e_r1 == noerr)
    testing::assert_eq_bool(&mut t, "re match 1", regexp::is_match(&r1, "item-42!"), true)
    testing::assert_eq_bool(&mut t, "re nonmatch 1", regexp::is_match(&r1, "ITEM_42"), false)
    all1 := regexp::find_all(&r1, "a-1 and bb-22 and ccc-333")
    testing::assert_eq_int(&mut t, "re find_all count", all1.len(), 3)
    testing::assert_eq_str(&mut t, "re replace_all", regexp::replace_all(&r1, "x-1, y-2", "ID"), "ID, ID")
    r_alt, e_ra := regexp::compile("^(cat|dog)+$")
    testing::assert_true(&mut t, "re compile alt", e_ra == noerr)
    testing::assert_eq_bool(&mut t, "re alt match", regexp::is_match(&r_alt, "catdogcat"), true)
    testing::assert_eq_bool(&mut t, "re alt nonmatch", regexp::is_match(&r_alt, "catbird"), false)
    # Pathological backtracking test: a?^25 a^25 on "a"^25 MUST finish in linear time!
    pat := str::repeat("a?", 25) + str::repeat("a", 25)
    txt := str::repeat("a", 25)
    r_path, e_rp := regexp::compile(pat)
    testing::assert_true(&mut t, "re compile pathological", e_rp == noerr)
    t0, te0 := time::instant_now()
    testing::assert_true(&mut t, "re time0", te0 == noerr)
    matched := regexp::is_match(&r_path, txt)
    t1, te1 := time::instant_now()
    testing::assert_true(&mut t, "re time1", te1 == noerr)
    testing::assert_eq_bool(&mut t, "re pathological match", matched, true)
    testing::assert_true(&mut t, "re pathological linear time < 500ms", time::elapsed_ns(t0.ns, t1.ns) < 500000000)

    # html & template
    esc := html::escape("<script>alert(\"x&y\")</script>")
    testing::assert_eq_str(&mut t, "html escape", esc.clone(), "&lt;script&gt;alert(&quot;x&amp;y&quot;)&lt;/script&gt;")
    testing::assert_eq_str(&mut t, "html unescape", html::unescape(esc), "<script>alert(\"x&y\")</script>")
    ctx := map<str, str>{"user": "<b>Ada</b>", "raw": "<em>ok</em>", "show": "yes"}
    rendered, e_tpl := template::render_html("Hi {{ user }} {{{ raw }}}{{#if show}}!{{/if}}", &ctx)
    testing::assert_true(&mut t, "template render_html", e_tpl == noerr)
    testing::assert_eq_str(&mut t, "template auto-escape", rendered, "Hi &lt;b&gt;Ada&lt;/b&gt; <em>ok</em>!")

    # multi-threaded sync (Semaphore, Mutex, Once, WaitGroup)
    sem, e_sem := sync::sem_new(2)
    mtx, e_mtx := sync::mutex_new()
    once, e_once := sync::once_new()
    wg, e_wg := sync::wg_new(4)
    testing::assert_true(&mut t, "sem_new", e_sem == noerr)
    testing::assert_true(&mut t, "mutex_new", e_mtx == noerr)
    testing::assert_true(&mut t, "once_new", e_once == noerr)
    testing::assert_true(&mut t, "wg_new", e_wg == noerr)
    ch := sync::channel<int>(4)
    h1 := sync::spawn(sync_worker, sem.clone(), mtx.clone(), once.clone(), wg.clone(), ch.clone())
    h2 := sync::spawn(sync_worker, sem.clone(), mtx.clone(), once.clone(), wg.clone(), ch.clone())
    h3 := sync::spawn(sync_worker, sem.clone(), mtx.clone(), once.clone(), wg.clone(), ch.clone())
    h4 := sync::spawn(sync_worker, sem, mtx, once, wg.clone(), ch.clone())
    e_wgw := sync::wg_wait(&mut wg)
    e_j1  := h1.join()
    e_j2  := h2.join()
    e_j3  := h3.join()
    e_j4  := h4.join()
    testing::assert_true(&mut t, "wg_wait", e_wgw == noerr)
    testing::assert_true(&mut t, "join 1", e_j1 == noerr)
    testing::assert_true(&mut t, "join 2", e_j2 == noerr)
    testing::assert_true(&mut t, "join 3", e_j3 == noerr)
    testing::assert_true(&mut t, "join 4", e_j4 == noerr)
    once_wins := 0
    for i := 0; i < 4; i = i + 1 {
        v, re := ch.recv()
        testing::assert_true(&mut t, "ch recv", re == noerr)
        once_wins = once_wins + v
    }
    testing::assert_eq_int(&mut t, "once won exactly once", once_wins, 1)

    # image & image/png
    img, e_img := image::new_rgba(64, 48)
    testing::assert_true(&mut t, "image new_rgba", e_img == noerr)
    image::clear(&mut img, image::rgba(16, 32, 48, 255))
    image::fill_rect(&mut img, 4, 4, 20, 12, image::rgba(255, 64, 32, 255))
    image::fill_circle(&mut img, 40, 24, 10, image::rgba(32, 220, 96, 255))
    image::draw_line(&mut img, 0, 0, 63, 47, image::rgba(255, 255, 255, 255))
    ppx := image::get_pixel(&img, 10, 10)
    testing::assert_true(&mut t, "image pixel rect", ppx.r == 0xff && ppx.g == 0x40 && ppx.b == 0x20 && ppx.a == 0xff)
    png_bytes, e_pe := png::encode(&img)
    testing::assert_true(&mut t, "png encode", e_pe == noerr)
    e_wpng := os::write_bytes(path::join(workdir.clone(), "pleb.png"), png_bytes.clone())
    testing::assert_true(&mut t, "write pleb.png", e_wpng == noerr)
    dec_img, e_pd := png::decode(&png_bytes)
    testing::assert_true(&mut t, "png decode", e_pd == noerr)
    testing::assert_true(&mut t, "png roundtrip", dec_img.width == 64 && dec_img.height == 48 &&
            dec_img.pixels.len() == img.pixels.len())
    py_png, e_ppng := os::read_bytes(path::join(workdir, "py.png"))
    testing::assert_true(&mut t, "read py.png", e_ppng == noerr)
    py_img, e_ppd := png::decode(&py_png)
    testing::assert_true(&mut t, "decode py.png", e_ppd == noerr)
    py_px := image::get_pixel(&py_img, 1, 0)
    testing::assert_true(&mut t, "py.png pixel (1,0)", py_img.width == 4 && py_img.height == 4 &&
            py_px.r == 0x0a && py_px.g == 0x14 && py_px.b == 0x1e && py_px.a == 0xff)

    # window (headless always + live X11 when --x11 passed under xvfb-run)
    hw, e_hw := window::open("headless-test", 64, 48, true)
    testing::assert_true(&mut t, "window headless open", e_hw == noerr)
    e_hp := window::present(&mut hw, &img)
    testing::assert_true(&mut t, "window headless present", e_hp == noerr)
    hevs, e_hev := window::poll_events(&mut hw)
    testing::assert_true(&mut t, "window headless poll", e_hev == noerr)
    testing::assert_eq_int(&mut t, "window headless frame_count", hw.frame_count.clone(), 1)
    e_hcl := window::close(&mut hw)
    testing::assert_true(&mut t, "window headless close", e_hcl == noerr)

    if x11_mode {
        xw, e_xw := window::open("pleb-x11-test", 64, 48, false)
        testing::assert_true(&mut t, "window x11 open", e_xw == noerr)
        e_xp := window::present(&mut xw, &img)
        testing::assert_true(&mut t, "window x11 present", e_xp == noerr)
        xevs, e_xev := window::poll_events(&mut xw)
        testing::assert_true(&mut t, "window x11 poll", e_xev == noerr)
        testing::assert_eq_int(&mut t, "window x11 frame_count", xw.frame_count.clone(), 1)
        e_xcl := window::close(&mut xw)
        testing::assert_true(&mut t, "window x11 close", e_xcl == noerr)
    }

    return testing::finish(&t)
}
'''


# Blocks of many sizes are allocated in one thread and freed in another, and threads come and go.
HEAP_PLEB = r'''
import std/io
import std/sync

func fill(size: int, tag: int) list<int> {
    out: list<int>
    for i := 0; i < size; i = i + 1 { out.push(tag + i.clone()) }
    return out
}

func give(ch: channel<list<int>>, seed: int) err {
    for i := 0; i < 2000; i = i + 1 {
        problem := ch.send(fill(1 + (seed.clone() * 7 + i.clone() * 13) % 600, seed.clone() * 100000 + i.clone()))
        if problem != noerr { return problem }
    }
    return noerr
}

func take(ch: channel<list<int>>, seen: channel<int>) err {
    kept: list<list<int>>
    count := 0
    for xs in ch {
        # Hold on to some, so that blocks are not freed in the order they came.
        kept.push(xs)
        if kept.len() < 40 { continue }
        for old in kept {
            for i := 1; i < old.len(); i = i + 1 {
                if old[i.clone()] != old[0].clone() + i.clone() { return error("a block was overwritten") }
            }
            count = count + 1
        }
        kept = []
    }
    return seen.send(count + kept.len())
}

func main() err {
    for round := 0; round < 4; round = round + 1 {
        ch   := sync::channel<list<int>>(64)
        seen := sync::channel<int>(8)
        givers: list<handle<err>>
        takers: list<handle<err>>
        for i := 0; i < 8; i = i + 1 {
            givers.push(sync::spawn(give, ch.clone(), i.clone()))
            takers.push(sync::spawn(take, ch.clone(), seen.clone()))
        }
        for h in givers {
            e1 := h.join()
            if e1 != noerr { return e1 }
        }
        e2 := ch.close()
        if e2 != noerr { return e2 }
        for h in takers {
            e3 := h.join()
            if e3 != noerr { return e3 }
        }
        total := 0
        for i := 0; i < 8; i = i + 1 {
            n, e4 := seen.recv()
            if e4 != noerr { return e4 }
            total = total + n
        }
        if total != 16000 { return error("%s of 16000 lists arrived", total.to_str()) }
    }
    return io::print("PASS heap")
}
'''


# One mode per run, as each needs a peer from outside. check_net_limits() drives it.
NET_LIMITS_PLEB = r'''
import std/io
import std/net
import std/os
import std/strconv
import std/time

# Listens, but never accepts.
func listen_mode() err {
    listener, e1 := net::listen_tcp("127.0.0.1", 0)
    if e1 != noerr { return e1 }
    e2 := io::print(listener.port.to_str())
    if e2 != noerr { return e2 }
    return time::sleep(time::secs(60))
}

# Dials 127.0.0.1:port with half a second to answer, and reads until the peer closes.
func dial_mode(port: str) err {
    n, e1 := strconv::atoi(port)
    if e1 != noerr { return e1 }
    conn, e2 := net::dial_tcp_within("127.0.0.1", n, 500)
    if e2 != noerr { return e2 }
    # An empty read here would mean that the socket still doesn't block.
    data, e3 := net::tcp_read(&conn, 100)
    if e3 != noerr { return e3 }
    e4 := net::tcp_write_all(&conn, &data)
    if e4 != noerr { return e4 }
    return net::tcp_close(&mut conn)
}

func main() err {
    args, problem := os::args()
    if problem != noerr { return problem }
    if args[0] == "dial" { return dial_mode(args[1].clone()) }
    if args[0] == "listen" { return listen_mode() }
    return error("unknown mode")
}
'''


# Threads ask for the length and state of a channel that others send and receive on.
CHANNEL_STATE_PLEB = r'''
import std/sync
import std/testing

func pass_on(ch: channel<int>, n: int) err {
    for i := 0; i < n; i = i + 1 {
        problem := ch.send(i.clone())
        if problem != noerr { return problem }
    }
    return noerr
}

func take(ch: channel<int>, sums: channel<int>) err {
    sum := 0
    for v in ch { sum = sum + v }
    return sums.send(sum)
}

# Returns the largest length seen until the channel is closed, or -1 if one was impossible.
func watch(ch: channel<int>, cap: int, seen: channel<int>) err {
    most := 0
    for ch.open() {
        n := ch.len()
        if n < 0 || n > cap { return seen.send(-1) }
        if n > most { most = n }
    }
    return seen.send(most)
}

func main() err {
    t    := testing::new("channel state")
    ch   := sync::channel<int>(16)
    sums := sync::channel<int>(4)
    seen := sync::channel<int>(4)
    senders: list<handle<err>>
    others: list<handle<err>>
    for i := 0; i < 4; i = i + 1 {
        others.push(sync::spawn(watch, ch.clone(), 16, seen.clone()))
        others.push(sync::spawn(take, ch.clone(), sums.clone()))
        senders.push(sync::spawn(pass_on, ch.clone(), 20000))
    }
    for h in senders {
        problem := h.join()
        if problem != noerr { return problem }
    }
    testing::assert_true(&mut t, "open", ch.open())
    problem := ch.close()
    if problem != noerr { return problem }
    testing::assert_true(&mut t, "closed", !ch.open())
    for h in others {
        e := h.join()
        if e != noerr { return e }
    }
    total := 0
    for i := 0; i < 4; i = i + 1 {
        sum, e1 := sums.recv()
        if e1 != noerr { return e1 }
        total = total + sum
        most, e2 := seen.recv()
        if e2 != noerr { return e2 }
        testing::assert_true(&mut t, "every length was possible", most >= 0)
    }
    testing::assert_eq_int(&mut t, "nothing was lost", total, 799960000)
    testing::assert_eq_int(&mut t, "empty at the end", ch.len(), 0)
    return testing::finish(&t)
}
'''


def check_net_limits(program: Path) -> None:
    """Connecting takes no longer than asked, and a burst of connections fits in the listen queue."""
    def dial(port: int) -> tuple[str, float]:
        start = time.monotonic()
        r = subprocess.run([str(program), "dial", str(port)], capture_output=True, text=True, timeout=30)
        return r.stderr if r.returncode else "", time.monotonic() - start

    with socket.create_server(("127.0.0.1", 0), backlog=0) as server:
        port = server.getsockname()[1]

        def echo() -> None:
            peer, _ = server.accept()
            with peer:
                time.sleep(0.2)
                peer.sendall(b"late")
                assert peer.recv(100) == b"late"

        with concurrent.futures.ThreadPoolExecutor() as pool:
            answer = pool.submit(echo)
            assert dial(port)[0] == ""
            answer.result(10)
        # With its queue full, the server no longer answers.
        with socket.create_connection(("127.0.0.1", port)):
            problem, took = dial(port)
            assert "timed out" in problem and 0.4 < took < 5, (problem, took)
    problem, took = dial(port)
    assert "refused" in problem, problem

    with subprocess.Popen([str(program), "listen"], stdout=subprocess.PIPE) as p:
        port = int(p.stdout.readline())
        waiting = []
        try:
            for _ in range(300):
                waiting.append(socket.create_connection(("127.0.0.1", port), 2))
        except TimeoutError:
            raise AssertionError(f"only {len(waiting)} connections fit in the listen queue") from None
        finally:
            p.kill()
            for s in waiting:
                s.close()


SHARED_FD_PLEB = r'''
import std/io
import std/net
import std/sync
import std/task
import std/time

func listener() (net::TcpListener, err) { return net::listen_tcp("127.0.0.1", 0) }

func reader(c: net::TcpConn, out: channel<str>) err {
    data, e := net::tcp_read(&c, 10)
    if e != noerr { return e }
    return out.send("read " + data.len().to_str())
}

func writer(c: net::TcpConn, size: int, out: channel<str>) err {
    all: list<byte>
    for all.len() < size { all.push(0x41) }
    e := net::tcp_write_all(&c, &all)
    if e != noerr { return e }
    return out.send("wrote")
}

# On a thread of its own: reads all that the writer sends, and answers then.
func peer(c: net::TcpConn, size: int) err {
    e1 := time::sleep(time::ms(200))
    if e1 != noerr { return e1 }
    got := 0
    for got < size {
        data, e2 := net::tcp_read(&c, 1000000)
        if e2 != noerr { return e2 }
        got = got + data.len()
    }
    n, e3 := net::tcp_write(&c, "hello".bytes())
    return e3
}

func taker(l: net::TcpListener, out: channel<str>) err {
    c, e := net::accept(&l)
    if e != noerr { return e }
    return out.send("took")
}

func waiter(fd: int, ms: int, out: channel<str>) err {
    began, e1 := time::monotonic_ns()
    if e1 != noerr { return e1 }
    came, e2 := net::poll_fd(fd, net::poll_in(), ms.clone())
    if e2 != noerr { return e2 }
    ended, e3 := time::monotonic_ns()
    if e3 != noerr { return e3 }
    took := (ended - began) / 1000000
    if came == 0 && took < ms - 5 { return out.send("too early") }
    return out.send(if came == 0 { "over" } else { "came" })
}

func ticker(out: channel<int>) err {
    for i := 0; i < 20; i = i + 1 {
        e1 := time::sleep(time::ms(10))
        if e1 != noerr { return e1 }
        e2 := out.send(i.clone())
        if e2 != noerr { return e2 }
    }
    return noerr
}

func expect(out: &channel<str>, want: list<str>) err {
    got: list<str>
    for i := 0; i < want.len(); i = i + 1 {
        text, e := out.recv()
        if e != noerr { return e }
        got.push(text)
    }
    for text in want {
        if !got.contains(text.clone()) { return error("no '%s' among %s", text, got.len().to_str()) }
    }
    return noerr
}

func all() err {
    out := sync::channel<str>(100)
    # One task reads from a connection while another writes to it, until neither can go on at once.
    l, e1 := listener()
    if e1 != noerr { return e1 }
    a, e2 := net::dial_tcp("127.0.0.1", l.port.clone())
    if e2 != noerr { return e2 }
    b, e3 := net::accept(&l)
    if e3 != noerr { return e3 }
    p := sync::spawn(peer, b, 20000000)
    r := task::spawn(reader, a.clone(), out.clone())
    task::yield_now()
    w := task::spawn(writer, a.clone(), 20000000, out.clone())
    e4 := expect(&out, ["wrote", "read 5"])
    if e4 != noerr { return e4 }
    e5 := p.join()
    if e5 != noerr { return e5 }
    # Several wait for one listener. Each connection goes to one of them, and the rest go on waiting without holding up
    # the worker.
    for i := 0; i < 5; i = i + 1 { h := task::spawn(taker, l.clone(), out.clone()) }
    e6 := time::sleep(time::ms(50))
    if e6 != noerr { return e6 }
    ticks := sync::channel<int>(100)
    conns: list<net::TcpConn>
    c1, e7 := net::dial_tcp("127.0.0.1", l.port.clone())
    if e7 != noerr { return e7 }
    conns.push(c1)
    h := task::spawn(ticker, ticks.clone())
    e8 := h.join()
    if e8 != noerr { return e8 }
    if ticks.len() != 20 || out.len() != 1 { return error("after one connection: %d ticks, %d took it", ticks.len(), out.len()) }
    for i := 0; i < 4; i = i + 1 {
        c, e9 := net::dial_tcp("127.0.0.1", l.port.clone())
        if e9 != noerr { return e9 }
        conns.push(c)
    }
    e10 := expect(&out, ["took", "took", "took", "took", "took"])
    if e10 != noerr { return e10 }
    # Each has a time of its own, and what comes wakes all that still wait.
    fd := a.fd.clone()
    for ms in [30, 60, 5000, 5000] { h2 := task::spawn(waiter, fd.clone(), ms, out.clone()) }
    e11 := expect(&out, ["over", "over"])
    if e11 != noerr { return e11 }
    return noerr
}

func late() err {
    out := sync::channel<str>(100)
    l, e1 := listener()
    if e1 != noerr { return e1 }
    for ms in [5000, 30, 5000, 5000] { h := task::spawn(waiter, l.fd.clone(), ms, out.clone()) }
    e2 := time::sleep(time::ms(100))
    if e2 != noerr { return e2 }
    c, e3 := net::dial_tcp("127.0.0.1", l.port.clone())
    if e3 != noerr { return e3 }
    return expect(&out, ["over", "came", "came", "came"])
}

func main() err {
    h := task::spawn(all)
    e := h.join()
    if e != noerr { return e }
    h2 := task::spawn(late)
    e2 := h2.join()
    if e2 != noerr { return e2 }
    return io::print("ok")
}
'''


def check_shared_fd(compiler: Path, tmp: Path) -> None:
    """Tasks that wait for the same descriptor, with as many workers as there are processors and with one."""
    program = build(compiler, SHARED_FD_PLEB, "shared_fd", tmp)
    for one in (False, True):
        def pin() -> None:
            if one and hasattr(os, "sched_setaffinity"):
                os.sched_setaffinity(0, {min(os.sched_getaffinity(0))})

        r = subprocess.run([str(program)], capture_output=True, text=True, timeout=60, preexec_fn=pin)
        assert r.returncode == 0 and r.stdout.strip() == "ok", (one, r.stdout, r.stderr)


TASK_POLL_PLEB = r'''
import std/io
import std/net
import std/sync
import std/task
import std/time

func ended(mark: channel<int>, ms: int) err {
    e := time::sleep(time::ms(ms))
    if e != noerr { return e }
    return mark.send(1)
}

func pair() (net::TcpConn, net::TcpConn, err) {
    none := net::TcpConn{fd: -1, peer_host: "", peer_port: 0, closed: true}
    l, e1 := net::listen_tcp("127.0.0.1", 0)
    if e1 != noerr { return none.clone(), none, e1 }
    a, e2 := net::dial_tcp("127.0.0.1", l.port.clone())
    if e2 != noerr { return none.clone(), none, e2 }
    b, e3 := net::accept(&l)
    if e3 != noerr { return none.clone(), none, e3 }
    return a, b, net::close_listener(&mut l)
}

func write_later(c: net::TcpConn, ms: int) err {
    e1 := time::sleep(time::ms(ms))
    if e1 != noerr { return e1 }
    n, e2 := net::tcp_write(&c, "x".bytes())
    return e2
}

func all() err {
    a, b, e1 := pair()
    if e1 != noerr { return e1 }
    c, d, e2 := pair()
    if e2 != noerr { return e2 }
    fds := [a.fd.clone(), c.fd.clone()]
    evs := [net::poll_in(), net::poll_in()]
    # Nothing is there yet, neither now nor soon.
    now, e3 := net::poll_fd(a.fd.clone(), net::poll_in(), 0)
    if e3 != noerr { return e3 }
    both, e4 := net::poll_many(fds.clone(), evs.clone(), 0)
    if e4 != noerr { return e4 }
    if now != 0 || both != [0, 0] { return error("something is there that nobody sent") }
    # While a task waits for two sockets, the others on its worker go on. There are more tasks than workers.
    began, e5 := time::monotonic_ns()
    if e5 != noerr { return e5 }
    mark := sync::channel<int>(1000)
    for i := 0; i < 4 * task::workers(); i = i + 1 { h := task::spawn(ended, mark.clone(), 20) }
    both21, e21 := net::poll_many(fds.clone(), evs.clone(), 400)
    if e21 != noerr { return e21 }
    after, e6 := time::monotonic_ns()
    if e6 != noerr { return e6 }
    if both21 != [0, 0] || after - began < 390000000 { return error("it did not wait") }
    if mark.len() != 4 * task::workers() { return error("only %s of the others went on", mark.len().to_str()) }
    # What comes later ends the wait, and says from where.
    h := task::spawn(write_later, d.clone(), 30)
    both22, e22 := net::poll_many(fds.clone(), evs.clone(), 5000)
    if e22 != noerr { return e22 }
    if both22 != [0, 1] { return error("the second one is ready") }
    e7 := h.join()
    if e7 != noerr { return e7 }
    # And what is there is seen without waiting.
    now23, e23 := net::poll_fd(c.fd.clone(), net::poll_in(), 0)
    if e23 != noerr { return e23 }
    if now23 != 1 { return error("poll_fd misses what is there") }
    both24, e24 := net::poll_many(fds, evs, 0)
    if e24 != noerr { return e24 }
    if both24 != [0, 1] { return error("poll_many misses what is there") }
    # The same one twice, for reading and for writing.
    twice, e8 := net::poll_many([a.fd.clone(), a.fd.clone()], [net::poll_in(), net::poll_out()], 5000)
    if e8 != noerr { return e8 }
    if twice != [0, 4] { return error("the same one twice") }
    # Also when it has to wait, and the others go on then too.
    l, e9 := net::listen_tcp("127.0.0.1", 0)
    if e9 != noerr { return e9 }
    m, e10 := net::listen_tcp("127.0.0.1", 0)
    if e10 != noerr { return e10 }
    for i := 0; i < 4 * task::workers(); i = i + 1 { h2 := task::spawn(ended, mark.clone(), 20) }
    both25, e25 := net::poll_many([l.fd.clone(), l.fd.clone()], [net::poll_in(), net::poll_in()], 400)
    if e25 != noerr { return e25 }
    if both25 != [0, 0] || mark.len() != 8 * task::workers() { return error("the same one twice, with a wait") }
    # Several wait without end and one of them takes what came. The others go on waiting.
    back := sync::channel<int>(100)
    for i := 0; i < 8; i = i + 1 { h3 := task::spawn(taker, l.clone(), m.fd.clone(), back.clone()) }
    e11 := time::sleep(time::ms(50))
    if e11 != noerr { return e11 }
    for i := 1; i <= 3; i = i + 1 {
        k, e12 := net::dial_tcp("127.0.0.1", l.port.clone())
        if e12 != noerr { return e12 }
        e13 := time::sleep(time::ms(100))
        if e13 != noerr { return e13 }
        if back.len() != i { return error("%s of them came back for %s connections", back.len().to_str(), i.to_str()) }
    }
    for back.len() > 0 {
        seen, e14 := back.recv()
        if e14 != noerr { return e14 }
        if seen != 1 { return error("one came back with nothing") }
    }
    return noerr
}

# Waits without end for one of two listeners, and takes the connection if nobody else has.
func taker(l: net::TcpListener, other: int, back: channel<int>) err {
    e1 := net::set_listener_nonblocking(&l, true)
    if e1 != noerr { return e1 }
    for {
        came, e2 := net::poll_many([l.fd.clone(), other.clone()], [net::poll_in(), net::poll_in()], -1)
        if e2 != noerr { return e2 }
        if came == [0, 0] { return back.send(0) }
        c, got, e3 := net::accept_nb(&l)
        if e3 != noerr { return e3 }
        if got { return back.send(1) }
    }
}

func main() err {
    h := task::spawn(all)
    e := h.join()
    if e != noerr { return e }
    return io::print("ok")
}
'''


def check_task_poll(compiler: Path, tmp: Path) -> None:
    out = build_and_run(compiler, TASK_POLL_PLEB, "task_poll", tmp, [])
    assert out.strip() == "ok", out


SHA_PLEB = r'''
import std/crypto/sha256
import std/crypto/sha512
import std/encoding/hex
import std/io
import std/math/bits
import std/task

func all() err {
    abc := "abc".bytes()
    a := sha512::sum384(&abc)
    if hex::encode(&a) != "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7" { return error("SHA-384") }
    empty: list<byte>
    b := sha512::sum384(&empty)
    if hex::encode(&b) != "38b060a751ac96384cd9327eb1b1e36a21fdb71114be07434c0cc7bf63f6e1da274edebfe76f65fbd51ad2f14898b95b" { return error("SHA-384 of nothing") }
    data: list<byte>
    for i := 0; i < 300; i = i + 1 { data.push(bits::low_byte(i * 7)) }
    if sha256::sum_hex(&data) != "9a76b8af8f16f19d60de2b3999c22f9d10be4395c90ea3bfc5eb6cd6254243af" { return error("SHA-256") }
    # However it is cut into pieces, and also if somebody asks in between.
    for first := 0; first <= 130; first = first + 1 {
        for step in [1, 63, 64, 65, 200] {
            h := sha256::new()
            piece := data.slice(0, first.clone())
            sha256::write(&mut h, &piece)
            early := sha256::digest(&h)
            if early != sha256::sum(&piece) { return error("a digest in between") }
            for at := first.clone(); at < 300; at = at + step {
                part := data.slice(at.clone(), if at + step < 300 { at + step } else { 300 })
                sha256::write(&mut h, &part)
            }
            if sha256::digest(&h) != sha256::sum(&data) { return error("pieces of %s after %s", step.to_str(), first.to_str()) }
        }
    }
    return noerr
}

# In a task, whose stack is small.
func main() err {
    h := task::spawn(all)
    e := h.join()
    if e != noerr { return e }
    return io::print("ok")
}
'''


def check_sha(compiler: Path, tmp: Path) -> None:
    out = build_and_run(compiler, SHA_PLEB, "sha", tmp, [])
    assert out.strip() == "ok", out


P256_PLEB = r'''
import std/crypto/p256
import std/encoding/hex
import std/io
import std/task

func hexed(text: str) list<byte> {
    data, e := hex::decode(text)
    if e != noerr { return [] }
    return data
}

func all() err {
    # RFC 5903 section 8.1
    ours   := hexed("c88f01f510d9ac3f70a292daa2316de544e9aab8afe84049c62a9c57862d1433")
    theirs := hexed("c6ef9c5d78ae012a011164acb397ce2088685d8f06bf9be0b283ab46476bee53")
    mine   := hexed("04dad0b65394221cf9b051e1feca5787d098dfe637fc90b9ef945d0c37725811805271a0461cdb8252d61f1c456fa3e59ab1f45b33accf5f58389e0577b8990bb3")
    peer   := hexed("04d12dfb5289c8d4f81208b70270398c342296970a0bccb74c736fc7554494bf6356fbf3ca366cc23e8157854c13c58d6aac23f046ada30f8353e74f33039872ab")
    want   := "d6840f6b42f6edafd13116e0e12565202fef8e9ece7dce03812464d04b9442de"
    table  := p256::base_table()
    public, e1 := p256::public_key(&table, &ours)
    if e1 != noerr { return e1 }
    if public != mine { return error("public key") }
    a, e2 := p256::shared(&ours, &peer)
    if e2 != noerr { return e2 }
    b, e3 := p256::shared(&theirs, &mine)
    if e3 != noerr { return e3 }
    if hex::encode(&a) != want || hex::encode(&b) != want { return error("shared secret") }
    # Off the curve, too large, compressed, too short, and the point at infinity.
    off := peer.clone()
    off[64] = 0x00
    large := hexed("04ffffffff00000001000000000000000000000000ffffffffffffffffffffffff56fbf3ca366cc23e8157854c13c58d6aac23f046ada30f8353e74f33039872ab")
    packed := hexed("03d12dfb5289c8d4f81208b70270398c342296970a0bccb74c736fc7554494bf63")
    short := peer.slice(0, 64)
    point := hexed("00")
    for bad in [off, large, packed, short, point] {
        c, e4 := p256::shared(&ours, &bad)
        if e4 == noerr { return error("a bad key is taken") }
    }
    zero := hexed("0000000000000000000000000000000000000000000000000000000000000000")
    d, e5 := p256::shared(&zero, &peer)
    if e5 == noerr { return error("a private key of zero is taken") }
    return noerr
}

# In a task, whose stack is small.
func main() err {
    h := task::spawn(all)
    e := h.join()
    if e != noerr { return e }
    return io::print("ok")
}
'''


def check_p256(compiler: Path, tmp: Path) -> None:
    out = build_and_run(compiler, P256_PLEB, "p256", tmp, [])
    assert out.strip() == "ok", out


def make_py_png(path: Path) -> None:
    """Write a valid 4x4 8-bit RGBA PNG (filter=0) where every pixel is (10,20,30,255)."""
    w, h = 4, 4
    raw = bytearray()
    for _y in range(h):
        raw.append(0)
        for _x in range(w):
            raw.extend(bytes([10, 20, 30, 255]))

    def chunk(ctype: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(ctype + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + ctype + data + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    png_data = (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(bytes(raw)))
        + chunk(b"IEND", b"")
    )
    path.write_bytes(png_data)


def verify_pleb_png(path: Path) -> None:
    data = path.read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "invalid PNG signature"
    pos = 8
    idat = bytearray()
    w = h = 0
    while pos + 12 <= len(data):
        clen = struct.unpack(">I", data[pos : pos + 4])[0]
        ctype = data[pos + 4 : pos + 8]
        cdata = data[pos + 8 : pos + 8 + clen]
        crc = struct.unpack(">I", data[pos + 8 + clen : pos + 12 + clen])[0]
        assert (zlib.crc32(ctype + cdata) & 0xFFFFFFFF) == crc, f"PNG CRC mismatch in {ctype}"
        if ctype == b"IHDR":
            w, h, depth, ctype_v, comp, filt, inter = struct.unpack(">IIBBBBB", cdata)
            assert (w, h, depth, ctype_v, comp, filt, inter) == (64, 48, 8, 6, 0, 0, 0)
        elif ctype == b"IDAT":
            idat.extend(cdata)
        elif ctype == b"IEND":
            break
        pos += 12 + clen
    raw = zlib.decompress(bytes(idat))
    stride = w * 4
    assert len(raw) == h * (1 + stride), f"unexpected PNG raw scanline size {len(raw)}"
    row_start = 10 * (1 + stride)
    ftype = raw[row_start]
    row = bytearray(raw[row_start + 1 : row_start + 1 + stride])
    if ftype == 1:
        for i in range(4, stride):
            row[i] = (row[i] + row[i - 4]) & 0xFF
    elif ftype != 0:
        raise AssertionError(f"unexpected filter type {ftype}")
    off = 10 * 4
    assert list(row[off : off + 4]) == [255, 64, 32, 255], f"PNG pixel mismatch: {list(row[off:off+4])}"


# A certificate for localhost. Its key is the published example key of RFC 6979 A.2.5, so it protects nothing.
TLS13_CERT = """\
-----BEGIN CERTIFICATE-----
MIIBkzCCATmgAwIBAgICG0MwCgYIKoZIzj0EAwIwFDESMBAGA1UEAwwJbG9jYWxo
b3N0MCAXDTI1MDEwMTAwMDAwMFoYDzIxMjUwMTAxMDAwMDAwWjAUMRIwEAYDVQQD
DAlsb2NhbGhvc3QwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAARg/tS6JVqdMclh
63TGNW1owEm4kjth+mzmaWIuYPKftnkD/hAIuLyZpBrp6VYovGTy8bIMLX6fUXej
wpTURiKZo3kwdzAUBgNVHREEDTALgglsb2NhbGhvc3QwDwYDVR0TAQH/BAUwAwEB
/zAOBgNVHQ8BAf8EBAMCAoQwHQYDVR0OBBYEFBqVaVebzjKalC0HacnAtWQxVjcQ
MB8GA1UdIwQYMBaAFBqVaVebzjKalC0HacnAtWQxVjcQMAoGCCqGSM49BAMCA0gA
MEUCIQDqPXlO8YDWH6ZGL17cT9dvcLrdirPiTfh9KWQGlnjYgwIgMV6/7eSsSo2r
FuN8xWxn1mZb3xme5mlLP8tXsY9PPpg=
-----END CERTIFICATE-----
"""
TLS13_KEY = """\
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgya+p2EW6dRZrXCFX
Z7HWk05Qw9s26JsSe4piKxIPZyGhRANCAARg/tS6JVqdMclh63TGNW1owEm4kjth
+mzmaWIuYPKftnkD/hAIuLyZpBrp6VYovGTy8bIMLX6fUXejwpTURiKZ
-----END PRIVATE KEY-----
"""

TLS13_PLEB = r'''
import std/crypto/keys
import std/crypto/p256
import std/crypto/sha256
import std/crypto/tls
import std/encoding/hex
import std/io
import std/net
import std/os
import std/str
import std/testing

func unhex(text: str) list<byte> {
    data, problem := hex::decode(text)
    return if problem == noerr { data } else { [] }
}

func alerts(t: &mut testing::T, label: str, data: &list<byte>, alert: str) {
    s := tls::new([])
    out, plain, problem := tls::feed(&mut s, data)
    testing::assert_true(t, label.clone() + " fails", problem != noerr && plain.len() == 0)
    testing::assert_eq_str(t, label.clone(), hex::encode(&out), "150303000202" + alert)
    out2, plain2, problem2 := tls::feed(&mut s, data)
    testing::assert_true(t, label + " stays failed", problem2 != noerr && out2.len() == 0 &&
            plain2.len() == 0)
}

# Echo server using the high-level TcpConn wrapper (tls::accept_tcp / read / write_all / close).
func echo_wrapper(conn: net::TcpConn, certs: list<keys::KeyPair>) err {
    tc, herr := tls::accept_tcp(conn, certs)
    if herr != noerr { return noerr }
    if tls::server_name(&tc) != "localhost" {
        c1 := tls::close(&mut tc)
        if c1 != noerr { return error("tls: unexpected SNI") }
        return error("tls: unexpected SNI")
    }
    for {
        data, rerr := tls::read(&mut tc, 65536)
        if rerr != noerr || data.len() == 0 { break }
        werr := tls::write_all(&mut tc, &data)
        if werr != noerr { break }
    }
    return tls::close(&mut tc)
}

# Echo server driving the sans-I/O tls::Server state machine directly.
func echo_sans_io(conn: net::TcpConn, certs: list<keys::KeyPair>) err {
    s := tls::new(certs)
    for {
        data, e1 := net::tcp_read(&conn, 65536)
        if e1 != noerr || data.len() == 0 { break }
        out, plain, failed := tls::feed(&mut s, &data)
        last := failed != noerr
        if plain.len() > 0 {
            more, e2 := tls::write(&mut s, &plain)
            if e2 != noerr { break }
            out = out + more
        }
        if tls::peer_closed(&s) {
            bye, e3 := tls::close_notify(&mut s)
            if e3 != noerr { break }
            out = out + bye
        }
        e4 := net::tcp_write_all(&conn, &out)
        if e4 != noerr || last || tls::peer_closed(&s) { break }
    }
    return net::tcp_close(&mut conn)
}

func main() err {
    t := testing::new("tls")

    # RFC 6979 A.2.5: ECDSA P-256 with SHA-256
    table := p256::base_table()
    key   := unhex("c9afa9d845ba75166b5c215767b1d6934e50c3db36e89b127b8a622b120f6721")
    public, e1 := p256::public_key(&table, &key)
    testing::assert_noerr(&mut t, "p256 public key", e1)
    testing::assert_eq_str(&mut t, "p256 public key", hex::encode(&public),
            "0460fed4ba255a9d31c961eb74c6356d68c049b8923b61fa6ce669622e60f29fb67903fe1008b8bc99a41ae9e95628bc64f2f1b20c2d7e9f5177a3c294d4462299")
    for item in [("sample",
            "3046022100efd48b2aacb6a8fd1140dd9cd45e81d69d2c877b56aaf991c34d0ea84eaf3716022100f7cb1c942d657c41d436c7a1b6e29f65f3e900dbb9aff4064dc4ab2f843acda8"),
            ("test",
            "3045022100f1abb023518351cd71d881567b1ea663ed3efcf6c5132b354f28d3b0b7d383670220019f4113742a2b14bd25926b49c649155f267e60d3814b4c0cc84250e46f0083")] {
        digest := sha256::sum_str(item.0.clone())
        got, problem := p256::sign(&table, &key, &digest)
        testing::assert_noerr(&mut t, "p256 sign", problem)
        testing::assert_eq_str(&mut t, "p256 signature", hex::encode(&got), item.1.clone())
    }
    # Zero, the group order, and a short key are no keys; the order less one is the largest.
    for bad in ["0000000000000000000000000000000000000000000000000000000000000000",
            "ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551", "0102"] {
        k := unhex(bad)
        p, problem := p256::public_key(&table, &k)
        testing::assert_true(&mut t, "p256 bad key", problem != noerr && p.len() == 0)
    }
    for item in [("0000000000000000000000000000000000000000000000000000000000000001",
            "046b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c2964fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5"),
            ("0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f",
            "048ffb7a2eaeaaf7931c1fb21192b737b39290fec6f055df4a35fd5e55c87a94ce656ced1ba84ae54ea9a3fb92122f3863c2448bd0719824d8d527615ce2a46d99"),
            ("ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632550",
            "046b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296b01cbd1c01e58065711814b583f061e9d431cca994cea1313449bf97c840ae0a")] {
        k := unhex(item.0.clone())
        p, problem := p256::public_key(&table, &k)
        testing::assert_noerr(&mut t, "p256 edge key", problem)
        testing::assert_eq_str(&mut t, "p256 edge key", hex::encode(&p), item.1.clone())
    }

    # RFC 8448 section 3: the key schedule
    server := unhex("b1580eeadf6dd589b8ef4f2d5652578cc810e9980191ec8d058308cea216a21e")
    client := unhex("99381de560e4bd43d23d8e435a7dbafeb3c06e51c13cae4d5413691e529aaf2c")
    hello  := unhex("860c06edc07858ee8e78f0e7428c58edd6b43f2ca3e6e95f02ed063cf0e1cad8")
    flight := unhex("9608102a0f1ccc6db6250b7b7e417b1a000eaada3daae4777a7686c9ff83df13")
    hs, e2 := tls::handshake_secret(&server, &client)
    if e2 != noerr { return e2 }
    testing::assert_eq_str(&mut t, "handshake secret", hex::encode(&hs),
            "1dc826e93606aa6fdc0aadc12f741b01046aa6b99f691ed221a9f0ca043fbeac")
    c_hs, e3 := tls::expand(&hs, "c hs traffic", &hello, 32)
    if e3 != noerr { return e3 }
    testing::assert_eq_str(&mut t, "c hs traffic", hex::encode(&c_hs),
            "b3eddb126e067f35a780b3abf45e2d8f3b1a950738f52e9600746a0e27a55a21")
    fin, e4 := tls::finished(&c_hs, &flight)
    if e4 != noerr { return e4 }
    testing::assert_eq_str(&mut t, "finished", hex::encode(&fin),
            "a8ec436d677634ae525ac1fcebe11a039ec17694fac6e98527b642f2edd5ce61")
    ms, e5 := tls::master_secret(&hs)
    if e5 != noerr { return e5 }
    s_ap, e6 := tls::expand(&ms, "s ap traffic", &flight, 32)
    if e6 != noerr { return e6 }
    testing::assert_eq_str(&mut t, "s ap traffic", hex::encode(&s_ap),
            "a11af9f05531f856ad47116b45a950328204b4f44bfb6b3a4b4f1f3fcb631643")

    # Bad input gets the alert that RFC 8446 asks for
    http := "GET / HTTP/1.1\r\n".bytes()
    alerts(&mut t, "plain http", &http, "0a")
    for item in [("record over 16384", "1603014001", "16"),
            ("data before the handshake", "1703030001aa", "0a"),
            ("hello of 16 MB", "160301000401ffffff", "32"),
            ("hello that ends early", "160301000801000004030300ff", "32"),
            ("empty handshake record", "1603010000", "0a")] {
        data := unhex(item.1.clone())
        alerts(&mut t, item.0.clone(), &data, item.2.clone())
    }

    # Keys and certificates from PEM
    argv, e7 := os::args()
    if e7 != noerr { return e7 }
    cert_pem, e8 := os::read_file(argv[0].clone())
    if e8 != noerr { return e8 }
    key_pem, e9 := os::read_file(argv[1].clone())
    if e9 != noerr { return e9 }
    pair, e10 := keys::load(cert_pem.clone(), key_pem.clone(), ["localhost"])
    if e10 != noerr { return e10 }
    testing::assert_eq_bytes(&mut t, "keys pkcs8", &pair.key, &key)
    for item in [("", key_pem.clone()), (cert_pem.clone(), ""), (cert_pem.clone(), cert_pem.clone()),
            (cert_pem.slice(0, 200), key_pem.clone()), (cert_pem, key_pem.slice(0, 60))] {
        none, problem := keys::load(item.0.clone(), item.1.clone(), ["localhost"])
        testing::assert_true(&mut t, "keys bad input", problem != noerr && none.key.len() == 0)
    }
    e11 := testing::finish(&t)
    if e11 != noerr { return e11 }

    # Serve real OpenSSL clients: first with tls::accept_tcp wrapper, rest with sans-I/O tls::Server
    listener, e12 := net::listen_tcp("127.0.0.1", 0)
    if e12 != noerr { return e12 }
    e13 := io::print("PORT " + listener.port.to_str())
    if e13 != noerr { return e13 }
    for i := 0; i < argv[2].len(); i = i + 1 {
        conn, e14 := net::accept(&listener)
        if e14 != noerr { return e14 }
        e15 := if i == 0 { echo_wrapper(conn, [pair.clone()]) } else { echo_sans_io(conn, [pair.clone()]) }
        if e15 != noerr { return e15 }
    }
    return net::close_listener(&mut listener)
}
'''


def check_tls13(compiler: Path, tmp: Path) -> str:
    """Runs the unit checks of TLS13_PLEB, then has OpenSSL clients talk to its server."""
    cert, key = tmp / "tls13-cert.pem", tmp / "tls13-key.pem"
    cert.write_text(TLS13_CERT)
    key.write_text(TLS13_KEY)
    bin_file = build(compiler, TLS13_PLEB, "tls13", tmp)

    def context() -> ssl.SSLContext:
        ctx = ssl.create_default_context(cafile=str(cert))
        ctx.set_alpn_protocols(["http/1.1"])
        return ctx

    def talk(port: int, ctx: ssl.SSLContext, data: bytes) -> tuple[str, str, str | None]:
        with socket.create_connection(("127.0.0.1", port), 20) as raw:
            with ctx.wrap_socket(raw, server_hostname="localhost") as c:
                c.sendall(data)
                got = b""
                while len(got) < len(data):
                    part = c.recv(65536)
                    assert part, "tls13 echo ended early"
                    got += part
                assert got == data, "tls13 echo mismatch"
                return c.version(), c.cipher()[0], c.selected_alpn_protocol()

    openssl = shutil.which("openssl")
    clients = "wrapper_echo sansio_echo tls12 p256only distrust".split() + (["retry"] if openssl else [])
    server = subprocess.Popen(
        [str(bin_file), str(cert), str(key), "x" * len(clients)], stdout=subprocess.PIPE, text=True
    )
    try:
        port = 0
        for line in server.stdout:
            if line.startswith("PORT "):
                port = int(line.split()[1])
                break
        assert port, "tls13 unit checks failed"
        # 1. Wrapper (accept_tcp / read / write_all / close / server_name) 40 KiB echo
        assert talk(port, context(), bytes(range(256)) * 160) == (
            "TLSv1.3", "TLS_CHACHA20_POLY1305_SHA256", "http/1.1")
        # 2. Sans-I/O Server 40 KiB echo
        assert talk(port, context(), bytes(range(256)) * 160) == (
            "TLSv1.3", "TLS_CHACHA20_POLY1305_SHA256", "http/1.1")
        # 3-4. Clients that must be turned away with the right alert
        ctx = context()
        ctx.maximum_version = ssl.TLSVersion.TLSv1_2
        for bad, want in ((ctx, "PROTOCOL_VERSION"), (context(), "HANDSHAKE_FAILURE")):
            if want == "HANDSHAKE_FAILURE":
                bad.set_ecdh_curve("prime256v1")
            try:
                talk(port, bad, b"x")
                raise AssertionError(f"tls13 accepted a client that wants {want}")
            except ssl.SSLError as e:
                assert want in str(e).upper().replace(" ", "_"), f"wanted {want}, got {e}"
        # 5. Client that does not trust the certificate gives up; server lives on
        try:
            talk(port, ssl.create_default_context(), b"x")
            raise AssertionError("client trusted an unknown certificate")
        except ssl.SSLCertVerificationError:
            pass
        # 6. Key share for P-256 only, X25519 on offer -> HelloRetryRequest
        if openssl:
            r = subprocess.run(
                [openssl, "s_client", "-connect", f"127.0.0.1:{port}", "-servername", "localhost", "-tls1_3",
                 "-groups", "P-256:X25519", "-CAfile", str(cert), "-verify_return_error", "-msg"],
                input="", capture_output=True, text=True, timeout=20,
            )
            assert r.returncode == 0 and "Verify return code: 0 (ok)" in r.stdout, r.stdout[-2000:] + r.stderr
            assert r.stdout.count("ClientHello") == 2, "tls13 did not ask for a second hello"
        assert server.wait(timeout=20) == 0, "tls13 server failed"
    finally:
        server.kill()
        server.wait()
        server.stdout.close()
    return f"P-256 + key schedule vectors, {len(clients)} OpenSSL clients (wrapper + sans-I/O)"


def build(compiler: Path, src: str, name: str, tmp: Path) -> Path:
    pleb_file = tmp / f"{name}.pleb"
    bin_file = tmp / name
    pleb_file.write_text(src, encoding="utf-8")
    b = subprocess.run(
        [str(compiler), "build", "-O1", "--no-cache", "-o", str(bin_file), str(pleb_file)],
        capture_output=True,
        text=True,
        timeout=120,
    )
    if b.returncode != 0:
        raise RuntimeError(f"build failed for {name}:\nSTDOUT:\n{b.stdout}\nSTDERR:\n{b.stderr}")
    return bin_file


def build_and_run(
    compiler: Path, src: str, name: str, tmp: Path, args: list[str], prefix: list[str] | None = None
) -> str:
    bin_file = build(compiler, src, name, tmp)
    cmd = (prefix or []) + [str(bin_file)] + args
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    if r.returncode != 0:
        raise RuntimeError(f"run failed for {name} (rc={r.returncode}):\nSTDOUT:\n{r.stdout}\nSTDERR:\n{r.stderr}")
    return r.stdout


TASK_PLEB = r'''
import std/bytes
import std/net
import std/sync
import std/task
import std/testing
import std/time

func t_void(ch: channel<int>, v: int) {
    task::yield_now()
    e := ch.send(v)
    if e != noerr { return }
}

func t_fallible(fail_it: bool) err {
    task::yield_now()
    if fail_it { return error("boom") }
    return noerr
}

func t_val(a: int, b: int) int {
    task::yield_now()
    return a + b
}

func t_pair(tag: str, ok: bool) (str, err) {
    task::yield_now()
    if !ok { return "", error("pair-err") }
    return "ok:" + tag, noerr
}

func t_sleeper(ms: int, ch: channel<int>) {
    e := time::sleep(time::ms(ms.clone()))
    if e != noerr { return }
    se := ch.send(ms)
    if se != noerr { return }
}

func t_unbuf_sender(ch: channel<int>, n: int) err {
    for i := 0; i < n; i = i + 1 {
        e := ch.send(i.clone())
        if e != noerr { return e }
    }
    return ch.close()
}

func t_close_waiter(ch: channel<int>, out_ch: channel<int>) {
    ign, e := ch.recv()
    code := if e != noerr { 1 } else { ign * 0 }
    se := out_ch.send(code)
    if se != noerr { return }
}

func t_thread_helper(x: int) int {
    return x * 3
}

func t_task_join_thread(x: int) (int, err) {
    th := sync::spawn(t_thread_helper, x)
    return th.join()
}

func t_thread_join_task(x: int) (int, err) {
    tk := task::spawn(t_val, x, 7)
    return tk.join()
}

func t_mutex_worker(mu: sync::Mutex, out: channel<int>) {
    le := sync::mutex_lock(&mu)
    if le != noerr { return }
    task::yield_now()
    e  := out.send(1)
    ue := sync::mutex_unlock(&mu)
    if e != noerr {
        if ue != noerr { return }
        return
    }
    if ue != noerr { return }
}

func t_wg_worker(wg: sync::WaitGroup, out: channel<int>, v: int) {
    task::yield_now()
    e  := out.send(v)
    de := sync::wg_done(&wg)
    if e != noerr {
        if de != noerr { return }
        return
    }
    if de != noerr { return }
}

func t_tcp_conn_handler(conn: net::TcpConn, errs: channel<str>) {
    data, re := net::tcp_read(&conn, 128)
    if re != noerr {
        c1 := net::tcp_close(&mut conn)
        se := errs.send("read:" + re.to_str())
        if c1 != noerr {
            if se != noerr { return }
            return
        }
        if se != noerr { return }
        return
    }
    s, se1 := bytes::to_str(data)
    if se1 != noerr {
        c1 := net::tcp_close(&mut conn)
        se := errs.send("utf8:" + se1.to_str())
        if c1 != noerr {
            if se != noerr { return }
            return
        }
        if se != noerr { return }
        return
    }
    reply := ("resp-" + s).bytes()
    we := net::tcp_write_all(&conn, &reply)
    c1 := net::tcp_close(&mut conn)
    if we != noerr {
        se := errs.send("write:" + we.to_str())
        if c1 != noerr {
            if se != noerr { return }
            return
        }
        if se != noerr { return }
        return
    }
    if c1 != noerr {
        se := errs.send("close:" + c1.to_str())
        if se != noerr { return }
        return
    }
    se := errs.send("")
    if se != noerr { return }
}

func t_tcp_server(listener: net::TcpListener, n_conns: int, errs: channel<str>) err {
    for i := 0; i < n_conns; i = i + 1 {
        conn, ae := net::accept(&listener)
        if ae != noerr {
            c1 := net::close_listener(&mut listener)
            if c1 != noerr { return ae }
            return ae
        }
        h_conn := task::spawn(t_tcp_conn_handler, conn, errs.clone())
        if false {
            je := h_conn.join()
            if je != noerr { return je }
        }
    }
    return net::close_listener(&mut listener)
}

func t_tcp_client(port: int, idx: int) err {
    conn, ce := net::dial_tcp_within("127.0.0.1", port, 5000)
    if ce != noerr { return ce }
    msg := ("req-" + idx.clone().to_str()).bytes()
    we  := net::tcp_write_all(&conn, &msg)
    if we != noerr {
        c1 := net::tcp_close(&mut conn)
        if c1 != noerr { return we }
        return we
    }
    want := ("resp-req-" + idx.to_str()).bytes()
    got, re := net::tcp_read_exact(&conn, want.len())
    c1 := net::tcp_close(&mut conn)
    if re != noerr {
        if c1 != noerr { return re }
        return re
    }
    if c1 != noerr { return c1 }
    if !bytes::equal(&got, &want) { return error("tcp payload mismatch") }
    return noerr
}

func main() err {
    t := testing::new("std-task")

    # 1. Worker pool initializes lazily
    testing::assert_eq_int(&mut t, "workers before spawn", task::workers(), 0)
    h_val := task::spawn(t_val, 19, 23)
    testing::assert_true(&mut t, "workers after spawn", task::workers() >= 1)
    v1, e1 := h_val.join()
    testing::assert_noerr(&mut t, "join val", e1)
    testing::assert_eq_int(&mut t, "val result", v1, 42)
    ign_dup, e1_dup := h_val.join()
    testing::assert_err(&mut t, "double join fails", e1_dup)
    testing::assert_eq_int(&mut t, "double join default", ign_dup, 0)

    # 2. Fallible & fallible-pair modes
    hf_ok  := task::spawn(t_fallible, false)
    hf_err := task::spawn(t_fallible, true)
    testing::assert_noerr(&mut t, "fallible ok", hf_ok.join())
    testing::assert_err(&mut t, "fallible err", hf_err.join())

    hp_ok  := task::spawn(t_pair, "hi", true)
    hp_err := task::spawn(t_pair, "hi", false)
    ps1, pe1 := hp_ok.join()
    testing::assert_noerr(&mut t, "pair ok err", pe1)
    testing::assert_eq_str(&mut t, "pair ok val", ps1, "ok:hi")
    ign_p2, pe2 := hp_err.join()
    testing::assert_err(&mut t, "pair err", pe2)
    testing::assert_eq_str(&mut t, "pair err default", ign_p2, "")

    # 3. 512 concurrent tasks + 500 dropped-without-join tasks (stack pool reuse + refcount safety)
    ch512 := sync::channel<int>(512)
    hs512 := [task::spawn(t_void, ch512.clone(), 0)]
    for i := 1; i < 512; i = i + 1 {
        hs512.push(task::spawn(t_void, ch512.clone(), i.clone()))
    }
    sum512 := 0
    for i := 0; i < 512; i = i + 1 {
        x, re := ch512.recv()
        testing::assert_noerr(&mut t, "ch512 recv", re)
        sum512 = sum512 + x
    }
    for h in hs512 {
        testing::assert_noerr(&mut t, "hs512 join", h.join())
    }
    testing::assert_eq_int(&mut t, "sum512", sum512, 130816)

    ch_drop := sync::channel<int>(512)
    for i := 0; i < 500; i = i + 1 {
        dropped := task::spawn(t_void, ch_drop.clone(), 1)
        if false {
            je := dropped.join()
            if je != noerr { return je }
        }
    }
    drop_sum := 0
    for i := 0; i < 500; i = i + 1 {
        x, re := ch_drop.recv()
        testing::assert_noerr(&mut t, "ch_drop recv", re)
        drop_sum = drop_sum + x
    }
    testing::assert_eq_int(&mut t, "drop_sum", drop_sum, 500)

    # 4. Cooperative time::sleep multiplexing (64 tasks x 25ms << 1600ms)
    t_start, te0 := time::monotonic_ns()
    testing::assert_noerr(&mut t, "mono start", te0)
    ch_sl := sync::channel<int>(64)
    hs_sl := [task::spawn(t_sleeper, 25, ch_sl.clone())]
    for i := 1; i < 64; i = i + 1 {
        hs_sl.push(task::spawn(t_sleeper, 25, ch_sl.clone()))
    }
    sl_total := 0
    for i := 0; i < 64; i = i + 1 {
        x, re := ch_sl.recv()
        testing::assert_noerr(&mut t, "sleep recv", re)
        sl_total = sl_total + x
    }
    for h in hs_sl { testing::assert_noerr(&mut t, "sleep join", h.join()) }
    t_end, te1 := time::monotonic_ns()
    testing::assert_noerr(&mut t, "mono end", te1)
    elapsed_ms := (t_end - t_start) / 1000000
    testing::assert_eq_int(&mut t, "sleep sum", sl_total, 1600)
    testing::assert_true(&mut t, "sleep multiplexed", elapsed_ms < 800)

    # 5. Unbuffered rendezvous channel + channel close waking parked tasks
    unbuf := sync::channel<int>(0)
    hsnd  := task::spawn(t_unbuf_sender, unbuf.clone(), 100)
    usum  := 0
    for {
        x, re := unbuf.recv()
        if re != noerr { break }
        usum = usum + x
    }
    testing::assert_noerr(&mut t, "unbuf sender join", hsnd.join())
    testing::assert_eq_int(&mut t, "unbuf sum", usum, 4950)

    ch_cl   := sync::channel<int>(0)
    ch_cl_d := sync::channel<int>(8)
    hcl := [task::spawn(t_close_waiter, ch_cl.clone(), ch_cl_d.clone())]
    for i := 1; i < 8; i = i + 1 {
        hcl.push(task::spawn(t_close_waiter, ch_cl.clone(), ch_cl_d.clone()))
    }
    esleep := time::sleep(time::ms(10))
    testing::assert_noerr(&mut t, "pre-close sleep", esleep)
    testing::assert_noerr(&mut t, "close parked ch", ch_cl.close())
    cl_woke := 0
    for i := 0; i < 8; i = i + 1 {
        x, re := ch_cl_d.recv()
        testing::assert_noerr(&mut t, "cl_d recv", re)
        cl_woke = cl_woke + x
    }
    for h in hcl { testing::assert_noerr(&mut t, "hcl join", h.join()) }
    testing::assert_eq_int(&mut t, "all parked woken on close", cl_woke, 8)

    # 6. Task <-> OS thread interoperability + Mutex + WaitGroup
    h_tjt := task::spawn(t_task_join_thread, 14)
    v_tjt, e_tjt := h_tjt.join()
    testing::assert_noerr(&mut t, "task join thread err", e_tjt)
    testing::assert_eq_int(&mut t, "task join thread val", v_tjt, 42)

    h_thjt := sync::spawn(t_thread_join_task, 35)
    v_thjt, e_thjt := h_thjt.join()
    testing::assert_noerr(&mut t, "thread join task err", e_thjt)
    testing::assert_eq_int(&mut t, "thread join task val", v_thjt, 42)

    mu, me := sync::mutex_new()
    testing::assert_noerr(&mut t, "mutex_new", me)
    mu_out := sync::channel<int>(32)
    hmu    := [task::spawn(t_mutex_worker, mu.clone(), mu_out.clone())]
    for i := 1; i < 32; i = i + 1 {
        hmu.push(task::spawn(t_mutex_worker, mu.clone(), mu_out.clone()))
    }
    mu_sum := 0
    for i := 0; i < 32; i = i + 1 {
        x, re := mu_out.recv()
        testing::assert_noerr(&mut t, "mu recv", re)
        mu_sum = mu_sum + x
    }
    for h in hmu { testing::assert_noerr(&mut t, "mu join", h.join()) }
    testing::assert_eq_int(&mut t, "mu sum", mu_sum, 32)

    wg, wge := sync::wg_new(32)
    testing::assert_noerr(&mut t, "wg_new", wge)
    wg_out := sync::channel<int>(32)
    for i := 0; i < 32; i = i + 1 {
        hw := task::spawn(t_wg_worker, wg.clone(), wg_out.clone(), i.clone())
        if false {
            je := hw.join()
            if je != noerr { return je }
        }
    }
    testing::assert_noerr(&mut t, "wg wait", sync::wg_wait(&mut wg))
    wg_sum := 0
    for i := 0; i < 32; i = i + 1 {
        x, re := wg_out.recv()
        testing::assert_noerr(&mut t, "wg recv", re)
        wg_sum = wg_sum + x
    }
    testing::assert_eq_int(&mut t, "wg sum", wg_sum, 496)

    # 7. Concurrent std/net TCP I/O multiplexed in tasks (48 server + 48 client tasks)
    listener, lerr := net::listen_tcp("127.0.0.1", 0)
    testing::assert_noerr(&mut t, "task tcp listen", lerr)
    port     := listener.port.clone()
    srv_errs := sync::channel<str>(64)
    hsrv     := task::spawn(t_tcp_server, listener, 48, srv_errs.clone())
    hcli     := [task::spawn(t_tcp_client, port.clone(), 0)]
    for i := 1; i < 48; i = i + 1 {
        hcli.push(task::spawn(t_tcp_client, port.clone(), i.clone()))
    }
    for h in hcli {
        testing::assert_noerr(&mut t, "tcp client task", h.join())
    }
    testing::assert_noerr(&mut t, "tcp server task", hsrv.join())
    for i := 0; i < 48; i = i + 1 {
        se_msg, re := srv_errs.recv()
        testing::assert_noerr(&mut t, "srv_errs recv", re)
        testing::assert_eq_str(&mut t, "srv handler ok", se_msg, "")
    }

    return testing::finish(&t)
}
'''


TASK_BORROW_REJECT_PLEB = r'''
import std/task

func bad(p: &int) {
    if p.to_str() == "" { return }
}

func main() err {
    v := 1
    h := task::spawn(bad, &v)
    return h.join()
}
'''


def check_task(compiler: Path, tmp: Path) -> str:
    out = build_and_run(compiler, TASK_PLEB, "std_task", tmp, [])
    bad_src = tmp / "task_borrow_reject.pleb"
    bad_src.write_text(TASK_BORROW_REJECT_PLEB, encoding="utf-8")
    r = subprocess.run([str(compiler), "check", str(bad_src)], capture_output=True, text=True, timeout=30)
    if r.returncode == 0 or "E033" not in (r.stdout + r.stderr):
        raise RuntimeError(
            f"expected E033 rejecting borrow across task::spawn, got rc={r.returncode}:\n{r.stdout}{r.stderr}"
        )
    return out.strip() + " + E033 borrow reject"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    ns = parser.parse_args()
    compiler = ns.compiler.resolve()

    with tempfile.TemporaryDirectory(prefix="pleb-stdlib-test-") as td:
        tmp = Path(td)
        work = tmp / "work"
        work.mkdir()

        rep = b"pleb standard library compression test! " * 40
        (work / "py.gz").write_bytes(gzip.compress(b"python-to-pleb gzip payload!"))
        with tarfile.open(work / "py.tar", "w") as tf:
            f1 = tmp / "from_py.txt"
            f1.write_bytes(b"hello from python tarfile")
            tf.add(f1, arcname="from_py.txt")
        with zipfile.ZipFile(work / "py.zip", "w", compression=zipfile.ZIP_DEFLATED) as zf:
            zf.writestr("py_deflated.txt", rep)
        make_py_png(work / "py.png")

        t0 = time.monotonic()
        # 1. Tier 1
        out1 = build_and_run(compiler, TIER1_PLEB, "tier1", tmp, [str(work)])
        math_line = [ln for ln in out1.splitlines() if ln.startswith("MATH:")]
        assert math_line, f"missing MATH output:\n{out1}"
        got_math = [float(x) for x in math_line[0][5:].split(",")]
        want_math = [
            math.sqrt(2.0),
            math.sin(1.0),
            math.cos(1.0),
            math.atan2(1.0, 2.0),
            math.exp(1.5),
            math.log(10.0),
            math.pow(2.5, 3.2),
        ]
        for idx, (g, w) in enumerate(zip(got_math, want_math)):
            assert abs(g - w) < 1e-10, f"math probe {idx} drift: got={g} want={w}"
        print(f"  [ok] tier1 ({out1.splitlines()[-1]})")

        # 2. Tier 2 Crypto, Encodings, Compression, Archives + Python interop
        out2 = build_and_run(compiler, TIER2_CRYPTO_ENC_PLEB, "tier2_crypto", tmp, [str(work)])
        assert gzip.decompress((work / "pleb.gz").read_bytes()) == rep, "pleb.gz Python verify failed"
        with tarfile.open(work / "pleb.tar", "r") as tf:
            names = tf.getnames()
            assert names == ["hello.txt", "dir/sub.txt"], f"pleb.tar names={names}"
            assert tf.extractfile("hello.txt").read() == b"hello tar"
        with zipfile.ZipFile(work / "pleb.zip", "r") as zf:
            assert zf.namelist() == ["a.txt", "b.txt"], f"pleb.zip names={zf.namelist()}"
            assert zf.read("a.txt") == rep
            assert zf.read("b.txt") == b"stored entry"
        print(f"  [ok] tier2-crypto-enc ({out2.strip()})")

        # 3. Tier 2 Networking, HTTP/1.1
        out3 = build_and_run(compiler, TIER2_NET_PLEB, "tier2_net", tmp, [])
        print(f"  [ok] tier2-net-http ({out3.strip()})")

        # 3b. RFC 8446 TLS 1.3 server (P-256, PEM keys, sans-I/O + TcpConn wrapper, real OpenSSL clients)
        out3b = check_tls13(compiler, tmp)
        print(f"  [ok] tls13 ({out3b})")

        # 4. Tier 3 Regexp, HTML, Template, Sync, Image/PNG, Window (headless + Xvfb X11)
        xvfb = shutil.which("xvfb-run")
        t3_args = [str(work), "--x11"] if xvfb else [str(work)]
        t3_prefix = [xvfb, "-a"] if xvfb else None
        out4 = build_and_run(compiler, TIER3_PLEB, "tier3", tmp, t3_args, prefix=t3_prefix)
        verify_pleb_png(work / "pleb.png")
        x11_tag = "with Xvfb X11" if xvfb else "headless only"
        print(f"  [ok] tier3 ({out4.strip()}, {x11_tag})")

        # 5. Blocks that move between the heaps of threads
        out5 = build_and_run(compiler, HEAP_PLEB, "heap", tmp, [])
        print(f"  [ok] thread heaps ({out5.strip()})")

        # 6. Connect time limit and listen queue
        check_net_limits(build(compiler, NET_LIMITS_PLEB, "net_limits", tmp))
        print("  [ok] net limits")

        # 7. Cooperative M:N tasks (std/task)
        out7 = check_task(compiler, tmp)
        print(f"  [ok] std/task ({out7})")

        # 8. Tasks that wait for the same descriptor
        check_shared_fd(compiler, tmp)
        print("  [ok] tasks waiting for one descriptor")

        # 9. poll within tasks
        check_task_poll(compiler, tmp)
        print("  [ok] poll within tasks")

        # 10. Asking about a channel while others use it
        out10 = build_and_run(compiler, CHANNEL_STATE_PLEB, "channel_state", tmp, [])
        print(f"  [ok] channel state ({out10.strip()})")

        # 11. SHA-256 in pieces, SHA-384
        check_sha(compiler, tmp)
        print("  [ok] SHA-256 in pieces, SHA-384")

        # 12. P-256 key agreement
        check_p256(compiler, tmp)
        print("  [ok] P-256 key agreement")

        elapsed = time.monotonic() - t0
        print(
            f"Stdlib verification OK: all 3 tiers + RFC/NIST vectors + Python interop + loopback HTTP/TLS + std/task + X11 passed ({elapsed:.1f}s)"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
